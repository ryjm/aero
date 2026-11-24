import Foundation
import AeroKit
import Observation

enum SeerLoad<Value: Equatable & Sendable>: Equatable, Sendable {
    case loading
    case loaded(Value)
    case failed(String)

    var value: Value? {
        if case let .loaded(value) = self { return value }
        return nil
    }
}

/// Both snapshots and primary facts use one reader. A queue read must never
/// publish over a newer library, or stand in for a failed full snapshot.
@MainActor @Observable
final class SeerStore {
    let client: SeerClient
    let review = SeerReviewSession()
    private(set) var library: SeerLoad<SeerLibrary> = .loading
    private(set) var due: Int?
    private(set) var readProblem: String?
    private(set) var feedProblem: String?
    private(set) var retryID = 0

    private enum Feed: String { case tile = "/seertile", primary = "/seer-primary" }
    private enum Read { case queue, library }
    private enum Handoff { case native, deferred, opened }

    @ObservationIgnored private let openWeb: @MainActor () async -> Void
    @ObservationIgnored private var handoff: Handoff = .native
    @ObservationIgnored private var ended = false
    @ObservationIgnored private var reader: Task<Void, Never>?
    @ObservationIgnored private var pending: Read?
    @ObservationIgnored private var needsFullRetry = false
    @ObservationIgnored private var waiters: [CheckedContinuation<Bool, Never>] = []

    init(client: SeerClient, openWeb: @escaping @MainActor () async -> Void) {
        self.client = client
        self.openWeb = openWeb
    }

    var our: Ship { client.our }

    func retry() {
        retryID += 1
        if library.value == nil { library = .loading }
    }

    func endScope() {
        ended = true
        review.endScope()
        reader?.cancel()
        pending = nil
        for waiter in waiters { waiter.resume(returning: false) }
        waiters.removeAll()
    }

    func run() async {
        let id = retryID
        guard current(id) else { return }
        due = nil
        feedProblem = nil
        // AeroSession returns only after Eyre acknowledges the watch. Facts
        // arriving during the snapshot stay in the subscription's stream.
        async let tile = subscribe(.tile, id: id)
        async let primary = subscribe(.primary, id: id)
        let subscriptions = await (tile, primary)
        if current(id) { await refreshLibrary() }
        if current(id), library.value != nil {
            await withTaskGroup(of: Void.self) { group in
                if let tile = subscriptions.0 {
                    group.addTask { await self.follow(.tile, subscription: tile, id: id) }
                }
                if let primary = subscriptions.1 {
                    group.addTask { await self.follow(.primary, subscription: primary, id: id) }
                }
            }
        }
        if let tile = subscriptions.0 { try? await client.access.unsubscribe(tile) }
        if let primary = subscriptions.1 { try? await client.access.unsubscribe(primary) }
    }

    private func current(_ id: Int) -> Bool {
        !ended && !Task.isCancelled && id == retryID && handoff != .opened
    }

    private func subscribe(_ feed: Feed, id: Int) async -> Subscription? {
        do {
            return try await client.access.subscribe(app: Term("seer"), path: ShipPath(feed.rawValue), ship: nil)
        } catch {
            if current(id) { await lost(feed, error: error) }
            return nil
        }
    }

    private func follow(_ feed: Feed, subscription: Subscription, id: Int) async {
        do {
            for try await event in subscription.events {
                guard current(id) else { return }
                switch event {
                case .kick, .watchAck(_, .err):
                    await lost(feed)
                    return
                case let .fact(_, json, _):
                    switch feed {
                    case .tile: due = try SeerTile(json).review
                    case .primary:
                        review.snapshotInvalidated()
                        enqueue(Self.onlyQueueChanged(json) ? .queue : .library)
                    }
                case .watchAck, .pokeAck: break
                }
            }
            if current(id) { await lost(feed) }
        } catch {
            if current(id) { await lost(feed, error: error) }
        }
    }

