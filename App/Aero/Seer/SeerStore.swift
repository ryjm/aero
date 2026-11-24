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

/// A short confirmation or problem shown after an action, in the ship's words.
struct SeerNotice: Equatable, Identifiable, Sendable {
    let id = UUID()
    let text: String
    let isProblem: Bool

    static func == (lhs: SeerNotice, rhs: SeerNotice) -> Bool { lhs.id == rhs.id }
}

/// The library and the live due count for one open Seer screen. It reads `/seer/stacks.json`, keeps the `/seertile` count, and reads the library again when `/seer-primary` reports a change.
@MainActor @Observable
final class SeerStore {
    let client: SeerClient
    private(set) var library: SeerLoad<SeerLibrary> = .loading
    private(set) var due: Int?
    var notice: SeerNotice?
    @ObservationIgnored private let openWeb: @MainActor () async -> Void
    @ObservationIgnored private var refreshing: Task<Void, Never>?
    @ObservationIgnored private var pendingWhole = false

    init(client: SeerClient, openWeb: @escaping @MainActor () async -> Void) {
        self.client = client
        self.openWeb = openWeb
    }

    var our: Ship { client.our }

    /// Loads the library, then follows the due count and library changes until the screen goes away.
    func run() async {
        defer { refreshing?.cancel() }
        await refreshLibrary()
        guard !Task.isCancelled, library.value != nil else { return }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { await self.followTile() }
            group.addTask { await self.followLibrary() }
        }
    }

    func refreshLibrary() async {
        do {
            let loaded = try await client.library()
            guard !Task.isCancelled else { return }
            library = .loaded(loaded)
        } catch is SeerDecodeError {
            guard !Task.isCancelled else { return }
            await openWeb()
        } catch {
            guard !Task.isCancelled else { return }
            if library.value == nil { library = .failed(Self.describe(error)) }
        }
    }

    func retryLibrary() async {
        library = .loading
        await refreshLibrary()
    }

    /// Replaces the queue order after a review read it again, without another library read.
    func adoptQueue(_ queue: [CardKey]) {
        guard case let .loaded(current) = library, current.queue != queue else { return }
        library = .loaded(current.replacingQueue(queue))
    }

    private func followTile() async {
        do {
            let tile = try await client.access.subscribe(app: Term("seer"), path: ShipPath("/seertile"), ship: nil)
            for try await event in tile.events {
                guard !Task.isCancelled else { return }
                if case .fact = event, let count = try? SeerTile(event).review { due = count }
            }
        } catch {}
    }

    private func followLibrary() async {
        do {
            let changes = try await client.access.subscribe(app: Term("seer"), path: ShipPath("/seer-primary"), ship: nil)
            for try await event in changes.events {
                guard !Task.isCancelled else { return }
                guard case let .fact(_, json, _) = event else { continue }
                scheduleRefresh(queueOnly: Self.onlyQueueChanged(json))
            }
        } catch {}
    }

    /// `%update-review` reorders the queue and changes no card, so the small queue read is enough.
    static func onlyQueueChanged(_ delta: JSONValue) -> Bool {
        guard case let .object(fields) = delta else { return false }
        return fields.keys.sorted() == ["update-review"]
    }

    /// One read after a burst of changes settles; the whole library unless every change in the burst only moved the queue.
    private func scheduleRefresh(queueOnly: Bool) {
        let whole = !queueOnly || pendingWhole
        pendingWhole = whole
        refreshing?.cancel()
        refreshing = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            pendingWhole = false
            if whole {
                await refreshLibrary()
            } else if let queue = try? await client.queue(), !Task.isCancelled {
                adoptQueue(queue)
            }
        }
    }

    static func describe(_ error: Error) -> String {
        switch error {
        case SeerWriteError.unconfirmed:
            "Seer could not be reached. Check your connection, then try again."
        case let SeerWriteError.unsupported(route):
            "This ship's Seer does not support \(route). Update Seer, or open it on the web."
        case AeroError.unauthorized, AeroError.forbidden:
            "This ship did not accept the saved sign-in. Sign in to the ship again."
        case AeroError.closed:
            "Seer closed."
        default:
            "Seer could not be reached. Check your connection, then try again."
        }
    }
}
