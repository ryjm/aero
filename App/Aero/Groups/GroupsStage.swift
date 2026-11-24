#if DEBUG
import AeroKit
import SwiftUI

enum GroupsScene: String, CaseIterable, Sendable {
    case home
    case group
    case empty
    case failed
    case slow
}

struct GroupsStageAccess: ShipAccess {
    let scene: GroupsScene

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse { throw AeroError.closed }
    func fetchJSON(path: ShipPath) async throws -> JSONValue { throw AeroError.closed }
    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription { throw AeroError.closed }
    func unsubscribe(_ subscription: Subscription) async throws {}

    func scry(app: Term, path: ShipPath) async throws -> JSONValue {
        switch scene {
        case .slow:
            try await Task.sleep(for: .seconds(4))
        default:
            try await Task.sleep(for: .milliseconds(150))
        }
        switch (scene, app.value, path.wire) {
        case (.failed, "groups", _):
            throw AeroError.http(status: 500, body: "")
        case (.empty, "groups", "/v3/groups"):
            return .object([:])
        case (.empty, "chat", "/dm"):
            return .array([])
        case (.empty, _, _):
            throw AeroError.closed
        case (_, "groups", "/v3/groups"):
            return GroupsFixture.groups
        case (_, "activity", "/v6/activity"):
            return GroupsFixture.activity
        case (_, "groups-ui", "/v4/heads"):
            return GroupsFixture.heads
        case (_, "chat", "/dm"):
            return .array(GroupsFixture.dms.map { JSONValue.string($0.ship) })
        default:
            throw AeroError.closed
        }
    }
}

enum GroupsFixture {
    static let now = Date(timeIntervalSince1970: 1_795_545_600)

    struct Room {
        let flag: String
        let title: String
        let description: String
        let members: Int
        let unread: Int
        let notify: Bool
        let minutes: Double
        let sections: [(id: String, title: String, channels: [(nest: String, title: String)])]
        let preview: String
    }

    struct Chat {
        let ship: String
        let preview: String
        let unread: Int
        let notify: Bool
        let minutes: Double
    }

    static let rooms: [Room] = [
        Room(
            flag: "~dister-littel-wolfur/tidepool", title: "Tidepool",
            description: "A small harbour for people building calm software on Urbit.",
            members: 38, unread: 12, notify: true, minutes: 3,
            sections: [
                ("entrance", "Entrance", [("diary/~dister-littel-wolfur/notices", "Notices"), ("chat/~dister-littel-wolfur/porch", "Front Porch")]),
                ("commons", "Commons", [("chat/~dister-littel-wolfur/workshop", "Workshop"), ("heap/~dister-littel-wolfur/screens", "Screens")]),
                ("quiet", "Quiet Rooms", [("chat/~dister-littel-wolfur/garden", "Garden"), ("diary/~dister-littel-wolfur/reading", "Reading Room")]),
            ],
            preview: "selection lives above the split view, so folding only changes how many columns show"
        ),
        simple("~master-littel-wolfur/patterns", "Pattern Language Circle", "One pattern a week, read slowly", members: 14, unread: 3, notify: false, minutes: 42, preview: "pattern 179, alcoves"),
        simple("~sampel-palnet/hoon-school", "Hoon School", "Cohort 12, Tuesdays and Fridays", members: 211, unread: 0, notify: false, minutes: 180, preview: "homework is up"),
        simple("~hastuc-dibtux/night-market", "Night Market", "Trades, rumours and good bread", members: 96, unread: 27, notify: false, minutes: 9, preview: "two loaves left"),
        simple("~ritpub-sipsyl/lanterns", "Lanterns", "Photography from long walks", members: 22, unread: 0, notify: false, minutes: 1440, preview: "fog over the bay"),
        simple("~palfun-foslup/sailing", "Sailing Club", "Boats, weather windows, knots", members: 57, unread: 1, notify: true, minutes: 600, preview: "window opens saturday"),
    ]

    static let dms: [Chat] = [
        Chat(ship: "~sampel-palnet", preview: "the fold animation is so good now", unread: 2, notify: true, minutes: 6),
        Chat(ship: "~hastuc-dibtux", preview: "sending you the bread recipe", unread: 0, notify: false, minutes: 95),
        Chat(ship: "~nocsyx-lassul", preview: "see you saturday", unread: 0, notify: false, minutes: 2000),
    ]

