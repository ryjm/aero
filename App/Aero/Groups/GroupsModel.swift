import AeroKit
import Foundation

struct GroupFlag: Hashable, Sendable {
    let host: Ship
    let name: Term

    init?(_ raw: String) {
        let parts = raw.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let host = Ship(String(parts[0])), let name = try? Term(String(parts[1])) else { return nil }
        self.host = host
        self.name = name
    }

    var wire: String { "\(host.name)/\(name.value)" }
}

enum ChannelKind: String, Hashable, Sendable, CaseIterable {
    case chat
    case diary
    case heap
}

struct ChannelNest: Hashable, Sendable {
    let kind: ChannelKind
    let host: Ship
    let name: Term

    init?(_ raw: String) {
        let parts = raw.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let kind = ChannelKind(rawValue: String(parts[0])),
              let host = Ship(String(parts[1])),
              let name = try? Term(String(parts[2]))
        else { return nil }
        self.kind = kind
        self.host = host
        self.name = name
    }

    var wire: String { "\(kind.rawValue)/\(host.name)/\(name.value)" }
}

struct PostID: Hashable, Sendable, Comparable {
    let digits: String

    init?(_ raw: String) {
        let groups = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard let head = groups.first, groups.allSatisfy(Self.isDigits) else { return nil }
        if groups.count > 1 {
            guard head.count <= 3, groups.dropFirst().allSatisfy({ $0.count == 3 }) else { return nil }
        }
        guard head.first != "0" || head.count == 1 && groups.count == 1 else { return nil }
        digits = groups.joined()
    }

    private static func isDigits(_ part: Substring) -> Bool {
        !part.isEmpty && part.unicodeScalars.allSatisfy { $0.value >= 48 && $0.value <= 57 }
    }

    static func < (lhs: PostID, rhs: PostID) -> Bool {
        lhs.digits.count == rhs.digits.count ? lhs.digits < rhs.digits : lhs.digits.count < rhs.digits.count
    }
}

struct GroupMeta: Hashable, Sendable {
    let title: String
    let description: String
    let image: URL?
    let cover: URL?
}

struct GroupChannel: Hashable, Sendable, Identifiable {
    let nest: ChannelNest
    let meta: GroupMeta
    let readers: [String]
    var id: ChannelNest { nest }
}

struct GroupSection: Hashable, Sendable, Identifiable {
    let id: String
    let meta: GroupMeta
    let channels: [ChannelNest]
}

enum UnreadTone: Equatable, Sendable {
    case unlit
    case quiet
    case notify
}

struct Unread: Hashable, Sendable {
    let count: Int
    let notify: Bool

    static let zero = Unread(count: 0, notify: false)

    var tone: UnreadTone {
        guard count > 0 else { return .unlit }
        return notify ? .notify : .quiet
    }

    var spoken: String {
        switch tone {
        case .unlit: ""
        case .quiet: "\(count) unread"
        case .notify: "\(count) unread, notifying"
        }
    }
}

struct GroupSummary: Hashable, Sendable, Identifiable {
    let flag: GroupFlag
    let meta: GroupMeta
    let memberCount: Int
    let sections: [GroupSection]
    let channels: [ChannelNest: GroupChannel]
    let droppedChannels: Int
    var unread: Unread = .zero
    var lastActivity: Date?
    var id: GroupFlag { flag }
}

struct DMSummary: Hashable, Sendable, Identifiable {
    let ship: Ship
    var nickname: String?
    var preview: String?
    var unread: Unread = .zero
    var lastActivity: Date?
    var id: Ship { ship }
}

struct ChannelHead: Hashable, Sendable {
    let preview: String
    let author: Ship?
    let recency: Date?
}

struct ActivityEntry: Hashable, Sendable {
    let unread: Unread
    let recency: Date?
    var oldestUnread: PostID? = nil
}

struct GroupsActivity: Sendable {
    var groups: [GroupFlag: ActivityEntry] = [:]
    var channels: [ChannelNest: ActivityEntry] = [:]
    var dms: [Ship: ActivityEntry] = [:]
}

struct GroupsHeads: Sendable {
    var channels: [ChannelNest: ChannelHead] = [:]
    var dms: [Ship: ChannelHead] = [:]
}

struct GroupList: Sendable {
    let groups: [GroupSummary]
    let skipped: Int
}

struct GroupsHome: Sendable {
    private(set) var groups: [GroupSummary]
    let dms: [DMSummary]
    let heads: GroupsHeads
    private(set) var activity: GroupsActivity
    let skippedGroups: Int

