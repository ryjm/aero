import AeroKit
import Foundation
import Observation

struct RoomActivity: Equatable {
    let entry: ActivityEntry?
    let head: ChannelHead?
}

struct ChatInboxRow: Identifiable, GroupsSortItem {
    let group: GroupSummary
    let channel: GroupChannel
    let activity: RoomActivity

    var id: ChannelNest { channel.nest }
    var sortName: String { channel.displayTitle }
    var sortID: String { id.wire }
    var unread: Unread { activity.entry?.unread ?? .zero }
    var recency: Date? { activity.head?.messageDate }

    func preview(names: GroupsNames) -> String? {
        guard let head = activity.head else { return nil }
        let text = Story.plain(head.preview, names: names)
        guard let author = head.author else { return text }
        let name = names.name(author, nickname: head.nickname)
        return text.isEmpty ? name : "\(name): \(text)"
    }
}

extension GroupsHome {
    var chatInbox: [ChatInboxRow] {
        groups.flatMap { group in
            group.channels.values.compactMap { channel -> ChatInboxRow? in
                guard channel.nest.kind == .chat else { return nil }
                return ChatInboxRow(group: group, channel: channel, activity: roomActivity(channel.nest))
            }
        }
        .sorted(by: GroupsSort.recent.precedes)
    }

    fileprivate func roomActivity(_ nest: ChannelNest) -> RoomActivity {
        RoomActivity(entry: activity.channels[nest], head: heads.channels[nest])
    }
}

struct ChannelArrival: Identifiable, Equatable, Sendable {
    let id: UInt64
    let selection: GroupsSelection
    var group: GroupFlag? { selection.group }
    let groupTitle: String
    let groupImage: GroupImage?
    var channel: ChannelNest? { selection.channel }
    let channelTitle: String
    let unreadCount: Int
    let changedGroup: Bool

    var announcement: String {
        if selection.dm != nil { return "Now in \(channelTitle), \(unreadCount) new" }
        return Self.announcement(channel: channelTitle, group: groupTitle, unreadCount: unreadCount)
    }

    static func announcement(channel: String, group: String, unreadCount: Int) -> String {
        let destination = "Now in \(GroupChannel.hashtag(channel)), \(group)"
        return unreadCount > 0 ? "\(destination), \(unreadCount) new" : destination
    }

    init?(
        from current: GroupsSelection, to next: GroupsSelection,
        in home: GroupsHome, after previous: ChannelArrival?, names: GroupsNames = GroupsNames(), me: Ship? = nil
    ) {
        id = (previous?.id ?? 0) + 1
        selection = next
        if let dm = next.dm {
            guard dm != current.dm, let row = home.summary(dm), row.visible, row.unread.count > 0 else { return nil }
            groupTitle = ""
            groupImage = nil
            channelTitle = row.title(names: names, me: me)
            unreadCount = row.unread.count
            changedGroup = false
            return
        }
        guard let flag = next.group, let nest = next.channel, next.thread == nil,
              nest != current.channel, let group = home.group(flag), let channel = group.channels[nest],
              let count = home.activity.channels[nest]?.unread.count, count > 0 else { return nil }
        groupTitle = group.displayTitle
        groupImage = group.meta.image
        channelTitle = channel.displayTitle
        unreadCount = count
        changedGroup = current.group != nil && current.group != flag
    }
}

@MainActor @Observable
final class GroupsHomeStore {
    @ObservationIgnored private(set) var snapshot: GroupsHome
    let channels: [ChannelNest: GroupsStore<RoomActivity>]
    let groups: [GroupFlag: GroupsStore<GroupSummary>]
    private let parents: [ChannelNest: GroupFlag]
    @ObservationIgnored private var pressed: Set<GroupFlag> = []
    @ObservationIgnored private var orderPending = false
    @ObservationIgnored var sort: GroupsSort {
        didSet { if sort != oldValue { publishOrder() } }
    }
    private(set) var order: [GroupFlag]
    private(set) var inboxOrder: [ChatDestination]
    private(set) var lit: [GroupFlag]
    private(set) var dms: [DMSummary]

    var messages: [DMSummary] { dms.filter(\.visible) }
    var invitations: [DMSummary] { dms.filter { $0.status == .incomingInvite } }

