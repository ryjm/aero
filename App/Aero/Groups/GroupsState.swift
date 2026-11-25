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
    @ObservationIgnored private let client: GroupsClient
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var reading: Set<ChannelNest> = []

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

    func markRead(_ nest: ChannelNest, group: GroupFlag) async {
        guard nest.kind == .chat,
              let unread = phase.home?.activity.channels[nest]?.unread.count, unread > 0,
              !reading.contains(nest)
        else { return }
        reading.insert(nest)
        defer { reading.remove(nest) }
        do {
            try await client.markRead(nest: nest, group: group)
        } catch {
            return
        }
        guard let home = phase.home else { return }
        phase = .loaded(home.markingRead(nest))
    }
}
