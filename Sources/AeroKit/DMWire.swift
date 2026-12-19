import Foundation

public enum DMPageMode: String, Sendable {
    case light, heavy
}

public enum DMPageRequest: Hashable, Sendable {
    case newest
    case older(WritKey)
    case newer(WritKey)
    case around(WritKey)
    case aroundID(WritID)

    public func path(for dm: DMID, count: Int = 50, mode: DMPageMode = .heavy) -> String {
        let kind = switch dm {
        case .ship: "dm"
        case .club: "club"
        }
        let range = switch self {
        case .newest: "newest"
        case let .older(key): "older/\(key.dotted)"
        case let .newer(key): "newer/\(key.dotted)"
        case let .around(key): "around/\(key.dotted)"
        case let .aroundID(id): "around/\(id.wire)"
        }
        let size = groupedDMNumber(String(max(1, count)), width: 3)
        return "/v4/\(kind)/\(dm.whom)/writs/\(range)/\(size)/\(mode.rawValue)"
    }
}

public struct DMEssay: Hashable, Sendable {
    public let author: JSONValue
    public let sent: Date
    public let content: JSONValue
    public let reacts: JSONValue
}

public enum DMBody: Hashable, Sendable {
    case message(DMEssay)
    case notice(DMEssay)
    case tombstone(Date)
}

public struct DMReply: Hashable, Sendable, Identifiable {
    public let key: WritKey
    public let id: WritID
    public let body: DMBody
}

public struct DMWrit: Hashable, Sendable, Identifiable {
    public let key: WritKey
    public let id: WritID
    public let body: DMBody
    public let replies: [DMReply]
    public let replyCount: Int
}

public struct DMPage: Hashable, Sendable {
    public let writs: [DMWrit]
    public let older: WritKey?
    public let newer: WritKey?
    public let skipped: Int
}

/// A change on chat /v4. Refresh a changed writ by its author ID to include replies and reactions.
public enum DMEvent: Hashable, Sendable {
    case status(Ship, DMStatus?)
    case club(ClubID)
    case writ(DMID, WritID)
}

public enum DMWire {
    public static func ships(_ json: JSONValue) -> [Ship] {
        guard case let .array(items) = json else { return [] }
        var seen = Set<Ship>()
        return items.compactMap { item in
            guard case let .string(raw) = item, let ship = Ship(raw), seen.insert(ship).inserted else { return nil }
            return ship
        }
    }

    public static func clubs(_ json: JSONValue) -> [ClubID: DMClub] {
        guard case let .object(clubs) = json else { return [:] }
        var result: [ClubID: DMClub] = [:]
        for (key, value) in clubs {
            guard let club = ClubID(key), case let .object(crew) = value else { continue }
            let meta = object(crew["meta"])
            let metadata = ClubMetadata(
                title: text(meta["title"]), description: text(meta["description"]),
                image: url(meta["image"]), cover: url(meta["cover"]),
                team: Set(ships(crew["team"] ?? .null)), hive: Set(ships(crew["hive"] ?? .null))
            )
            let status = DMStatus(rawValue: text(crew["net"])) ?? .active
            result[club] = DMClub(status: status, metadata: metadata)
        }
        return result
    }

    public static func event(_ json: JSONValue) -> DMEvent? {
        guard case let .object(fields) = json else { return nil }
        if case let .string(raw) = fields["ship"], let ship = Ship(raw), let net = fields["net"] {
            if net == .null { return .status(ship, nil) }
            guard case let .string(name) = net, let status = DMStatus(rawValue: name) else { return nil }
            return .status(ship, status)
        }
        guard case let .string(raw) = fields["id"] else { return nil }
        if case let .string(whom) = fields["whom"], let dm = DMID(whom: whom) {
            return changedWrit(dm, diff: fields["response"], id: raw)
        }
        guard let club = ClubID(raw), case let .object(diff) = fields["diff"],
              case let .object(delta) = diff["delta"], delta.count == 1, let (key, payload) = delta.first
        else { return nil }
        switch key {
        case "meta", "init", "team", "hive": return .club(club)
        case "writ":
            guard case let .object(writ) = payload, case let .string(raw) = writ["id"] else { return nil }
            return changedWrit(.club(club), diff: writ["delta"], id: raw)
        default: return nil
        }
    }

