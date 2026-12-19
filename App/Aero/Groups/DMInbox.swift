import AeroKit
import Foundation

enum ChatDestination: Hashable, Sendable {
    case room(ChannelNest)
    case dm(DMID)

    func matches(_ selection: GroupsSelection) -> Bool {
        switch self {
        case let .room(nest): selection.channel == nest
        case let .dm(id): selection.dm == id
        }
    }
}

enum ChatFilter: String, CaseIterable, Sendable {
    case all = "All"
    case dms = "DMs"
    case rooms = "Rooms"

    func includes(_ destination: ChatDestination) -> Bool {
        switch (self, destination) {
        case (.all, _), (.dms, .dm), (.rooms, .room): true
        default: false
        }
    }
}

private struct InboxItem: GroupsSortItem {
    let destination: ChatDestination
    let sortName: String
    let sortID: String
    let unread: Unread
    let recency: Date?

    init(_ room: ChatInboxRow) {
        destination = .room(room.id)
        sortName = room.sortName
        sortID = room.sortID
        unread = room.unread
        recency = room.recency
    }

    init(_ dm: DMSummary) {
        destination = .dm(dm.id)
        sortName = dm.club?.title ?? dm.id.whom
        sortID = dm.id.whom
        unread = dm.unread
        recency = dm.lastActivity
    }
}

extension GroupsHome {
    var inbox: [ChatDestination] {
        let items = chatInbox.map(InboxItem.init) + dms.filter(\.visible).map(InboxItem.init)
        return items.sorted(by: GroupsSort.recent.precedes).map(\.destination)
    }
}

extension GroupsHomeStore {
    func inbox(_ filter: ChatFilter) -> [ChatDestination] {
        inboxOrder.filter(filter.includes)
    }

    var unreadDMs: Int {
        messages.reduce(0) { total, dm in
            let (count, overflow) = total.addingReportingOverflow(dm.unread.count)
            return overflow ? Int.max : count
        }
    }

    func nextChat(from current: GroupsSelection) -> GroupsSelection? {
        let start = inboxOrder.firstIndex { $0.matches(current) }.map { $0 + 1 } ?? 0
        for item in inboxOrder[start...] + inboxOrder[..<start] where !item.matches(current) {
            switch item {
            case let .room(nest):
                guard let row = chatRow(nest), row.unread.count > 0 else { continue }
                return GroupsSelection(group: row.group.flag, channel: nest, chats: true)
            case let .dm(id):
                guard let row = snapshot.summary(id), row.unread.count > 0 else { continue }
                return GroupsSelection(dm: id, chats: true)
            }
        }
        return nil
    }
}