    init(_ home: GroupsHome, sort: GroupsSort = .recent) {
        snapshot = home
        self.sort = sort
        dms = home.dms
        var parents: [ChannelNest: GroupFlag] = [:]
        var channels: [ChannelNest: GroupsStore<RoomActivity>] = [:]
        var groups: [GroupFlag: GroupsStore<GroupSummary>] = [:]
        for group in home.groups {
            groups[group.flag] = GroupsStore(group)
            for nest in group.channels.keys {
                parents[nest] = group.flag
                channels[nest] = GroupsStore(home.roomActivity(nest))
            }
        }
        self.parents = parents
        self.groups = groups
        self.channels = channels
        order = home.flags(by: sort)
        inboxOrder = home.inbox
        lit = home.litNow.map(\.flag)
    }

    func chatRow(_ nest: ChannelNest) -> ChatInboxRow? {
        guard nest.kind == .chat, let flag = parents[nest], let group = snapshot.group(flag),
              let channel = group.channels[nest], let activity = channels[nest] else { return nil }
        return ChatInboxRow(group: group, channel: channel, activity: activity.value)
    }

    func hasUnread(excluding current: ChannelNest?, dm: DMID? = nil) -> Bool {
        messages.contains { $0.id != dm && $0.unread.count > 0 } || channels.contains { nest, row in
            nest != current && (row.value.entry?.unread.count ?? 0) > 0
        }
    }

    func nextUnread(
        from current: GroupsSelection, sort: GroupsSort?, now: Date, after previous: ChannelArrival? = nil,
        names: GroupsNames = GroupsNames(), me: Ship? = nil
    ) -> ChannelArrival? {
        if current.chats || current.dm != nil, let next = nextChat(from: current) {
            return ChannelArrival(from: current, to: next, in: snapshot, after: previous, names: names, me: me)
        }
        let room = ChannelRooms.nextUnread(in: order, from: current) { flag in
            guard let group = groups[flag]?.value else { return [] }
            let bands = ChannelRooms.arrange(group: group, activity: snapshot.activity, heads: snapshot.heads, now: now)
            return sort.map { ChannelRooms.ordered(bands, by: $0, home: self) } ?? bands.flatMap(\.channels)
        }
        guard let next = room ?? nextChat(from: current) else { return nil }
        return ChannelArrival(from: current, to: next, in: snapshot, after: previous, names: names, me: me)
    }

    @discardableResult
    func apply(
        _ changes: [ActivityChange], posts: [ChannelNest: [ChannelUpdate]], messages: [DMUpdate] = [],
        newest: (ChannelNest) -> Post? = { _ in nil }
    ) -> Int {
        var stores = 0
        var touched = Set<ChannelNest>()
        var flags = Set<GroupFlag>()
        var direct = Set<DMID>()
        var totals = Set<GroupFlag>()
        for change in changes {
            switch change.source {
            case let .channel(nest):
                snapshot.activity.channels[nest] = change.applying(to: snapshot.activity.channels[nest])
                touched.insert(nest)
            case let .group(flag):
                snapshot.activity.groups[flag] = change.applying(to: snapshot.activity.groups[flag])
                totals.insert(flag)
            case let .dm(id):
                snapshot.activity.dms[id] = change.applying(to: snapshot.activity.dms[id])
                direct.insert(id)
            case .thread:
                break
            }
        }
        for (nest, updates) in posts {
            let original = snapshot.heads.channels[nest]
            var latest = original?.id
            var preview: Post?
            for update in updates {
                switch update {
                case let .upsertPost(post) where latest.map({ $0 <= post.id }) ?? true:
                    latest = post.id
                    preview = post
                case let .setEssay(id, post) where latest == id:
                    preview = post
                case let .deletePost(id) where latest == id:
                    preview = newest(nest)
                    latest = preview?.id
                default:
                    continue
                }
            }
            guard preview != nil || latest != original?.id else { continue }
            let head = preview.map(ChannelHead.init)
            if head != snapshot.heads.channels[nest] {
                snapshot.heads.channels[nest] = head
                touched.insert(nest)
            }
        }
        var chatsChanged = false
        for nest in touched {
            guard let row = channels[nest], let flag = parents[nest] else { continue }
            let next = snapshot.roomActivity(nest)
            guard row.value != next else { continue }
            if nest.kind == .chat, row.value.head?.messageDate != next.head?.messageDate { chatsChanged = true }
            let entry = next.entry
            let previous = row.value.entry
            row.value = next
            stores += 1
            guard !totals.contains(flag), previous != entry else { continue }
            flags.insert(flag)
            let delta = (entry?.unread.count ?? 0) - (previous?.unread.count ?? 0)
            let old = snapshot.activity.groups[flag]
            let (sum, overflow) = (old?.unread.count ?? 0).addingReportingOverflow(delta)
            let count = overflow ? Int.max : max(0, sum)
            let notify = count > 0 && (old?.unread.notify == true || entry?.unread.notify == true)
            snapshot.activity.groups[flag] = ActivityEntry(
                unread: Unread(count: count, notify: notify),
                recency: [old?.recency, entry?.recency].compactMap { $0 }.max()
            )
        }
        flags.formUnion(totals)
        if !flags.isEmpty { stores += updateGroups(flags) }
        for update in messages {
            switch update {
            case let .upsert(summary):
                snapshot.dms.removeAll { $0.id == summary.id }
                let row = snapshot.populated(summary)
                snapshot.dms.append(row)
                direct.insert(summary.id)
            case let .remove(id):
                snapshot.dms.removeAll { $0.id == id }
                snapshot.heads.dms[id] = nil
                snapshot.activity.dms[id] = nil
                direct.insert(id)
            case let .head(id, head):
                if let latest = snapshot.heads.dms[id]?.id, let key = head.id, key < latest { continue }
                snapshot.heads.dms[id] = head
                direct.insert(id)
            }
        }
        if !direct.isEmpty {
            for index in snapshot.dms.indices where direct.contains(snapshot.dms[index].id) {
                let id = snapshot.dms[index].id
                snapshot.dms[index].update(head: snapshot.heads.dms[id], activity: snapshot.activity.dms[id])
            }
            snapshot.dms = GroupsHome.ordered(snapshot.dms)
            if dms != snapshot.dms {
                dms = snapshot.dms
                stores += 1
            }
        }
        if chatsChanged || !direct.isEmpty {
            let next = snapshot.inbox
            if next != inboxOrder { inboxOrder = next }
        }
        return stores
    }

