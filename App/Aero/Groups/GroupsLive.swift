import AeroKit
import Foundation
import os

@MainActor
final class GroupsLive {
    typealias Pause = @Sendable (Duration) async throws -> Void

    private static let signposter = OSSignposter(
        subsystem: Bundle.main.bundleIdentifier ?? "ryjm.aero", category: "groups-live"
    )

    private let access: any ShipAccess
    let state: GroupsState
    let threads: GroupsThreads
    let messages: DMMessages
    private let pause: Pause
    private var session: Task<Void, Never>?
    private var starting: Set<GroupsFeed> = []
    private var interrupted: Set<GroupsFeed> = []
    private var backgrounded = false
    private var needsRecovery = false
    private var pending = GroupsBatch()
    private(set) var frame: Task<Void, Never>?
    private(set) var recovery: Task<Void, Never>?
    private(set) var structure: Task<Void, Never>?
    private(set) var heads: Task<Void, Never>?
    private(set) var recoveryRetry: Task<Void, Never>?
    private var failedRecoveries = 0
    private var structureChanged = false

    init(
        client: GroupsClient, me: Ship?,
        clock: @escaping @MainActor () -> Date = { Date() },
        pause: @escaping Pause = { try await Task.sleep(for: $0) }
    ) {
        access = client.access
        state = GroupsState(client: client)
        messages = DMMessages(client: client, state: state, me: me, clock: clock)
        threads = GroupsThreads(client: client, me: me, clock: clock)
        self.pause = pause
    }

    func run() async {
        if let session { await session.value }
        guard !Task.isCancelled else { return }
        let task = Task { await runSession() }
        session = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
    }

    private func runSession() async {
        starting = Set(GroupsFeed.allCases)
        await withTaskGroup(of: Void.self) { group in
            for feed in GroupsFeed.allCases {
                group.addTask { await self.watch(feed) }
            }
        }
        frame?.cancel()
        recovery?.cancel()
        structure?.cancel()
        recoveryRetry?.cancel()
        frame = nil
        recovery = nil
        structure = nil
        recoveryRetry = nil
        failedRecoveries = 0
        pending = GroupsBatch()
        interrupted.removeAll()
        needsRecovery = false
        backgrounded = false
        structureChanged = false
        threads.channelsLive = false
        messages.stop()
        session = nil
    }

    private nonisolated func watch(_ feed: GroupsFeed) async {
        var backoff = Duration.seconds(1)
        while !Task.isCancelled {
            do {
                let subscription = try await access.subscribe(app: Term(feed.rawValue), path: ShipPath(feed.path), ship: nil)
                await connected(feed)
                do {
                    events: for try await event in subscription.events {
                        if Task.isCancelled { break }
                        switch event {
                        case let .fact(_, json, _):
                            backoff = .seconds(1)
                            if let change = feed.event(json) { await enqueue(change) }
                        case .interrupted:
                            await disconnected(feed)
                        case .watchAck(_, .ok):
                            await connected(feed)
                        case .kick, .watchAck(_, .err):
                            break events
                        case .pokeAck:
                            break
                        }
                    }
                } catch {}
                await Task { try? await access.unsubscribe(subscription) }.value
            } catch {}
            guard !Task.isCancelled else { return }
            await disconnected(feed)
            do {
                try await pause(backoff)
            } catch {
                return
            }
            backoff = min(backoff * 2, .seconds(30))
        }
    }

    func disconnected(_ feed: GroupsFeed) {
        if feed == .channels { threads.channelsLive = false }
        interrupted.insert(feed)
        attempted(feed)
    }

    func connected(_ feed: GroupsFeed) {
        if feed == .channels { threads.channelsLive = true }
        if interrupted.remove(feed) != nil {
            needsRecovery = true
            schedule()
        }
        attempted(feed)
    }

    private func attempted(_ feed: GroupsFeed) {
        if starting.remove(feed) != nil, starting.isEmpty { recover() }
    }