    private func lost(_ feed: Feed, error: (any Error)? = nil) async {
        if feed == .tile { due = nil }
        feedProblem = "Live updates stopped. " + (error.map(Self.describe) ?? "Try again to reconnect.")
        if let error, Self.incompatible(error) {
            await handleReadError(error)
        } else if feed == .tile, library.value != nil {
            enqueue(.queue)
        }
    }

    /// `%update-review` reorders the queue and changes no card, so the small queue read is enough.
    static func onlyQueueChanged(_ delta: JSONValue) -> Bool {
        guard case let .object(fields) = delta else { return false }
        return fields.count == 1 && fields["update-review"] != nil
    }

    @discardableResult func refreshLibrary() async -> Bool { await refresh(.library) }
    @discardableResult func refreshQueue() async -> Bool { await refresh(.queue) }

    private func refresh(_ read: Read) async -> Bool {
        guard !Task.isCancelled else { return false }
        return await withCheckedContinuation { enqueue(read, waiter: $0) }
    }

    private func enqueue(_ read: Read, waiter: CheckedContinuation<Bool, Never>? = nil) {
        guard !ended, handoff != .opened else {
            waiter?.resume(returning: false)
            return
        }
        if let waiter { waiters.append(waiter) }
        if pending != .library { pending = read }
        if reader == nil { reader = Task { await drainReads() } }
    }

    private func drainReads() async {
        defer { reader = nil }
        while let demand = pending {
            pending = nil
            let full = demand == .library || needsFullRetry || library.value == nil
            let published = await readSnapshot(full: full)
            needsFullRetry = full && !published
            if pending == nil {
                for waiter in waiters { waiter.resume(returning: published) }
                waiters.removeAll(keepingCapacity: true)
            }
        }
    }

    private func readSnapshot(full: Bool) async -> Bool {
        guard !ended, handoff != .opened else { return false }
        do {
            let loaded: SeerLibrary
            if !full, let cached = library.value {
                loaded = cached.replacingQueue(try await client.queue())
            } else {
                loaded = try await client.library()
            }
            guard !ended, handoff != .opened, !Task.isCancelled else { return false }
            readProblem = nil
            library = .loaded(loaded)
            // Keep a full snapshot's metadata, but don't enable grading from
            // a head the next queued read may already have superseded.
            if pending == nil { review.libraryChanged(loaded) }
            return true
        } catch {
            guard !ended, handoff != .opened, !Task.isCancelled else { return false }
            if pending == nil { review.snapshotFailed(Self.describe(error)) }
            await handleReadError(error)
            return false
        }
    }

    func handleReadError(_ error: any Error) async {
        guard !ended, !Task.isCancelled, !(error is CancellationError), handoff != .opened else { return }
        let message = Self.describe(error)
        readProblem = message
        if Self.incompatible(error) {
            handoff = .deferred
            await finishDeferredHandoff()
        } else if library.value == nil {
            library = .failed(message)
        }
    }

    func finishDeferredHandoff() async {
        guard handoff == .deferred, !review.hasPendingIntent, !ended else { return }
        handoff = .opened
        await openWeb()
    }

    nonisolated private static func incompatible(_ error: any Error) -> Bool {
        if error is SeerDecodeError { return true }
        if case AeroError.invalidJSON = error { return true }
        return false
    }

    nonisolated static func describe(_ error: any Error) -> String {
        if incompatible(error) { return "This ship’s Seer data cannot be read in the app." }
        switch error {
        case AeroError.notAuthenticated, AeroError.unauthorized, AeroError.forbidden,
             AeroError.http(status: 401, body: _), AeroError.http(status: 403, body: _):
            return "This ship did not accept the saved sign-in. Sign in to the ship again."
        case let error as AeroError where error.isCredentialRejection:
            return "This ship did not accept the saved sign-in. Sign in to the ship again."
        case AeroError.closed:
            return "Seer closed."
        default:
            return "Seer could not be reached. Check your connection, then try again."
        }
    }
}
