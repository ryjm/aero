#if DEBUG
import AeroKit
import Foundation

actor DMFixture {
    static let me = "~zod"
    static let robin = "~sampel-palnet"
    static let pal = "~palfun-foslup"
    static let hester = "~hastuc-dibtux"
    static let sailing = "0v42"
    static let invite = "~nec"
    static let clubInvite = "0v71"
    static let invitationTitle = "Reading circle"
    static let latest = "And the good bread, if Night Market still has any."

    static var directory: JSONValue {
        let names = [robin: "Robin", pal: "Pal", hester: "Hester", "~ritpub-sipsyl": "Rit", "~nocsyx-lassul": "Noc"]
        return .object(names.mapValues { name in
            .object(["contact": .object(["nickname": .object(["type": .string("text"), "value": .string(name)])])])
        })
    }

    static var groups: JSONValue {
        guard case var .object(groups) = GroupsFixture.groups else { return .null }
        for flag in [GroupsFixture.tidepool, "~sampel-palnet/hoon-school"] {
            guard case var .object(group) = groups[flag], case var .object(seats) = group["seats"] else { continue }
            seats[robin] = seats.removeValue(forKey: "~seat-0")
            group["seats"] = .object(seats)
            groups[flag] = .object(group)
        }
        return .object(groups)
    }

    static var heads: JSONValue {
        guard case var .object(heads) = GroupsFixture.heads else { return .null }
        heads["dms"] = .array([
            GroupsFixture.head(key: "whom", value: robin, author: robin, text: latest, minutes: 2),
            GroupsFixture.head(key: "whom", value: sailing, author: pal, text: "Wind is backing. Bring the heavier jib.", minutes: 6),
            GroupsFixture.head(key: "whom", value: hester, author: hester, text: "Sending the bread photos in a minute.", minutes: 300),
        ])
        return .object(heads)
    }

    static var activity: JSONValue {
        guard case var .object(entries) = GroupsFixture.activity(.home) else { return .null }
        entries["ship/" + robin] = GroupsFixture.summary(unread: 2, notify: true, minutes: 2, oldest: "103")
        entries["club/" + sailing] = GroupsFixture.summary(unread: 1, notify: false, minutes: 6, oldest: "205")
        return .object(entries)
    }

    private static func club(_ title: String, team: [String], hive: [String] = [], invited: Bool = false) -> JSONValue {
        .object([
            "team": .array(team.map(JSONValue.string)), "hive": .array(hive.map(JSONValue.string)),
            "meta": GroupsFixture.meta(title), "net": .string(invited ? "invited" : "done"),
        ])
    }

    private var accepted = [robin, hester]
    private var invitations = [invite]
    private var clubs: [String: JSONValue] = [
        sailing: club("Saturday sail", team: [me, pal, hester]),
        clubInvite: club(invitationTitle, team: [hester, robin], hive: [me], invited: true),
    ]

    private static func line(
        _ key: Int, _ ship: String, _ minutes: Double, _ text: String, notice: Bool = false,
        reply: Bool = false, heart: Bool = false, replies: [String: JSONValue] = [:]
    ) -> JSONValue {
        let seal: JSONValue = .object([
            "id": .string("\(ship)/\(key + 50)"), "time": .string(String(key)), "replies": .object(replies),
            "reacts": .object(heart ? [me: .string("❤️"), robin: .string("❤️")] : [:]),
        ])
        let essay: JSONValue = .object([
            "kind": .string(notice ? "/chat/notice" : "/chat"),
            "author": .string(ship), "sent": GroupsFixture.millis(minutes), "content": GroupsFixture.story(text),
        ])
        return .object(["type": .string("post"), "seal": seal, reply ? "reply-essay" : "essay": essay])
    }

    private var pages: [String: [String: JSONValue]] = [
        robin: [
            "101": line(101, me, 1500, "The tide chart lines up within a few minutes.", heart: true),
            "102": line(102, robin, 32, "Want to walk the harbour Sunday?", replies: [
                "111": line(111, me, 24, "Yes, after the market closes.", reply: true),
                "112": line(112, robin, 23, "Meet you at the lighthouse.", reply: true),
            ]),
            "103": line(103, robin, 4, "Bring the thermos this time."),
            "104": line(104, robin, 2, latest),
        ],
        sailing: [
            "201": line(201, hester, 46, "Hester joined the chat", notice: true),
            "202": line(202, hester, 32, "Forecast says 14 knots by noon, gusting 18."),
            "203": .object([
                "type": .string("tombstone"), "id": .string(me + "/253"), "time": .string("203"),
                "author": .string(me), "deleted-at": GroupsFixture.millis(26),
            ]),
            "204": line(204, me, 23, "I can bring lunch if someone brings ice."),
            "205": line(205, pal, 6, "Wind is backing. Bring the heavier jib."),
        ],
        hester: ["301": line(301, hester, 300, "Sending the bread photos in a minute.")],
    ]

    private(set) var writes: [String] = []
    private var reject = false
    private var losesAck = false
    private var beforeWrite: (@Sendable () async -> Void)?
    func rejectNext() { reject = true }
    func loseNextAck() { losesAck = true }
    func onNextWrite(_ action: @escaping @Sendable () async -> Void) { beforeWrite = action }
    func willWrite() async {
        let action = beforeWrite
        beforeWrite = nil
        await action?()
    }

    private var pageLimit = Int.max
    private var beforeRead: (@Sendable () async throws -> Void)?
    func limitPages(to count: Int) { pageLimit = count }
    func onNextRead(_ action: @escaping @Sendable () async throws -> Void) { beforeRead = action }
    func willRead() async throws {
        let action = beforeRead
        beforeRead = nil
        try await action?()
    }

    private func page(_ rows: [String: JSONValue], range: [String]) -> JSONValue {
        let keys = rows.keys.compactMap(Int.init).sorted()
        func number(_ raw: String) -> Int { Int(raw.replacingOccurrences(of: ".", with: "")) ?? 0 }
        var reach = keys[...]
        if range.first == "older", range.count > 1 {
            reach = keys.prefix { $0 <= number(range[1]) }
        } else if range.first == "around", range.count > 2 {
            let id = JSONValue.string(range[1] + "/" + range[2].replacingOccurrences(of: ".", with: ""))
            let match = keys.filter { key in
                guard case let .object(row)? = rows[String(key)], case let .object(seal) = row["seal"] else { return false }
                return seal["id"] == id
            }
            return Self.page(rows, keys: match[...], older: nil)
        }
        let shown = reach.suffix(pageLimit)
        return Self.page(rows, keys: shown, older: reach.dropLast(shown.count).last)
    }

    private static func page(_ rows: [String: JSONValue], keys: ArraySlice<Int>, older: Int?) -> JSONValue {
        let shown = Dictionary(uniqueKeysWithValues: keys.map { (String($0), rows[String($0)] ?? .null) })
        return .object(["writs": .object(shown), "older": older.map { .string(String($0)) } ?? .null, "newer": .null])
    }

    func read(_ path: String, rich: Bool) throws -> JSONValue {
        switch path {
        case "/dm":
            return .array((rich ? accepted : GroupsFixture.dms.map(\.ship)).map(JSONValue.string))
        case "/dm/archive": return .array([])
        case "/dm/invited": return .array(rich ? invitations.map(JSONValue.string) : [])
        case "/clubs": return .object(rich ? clubs : [:])
        default:
            let parts = path.split(separator: "/")
            guard parts.count > 4, parts[3] == "writs" else { throw AeroError.closed }
            let whom = String(parts[2])
            return page(pages[whom] ?? [:], range: parts.dropFirst(4).map(String.init))
        }
    }

    func record(_ mark: String, _ json: JSONValue) throws {
        try run(mark, json)
        if losesAck {
            losesAck = false
            throw AeroError.outcomeUnknown
        }
    }

    private func run(_ mark: String, _ json: JSONValue) throws {
        writes.append(mark)
        if reject {
            reject = false
            throw AeroError.closed
        }
        guard case let .object(fields) = json else { return }
        if mark == "chat-club-create", case let .string(id) = fields["id"], let hive = fields["hive"] {
            clubs[id] = Self.club("", team: [Self.me], hive: DMWire.ships(hive).map(\.name))
            return
        }
        guard case let .string(whom) = fields["ship"] ?? fields["id"] else { return }
        if mark == "chat-dm-rsvp" {
            invitations.removeAll { $0 == whom }
            if fields["ok"] == .bool(true) { accepted.append(whom) }
            return
        }
        guard case let .object(diff) = fields["diff"], case let .object(delta) = diff["delta"] else { return }
        if case let .object(team) = delta["team"] {
            clubs[whom] = team["ok"] == .bool(true)
                ? Self.club(Self.invitationTitle, team: [Self.me, Self.hester, Self.robin]) : nil
            return
        }
        guard case let .object(writ) = delta["writ"] ?? fields["diff"] else { throw AeroError.closed }
        if fields["ship"] != nil, !accepted.contains(whom) { accepted.append(whom) }
        try Self.apply(writ, key: String(500 + writes.count), to: &pages[whom, default: [:]])
    }

    private static func apply(_ diff: [String: JSONValue], key: String, to rows: inout [String: JSONValue]) throws {
        guard let id = diff["id"], case let .object(delta) = diff["delta"] else { throw AeroError.closed }
        if case let .object(add) = delta["add"] {
            let field = add["essay"] == nil ? "reply-essay" : "essay"
            guard let essay = add[field] else { throw AeroError.closed }
            if rows.values.contains(where: { row in
                guard case let .object(fields) = row, case let .object(seal) = fields["seal"] else { return false }
                return seal["id"] == id
            }) { return }
            rows[key] = .object([
                "type": .string("post"), field: essay,
                "seal": .object(["time": .string(key), "id": id, "reacts": .object([:]), "replies": .object([:])]),
            ])
            return
        }
        for (slot, row) in rows {
            guard case var .object(fields) = row, case var .object(seal) = fields["seal"], seal["id"] == id,
                  case var .object(reacts) = seal["reacts"] else { continue }
            if case let .object(reply) = delta["reply"], case var .object(replies) = seal["replies"] {
                try apply(reply, key: key, to: &replies)
                seal["replies"] = .object(replies)
            } else if case let .object(add) = delta["add-react"], case let .string(ship) = add["author"] {
                reacts[ship] = add["react"]
            } else if case let .string(ship) = delta["del-react"] {
                reacts[ship] = nil
            } else if delta["del"] == .null {
                rows[slot] = .object([
                    "type": .string("tombstone"), "time": .string(slot), "id": id, "deleted-at": GroupsFixture.millis(0),
                ])
                return
            } else {
                throw AeroError.closed
            }
            seal["reacts"] = .object(reacts)
            fields["seal"] = .object(seal)
            rows[slot] = .object(fields)
            return
        }
        throw AeroError.closed
    }
}
#endif
