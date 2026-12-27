#if DEBUG
import AeroKit
import SwiftUI

enum GroupsScene: String, CaseIterable, Sendable {
    case home
    case dms
    case group
    case channel
    case unread
    case shortUnread = "short-unread"
    case quiet
    case empty
    case failed
    case slow
    case thread
    case replies
    case notes
    case gallery
    case compose
    case composeFailed = "compose-failed"
    case composeQuote = "compose-quote"
    case composeLong = "compose-long"
    case quotes
    case history
    case live
    case notebook
    case note
    case noteCompose = "note-compose"
    case notePreview = "note-preview"
    case noteFailed = "note-failed"
}

struct GroupsStageAccess: ShipAccess {
    let scene: GroupsScene
    let direct = DMFixture()
    var feeds: GroupsStageFeeds? = nil
    var pages: AsyncStream<Void>? = nil

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse { throw AeroError.closed }
    func fetchJSON(path: ShipPath) async throws -> JSONValue { throw AeroError.closed }
    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription {
        if let feeds { return try await feeds.subscribe(app, path) }
        return Subscription(events: AsyncThrowingStream { _ in })
    }
    func unsubscribe(_ subscription: Subscription) async throws { await feeds?.unsubscribe(subscription) }

    func poke(app: Term, mark: Term, json: JSONValue) async throws {
        if app.value == "chat" || scene == .dms {
            await direct.willWrite()
            try await direct.record(mark.value, json)
            return
        }
        try await Task.sleep(for: .milliseconds(300))
        if scene == .noteFailed && app.value == "channels" { throw AeroError.pokeRejected("nack") }
    }

