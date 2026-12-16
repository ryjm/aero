import Foundation

enum RoomDepth: Hashable, Sendable, CaseIterable {
    case entrance
    case commons
    case quiet

    var title: String {
        switch self {
        case .entrance: "Entrance"
        case .commons: "Commons"
        case .quiet: "Quiet Rooms"
        }
    }

    var identifier: String {
        switch self {
        case .entrance: "groups-band-entrance"
        case .commons: "groups-band-commons"
        case .quiet: "groups-band-quiet"
        }
    }
}

extension ChannelKind {
    var name: String {
        switch self {
        case .chat: "Chat"
        case .diary: "Notebook"
        case .heap: "Gallery"
        }
    }

    var symbol: String {
        switch self {
        case .chat: "bubble.left.and.bubble.right"
        case .diary: "book.closed"
        case .heap: "photo.on.rectangle"
        }
    }
}

private extension GroupChannel {
    var restricted: Bool { !readers.isEmpty }
}

struct RoomChannel: Hashable, Sendable, Identifiable, GroupsSortItem {
    let channel: GroupChannel
    let section: String
    let depth: RoomDepth
    let unread: Unread
    let head: ChannelHead?
    let activity: Date?

    var id: ChannelNest { channel.nest }
    var sortName: String { channel.meta.title }
    var sortID: String { id.wire }
    var restricted: Bool { channel.restricted }
    var preview: String? {
        guard depth == .commons else { return nil }
        if let content = head?.preview {
            let text = Story.plain(content)
            if !text.isEmpty { return text }
        }
        return channel.meta.description
    }
    var recency: Date? {
        guard let latest = head?.recency else { return activity }
        return max(latest, activity ?? latest)
    }

    func showing(_ current: RoomActivity) -> RoomChannel {
        RoomChannel(
            channel: channel, section: section, depth: depth,
            unread: current.entry?.unread ?? .zero, head: current.head, activity: current.entry?.recency
        )
    }
}

struct RoomSection: Hashable, Sendable, Identifiable {
    let id: String
    let title: String
    let channels: [RoomChannel]
}

struct RoomBand: Hashable, Sendable, Identifiable {
    let depth: RoomDepth
    let title: String?
    let sections: [RoomSection]
    let showsSectionTitles: Bool

    var id: RoomDepth { depth }
    var channels: [RoomChannel] { sections.flatMap(\.channels) }
}

struct GroupIdentity: Equatable, Sendable {
    let flag: GroupFlag
    let title: String
    let image: GroupImage?

    init(_ group: GroupSummary) {
        flag = group.flag
        title = group.meta.title.isEmpty ? group.flag.name.value : group.meta.title
        image = group.meta.image
    }
}

struct GroupsArrival: Identifiable, Equatable, Sendable {
    let id: UInt64
    let group: GroupIdentity
    let previousGroup: GroupIdentity?
    let channel: ChannelNest
    let channelTitle: String
    let unreadCount: Int

    var changedGroup: Bool { previousGroup != nil }
    var selection: GroupsSelection { GroupsSelection(group: group.flag, channel: channel) }

    init?(from current: GroupsSelection, to next: GroupsSelection, in home: GroupsHome, after lastID: UInt64) {
        guard lastID < .max, next.thread == nil, let flag = next.group, let destination = home.group(flag),
              let nest = next.channel, nest != current.channel, let room = destination.channels[nest],
              let count = home.activity.channels[nest]?.unread.count, count > 0
        else { return nil }
        id = lastID + 1
        group = GroupIdentity(destination)
        if let origin = current.group, origin != flag {
            guard let previous = home.group(origin) else { return nil }
            previousGroup = GroupIdentity(previous)
        } else {
            previousGroup = nil
        }
        channel = nest
        channelTitle = room.meta.title.isEmpty ? nest.name.value : room.meta.title
        unreadCount = count
    }
}

enum ChannelRooms {
    static let quietAge: TimeInterval = 30 * 86_400

