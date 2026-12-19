import AeroKit
import Foundation

struct DMLetter: Hashable, Identifiable, Sendable {
    let id: WritID
    let key: PostID
    let message: Message?
    let sent: Date
    let notice: Bool
    let parent: WritID?
    let replies: [DMLetter]

    init(_ writ: DMWrit) {
        self.init(
            id: writ.id, key: writ.key, body: writ.body, parent: nil,
            replies: writ.replies.map { DMLetter(id: $0.id, key: $0.key, body: $0.body, parent: writ.id, replies: []) }
        )
    }

    private init(id: WritID, key: WritKey, body: DMBody, parent: WritID?, replies: [DMLetter]) {
        self.id = id
        self.key = PostID(received: key)
        self.parent = parent
        self.replies = replies
        switch body {
        case let .message(essay), let .notice(essay):
            if case .notice = body { notice = true } else { notice = false }
            sent = essay.sent
            message = Message(
                id: self.key, author: GroupsPostsWire.author(essay.author) ?? Author(ship: id.author),
                sent: essay.sent, content: GroupsPostsWire.story(essay.content),
                reactions: GroupsPostsWire.reactions(essay.reacts)
            )
        case let .tombstone(date):
            notice = false
            sent = date
            message = nil
        }
    }

    var head: ChannelHead {
        ChannelHead(
            preview: message?.content ?? [.inline([.text("Message deleted")])],
            author: notice ? nil : message?.author.ship, recency: sent,
            id: key, sent: sent, nickname: message?.author.nickname
        )
    }
}

struct DMThread: Sendable {
    let id: DMID
    private(set) var writs: [WritKey: DMLetter] = [:]
    private(set) var older: WritKey?
    private(set) var newer: WritKey?

    init(id: DMID) { self.id = id }

    var ordered: [DMLetter] { writs.values.sorted { $0.key < $1.key } }

    mutating func merge(_ page: DMPage, request: DMPageRequest) {
        switch request {
        case .newest:
            if writs.isEmpty || page.older == nil { older = page.older }
            if let cursor = page.older, let last = writs.keys.max(), cursor > last {
                writs.removeAll()
                older = cursor
            }
            newer = page.newer
        case let .older(cursor):
            guard cursor == older else { return }
            older = page.older.flatMap { $0 < cursor ? $0 : nil }
        case let .newer(cursor):
            guard cursor == newer else { return }
            newer = page.newer.flatMap { $0 > cursor ? $0 : nil }
        case .around, .aroundID:
            for writ in page.writs where writs[writ.key] != nil { writs[writ.key] = DMLetter(writ) }
            return
        }
        for writ in page.writs {
            if case .older = request, writs[writ.key] != nil { continue }
            writs[writ.key] = DMLetter(writ)
        }
    }

    func divider(for entry: ActivityEntry?, in letters: [DMLetter]) -> ChatUnread? {
        guard let entry, entry.unread.count > 0, !letters.isEmpty else { return nil }
        let index: Int
        if let point = entry.oldestUnread {
            guard let first = letters.first, older == nil || first.key <= point,
                  let start = letters.firstIndex(where: { $0.key >= point }) else { return nil }
            index = start
        } else {
            guard older == nil || entry.unread.count <= letters.count else { return nil }
            index = max(0, letters.count - entry.unread.count)
        }
        return ChatUnread(lastRead: letters[..<index].last?.key, first: letters[index].key, count: entry.unread.count)
    }
}