    func restore(_ heads: GroupsHeads, in nests: Set<ChannelNest>) {
        for nest in nests where snapshot.heads.channels[nest] == nil {
            guard let head = heads.channels[nest] else { continue }
            snapshot.heads.channels[nest] = head
            channels[nest]?.value = snapshot.roomActivity(nest)
        }
        let next = snapshot.inbox
        if next != inboxOrder { inboxOrder = next }
    }

    private func updateGroups(_ flags: Set<GroupFlag>) -> Int {
        var stores = 0
        var recencyChanged = false
        var unreadChanged = false
        for index in snapshot.groups.indices where flags.contains(snapshot.groups[index].flag) {
            var group = snapshot.groups[index]
            let entry = snapshot.activity.groups[group.flag]
            group.unread = entry?.unread ?? .zero
            group.lastActivity = [group.lastActivity, entry?.recency].compactMap { $0 }.max()
            guard group.unread != snapshot.groups[index].unread || group.lastActivity != snapshot.groups[index].lastActivity else { continue }
            if group.lastActivity != snapshot.groups[index].lastActivity { recencyChanged = true }
            if (group.unread.count > 0) != (snapshot.groups[index].unread.count > 0) { unreadChanged = true }
            snapshot.groups[index] = group
            groups[group.flag]?.value = group
            stores += 1
        }
        if recencyChanged, flags.count > 1 || flags.first != snapshot.groups.first?.flag {
            snapshot.groups = GroupsHome.ordered(snapshot.groups)
        }
        if recencyChanged || (sort == .unread && unreadChanged) {
            publishOrder(updateList: sort != .name)
        }
        return stores
    }

    func setPressed(_ flag: GroupFlag, _ down: Bool) {
        if down {
            pressed.insert(flag)
        } else if pressed.remove(flag) != nil, pressed.isEmpty, orderPending {
            publishOrder()
        }
    }

    private func publishOrder(updateList: Bool = true) {
        orderPending = !pressed.isEmpty
        guard !orderPending else { return }
        if updateList {
            let next = snapshot.flags(by: sort)
            if next != order { order = next }
        }
        let recent = snapshot.litNow.map(\.flag)
        if recent != lit { lit = recent }
    }
}

private extension ChannelHead {
    init(_ post: Post) {
        self.init(
            preview: post.content, author: post.author.ship, recency: post.sent,
            id: post.id, sent: post.sent, nickname: post.author.nickname
        )
    }
}

extension ActivityChange {
    var source: ActivitySource {
        switch self {
        case let .summary(source, _), let .added(source, _), let .removed(source): source
        }
    }

    func applying(to entry: ActivityEntry?) -> ActivityEntry? {
        switch self {
        case let .summary(_, summary):
            return summary
        case let .added(_, time):
            if let last = entry?.recency, time <= last { return entry }
            return ActivityEntry(unread: entry?.unread ?? .zero, recency: time, oldestUnread: entry?.oldestUnread)
        case .removed:
            return nil
        }
    }
}
