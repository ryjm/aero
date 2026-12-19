import AeroKit
import Foundation

struct DMSummary: Identifiable, Hashable, Sendable {
    enum Peer: Hashable, Sendable {
        case ship(Ship)
        case club(ClubID, ClubMetadata)
    }

    let peer: Peer
    var status: DMStatus = .active
    var head: ChannelHead?
    var unread: Unread = .zero
    var lastActivity: Date?
    var sharedGroups: [String] = []

    var id: DMID {
        switch peer {
        case let .ship(ship): .ship(ship)
        case let .club(id, _): .club(id)
        }
    }

    var club: ClubMetadata? {
        guard case let .club(_, metadata) = peer else { return nil }
        return metadata
    }

    var visible: Bool { status == .active || status == .outgoingPending }

    func members(excluding me: Ship?) -> [Ship] {
        guard let club else { return [] }
        return club.team.union(club.hive).filter { $0 != me }.sorted { $0.name < $1.name }
    }

    func title(names: GroupsNames, me: Ship?) -> String {
        switch peer {
        case let .ship(ship):
            return names.name(ship)
        case let .club(_, metadata):
            if !metadata.title.isEmpty { return metadata.title }
            let people = members(excluding: me).map { names.name($0) }
            return people.isEmpty ? "Group DM" : people.joined(separator: ", ")
        }
    }

    func preview(names: GroupsNames, me: Ship?) -> String? {
        guard let head else { return nil }
        let text = Story.plain(head.preview, names: names)
        guard let author = head.author, !text.isEmpty else { return text }
        let name = author == me ? "You" : names.name(author, nickname: head.nickname)
        return "\(name): \(text)"
    }

    mutating func update(head: ChannelHead?, activity: ActivityEntry?) {
        self.head = head
        unread = activity?.unread ?? .zero
        lastActivity = [activity?.recency, head?.recency, head?.messageDate].compactMap { $0 }.max()
    }

    static func roster(
        accepted: [Ship], invited: [Ship], archived: [Ship], clubs: [ClubID: DMClub]
    ) -> [DMSummary] {
        let hidden = Set(archived)
        let pending = Set(invited).subtracting(hidden)
        let active = Set(accepted).subtracting(hidden).subtracting(pending)
        var result = active.map { DMSummary(peer: .ship($0)) }
        result += pending.map { DMSummary(peer: .ship($0), status: .incomingInvite) }
        for (id, club) in clubs where club.status != .archived {
            result.append(DMSummary(peer: .club(id, club.metadata), status: club.status))
        }
        return result
    }
}

extension GroupsHome {
    func summary(_ id: DMID) -> DMSummary? {
        dms.first { $0.id == id }
    }

    func populated(_ summary: DMSummary) -> DMSummary {
        var result = summary
        result.update(head: heads.dms[summary.id], activity: activity.dms[summary.id])
        if case let .ship(ship) = summary.id {
            result.sharedGroups = groups.filter { $0.members.contains(ship) }.map(\.displayTitle)
        }
        return result
    }
}
