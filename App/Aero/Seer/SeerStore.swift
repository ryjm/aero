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
    let review: SeerReviewSession
    private(set) var library: SeerLoad<SeerLibrary> = .loading
    private(set) var due: Int?
    private(set) var readProblem: String?
    private(set) var feedProblem: String?
    private(set) var retryID = 0
    private let mutations = SeerLibraryMutations()

    var mutationPending: Bool { mutations.pending }
    var mutationUnknown: Bool { mutations.unknown }
    var mutationMessage: String? { mutations.message }

    private enum Feed: String { case tile = "/seertile", primary = "/seer-primary" }
    private enum Read { case queue, library }
    private enum Handoff { case native, deferred, opened }

    @ObservationIgnored private let openWeb: @MainActor () async -> Void
    @ObservationIgnored private var handoff: Handoff = .native
    @ObservationIgnored private var ended = false
    @ObservationIgnored private var reader: Task<Void, Never>?
    @ObservationIgnored private var pending: Read?
    @ObservationIgnored private var needsFullRetry = false
    @ObservationIgnored private var readingFull = false
    @ObservationIgnored private var staged: SeerLibrary?
    @ObservationIgnored private var tileRevision = 0
    @ObservationIgnored private var primaryGap: Int?
    @ObservationIgnored private var waiters: [CheckedContinuation<Bool, Never>] = []

    init(client: SeerClient, review: SeerReviewSession = SeerReviewSession(), openWeb: @escaping @MainActor () async -> Void) {
        self.review = review
        self.client = client
        self.openWeb = openWeb
    }

    var our: Ship { client.our }

    var acceptsLibraryWrites: Bool { !ended && handoff == .native && !review.hasPendingIntent }

    @discardableResult
    func submit(_ action: SeerAction) -> Task<SeerMutationOutcome, Never>? {
        guard acceptsLibraryWrites else { return nil }
        return mutations.submit(action, in: self)
    }

    @discardableResult
    func checkMutation() -> Task<SeerMutationOutcome, Never>? {
        guard !ended, handoff != .opened else { return nil }
        return mutations.check(in: self)
    }

    /// A known primary change may still be waiting for its ordered read.
    var settledLibrary: SeerLibrary? {
        guard !ended, handoff == .native, primaryGap == nil, reader == nil, readProblem == nil else { return nil }
        return library.value
    }

    func retry() {
        retryID += 1
        if library.value == nil { library = .loading }
    }

    func endScope() {
        ended = true
        mutations.endScope()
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
        primaryGap = nil
        // Subscribe before the snapshot and consume primary facts during it:
        // a GET superseded in flight must not establish an ordered head.
        async let tile = subscribe(.tile, id: id)
        async let primary = subscribe(.primary, id: id)
        let subscriptions = await (tile, primary)
        await withTaskGroup(of: Void.self) { group in
            if let primary = subscriptions.1 {
                group.addTask { await self.follow(.primary, subscription: primary, id: id) }
            }
            if current(id) { await refreshLibrary() }
            if current(id), library.value != nil {
                if let tile = subscriptions.0 {
                    group.addTask { await self.follow(.tile, subscription: tile, id: id) }
                }
            } else {
                group.cancelAll()
                if let tile = subscriptions.0 { try? await client.access.unsubscribe(tile) }
            }
        }
    }

    private func current(_ id: Int) -> Bool {
        !ended && !Task.isCancelled && id == retryID && handoff != .opened
    }

    private func subscribe(_ feed: Feed, id: Int) async -> Subscription? {
        guard current(id) else { return nil }
        do {
            return try await client.access.subscribe(app: Term("seer"), path: ShipPath(feed.rawValue), ship: nil)
        } catch {
            if current(id) { await lost(feed, error: error) }
            return nil
        }
    }

    private func follow(_ feed: Feed, subscription: Subscription, id: Int) async {
        guard await consume(feed, subscription: subscription, id: id, reconnectOnKick: true), current(id) else {
            try? await client.access.unsubscribe(subscription)
            return
        }
        // A kick ends this token. Keep the other feed connected while we
        // replace this one, then read across the gap after acknowledgment.
        try? await client.access.unsubscribe(subscription)
        let replacement = await subscribe(feed, id: id)
        if feed == .primary, primaryGap == id {
            primaryGap = nil
            enqueue(.library)
        }
        guard let replacement else { return }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { _ = await self.consume(feed, subscription: replacement, id: id, reconnectOnKick: false) }
            let reconciled = feed == .primary ? await awaitCurrentSnapshot() : await refreshQueue()
            if !reconciled {
                group.cancelAll()
                if current(id) { await lost(feed) }
            }
        }
        try? await client.access.unsubscribe(replacement)
    }

    /// Returns true when the caller owns a reconnect. EOF, rejection, read
    /// errors and kicks on a replacement watch are terminal.
    private func consume(_ feed: Feed, subscription: Subscription, id: Int, reconnectOnKick: Bool) async -> Bool {
        guard current(id) else { return false }
        do {
            for try await event in subscription.events {
                guard current(id) else { return false }
                switch event {
                case .kick:
                    if feed == .primary {
                        review.snapshotInvalidated()
                        if reconnectOnKick { primaryGap = id }
                        enqueue(.library)
                    } else {
                        due = nil
                    }
                    if !reconnectOnKick { await lost(feed) }
                    return reconnectOnKick
                case .watchAck(_, .err):
                    await lost(feed)
                    return false
                case let .fact(_, json, _):
                    switch feed {
                    case .tile:
                        due = try SeerTile(json).review
                        tileRevision += 1
                    case .primary:
                        receivedPrimary(json)
                    }
                case .watchAck, .pokeAck: break
                }
            }
            if current(id) { await lost(feed) }
        } catch {
            if current(id) { await lost(feed, error: error) }
        }
        return false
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

    private func receivedPrimary(_ delta: JSONValue) {
        review.snapshotInvalidated()
        // A full GET in flight may have captured the state before this fact.
        // Don't patch an older base and then overwrite it with that response.
        guard !readingFull, pending != .library, !needsFullRetry else {
            enqueue(.library)
            return
        }
        if staged == nil { staged = library.value }
        guard staged != nil else { enqueue(.library); return }
        do {
            try staged?.apply(delta)
            enqueue(.queue)
        } catch {
            enqueue(.library)
        }
    }

    @discardableResult func refreshLibrary() async -> Bool { await refresh(.library) }
    @discardableResult func refreshQueue() async -> Bool { await refresh(.queue) }

    /// Wait for a fact's ordered reconciliation without scheduling another GET.
    func awaitCurrentSnapshot() async -> Bool {
        guard !Task.isCancelled, !ended, handoff != .opened else { return false }
        if primaryGap == nil, reader == nil { return library.value != nil && readProblem == nil }
        return await withCheckedContinuation { waiters.append($0) }
    }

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
        if reader == nil, primaryGap == nil { reader = Task { await drainReads() } }
    }

    private func drainReads() async {
        defer { reader = nil }
        while primaryGap == nil, let demand = pending {
            pending = nil
            let full = demand == .library || needsFullRetry || (staged == nil && library.value == nil)
            readingFull = full
            let published = await readSnapshot(full: full)
            readingFull = false
            needsFullRetry = full && !published
            if pending == nil {
                for waiter in waiters { waiter.resume(returning: published) }
                waiters.removeAll(keepingCapacity: true)
            }
        }
    }

    private func readSnapshot(full: Bool) async -> Bool {
        guard !ended, handoff != .opened else { return false }
        let tileAtStart = tileRevision
        do {
            let loaded: SeerLibrary
            if !full {
                let ordered = try await client.queue()
                guard let base = staged ?? library.value else { return false }
                loaded = base.replacingQueue(ordered)
            } else {
                loaded = try await client.library()
            }
            guard !ended, handoff != .opened, !Task.isCancelled else { return false }
            // If another fact arrived, only its subsequent ordered read can
            // publish. In particular, don't expose a transient head to Review.
            if pending == nil {
                staged = nil
                readProblem = nil
                library = .loaded(loaded)
                if full { mutations.libraryReloaded() }
                if due != nil, tileRevision == tileAtStart { due = loaded.queue.count }
                review.libraryChanged(loaded)
            } else if full, pending != .library {
                staged = loaded
            }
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
        guard handoff == .deferred, !review.hasPendingIntent, !mutationPending, !ended else { return }
        handoff = .opened
        await openWeb()
    }

    nonisolated private static func incompatible(_ error: any Error) -> Bool {
        SeerRequestProblem(error) == .format
    }

    nonisolated static func describe(_ error: any Error) -> String {
        if error is SeerFormError { return "The ship’s form cannot address this card ID." }
        return SeerRequestProblem(error).message
    }
}