    static func simple(_ flag: String, _ title: String, _ description: String, members: Int, unread: Int, notify: Bool, minutes: Double, preview: String) -> Room {
        let host = flag.split(separator: "/").first.map(String.init) ?? "~zod"
        return Room(
            flag: flag, title: title, description: description, members: members,
            unread: unread, notify: notify, minutes: minutes,
            sections: [("default", "Sectionless", [("chat/\(host)/general", "General")])],
            preview: preview
        )
    }

    static func millis(_ minutes: Double) -> JSONValue {
        .int(Int64((now.timeIntervalSince1970 - minutes * 60) * 1000))
    }

    static func meta(_ title: String, _ description: String = "") -> JSONValue {
        .object(["title": .string(title), "description": .string(description), "image": .string(""), "cover": .string("")])
    }

    static func summary(unread: Int, notify: Bool, minutes: Double) -> JSONValue {
        .object([
            "count": .int(Int64(unread)),
            "notify-count": .int(Int64(notify ? unread : 0)),
            "notify": .bool(notify),
            "recency": millis(minutes),
            "unread": .null,
        ])
    }

    static func story(_ text: String) -> JSONValue {
        .array([.object(["inline": .array([.string(text)])])])
    }

    static var groups: JSONValue {
        var entries: [String: JSONValue] = [:]
        for room in rooms {
            var channels: [String: JSONValue] = [:]
            var sections: [String: JSONValue] = [:]
            for section in room.sections {
                for channel in section.channels {
                    channels[channel.nest] = .object([
                        "meta": meta(channel.title),
                        "section": .string(section.id),
                        "readers": .array([]),
                        "join": .bool(true),
                        "added": millis(100_000),
                    ])
                }
                sections[section.id] = .object([
                    "meta": meta(section.title),
                    "order": .array(section.channels.map { JSONValue.string($0.nest) }),
                ])
            }
            var seats: [String: JSONValue] = [:]
            for index in 0..<room.members {
                seats["~seat-\(index)"] = .object(["roles": .array([]), "joined": millis(100_000)])
            }
            entries[room.flag] = .object([
                "meta": meta(room.title, room.description),
                "seats": .object(seats),
                "channels": .object(channels),
                "sections": .object(sections),
                "section-order": .array(room.sections.map { JSONValue.string($0.id) }),
            ])
        }
        return .object(entries)
    }

    static var activity: JSONValue {
        var entries: [String: JSONValue] = ["base": summary(unread: 0, notify: false, minutes: 3)]
        for room in rooms {
            entries["group/\(room.flag)"] = summary(unread: room.unread, notify: room.notify, minutes: room.minutes)
        }
        for chat in dms {
            entries["ship/\(chat.ship)"] = summary(unread: chat.unread, notify: chat.notify, minutes: chat.minutes)
        }
        return .object(entries)
    }

    static var heads: JSONValue {
        let channels: [JSONValue] = rooms.compactMap { room in
            guard let first = room.sections.first?.channels.first else { return nil }
            return head(key: "nest", value: first.nest, text: room.preview, minutes: room.minutes)
        }
        let chats: [JSONValue] = dms.map { head(key: "whom", value: $0.ship, text: $0.preview, minutes: $0.minutes) }
        return .object(["channels": .array(channels), "dms": .array(chats)])
    }

    static func head(key: String, value: String, text: String, minutes: Double) -> JSONValue {
        .object([
            key: .string(value),
            "recency": millis(minutes),
            "latest": .object([
                "essay": .object([
                    "author": .string("~sampel-palnet"),
                    "sent": millis(minutes),
                    "content": story(text),
                ]),
            ]),
        ])
    }
}

struct GroupsStage: View {
    let scene: GroupsScene
    @State private var chrome = AppChrome()

    var body: some View {
        NavigationStack {
            GroupsScreen(
                access: GroupsStageAccess(scene: scene),
                openWeb: {},
                selection: Self.selection(scene),
                now: { GroupsFixture.now }
            )
            .modifier(AppToolbar(chrome: chrome, actions: IslandActions(
                charge: nil, charges: [], kind: .native,
                apps: {}, openWeb: {}, reload: nil, switchTo: { _ in }
            )))
        }
    }

    static func selection(_ scene: GroupsScene) -> GroupsSelection {
        var selection = GroupsSelection()
        if scene == .group {
            selection.open(GroupFlag("~dister-littel-wolfur/tidepool"))
        }
        return selection
    }
}
#endif
