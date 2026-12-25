import Foundation

public struct DMWrite: Equatable, Sendable {
    public let app: String
    public let mark: String
    public let json: JSONValue

    public static func send(
        _ dm: DMID, id: WritID, content: JSONValue, sent: Date, parent: WritID? = nil
    ) -> DMWrite {
        var essay: [String: JSONValue] = [
            "content": content,
            "sent": .int(Int64(exactly: (sent.timeIntervalSince1970 * 1000).rounded()) ?? 0),
            "author": .string(id.author.name),
            "blob": .null,
        ]
        if parent == nil {
            essay["kind"] = .string("/chat")
            essay["meta"] = .null
        }
        let key = parent == nil ? "essay" : "reply-essay"
        let add: JSONValue = .object(["add": .object([key: .object(essay), "time": .null])])
        if let parent { return action(dm, post: parent, reply: id, delta: add) }
        return action(dm, post: id, reply: nil, delta: add)
    }

    public static func react(
        _ dm: DMID, post: WritID, reply: WritID? = nil, emoji: String, ship: Ship
    ) -> DMWrite? {
        guard emoji.count == 1, emoji.unicodeScalars.contains(where: {
            $0.value == 0x20e3 || (!$0.isASCII && $0.properties.isEmoji)
        }) else { return nil }
        let react: JSONValue = .object(["add-react": .object([
            "react": .string(emoji), "author": .string(ship.name),
        ])])
        return action(dm, post: post, reply: reply, delta: react)
    }

    public static func unreact(
        _ dm: DMID, post: WritID, reply: WritID? = nil, ship: Ship
    ) -> DMWrite {
        action(dm, post: post, reply: reply, delta: .object(["del-react": .string(ship.name)]))
    }

    public static func delete(_ dm: DMID, post: WritID, reply: WritID? = nil) -> DMWrite {
        action(dm, post: post, reply: reply, delta: .object(["del": .null]))
    }

    private static func action(_ dm: DMID, post: WritID, reply: WritID?, delta: JSONValue) -> DMWrite {
        var body = delta
        if let reply {
            body = .object(["reply": .object(["id": .string(reply.wire), "meta": .null, "delta": delta])])
        }
        let diff: JSONValue = .object(["id": .string(post.wire), "delta": body])
        switch dm {
        case let .ship(ship):
            return DMWrite(app: "chat", mark: "chat-dm-action-2", json: .object([
                "ship": .string(ship.name), "diff": diff,
            ]))
        case let .club(id):
            return club(id, delta: .object(["writ": diff]))
        }
    }

    private static func club(_ id: ClubID, delta: JSONValue) -> DMWrite {
        DMWrite(app: "chat", mark: "chat-club-action-2", json: .object([
            "id": .string(id.uv),
            "diff": .object(["uid": .string("0v4"), "delta": delta]),
        ]))
    }

    public static func rsvp(_ dm: DMID, ok: Bool, ship: Ship) -> DMWrite {
        switch dm {
        case let .ship(peer):
            DMWrite(app: "chat", mark: "chat-dm-rsvp", json: .object([
                "ship": .string(peer.name), "ok": .bool(ok),
            ]))
        case let .club(id):
            club(id, delta: .object(["team": .object(["ship": .string(ship.name), "ok": .bool(ok)])]))
        }
    }

    public static func create(_ id: ClubID, hive: Set<Ship>) -> DMWrite {
        DMWrite(app: "chat", mark: "chat-club-create", json: .object([
            "id": .string(id.uv),
            "hive": .array(hive.map(\.name).sorted().map(JSONValue.string)),
        ]))
    }

    public static func read(_ dm: DMID) -> DMWrite {
        DMWrite(app: "activity", mark: "activity-action-2", json: .object(["read": .object([
            "source": dm.activitySource,
            "action": .object(["all": .object(["time": .null, "deep": .bool(false)])]),
        ])]))
    }
}
