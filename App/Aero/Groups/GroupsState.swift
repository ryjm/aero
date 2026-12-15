import AeroKit
import Foundation
import Observation

enum GroupsPhase: Sendable {
    case idle
    case loading
    case loaded(GroupsHome)
    case empty
    case failed

    var home: GroupsHome? {
        if case let .loaded(home) = self { return home }
        return nil
    }
}

@MainActor @Observable
final class GroupsState {
    private(set) var phase: GroupsPhase = .idle
    private(set) var visit: ChannelVisit?
    @ObservationIgnored private let client: GroupsClient
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var reading: Set<ChannelNest> = []
    @ObservationIgnored private var readingThreads: Set<ThreadKey> = []

    init(client: GroupsClient) {
        self.client = client
    }

    func load() async {
        generation += 1
        let mine = generation
        if phase.home == nil { phase = .loading }
        do {
            let home = try await client.home()
            guard mine == generation else { return }
            phase = home.isEmpty ? .empty : .loaded(home)
        } catch {
            guard mine == generation, !Task.isCancelled else { return }
            if phase.home == nil { phase = .failed }
        }
    }

    func retry() async {
        phase = .loading
        await load()
    }

    func enter(_ nest: ChannelNest, group: GroupFlag) async {
        if nest.kind == .chat, let entry = phase.home?.activity.channels[nest],
           entry.unread.count > 0, let point = entry.oldestUnread {
            begin(nest, newSince: point)
            return
        }
        await markRead(nest, group: group)
        if nest.kind == .diary {
            await loadThreads(nest, group: group)
        }
    }

    func markRead(_ nest: ChannelNest, group: GroupFlag) async {
        let entry = phase.home?.activity.channels[nest]
        begin(nest, newSince: entry?.unread.count == 0 ? nil : entry?.oldestUnread)
        guard let unread = entry?.unread.count, unread > 0,
              visit?.channelRead != true,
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
        guard let home = phase.home else { return }
        phase = .loaded(home.markingRead(nest))
    }

    func loadThreads(_ nest: ChannelNest, group: GroupFlag) async {
        begin(nest, newSince: nil)
        guard let unreads = try? await client.threadUnreads(nest: nest, group: group), visit?.nest == nest else { return }
        visit?.threads = unreads
    }

    func markThreadRead(_ nest: ChannelNest, group: GroupFlag, post: PostID, author: Ship) async {
        begin(nest, newSince: nil)
        visit?.opened.insert(post)
        let key = ThreadKey(nest: nest, post: post)
        guard visit?.knownRead(post) != true, !readingThreads.contains(key) else { return }
        readingThreads.insert(key)
        defer { readingThreads.remove(key) }
        do {
            try await client.markThreadRead(nest: nest, group: group, post: post, author: author)
        } catch {
            return
        }
        guard visit?.nest == nest else { return }
        let cleared = visit?.threads?[post]?.count ?? 0
        visit?.read.insert(post)
        if visit?.threads?[post] != nil { visit?.threads?[post] = .zero }
        guard cleared > 0, let home = phase.home else { return }
        phase = .loaded(home.clearing(cleared, from: nest))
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
