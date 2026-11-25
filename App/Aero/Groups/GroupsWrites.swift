import AeroKit
import Foundation

struct GroupsWrite: Equatable, Sendable {
    let app: String
    let mark: String
    let json: JSONValue

    func marked(_ mark: String) -> GroupsWrite {
        GroupsWrite(app: app, mark: mark, json: json)
    }
}

enum GroupsWrites {
    static let channelMark = "channel-action-2"
    static let readMarks = ["activity-action-2", "activity-action-1"]

    static func millis(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    static func story(from text: String) -> JSONValue? {
        var trimmed = Substring(text)
        while let last = trimmed.last, last.isWhitespace {
            trimmed = trimmed.dropLast()
        }
        guard !trimmed.isEmpty else { return nil }
        var inlines: [JSONValue] = []
        let lines = trimmed.split(omittingEmptySubsequences: false, whereSeparator: { (character: Character) -> Bool in character.isNewline })
        for (index, line) in lines.enumerated() {
            if index > 0 { inlines.append(.object(["break": .null])) }
            if !line.isEmpty { inlines.append(.string(String(line))) }
        }
        return .array([.object(["inline": .array(inlines)])])
    }

    static func post(nest: ChannelNest, text: String, author: Ship, sent: Date) -> GroupsWrite? {
        guard let content = story(from: text) else { return nil }
        return add(nest, content: content, author: author, sent: sent)
    }

    static func quote(nest: ChannelNest, cite: Cite, text: String, author: Ship, sent: Date) -> GroupsWrite? {
        guard let citation = GroupsCite.json(cite), case let .array(verses)? = story(from: text) else { return nil }
        let block: JSONValue = .object(["block": .object(["cite": citation])])
        return add(nest, content: .array([block] + verses), author: author, sent: sent)
    }

    private static func add(_ nest: ChannelNest, content: JSONValue, author: Ship, sent: Date) -> GroupsWrite {
        let essay: JSONValue = .object([
            "content": content,
            "author": .string(author.name),
            "sent": .int(millis(sent)),
            "kind": .string("/chat"),
            "meta": .null,
            "blob": .null,
        ])
        return channel(nest, .object(["post": .object(["add": essay])]))
    }

    static func reply(nest: ChannelNest, parent: PostID, text: String, author: Ship, sent: Date) -> GroupsWrite? {
        guard let content = story(from: text) else { return nil }
        let memo: JSONValue = .object([
            "content": content,
            "author": .string(author.name),
            "sent": .int(millis(sent)),
            "blob": .null,
        ])
        return channel(nest, .object(["post": .object(["reply": .object([
            "id": .string(parent.dotted),
            "action": .object(["add": memo]),
        ])])]))
    }

    static func react(nest: ChannelNest, post: PostID, reply: PostID?, emoji: String, ship: Ship) -> GroupsWrite {
        let target = reply ?? post
        let action: JSONValue = .object(["add-react": .object([
            "id": .string(target.dotted),
            "ship": .string(ship.name),
            "react": .string(emoji),
        ])])
        return channel(nest, wrap(action, post: post, reply: reply))
    }

    static func unreact(nest: ChannelNest, post: PostID, reply: PostID?, ship: Ship) -> GroupsWrite {
        let target = reply ?? post
        let action: JSONValue = .object(["del-react": .object([
            "id": .string(target.dotted),
            "ship": .string(ship.name),
        ])])
        return channel(nest, wrap(action, post: post, reply: reply))
    }

    static func readChannel(nest: ChannelNest, group: GroupFlag) -> GroupsWrite {
        let json: JSONValue = .object(["read": .object([
            "source": .object(["channel": .object([
                "nest": .string(nest.wire),
                "group": .string(group.wire),
            ])]),
            "action": .object(["all": .object(["time": .null, "deep": .bool(false)])]),
        ])])
        return GroupsWrite(app: "activity", mark: readMarks[0], json: json)
    }

    private static func wrap(_ action: JSONValue, post: PostID, reply: PostID?) -> JSONValue {
        guard reply != nil else { return .object(["post": action]) }
        return .object(["post": .object(["reply": .object([
            "id": .string(post.dotted),
            "action": action,
        ])])])
    }

    private static func channel(_ nest: ChannelNest, _ action: JSONValue) -> GroupsWrite {
        GroupsWrite(
            app: "channels",
            mark: channelMark,
            json: .object(["channel": .object(["nest": .string(nest.wire), "action": action])])
        )
    }
}