    func scry(app: Term, path: ShipPath) async throws -> JSONValue {
        switch scene {
        case .live, .dms:
            break
        case .slow:
            try await Task.sleep(for: .seconds(4))
        case .history where path.wire.contains("/posts/older/"):
            if let pages {
                for await _ in pages { break }
                try Task.checkCancellation()
            } else {
                try await Task.sleep(for: .milliseconds(1_500))
            }
        case .history where path.wire.contains("/posts/post/"):
            try await Task.sleep(for: .milliseconds(300))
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
        case (.dms, "groups", "/v3/groups"): return DMFixture.groups
        case (.dms, "activity", "/v6/activity"): return DMFixture.activity
        case (.dms, "groups-ui", "/v4/heads"): return DMFixture.heads
        case (.dms, "contacts", "/v1/directory"): return DMFixture.directory
        case (_, "groups", "/v3/groups"):
            return await feeds?.groups ?? GroupsFixture.groups
        case (_, "activity", let wire) where wire.hasPrefix("/v6/activity/threads/"):
            return GroupsThreadFixture.threadActivity(path)
        case (_, "activity", "/v6/activity"):
            return GroupsFixture.activity(scene)
        case (_, "groups-ui", "/v4/heads"):
            return GroupsFixture.heads
        case (_, "chat", let path):
            if path.contains("/writs/") { try await direct.willRead() }
            return try await direct.read(path, rich: scene == .dms)
        case (.thread, "contacts", "/v1/book"):
            return .object(["~sampel-palnet": .array([
                .null,
                .object(["nickname": .object(["type": .string("text"), "value": .string("Robin")])]),
            ])])
        case (.quotes, "channels", let wire) where wire.hasPrefix("/v5/\(GroupsThreadFixture.porch)/posts/post/"):
            try await Task.sleep(for: .seconds(86_400))
            throw AeroError.closed
        case (.history, "channels", let wire) where wire.hasPrefix("/v5/\(GroupsFixture.workshop)/"):
            return try GroupsHistoryFixture.respond(path)
        case (_, "channels", _):
            return try GroupsThreadFixture.respond(path, scene: scene)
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
        let sections: [(id: String, title: String, doors: [Door])]
    }

    struct Door {
        let nest: String
        let title: String
        var description: String = ""
        var readers: [String] = []
        var author: String = "~sampel-palnet"
        var preview: String = ""
        var minutes: Double?
        var unread: Int = 0
        var notify: Bool = false
    }

    struct Chat {
        let ship: String
        let preview: String
        let unread: Int
        let notify: Bool
        let minutes: Double
    }

    static let tidepool = "~dister-littel-wolfur/tidepool"
    static let workshop = "chat/~dister-littel-wolfur/workshop"
    static let lighthouse = "~nocsyx-lassul/lighthouse"

    static let rooms: [Room] = [
        Room(
            flag: tidepool, title: "Tidepool",
            description: "A small harbour for people building calm software on Urbit.",
            members: 38, unread: 12, notify: true, minutes: 3,
            sections: [
                ("welcome", "Welcome", [
                    Door(
                        nest: "diary/~dister-littel-wolfur/notices", title: "Notices",
                        description: "Announcements from the stewards",
                        author: "~dister-littel-wolfur", preview: "Channels now sit in rooms: an entrance, the commons, and quiet rooms further in.",
                        minutes: 2_880, unread: 3
                    ),
                    Door(
                        nest: "chat/~dister-littel-wolfur/porch", title: "Front Porch",
                        description: "Say hello on your way in",
                        author: "~nocsyx-lassul", preview: "hi all, first time here, found you through the pattern circle",
                        minutes: 95
                    ),
                ]),
                ("making", "Making", [
                    Door(
                        nest: workshop, title: "Workshop",
                        description: "What we are building this week",
                        author: "~sampel-palnet", preview: "selection lives above the split view, so folding only changes how many columns show",
                        minutes: 3, unread: 9, notify: true
                    ),
                    Door(
                        nest: "heap/~dister-littel-wolfur/screens", title: "Screens",
                        description: "Screenshots, folded and open",
                        author: "~ritpub-sipsyl", preview: "duo folded, accessibility sizes, dark mode",
                        minutes: 240, unread: 2
                    ),
                ]),
                ("back", "Back Rooms", [
                    Door(
                        nest: "chat/~dister-littel-wolfur/tea", title: "Tea Room",
                        author: "~hastuc-dibtux", preview: "anyone tried the new kettle at the co-op?",
                        minutes: 1_500
                    ),
                    Door(
                        nest: "chat/~dister-littel-wolfur/garden", title: "Garden",
                        description: "Stewards only",
                        readers: ["admin"],
                        author: "~dister-littel-wolfur", preview: "pruning schedule for march",
                        minutes: 600
                    ),
                    Door(
                        nest: "diary/~dister-littel-wolfur/reading", title: "Reading Room",
                        description: "Long notes, read slowly",
                        author: "~palfun-foslup", preview: "notes on A Pattern Language, the intimacy gradient",
                        minutes: 60_480
                    ),
                ]),
            ]
        ),
        simple("~master-littel-wolfur/patterns", "Pattern Language Circle", "One pattern a week, read slowly", members: 14, unread: 3, notify: false, minutes: 42, preview: "pattern 179, alcoves"),
        simple("~sampel-palnet/hoon-school", "Hoon School", "Cohort 12, Tuesdays and Fridays", members: 211, unread: 0, notify: false, minutes: 180, preview: "homework is up"),
        simple("~hastuc-dibtux/night-market", "Night Market", "Trades, rumours and good bread", members: 96, unread: 27, notify: false, minutes: 9, preview: "two loaves left"),
        simple("~ritpub-sipsyl/lanterns", "Lanterns", "Photography from long walks", members: 22, unread: 0, notify: false, minutes: 1440, preview: "fog over the bay"),
        simple("~palfun-foslup/sailing", "Sailing Club", "Boats, weather windows, knots", members: 57, unread: 1, notify: true, minutes: 600, preview: "window opens saturday"),
        Room(
            flag: lighthouse, title: "Old Lighthouse",
            description: "Logs kept by the keepers, mostly quiet now.",
            members: 9, unread: 0, notify: false, minutes: 50_000,
            sections: [
                ("default", "Sectionless", [
                    Door(
                        nest: "chat/~nocsyx-lassul/keepers", title: "Keepers",
                        readers: ["keeper"],
                        author: "~nocsyx-lassul", preview: "lamp oil ordered",
                        minutes: 50_000
                    ),
                    Door(
                        nest: "diary/~nocsyx-lassul/logbook", title: "Logbook",
                        author: "~nocsyx-lassul", preview: "fog, then clear by noon",
                        minutes: 70_000
                    ),
                    Door(
                        nest: "heap/~nocsyx-lassul/charts", title: "Charts",
                        author: "~palfun-foslup", preview: "the north reef, redrawn",
                        minutes: 90_000
                    ),
                ]),
            ]
        ),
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
            sections: [("default", "Sectionless", [
                Door(nest: "chat/\(host)/general", title: "General", preview: preview, minutes: minutes, unread: unread, notify: notify),
            ])]
        )
    }

    static func millis(_ minutes: Double) -> JSONValue {
        .int(Int64((now.timeIntervalSince1970 - minutes * 60) * 1000))
    }