    func background() {
        backgrounded = true
    }

    func activate() {
        guard backgrounded else { return }
        backgrounded = false
        needsRecovery = true
        schedule()
    }

    func enqueue(_ event: GroupsEvent) {
        pending.append(event)
        schedule()
    }

    private func schedule() {
        guard starting.isEmpty, frame == nil, recovery == nil else { return }
        frame = Task {
            try? await pause(.milliseconds(16))
            guard !Task.isCancelled else { return }
            frame = nil
            flush()
        }
    }

    private func flush() {
        if needsRecovery, interrupted.isEmpty {
            applyBeforeReading()
            recover()
            return
        }
        guard !pending.isEmpty else { return }
        let batch = pending
        pending = GroupsBatch()
        let log = Self.signposter
        let interval = log.beginInterval("GroupsLive.flush", id: log.makeSignpostID(), "events=\(batch.eventCount)")
        var stores = 0
        for (nest, updates) in batch.posts {
            stores += log.withIntervalSignpost("Channel apply", id: log.makeSignpostID(), "updates=\(updates.count)") {
                threads.apply(updates, to: nest)
            }
        }
        stores += log.withIntervalSignpost("Home apply", id: log.makeSignpostID()) {
            state.apply(batch) { nest in threads.channel(nest)?.value?.posts.last }
        }
        restoreHeads(batch)
        if batch.groupsChanged { refreshStructure() }
        messages.receive(batch)
        log.endInterval("GroupsLive.flush", interval, "stores=\(stores)")
    }

    private func restoreHeads(_ batch: GroupsBatch) {
        let deleted = batch.posts.filter { nest, updates in
            updates.contains { if case .deletePost = $0 { true } else { false } }
                && state.phase.home?.heads.channels[nest] == nil
        }
        guard !deleted.isEmpty else { return }
        heads = Task { await state.reloadHeads(Set(deleted.keys)) }
    }

    /// What arrived before the gap is older than the reads that close it, so it must not land after them.
    private func applyBeforeReading() {
        let early = pending.takeFacts()
        for (nest, updates) in early.posts { threads.apply(updates, to: nest) }
        state.apply(early) { nest in threads.channel(nest)?.value?.posts.last }
    }

    private func recover() {
        needsRecovery = false
        recoveryRetry?.cancel()
        recoveryRetry = nil
        messages.stop()
        structure?.cancel()
        structure = nil
        structureChanged = false
        recovery = Task {
            guard !Task.isCancelled else { return }
            async let home = state.loadAfterGap()
            async let pages = threads.resync()
            async let direct = messages.resync()
            let complete = await [home, pages, direct].allSatisfy(\.self)
            guard !Task.isCancelled else { return }
            recovery = nil
            if complete { failedRecoveries = 0 } else { retryRecovery() }
            flush()
        }
    }

    /// Reads that failed would leave a hole nothing else fills, so recovery runs again after a pause.
    private func retryRecovery() {
        guard failedRecoveries < 5 else { return }
        let backoff = Duration.seconds(1 << failedRecoveries)
        failedRecoveries += 1
        recoveryRetry = Task {
            try? await pause(backoff)
            guard !Task.isCancelled else { return }
            recoveryRetry = nil
            needsRecovery = true
            schedule()
        }
    }

    private func refreshStructure() {
        structureChanged = true
        guard structure == nil else { return }
        structure = Task {
            var backoff = Duration.seconds(1)
            while structureChanged {
                guard !Task.isCancelled else { return }
                structureChanged = false
                do {
                    try await state.reloadGroups()
                } catch {
                    guard !Task.isCancelled else { return }
                    structureChanged = true
                    try? await pause(backoff)
                    backoff = min(backoff * 2, .seconds(30))
                }
                guard !Task.isCancelled else { return }
            }
            structure = nil
        }
    }
}
