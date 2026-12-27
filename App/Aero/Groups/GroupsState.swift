import AeroKit
import Foundation
import Observation

enum GroupsPhase: Sendable {
    case idle
    case loading
    case loaded(GroupsHomeStore)
    case empty(GroupsHomeStore)
    case failed

    var store: GroupsHomeStore? {
        switch self {
        case let .loaded(store), let .empty(store): store
        default: nil
        }
    }

    @MainActor var home: GroupsHome? { store?.snapshot }
}

@MainActor @Observable
final class GroupsState {
    private(set) var phase: GroupsPhase = .idle
    private(set) var visit: ChannelVisit?
    @ObservationIgnored var groupSort = GroupsSort.recent {
        didSet { phase.store?.sort = groupSort }
    }
    @ObservationIgnored private let client: GroupsClient
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var held: [GroupsBatch]?
    @ObservationIgnored private var heldList: GroupList?
    @ObservationIgnored private var threadChanges: [PostID: Unread]?
    @ObservationIgnored private var reading: Set<ChannelNest> = []
    @ObservationIgnored private var readingThreads: Set<ThreadKey> = []

    @ObservationIgnored private var loading: Task<Bool, Never>?

    init(client: GroupsClient) {
        self.client = client
    }

    /// Joins a load that is already running, so leaving the page that asked for it cannot discard it.
    /// False when a read that may succeed shortly left the loaded home out of date.
    @discardableResult
    func load() async -> Bool {
        if let loading { return await loading.value }
        let task = Task {
            let complete = await read()
            loading = nil
            return complete
        }
        loading = task
        return await task.value
    }

    /// Reads after the caller's gap: a load that began before it may have missed the same changes.
    @discardableResult
    func loadAfterGap() async -> Bool {
        _ = await loading?.value
        guard !Task.isCancelled else { return true }
        return await load()
    }

    private func read() async -> Bool {
        generation += 1
        let mine = generation
        held = []
        heldList = nil
        defer {
            if mine == generation {
                held = nil
                heldList = nil
            }
        }
        if phase.home == nil { phase = .loading }
        do {
            let read = try await client.homeRead()
            guard mine == generation, !Task.isCancelled else { return true }
            let result = read.home(keeping: phase.home)
            let home = heldList.map { replacingGroups($0, in: result) } ?? result
            let store = GroupsHomeStore(home, sort: groupSort)
            for batch in held ?? [] { store.apply(batch.activity, posts: batch.posts, messages: batch.direct) }
            phase = store.snapshot.isEmpty ? .empty(store) : .loaded(store)
            return !read.mayAnswerShortly
        } catch {
            guard mine == generation, !Task.isCancelled else { return true }
            if phase.home == nil { phase = .failed }
            return !error.isTransientRead
        }
    }

    private func replacingGroups(_ list: GroupList, in current: GroupsHome?) -> GroupsHome {
        GroupsHome(list: list, activity: current?.activity, heads: current?.heads, conversations: current?.dms ?? [])
    }

    func reloadGroups() async throws {
        let mine = generation
        let list = try await client.groups()
        try Task.checkCancellation()
        guard mine == generation else { return }
        if held != nil { heldList = list }
        let home = replacingGroups(list, in: phase.home)
        let store = GroupsHomeStore(home, sort: groupSort)
        phase = store.snapshot.isEmpty ? .empty(store) : .loaded(store)
    }

    /// Previews for rooms whose newest post was deleted and whose earlier posts are not loaded.
    func reloadHeads(_ nests: Set<ChannelNest>) async {
        guard let heads = try? await client.heads(), !Task.isCancelled else { return }
        phase.store?.restore(heads, in: nests)
    }

    func updateDM(_ update: DMUpdate) {
        var batch = GroupsBatch()
        batch.direct = [update]
        apply(batch)
    }