    static func meta(_ title: String, _ description: String = "") -> JSONValue {
        .object(["title": .string(title), "description": .string(description), "image": .string(""), "cover": .string("")])
    }

    static func summary(unread: Int, notify: Bool, minutes: Double, oldest: String? = nil) -> JSONValue {
        .object([
            "count": .int(Int64(unread)),
            "notify-count": .int(Int64(notify ? unread : 0)),
            "notify": .bool(notify),
            "recency": millis(minutes),
            "unread": oldest.map { (id: String) -> JSONValue in
                .object(["id": .string(id), "count": .int(1), "notify": .bool(false)])
            } ?? JSONValue.null,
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
                for door in section.doors {
                    channels[door.nest] = .object([
                        "meta": meta(door.title, door.description),
                        "section": .string(section.id),
                        "readers": .array(door.readers.map { JSONValue.string($0) }),
                        "join": .bool(true),
                        "added": millis(100_000),
                    ])
                }
                sections[section.id] = .object([
                    "meta": meta(section.title),
                    "order": .array(section.doors.map { JSONValue.string($0.nest) }),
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

    static func activity(_ scene: GroupsScene) -> JSONValue {
        var entries: [String: JSONValue] = ["base": summary(unread: 0, notify: false, minutes: 3)]
        for room in rooms {
            entries["group/\(room.flag)"] = summary(unread: room.unread, notify: room.notify, minutes: room.minutes)
            for door in doors(room) {
                guard let minutes = door.minutes else { continue }
                var count = door.unread
                var oldest = door.nest == GroupsThreadFixture.notices ? GroupsThreadFixture.newNote : nil
                if door.nest == workshop {
                    switch scene {
                    case .thread, .live:
                        count = 0
                    case .unread, .shortUnread, .channel, .group, .home:
                        if scene == .unread { count = 48 }
                        if scene == .shortUnread { count = 1 }
                        oldest = GroupsThreadFixture.workshopLines(scene).suffix(count).first.map(GroupsThreadFixture.dotted)
                    default:
                        break
                    }
                }
                entries["channel/\(door.nest)"] = summary(
                    unread: count, notify: count > 0 && door.notify, minutes: minutes, oldest: oldest
                )
            }
        }
        for chat in dms {
            entries["ship/\(chat.ship)"] = summary(unread: chat.unread, notify: chat.notify, minutes: chat.minutes)
        }
        return .object(entries)
    }

    static func doors(_ room: Room) -> [Door] {
        room.sections.flatMap(\.doors)
    }

    static var heads: JSONValue {
        let channels: [JSONValue] = rooms.flatMap(doors).compactMap { door in
            guard let minutes = door.minutes, !door.preview.isEmpty else { return nil }
            return head(key: "nest", value: door.nest, author: door.author, text: door.preview, minutes: minutes)
        }
        let chats: [JSONValue] = dms.map { head(key: "whom", value: $0.ship, author: $0.ship, text: $0.preview, minutes: $0.minutes) }
        return .object(["channels": .array(channels), "dms": .array(chats)])
    }

    static func head(key: String, value: String, author: String, text: String, minutes: Double) -> JSONValue {
        .object([
            key: .string(value),
            "recency": millis(minutes),
            "latest": .object([
                "essay": .object([
                    "author": .string(author),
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
    @State private var feeds = GroupsStageFeeds()
    @State private var pages = AsyncStream<Void>.makeStream()

    private var stepHistory: Bool {
        scene == .history && UserDefaults.standard.bool(forKey: "ryjm.aero.groups-step-history")
    }

    var body: some View {
        NavigationStack {
            GroupsScreen(
                access: GroupsStageAccess(
                    scene: scene, feeds: scene == .live ? feeds : nil, pages: stepHistory ? pages.stream : nil
                ),
                ship: scene == .dms ? Ship(DMFixture.me) : Self.ship,
                openWeb: {},
                selection: Self.selection(scene),
                now: { GroupsFixture.now },
                seed: Self.seed(scene),
                seedNotes: Self.seedNotes(scene)
            )
            .modifier(AppToolbar(chrome: chrome, actions: IslandActions(
                charge: nil, charges: [], kind: .native,
                apps: {}, openWeb: {}, reload: nil, switchTo: { _ in }
            )))
        }
        .overlay(alignment: .trailing) {
            if stepHistory {
                control("older") { pages.continuation.yield(()) }
            } else if scene == .live {
                VStack(spacing: 0) {
                    ForEach(GroupsStageFeeds.Step.allCases, id: \.self) { step in
                        control(step.rawValue) { Task { await feeds.send(step) } }
                    }
                }
            }
        }
    }

    private func control(_ name: String, action: @escaping @MainActor () -> Void) -> some View {
        Button(action: action) {
            Color.clear.frame(width: 24, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityIdentifier("groups-live-\(name)")
    }

    static let ship = Ship("~sampel-palnet")

    static func seed(_ scene: GroupsScene) -> @MainActor (GroupsThreads) -> Void {
        guard let nest = ChannelNest(GroupsFixture.workshop) else { return { _ in } }
        let place: ComposePlace = .channel(nest)
        switch scene {
        case .compose:
            return { (threads: GroupsThreads) in
                threads.setDraft("Folded, the composer sits above the toolbar column.\nOpen, it spans the detail column.", for: place)
                threads.hold("Lanterns are lit in the workshop tonight", state: .sending, in: place)
            }
        case .composeFailed:
            return { (threads: GroupsThreads) in
                threads.hold("Pushed the fold fix, can someone check it open?", state: .failed, in: place)
            }
        case .composeQuote:
            let line = GroupsThreadFixture.workshop[1]
            guard let post = PostID(GroupsThreadFixture.id(line)), let author = Ship("~palfun-foslup") else { return { _ in } }
            let quote = StagedQuote(cite: .post(nest: nest, post: post, reply: nil), author: author, text: "today: the thread view for the Duo.")
            return { (threads: GroupsThreads) in
                threads.stageQuote(quote, for: place)
            }
        case .composeLong:
            let lines: [String] = (1...12).map { "Line \($0) of a long draft about the folded layout" }
            return { (threads: GroupsThreads) in
                threads.setDraft(lines.joined(separator: "\n"), for: place)
            }
        default:
            return { (_: GroupsThreads) in }
        }
    }

    static func seedNotes(_ scene: GroupsScene) -> @MainActor (GroupsNoteDesk) -> Void {
        guard let nest = ChannelNest(GroupsThreadFixture.notices) else { return { _ in } }
        let draft = NoteDraft(
            title: "Lantern hours",
            cover: "https://picsum.photos/id/1039/1600/900",
            body: GroupsThreadFixture.draftBody
        )
        let sheet = NoteSheet(nest: nest, title: "Notices")
        switch scene {
        case .noteCompose:
            return { (desk: GroupsNoteDesk) in desk.stage(draft, in: sheet, failed: false) }
        case .notePreview:
            var preview = sheet
            preview.mode = .preview
            return { (desk: GroupsNoteDesk) in desk.stage(draft, in: preview, failed: false) }
        case .noteFailed:
            return { (desk: GroupsNoteDesk) in desk.stage(draft, in: sheet, failed: true) }
        default:
            return { (_: GroupsNoteDesk) in }
        }
    }

    static func selection(_ scene: GroupsScene) -> GroupsSelection {
        var selection = GroupsSelection()
        switch scene {
        case .dms:
            selection.chats = true
        case .group:
            selection.open(GroupFlag(GroupsFixture.tidepool))
        case .channel, .unread, .shortUnread, .thread, .compose, .composeFailed, .composeQuote, .composeLong, .quotes, .history, .live:
            selection.open(GroupFlag(GroupsFixture.tidepool))
            selection.select(ChannelNest(GroupsFixture.workshop))
        case .quiet:
            selection.open(GroupFlag(GroupsFixture.lighthouse))
        case .replies:
            selection.open(GroupFlag(GroupsFixture.tidepool))
            selection.select(ChannelNest(GroupsFixture.workshop))
            selection.openThread(GroupsThreadFixture.firstWithReplies(GroupsFixture.workshop))
        case .notes, .notebook, .noteCompose, .notePreview, .noteFailed:
            selection.open(GroupFlag(GroupsFixture.tidepool))
            selection.select(ChannelNest(GroupsThreadFixture.notices))
        case .note:
            selection.open(GroupFlag(GroupsFixture.tidepool))
            selection.select(ChannelNest(GroupsThreadFixture.notices))
            selection.openThread(GroupsThreadFixture.firstWithReplies(GroupsThreadFixture.notices))
        case .gallery:
            selection.open(GroupFlag(GroupsFixture.tidepool))
            selection.select(ChannelNest(GroupsThreadFixture.screens))
        case .home, .empty, .failed, .slow:
            break
        }
        return selection
    }
}
#endif
