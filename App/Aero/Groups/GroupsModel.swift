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

    init(received key: WritKey) { digits = key.digits }

    private static func isDigits(_ part: Substring) -> Bool {
        !part.isEmpty && part.unicodeScalars.allSatisfy { $0.value >= 48 && $0.value <= 57 }
    }

    static func < (lhs: PostID, rhs: PostID) -> Bool {
        lhs.digits.count == rhs.digits.count ? lhs.digits < rhs.digits : lhs.digits.count < rhs.digits.count
    }
}

enum GroupImage: Hashable, Sendable {
    case url(URL)
    case color(DocketColor)
}

struct GroupMeta: Hashable, Sendable {
    let title: String
    let description: String
    let image: GroupImage?
    let cover: URL?
}

struct GroupChannel: Hashable, Sendable, Identifiable {
    let nest: ChannelNest
    let meta: GroupMeta
    let readers: [String]
    var id: ChannelNest { nest }
    var displayTitle: String { meta.title.isEmpty ? nest.name.value : meta.title }

    static func hashtag(_ title: String) -> String {
        title.hasPrefix("#") ? title : "#\(title)"
    }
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
    var members: Set<Ship> = []
    var unread: Unread = .zero
    var lastActivity: Date?
    var id: GroupFlag { flag }
    var displayTitle: String { meta.title.isEmpty ? flag.name.value : meta.title }
}

struct ChannelHead: Hashable, Sendable {
    let preview: [Verse]
    let author: Ship?
    let recency: Date?
    var id: PostID? = nil
    var sent: Date? = nil
    var nickname: String? = nil

    var messageDate: Date? {
        if let sent { return sent }
        guard id != nil || author != nil || !preview.isEmpty else { return nil }
        return recency
    }
}

struct ActivityEntry: Hashable, Sendable {
    let unread: Unread
    let recency: Date?
    var oldestUnread: PostID? = nil
}

struct GroupsActivity: Sendable {
    var groups: [GroupFlag: ActivityEntry] = [:]
    var channels: [ChannelNest: ActivityEntry] = [:]
    var dms: [DMID: ActivityEntry] = [:]
}

struct GroupsHeads: Sendable {
    var channels: [ChannelNest: ChannelHead] = [:]
    var dms: [DMID: ChannelHead] = [:]
}

struct GroupList: Sendable {
    let groups: [GroupSummary]
    let skipped: Int
}

protocol GroupsSortItem {
    var sortName: String { get }
    var sortID: String { get }
    var unread: Unread { get }
    var recency: Date? { get }
}

extension GroupSummary: GroupsSortItem {
    var sortName: String { meta.title }
    var sortID: String { flag.wire }
    var recency: Date? { lastActivity }
}

enum GroupsSort: String, CaseIterable, Sendable {
    case recent, unread, name

    var title: String {
        switch self {
        case .recent: "Recent activity"
        case .unread: "Unread first"
        case .name: "Name"
        }
    }

    func precedes<Item: GroupsSortItem>(_ lhs: Item, _ rhs: Item) -> Bool {
        if self == .unread, (lhs.unread.count > 0) != (rhs.unread.count > 0) {
            return lhs.unread.count > 0
        }
        if self != .name {
            switch (lhs.recency, rhs.recency) {
            case let (left?, right?) where left != right: return left > right
            case (.some, .none): return true
            case (.none, .some): return false
            default: break
            }
        }
        let order = lhs.sortName.localizedStandardCompare(rhs.sortName)
        if order != .orderedSame { return order == .orderedAscending }
        return lhs.sortID < rhs.sortID
    }
}

struct GroupsHome: Sendable {
    var groups: [GroupSummary]
    var dms: [DMSummary] = []
    var heads: GroupsHeads
    var activity: GroupsActivity
    let skippedGroups: Int

    init(list: GroupList, activity: GroupsActivity?, heads: GroupsHeads?, dms: [Ship]) {
        self.init(list: list, activity: activity, heads: heads, conversations: dms.map { DMSummary(peer: .ship($0)) })
    }