    @discardableResult
    func apply(_ batch: GroupsBatch, newest: (ChannelNest) -> Post? = { _ in nil }) -> Int {
        held?.append(batch)
        let stores = phase.store?.apply(batch.activity, posts: batch.posts, messages: batch.direct, newest: newest) ?? 0
        if !batch.direct.isEmpty, let store = phase.store {
            switch phase {
            case .empty where !store.snapshot.isEmpty: phase = .loaded(store)
            case .loaded where store.snapshot.isEmpty: phase = .empty(store)
            default: break
            }
        }
        for change in batch.activity {
            guard case let .thread(key) = change.source, key.nest == visit?.nest else { continue }
            let unread: Unread
            switch change {
            case let .summary(_, entry): unread = entry.unread
            case .removed: unread = .zero
            case .added: continue
            }
            threadChanges?[key.post] = unread
            if unread.count > 0 { visit?.read.remove(key.post) }
            if visit?.threads != nil { visit?.threads?[key.post] = unread }
        }
        return stores
    }

    private func clear(_ count: Int, from nest: ChannelNest, ifUnchanged entry: ActivityEntry?) {
        guard let entry, count > 0, phase.home?.activity.channels[nest] == entry else { return }
        let left = max(0, entry.unread.count - count)
        let next = ActivityEntry(
            unread: Unread(count: left, notify: left > 0 && entry.unread.notify),
            recency: entry.recency,
            oldestUnread: left > 0 ? entry.oldestUnread : nil
        )
        var batch = GroupsBatch()
        batch.append(.activity([.summary(.channel(nest), next)]))
        apply(batch)
    }

    func retry() async {
        phase = .loading
        await load()
    }

    func enter(_ nest: ChannelNest, group: GroupFlag) async {
        guard !Task.isCancelled else { return }
        if nest.kind == .chat, let entry = phase.home?.activity.channels[nest],
           entry.unread.count > 0, let point = entry.oldestUnread {
            begin(nest, newSince: point)
            return
        }
        await markRead(nest, group: group)
        if nest.kind == .diary, visit?.nest == nest, !Task.isCancelled {
            await loadThreads(nest, group: group)
        }
    }

    func markRead(_ nest: ChannelNest, group: GroupFlag) async {
        let entry = phase.home?.activity.channels[nest]
        begin(nest, newSince: entry?.unread.count == 0 ? nil : entry?.oldestUnread)
        guard let unread = entry?.unread.count, unread > 0,
              !reading.contains(nest)
        else { return }
        reading.insert(nest)
        defer { reading.remove(nest) }
        do {
            try await client.markRead(nest: nest, group: group)
        } catch {
            return
        }
        if visit?.nest == nest { visit?.channelRead = true }
        clear(unread, from: nest, ifUnchanged: entry)
    }

    func loadThreads(_ nest: ChannelNest, group: GroupFlag) async {
        begin(nest, newSince: nil)
        threadChanges = [:]
        defer { if visit?.nest == nest { threadChanges = nil } }
        guard let unreads = try? await client.threadUnreads(nest: nest, group: group), visit?.nest == nest else { return }
        visit?.threads = unreads.merging(threadChanges ?? [:]) { _, new in new }
    }

    func markThreadRead(_ nest: ChannelNest, group: GroupFlag, post: PostID, author: Ship) async {
        begin(nest, newSince: nil)
        visit?.opened.insert(post)
        let key = ThreadKey(nest: nest, post: post)
        guard visit?.knownRead(post) != true, !readingThreads.contains(key) else { return }
        let entry = phase.home?.activity.channels[nest]
        let before = visit?.threads?[post]
        readingThreads.insert(key)
        defer { readingThreads.remove(key) }
        do {
            try await client.markThreadRead(nest: nest, group: group, post: post, author: author)
        } catch {
            return
        }
        guard visit?.nest == nest, visit?.threads?[post] == before else { return }
        visit?.read.insert(post)
        if visit?.threads?[post] != nil { visit?.threads?[post] = .zero }
        threadChanges?[post] = .zero
        clear(before?.count ?? 0, from: nest, ifUnchanged: entry)
    }

    func leave(_ nest: ChannelNest) {
        guard visit?.nest == nest else { return }
        visit = nil
    }

    private func begin(_ nest: ChannelNest, newSince: PostID?) {
        if visit?.nest != nest {
            visit = ChannelVisit(nest: nest, newSince: newSince)
        } else if visit?.newSince == nil && visit?.channelRead == false {
            visit?.newSince = newSince
        }
    }
}