    static func nextUnread(
        in groups: [(flag: GroupFlag, channels: [RoomChannel])], from current: GroupsSelection
    ) -> GroupsSelection? {
        let start = groups.firstIndex { $0.flag == current.group } ?? 0
        let unread = { (room: RoomChannel) in room.id != current.channel && room.unread.count > 0 }
        for (flag, channels) in groups[start...] + groups[..<start] {
            let open = flag == current.group ? channels.firstIndex { $0.id == current.channel } : nil
            let after = open.map { $0 + 1 } ?? 0
            if let room = channels.dropFirst(after).first(where: unread) ?? channels.prefix(after).first(where: unread) {
                var next = current
                next.open(flag)
                next.select(room.id)
                return next
            }
        }
        return nil
    }

    static func arrange(group: GroupSummary, activity: GroupsActivity, heads: GroupsHeads, now: Date) -> [RoomBand] {
        let filled = group.sections.filter { section in
            section.channels.contains { group.channels[$0] != nil }
        }
        let anyHead = group.channels.keys.contains { heads.channels[$0] != nil }
        let hasOtherKinds = group.channels.keys.contains { $0.kind != .diary }
        var placed: [RoomDepth: [RoomSection]] = [:]
        for (index, section) in filled.enumerated() {
            var rooms: [RoomDepth: [RoomChannel]] = [:]
            for nest in section.channels {
                guard let channel = group.channels[nest] else { continue }
                let entry = activity.channels[nest]
                let head = heads.channels[nest]
                let depth = Self.depth(
                    of: channel, head: head, sectionIndex: index, sectionCount: filled.count,
                    anyHead: anyHead, hasOtherKinds: hasOtherKinds, now: now
                )
                let room = RoomChannel(
                    channel: channel, section: section.meta.title, depth: depth,
                    unread: entry?.unread ?? .zero, head: head, activity: entry?.recency
                )
                rooms[depth, default: []].append(room)
            }
            for (depth, channels) in rooms {
                placed[depth, default: []].append(RoomSection(id: section.id, title: section.meta.title, channels: channels))
            }
        }
        let kept = RoomDepth.allCases.filter { !(placed[$0]?.isEmpty ?? true) }
        return kept.map { depth in
            RoomBand(
                depth: depth,
                title: kept.count > 1 ? depth.title : nil,
                sections: placed[depth] ?? [],
                showsSectionTitles: depth == .commons && filled.count > 1
            )
        }
    }

    @MainActor static func ordered(_ bands: [RoomBand], by sort: GroupsSort, home: GroupsHomeStore) -> [RoomChannel] {
        var rooms = bands.flatMap(\.channels)
        if sort != .name {
            for index in rooms.indices {
                let room = rooms[index]
                if let current = home.channels[room.id]?.value {
                    rooms[index] = room.showing(current)
                }
            }
        }
        rooms.sort(by: sort.precedes)
        return rooms
    }

    private static func depth(
        of channel: GroupChannel, head: ChannelHead?, sectionIndex: Int, sectionCount: Int,
        anyHead: Bool, hasOtherKinds: Bool, now: Date
    ) -> RoomDepth {
        if channel.restricted { return .quiet }
        if let head {
            if let recency = head.recency, now.timeIntervalSince(recency) > quietAge { return .quiet }
        } else if anyHead {
            return .quiet
        }
        if sectionCount >= 2 {
            return sectionIndex == 0 ? .entrance : .commons
        }
        return channel.nest.kind == .diary && hasOtherKinds ? .entrance : .commons
    }

    @MainActor static func spoken(_ room: RoomChannel, now: Date) -> String {
        var parts = [room.channel.meta.title, room.channel.nest.kind.name]
        let unread = room.unread.spoken
        if !unread.isEmpty { parts.append(unread) }
        if let time = GroupsTime.spoken(room.recency, now: now) { parts.append(time) }
        if room.restricted { parts.append("restricted") }
        return parts.joined(separator: ", ")
    }
}

struct GroupHeaderLayout: Hashable, Sendable {
    enum Axis: Hashable, Sendable {
        case horizontal
        case vertical
    }

    let axis: Axis
    let descriptionLines: Int?

    static func choose(accessibility: Bool) -> GroupHeaderLayout {
        accessibility
            ? GroupHeaderLayout(axis: .vertical, descriptionLines: nil)
            : GroupHeaderLayout(axis: .horizontal, descriptionLines: 2)
    }
}
