import AeroKit
import Foundation
import Observation

enum GroupsLoad<Value: Hashable & Sendable>: Hashable, Sendable {
    case loading
    case loaded(Value)
    case failed

    var value: Value? {
        if case let .loaded(value) = self { return value }
        return nil
    }
}

struct ChannelThread: Hashable, Sendable {
    var posts: [Post]
    var older: PostID?
    var total: Int
    var loadingOlder = false
    var olderFailed = false

    init(posts: [Post], older: PostID?, total: Int) {
        self.posts = posts
        self.older = older
        self.total = total
    }

    static func merged(_ page: ThreadPage, previous: ChannelThread?) -> ChannelThread {
        let fresh = ChannelThread(posts: page.posts, older: page.older, total: page.total)
        guard let previous, let oldestNew = page.posts.first?.id else { return fresh }
        let kept = previous.posts.filter { $0.id < oldestNew }
        guard let newestKept = kept.last?.id else { return fresh }
        if let pageOlder = page.older, newestKept < pageOlder { return fresh }
        return ChannelThread(posts: kept + page.posts, older: previous.older, total: max(page.total, kept.count + page.posts.count))
    }

    mutating func prepend(_ page: ThreadPage, cursor: PostID) {
        let known = Set(posts.map(\.id))
        let fresh = page.posts.filter { !known.contains($0.id) }
        posts = (fresh + posts).sorted { $0.id < $1.id }
        older = fresh.isEmpty || page.older == cursor ? nil : page.older
        total = max(total, page.total)
        loadingOlder = false
        olderFailed = false
    }
}

struct ThreadKey: Hashable, Sendable {
    let nest: ChannelNest
    let post: PostID
}

@MainActor @Observable
final class GroupsThreads {
    private(set) var channels: [ChannelNest: GroupsLoad<ChannelThread>] = [:]
    private(set) var threads: [ThreadKey: GroupsLoad<Post>] = [:]
    @ObservationIgnored private let client: GroupsClient
    @ObservationIgnored private var newest: [ChannelNest: Task<Void, Never>] = [:]
    @ObservationIgnored private var replies: [ThreadKey: Task<Void, Never>] = [:]

    init(client: GroupsClient) {
        self.client = client
    }

    func show(_ page: GroupsPage) async {
        switch page {
        case let .channel(_, nest):
            await load(nest)
        case let .replies(_, nest, id):
            await loadReplies(nest: nest, id: id)
        case .rail, .home, .group, .pickChannel:
            break
        }
    }

    func channel(_ nest: ChannelNest) -> GroupsLoad<ChannelThread>? {
        channels[nest]
    }

    func thread(nest: ChannelNest, id: PostID) -> GroupsLoad<Post>? {
        threads[ThreadKey(nest: nest, post: id)]
    }

    func post(nest: ChannelNest, id: PostID) -> Post? {
        if let post = threads[ThreadKey(nest: nest, post: id)]?.value { return post }
        return channels[nest]?.value?.posts.first { $0.id == id }
    }

    func load(_ nest: ChannelNest) async {
        if channels[nest]?.value != nil { return }
        await fetchNewest(nest)
    }

    func refresh(_ nest: ChannelNest) async {
        await fetchNewest(nest)
    }

    func loadOlder(_ nest: ChannelNest) async {
        guard var thread = channels[nest]?.value, let cursor = thread.older, !thread.loadingOlder else { return }
        thread.loadingOlder = true
        thread.olderFailed = false
        channels[nest] = .loaded(thread)
        do {
            let page = try await client.older(nest: nest, cursor: cursor)
            guard var current = channels[nest]?.value else { return }
            current.prepend(page, cursor: cursor)
            channels[nest] = .loaded(current)
        } catch {
            guard var current = channels[nest]?.value else { return }
            current.loadingOlder = false
            current.olderFailed = !(error is CancellationError) && !Task.isCancelled
            channels[nest] = .loaded(current)
        }
    }

    func loadReplies(nest: ChannelNest, id: PostID) async {
        if threads[ThreadKey(nest: nest, post: id)]?.value != nil { return }
        await fetchReplies(ThreadKey(nest: nest, post: id))
    }

    func refreshReplies(nest: ChannelNest, id: PostID) async {
        await fetchReplies(ThreadKey(nest: nest, post: id))
    }

    private func fetchNewest(_ nest: ChannelNest) async {
        if let running = newest[nest] {
            await running.value
            return
        }
        let task = Task { [weak self] in
            guard let self else { return }
            await self.applyNewest(nest)
        }
        newest[nest] = task
        await task.value
        newest[nest] = nil
    }

    private func applyNewest(_ nest: ChannelNest) async {
        let previous = channels[nest]?.value
        if previous == nil { channels[nest] = .loading }
        do {
            let page = try await client.posts(nest: nest)
            channels[nest] = .loaded(ChannelThread.merged(page, previous: previous))
        } catch {
            if previous == nil { channels[nest] = .failed }
        }
    }

    private func fetchReplies(_ key: ThreadKey) async {
        if let running = replies[key] {
            await running.value
            return
        }
        let task = Task { [weak self] in
            guard let self else { return }
            await self.applyReplies(key)
        }
        replies[key] = task
        await task.value
        replies[key] = nil
    }

    private func applyReplies(_ key: ThreadKey) async {
        let previous = threads[key]?.value
        if previous == nil { threads[key] = .loading }
        do {
            threads[key] = .loaded(try await client.post(nest: key.nest, id: key.post))
        } catch {
            if previous == nil { threads[key] = .failed }
        }
    }
}