    init(list: GroupList, activity: GroupsActivity?, heads: GroupsHeads?, conversations: [DMSummary]) {
        var activity = activity ?? GroupsActivity()
        let heads = heads ?? GroupsHeads()
        let groups = list.groups.map { group in
            var group = group
            let entry = activity.groups[group.flag]
            var latest = entry?.recency
            var count = 0
            var notify = false
            for nest in group.channels.keys {
                let channel = activity.channels[nest]
                latest = Self.latest([latest, heads.channels[nest]?.recency, channel?.recency])
                if entry == nil, let unread = channel?.unread {
                    let (sum, overflow) = count.addingReportingOverflow(unread.count)
                    count = overflow ? Int.max : sum
                    notify = notify || unread.notify
                }
            }
            group.unread = entry?.unread ?? Unread(count: count, notify: notify)
            group.lastActivity = latest
            if entry == nil, count > 0 {
                activity.groups[group.flag] = ActivityEntry(unread: group.unread, recency: latest)
            }
            return group
        }
        self.groups = Self.ordered(groups)
        self.heads = heads
        self.activity = activity
        skippedGroups = list.skipped
        dms = Self.ordered(conversations.map(populated))
    }

    var isEmpty: Bool { groups.isEmpty && dms.isEmpty }

    var litNow: [GroupSummary] { groups.count < 4 ? [] : Array(groups.lazy.filter { $0.lastActivity != nil }.prefix(3)) }

    func group(_ flag: GroupFlag) -> GroupSummary? {
        groups.first { $0.flag == flag }
    }

    static func litNow(_ groups: [GroupSummary]) -> [GroupSummary] {
        guard groups.count >= 4 else { return [] }
        return Array(ordered(groups).filter { $0.lastActivity != nil }.prefix(3))
    }

    static func ordered(_ groups: [GroupSummary]) -> [GroupSummary] {
        groups.sorted(by: GroupsSort.recent.precedes)
    }

    func flags(by sort: GroupsSort) -> [GroupFlag] {
        if sort == .recent { return groups.map(\.flag) }
        return groups.sorted(by: sort.precedes).map(\.flag)
    }

    static func ordered(_ dms: [DMSummary]) -> [DMSummary] {
        dms.sorted { lhs, rhs in
            switch (lhs.lastActivity, rhs.lastActivity) {
            case let (left?, right?) where left != right: return left > right
            case (.some, .none): return true
            case (.none, .some): return false
            default: return lhs.id.whom < rhs.id.whom
            }
        }
    }

    private static func latest(_ dates: [Date?]) -> Date? {
        dates.compactMap { $0 }.max()
    }
}

struct GroupsSelection: Hashable, Sendable {
    private(set) var group: GroupFlag?
    private(set) var channel: ChannelNest?
    private(set) var thread: PostID?
    private(set) var dm: DMID?
    var chats: Bool

    init(group: GroupFlag? = nil, channel: ChannelNest? = nil, thread: PostID? = nil, chats: Bool = false) {
        self.group = group
        self.channel = group == nil ? nil : channel
        self.thread = self.channel == nil ? nil : thread
        self.chats = chats
    }

    init(dm: DMID, chats: Bool = false) {
        self.dm = dm
        self.chats = chats
    }

    mutating func open(_ flag: GroupFlag?) {
        guard dm != nil || chats || group != flag else { return }
        self = GroupsSelection(group: flag)
    }

    mutating func openDM(_ id: DMID) {
        self = GroupsSelection(dm: id, chats: chats)
    }

    mutating func select(_ nest: ChannelNest?) {
        guard group != nil, channel != nest else { return }
        if chats && nest == nil { group = nil }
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
        } else if dm != nil {
            dm = nil
        } else if channel != nil {
            select(nil)
        } else {
            open(nil)
        }
    }
}