    private static func changedWrit(_ dm: DMID, diff: JSONValue?, id: String) -> DMEvent? {
        guard let writ = WritID(id), case let .object(delta) = diff, delta.count == 1,
              let key = delta.keys.first, ["add", "del", "add-react", "del-react", "reply"].contains(key)
        else { return nil }
        return .writ(dm, writ)
    }

    public static func page(_ json: JSONValue) throws -> DMPage {
        guard case let .object(fields) = json, case let .object(entries) = fields["writs"] else {
            throw AeroError.invalidJSON("expected a writs map")
        }
        var writs: [WritKey: DMWrit] = [:]
        for (raw, value) in entries {
            guard let key = WritKey(raw), case let .object(fields) = value,
                  let (id, body) = message(fields, key: key, parent: nil)
            else { continue }
            let seal = object(fields["seal"])
            var replies: [WritKey: DMReply] = [:]
            for (raw, value) in object(seal["replies"]) {
                guard let key = WritKey(raw), case let .object(reply) = value,
                      let (replyID, body) = message(reply, key: key, parent: id)
                else { continue }
                replies[key] = DMReply(key: key, id: replyID, body: body)
            }
            var count = replies.count
            if case let .int(total) = object(seal["meta"])["replyCount"] {
                count = max(count, Int(clamping: total))
            }
            writs[key] = DMWrit(
                key: key, id: id, body: body, replies: replies.values.sorted { $0.key < $1.key }, replyCount: count
            )
        }
        return DMPage(
            writs: writs.values.sorted { $0.key < $1.key }, older: time(fields["older"]),
            newer: time(fields["newer"]), skipped: entries.count - writs.count
        )
    }

    private static func message(_ fields: [String: JSONValue], key: WritKey, parent: WritID?) -> (WritID, DMBody)? {
        if fields["type"] == .string("tombstone") {
            guard case let .string(raw) = fields["id"], let id = WritID(raw),
                  fields["time"] == nil || time(fields["time"]) == key,
                  let deleted = date(fields["deleted-at"]) else { return nil }
            return (id, .tombstone(deleted))
        }
        guard case let .object(seal) = fields["seal"], case let .string(raw) = seal["id"],
              let id = WritID(raw), seal["time"] == nil || time(seal["time"]) == key,
              case let .object(essay) = fields[parent == nil ? "essay" : "reply-essay"],
              let sent = date(essay["sent"]), let author = essay["author"],
              let content = essay["content"], case .array = content
        else { return nil }
        if let parent, let stored = seal["parent-id"] {
            guard case let .string(raw) = stored, WritID(raw) == parent else { return nil }
        }
        let ship = object(author)["ship"] ?? author
        guard case let .string(name) = ship, Ship(name) != nil else { return nil }
        let parsed = DMEssay(author: author, sent: sent, content: content, reacts: seal["reacts"] ?? .object([:]))
        return (id, essay["kind"] == .string("/chat/notice") ? .notice(parsed) : .message(parsed))
    }

    private static func object(_ value: JSONValue?) -> [String: JSONValue] {
        if case let .object(fields) = value { return fields }
        return [:]
    }

    private static func time(_ value: JSONValue?) -> WritKey? {
        switch value {
        case let .string(raw): WritKey(raw)
        case let .int(number): WritKey(String(number))
        default: nil
        }
    }

    private static func date(_ value: JSONValue?) -> Date? {
        switch value {
        case let .int(ms): Date(timeIntervalSince1970: Double(ms) / 1000)
        case let .double(ms) where ms.isFinite: Date(timeIntervalSince1970: ms / 1000)
        default: nil
        }
    }

    private static func text(_ value: JSONValue?) -> String {
        guard case let .string(raw) = value else { return "" }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func url(_ value: JSONValue?) -> URL? {
        guard let url = URL(string: text(value)), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", let host = url.host(), !host.isEmpty,
              url.user == nil, url.password == nil else { return nil }
        return url
    }
}