    init(list: GroupList, activity: GroupsActivity?, heads: GroupsHeads?, dms: [Ship]) {
        let activity = activity ?? GroupsActivity()
        let heads = heads ?? GroupsHeads()
        let groups = list.groups.map { group in
            var group = group
            let entry = activity.groups[group.flag]
            group.unread = entry?.unread ?? .zero
            let channelTimes: [Date] = group.channels.keys.compactMap { heads.channels[$0]?.recency }
            var times: [Date?] = channelTimes
            times.append(entry?.recency)
            group.lastActivity = Self.latest(times)
            return group
        }
        self.groups = Self.ordered(groups)
        self.dms = Self.ordered(dms.map { ship in
            let entry = activity.dms[ship]
            let head = heads.dms[ship]
            return DMSummary(
                ship: ship,
                preview: head?.preview,
                unread: entry?.unread ?? .zero,
                lastActivity: Self.latest([entry?.recency, head?.recency])
            )
        })
        self.heads = heads
        self.activity = activity
        skippedGroups = list.skipped
    }

    func markingRead(_ nest: ChannelNest) -> GroupsHome {
        clearing(activity.channels[nest]?.unread.count ?? 0, from: nest)
    }

    func clearing(_ count: Int, from nest: ChannelNest) -> GroupsHome {
        guard count > 0, let entry = activity.channels[nest], entry.unread.count > 0 else { return self }
        var home = self
        let cleared = min(count, entry.unread.count)
        let left = entry.unread.count - cleared
        home.activity.channels[nest] = ActivityEntry(
            unread: Unread(count: left, notify: left > 0 && entry.unread.notify),
            recency: entry.recency,
            oldestUnread: left > 0 ? entry.oldestUnread : nil
        )
        var groups: [GroupSummary] = []
        for group in home.groups {
            guard group.channels[nest] != nil else {
                groups.append(group)
                continue
            }
            var lowered = group
            let rest = max(0, group.unread.count - cleared)
            lowered.unread = Unread(count: rest, notify: rest > 0 && group.unread.notify)
            if let groupEntry = home.activity.groups[group.flag] {
                home.activity.groups[group.flag] = ActivityEntry(unread: lowered.unread, recency: groupEntry.recency)
            }
            groups.append(lowered)
        }
        home.groups = groups
        return home
    }

    var isEmpty: Bool { groups.isEmpty && dms.isEmpty }

    var litNow: [GroupSummary] { Self.litNow(groups) }

    func group(_ flag: GroupFlag) -> GroupSummary? {
        groups.first { $0.flag == flag }
    }

    static func litNow(_ groups: [GroupSummary]) -> [GroupSummary] {
        guard groups.count >= 4 else { return [] }
        return Array(ordered(groups).filter { $0.lastActivity != nil }.prefix(3))
    }

    static func ordered(_ groups: [GroupSummary]) -> [GroupSummary] {
        groups.sorted { lhs, rhs in
            switch (lhs.lastActivity, rhs.lastActivity) {
            case let (left?, right?) where left != right: return left > right
            case (.some, .none): return true
            case (.none, .some): return false
            default: break
            }
            let order = lhs.meta.title.localizedStandardCompare(rhs.meta.title)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.flag.wire < rhs.flag.wire
        }
    }

    static func ordered(_ dms: [DMSummary]) -> [DMSummary] {
        dms.sorted { lhs, rhs in
            switch (lhs.lastActivity, rhs.lastActivity) {
            case let (left?, right?) where left != right: return left > right
            case (.some, .none): return true
            case (.none, .some): return false
            default: return lhs.ship.name < rhs.ship.name
            }
        }
    }

    private static func latest(_ dates: [Date?]) -> Date? {
        dates.compactMap { $0 }.max()
    }
}

struct GroupsSelection: Hashable, Sendable {
    var group: GroupFlag?
    var channel: ChannelNest?
    var thread: PostID?

    mutating func open(_ flag: GroupFlag?) {
        guard group != flag else { return }
        group = flag
        channel = nil
        thread = nil
    }

    mutating func select(_ nest: ChannelNest?) {
        guard channel != nest else { return }
        channel = nest
        thread = nil
    }

    mutating func openThread(_ id: PostID?) {
        guard channel != nil || id == nil else { return }
        thread = id
    }

    mutating func back() {
        if thread != nil {
            thread = nil
        } else if channel != nil {
            select(nil)
        } else {
            open(nil)
        }
    }
}
