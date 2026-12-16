#if DEBUG
import AeroKit
import Foundation

enum GroupsThreadFixture {
    static let notices = "diary/~dister-littel-wolfur/notices"
    static let screens = "heap/~dister-littel-wolfur/screens"
    static let newestPage = 25

    struct Line: Sendable {
        let minutes: Double
        let author: JSONValue
        let content: [JSONValue]
        var reacts: [String: JSONValue] = [:]
        var replies: [Line] = []
        var tupleReplies = false
        var title = ""
        var image = ""
        var deleted = false
    }

    static func ship(_ name: String) -> JSONValue { .string(name) }

    static let sampel = ship("~sampel-palnet")
    static let nocsyx = ship("~nocsyx-lassul")
    static let hastuc = ship("~hastuc-dibtux")
    static let ritpub = ship("~ritpub-sipsyl")
    static let palfun = ship("~palfun-foslup")
    static let lamplighter: JSONValue = .object([
        "ship": .string("~dister-littel-wolfur"),
        "nickname": .string("Lamplighter"),
        "avatar": .null,
    ])

    static func text(_ value: String) -> JSONValue {
        .object(["inline": .array([.string(value)])])
    }

    static func inline(_ parts: [JSONValue]) -> JSONValue {
        .object(["inline": .array(parts)])
    }

    static func block(_ tag: String, _ payload: JSONValue) -> JSONValue {
        .object(["block": .object([tag: payload])])
    }

    static func tagged(_ tag: String, _ payload: JSONValue) -> JSONValue {
        .object([tag: payload])
    }

    static func image(_ id: Int, width: Int, height: Int, alt: String) -> JSONValue {
        block("image", .object([
            "src": .string("https://picsum.photos/id/\(id)/\(width)/\(height)"),
            "width": .int(Int64(width)),
            "height": .int(Int64(height)),
            "alt": .string(alt),
        ]))
    }

    static func item(_ value: String) -> JSONValue {
        .object(["item": .array([.string(value)])])
    }

    static func list(_ type: String, _ items: [JSONValue]) -> JSONValue {
        block("listing", .object(["list": .object([
            "type": .string(type),
            "items": .array(items),
            "contents": .array([]),
        ])]))
    }

    static func link(_ url: String, title: String, description: String, site: String) -> JSONValue {
        block("link", .object([
            "url": .string(url),
            "meta": .object([
                "title": .string(title),
                "description": .string(description),
                "siteName": .string(site),
            ]),
        ]))
    }

    static let workshop: [Line] = [
        Line(minutes: 3_420, author: palfun, content: [text("morning, workshop. coffee is on.")]),
        Line(minutes: 3_418, author: palfun, content: [text("today: the thread view for the Duo.")]),
        Line(minutes: 3_400, author: sampel, content: [inline([
            .string("I'd like posts to sit on "),
            tagged("bold", .array([.string("lit surfaces")])),
            .string(", not bubbles. "),
            tagged("italics", .array([.string("Pools of light")])),
            .string(", pattern 252."),
        ])], reacts: ["~palfun-foslup": .string(":+1:"), "~hastuc-dibtux": .string("👍"), "~ritpub-sipsyl": .string(":heart:")]),
        Line(minutes: 3_380, author: nocsyx, content: [inline([
            .string("agreed. "),
            tagged("strike", .array([.string("bubbles")])),
            .string(" runs of one author share a line"),
        ])]),
        Line(minutes: 3_377, author: nocsyx, content: [text("within five minutes, then a new run")]),
        Line(minutes: 3_300, author: hastuc, content: [list("ordered", [
            item("author runs"),
            item("day dividers"),
            item("reply summaries"),
        ])]),
        Line(minutes: 3_200, author: ritpub, content: [image(1043, width: 1200, height: 800, alt: "The harbour at dusk, lanterns on the pier")],
             reacts: ["~sampel-palnet": .string(":fire:"), "~palfun-foslup": .object(["any": .string("🔥")])]),
        Line(minutes: 3_100, author: sampel, content: [
            text("here's the run rule as it stands:"),
            block("code", .object([
                "code": .string("if last.author != post.author || post.sent - last.sent > runWindow {\n    flush()\n}"),
                "lang": .string("swift"),
            ])),
        ]),
        Line(minutes: 3_000, author: palfun, content: [inline([
            .string("thanks "),
            tagged("ship", .string("~sampel-palnet")),
            .string(", merging after lunch"),
        ])]),
        Line(minutes: 2_990, author: palfun, content: [], deleted: true),
        Line(minutes: 2_950, author: hastuc, content: [inline([
            .string("reading "),
            tagged("link", .object([
                "href": .string("https://www.patternlanguage.com/apl/aplsample/apl180/apl180.htm"),
                "content": .string(""),
            ])),
            .string(" again before we lay out the reply view"),
        ])]),
        Line(minutes: 1_900, author: ritpub, content: [text("new day. shots from the folded Duo are up in Screens.")]),
        Line(minutes: 1_880, author: nocsyx, content: [inline([
            tagged("blockquote", .array([.string("A room should have light on two sides.")])),
            .string("so the detail column gets the window, the group column the wall"),
        ])], reacts: ["~hastuc-dibtux": .string(":100:")]),
        Line(minutes: 1_860, author: sampel, content: [block("header", .object([
            "tag": .string("h2"),
            "content": .array([.string("Reply view")]),
        ])), text("folded: replaces the thread. open: replaces the detail column, back button in the column.")],
             replies: [
                Line(minutes: 1_850, author: palfun, content: [text("no fourth column, good")]),
                Line(minutes: 1_840, author: nocsyx, content: [text("shell back returns to the thread when folded?")], reacts: ["~sampel-palnet": .string(":+1:")]),
                Line(minutes: 1_830, author: sampel, content: [text("yes, the selection keeps the thread id until back")]),
             ]),
        Line(minutes: 1_800, author: hastuc, content: [inline([
            .string("use "),
            tagged("inline-code", .string("defaultScrollAnchor(.bottom)")),
            .string(" so chat opens at the newest post"),
        ])]),
        Line(minutes: 1_798, author: hastuc, content: [inline([
            .string("and "),
            tagged("code", .string("scrollPosition(id:)")),
            .string(" so older pages don't jump"),
        ])]),
        Line(minutes: 1_700, author: lamplighter, content: [inline([
            tagged("sect", .null),
            .string(" build 214 is on TestFlight. "),
            tagged("tag", .string("release")),
        ])], reacts: ["~ritpub-sipsyl": .string(":tada:"), "~palfun-foslup": .string(":tada:"), "~sampel-palnet": .string(":octopus:")]),
        Line(minutes: 1_650, author: ritpub, content: [list("tasklist", [
            .object(["list": .object([
                "type": .string("unordered"),
                "items": .array([item("folded"), item("open")]),
                "contents": .array([.string("shots")]),
            ])]),
            item("dark mode"),
        ])]),
        Line(minutes: 1_600, author: palfun, content: [inline([
            tagged("task", .object(["checked": .bool(true), "content": .array([.string("day dividers")])])),
            tagged("break", .null),
            tagged("task", .object(["checked": .bool(false), "content": .array([.string("gallery grid")])])),
        ])]),
        Line(minutes: 1_550, author: nocsyx, content: [
            cite(notices, notes[0]),
            text("the notice about rooms, for reference"),
        ]),
        Line(minutes: 1_500, author: sampel, content: [block("rule", .null), text("end of the review pass")]),
        Line(minutes: 1_490, author: hastuc, content: [block("poll", .object(["question": .string("ship it?")])), text("a poll, from a newer client")]),
        Line(minutes: 1_480, author: ritpub, content: [link(
            "https://developer.apple.com/design/human-interface-guidelines/layout",
            title: "Layout",
            description: "A consistent layout that adapts to various contexts makes your experience more approachable.",
            site: "Apple Developer"
        )]),
        Line(minutes: 300, author: palfun, content: [text("good afternoon")]),
        Line(minutes: 298, author: palfun, content: [text("the open Duo now shows rail, group, and thread together")]),
        Line(minutes: 297, author: palfun, content: [text("fold it and the thread stays put")], reacts: ["~nocsyx-lassul": .string(":eyes:")]),
        Line(minutes: 240, author: nocsyx, content: [inline([
            tagged("ship", sampel), .string(" checked at accessibility sizes, nothing breaks mid-word"),
        ])]),
        Line(minutes: 200, author: hastuc, content: [inline([
            .string("a very long identifier, to be sure: "),
            tagged("inline-code", .string("GroupsPages.visible(selection:layout:)")),
        ])]),
        Line(minutes: 180, author: sampel, content: [text("reactions read as small pills under the post")],
             reacts: ["~palfun-foslup": .string(":joy:"), "~ritpub-sipsyl": .string(":pray:"), "~hastuc-dibtux": .string(":joy:")]),
        Line(minutes: 150, author: ritpub, content: [image(1011, width: 800, height: 1000, alt: "A lantern in the window")]),
        Line(minutes: 120, author: palfun, content: [text("who wants to look at the notes channel next?")],
             replies: [
                Line(minutes: 110, author: hastuc, content: [text("me, after tea")]),
                Line(minutes: 60, author: lamplighter, content: [text("reminder: notes are cards, newest first")]),
             ],
             tupleReplies: true),
        Line(minutes: 90, author: nocsyx, content: [text("tea first, always")]),
        Line(minutes: 45, author: hastuc, content: [text("back. the gallery is a two-column grid when open")]),
        Line(minutes: 44, author: hastuc, content: [text("one column on the folded Duo")]),
        Line(minutes: 30, author: sampel, content: [text("read-only for now, posting comes next")]),
        Line(minutes: 20, author: ritpub, content: [text("the footer says so, quietly")]),
        Line(minutes: 12, author: palfun, content: [text("lovely work, all")], reacts: ["~sampel-palnet": .string(":heart:"), "~nocsyx-lassul": .string(":heart:")]),
        Line(minutes: 8, author: nocsyx, content: [text("one more pass on the reply view tomorrow")]),
        Line(minutes: 5, author: sampel, content: [text("selection lives above the split view, so folding only changes how many columns show")]),
        Line(minutes: 3, author: sampel, content: [text("night all")]),
    ]

    static let notes: [Line] = [
        Line(minutes: 2_880, author: ship("~dister-littel-wolfur"), content: [
            text("Channels now sit in rooms: an entrance, the commons, and quiet rooms further in."),
            block("header", .object(["tag": .string("h3"), "content": .array([.string("Why")])])),
            text("A group should feel like a building you walk into, not a list you scroll."),
        ], title: "Channels in rooms", image: "https://picsum.photos/id/1040/1600/900"),
        Line(minutes: 10_080, author: ship("~dister-littel-wolfur"), content: [
            text("Be kind, keep threads on topic, and ask before you post screenshots of other people."),
        ], replies: [
            Line(minutes: 10_000, author: palfun, content: [text("thanks for writing this down")]),
            Line(minutes: 9_000, author: hastuc, content: [text("seconded, especially the screenshot rule")]),
        ], title: "House rules"),
        Line(minutes: 20_160, author: palfun, content: [
            text("Notes from reading A Pattern Language with the circle."),
            list("unordered", [item("Intimacy gradient"), item("Light on two sides"), item("Window place")]),
        ], title: "Reading list"),
        Line(minutes: 43_200, author: ritpub, content: [
            text("Fog over the harbour most mornings this month. The lamps stay lit until ten."),
        ], title: "Winter windows", image: "https://picsum.photos/id/1036/1600/900"),
    ]

    static var newNote: String { dotted(notes[0]) }

    static let draftBody = """
    The lanterns are lit from **dusk** until the last guest leaves. Ask ~sampel-palnet if you need a key.

    ## Which rooms
    - The front porch, for arriving
    - The reading room, for *staying*

    > A room should have light on two sides.

    More in [pattern 159](https://www.patternlanguage.com/apl/aplsample/apl159/apl159.htm).
    """

    static func threadActivity(_ path: ShipPath) -> JSONValue {
        guard path.wire == "/v6/activity/threads/\(GroupsFixture.tidepool)/\(notices)" else { return .object([:]) }
        var entries: [String: JSONValue] = [:]
        for line in notes where !line.replies.isEmpty {
            entries["thread/\(notices)/\(dotted(line))"] = .object([
                "count": .int(Int64(line.replies.count)),
                "notify-count": .int(0),
                "notify": .bool(false),
                "recency": .int(millis(line.replies.last?.minutes ?? line.minutes)),
                "unread": .null,
            ])
        }
        return .object(entries)
    }

    static let gallery: [Line] = [
        Line(minutes: 240, author: ritpub, content: [image(1015, width: 1200, height: 800, alt: "The Duo folded on a desk")], title: "Folded"),
        Line(minutes: 230, author: ritpub, content: [image(1016, width: 1200, height: 800, alt: "The Duo open")], title: "Open"),
        Line(minutes: 600, author: hastuc, content: [link(
            "https://www.patternlanguage.com",
            title: "A Pattern Language",
            description: "Towns, buildings, construction.",
            site: "patternlanguage.com"
        )]),
        Line(minutes: 900, author: nocsyx, content: [text("Dark mode, accessibility sizes, and the lantern colour all checked.")], title: "Checklist"),
        Line(minutes: 1_500, author: sampel, content: [image(1018, width: 800, height: 1200, alt: "Accessibility sizes")]),
        Line(minutes: 2_000, author: palfun, content: [image(1019, width: 1000, height: 1000, alt: "Dark mode")], title: "Night"),
    ]

    static let porch = "chat/~dister-littel-wolfur/porch"

    static func cite(_ nest: String, _ line: Line, reply: Line? = nil) -> JSONValue {
        cite(nest, id: id(line), reply: reply.map(id))
    }

    static func cite(_ nest: String, id: String, reply: String? = nil) -> JSONValue {
        let segment = ChannelNest(nest).map { GroupsCite.segment($0.kind) } ?? "msg"
        let path = "/\(segment)/\(id)" + (reply.map { "/\($0)" } ?? "")
        return block("cite", .object(["chan": .object(["nest": .string(nest), "where": .string(path)])]))
    }

    static var quotes: [Line] {
        let lit = workshop.first { $0.minutes == 1_880 }
        let thread = workshop.first { $0.minutes == 1_860 }
        var lines: [Line] = []
        if let lit {
            lines.append(Line(minutes: 2.5, author: hastuc, content: [cite(GroupsFixture.workshop, lit), text("this, for the split view")]))
        }
        if let thread, thread.replies.count > 1 {
            lines.append(Line(minutes: 2, author: palfun, content: [cite(GroupsFixture.workshop, thread, reply: thread.replies[1]), text("answered here")]))
        }
        lines.append(Line(minutes: 1.5, author: ritpub, content: [cite(GroupsFixture.workshop, id: "1000"), text("was deleted, I think")]))
        lines.append(Line(minutes: 1, author: nocsyx, content: [cite(porch, id: "2000"), text("from the porch")]))
        return lines
    }

    static func millis(_ minutes: Double) -> Int64 {
        Int64((GroupsFixture.now.timeIntervalSince1970 - minutes * 60) * 1000)
    }

    static func id(_ line: Line) -> String {
        String(millis(line.minutes))
    }

    static func dotted(_ line: Line) -> String {
        PostID(id(line))?.dotted ?? id(line)
    }

    static func kind(_ nest: String) -> String {
        "/" + (nest.split(separator: "/").first.map(String.init) ?? "chat")
    }

    static func workshopLines(_ scene: GroupsScene) -> [Line] {
        switch scene {
        case .unread:
            let updates = (1...32).map { index in
                Line(minutes: 297 - Double(index), author: index.isMultiple(of: 2) ? palfun : nocsyx,
                     content: [text("Workshop update \(index)")])
            }
            return (workshop + updates).sorted { $0.minutes > $1.minutes }
        case .shortUnread:
            var lines = workshop
            lines[lines.count - 1].replies = [Line(minutes: 2, author: nocsyx, content: [text("good night")])]
            return lines
        case .quotes:
            return (workshop + quotes).sorted { $0.minutes > $1.minutes }
        default:
            return workshop
        }
    }

    static func lines(_ nest: String, scene: GroupsScene = .thread) -> [Line]? {
        if scene == .home, nest.hasSuffix("/general"),
           let door = GroupsFixture.rooms.flatMap(GroupsFixture.doors).first(where: { $0.nest == nest }),
           let minutes = door.minutes {
            return [Line(minutes: minutes, author: ship(door.author), content: [text(door.preview)])]
        }
        return switch nest {
        case GroupsFixture.workshop: workshopLines(scene)
        case notices: notes.sorted { $0.minutes > $1.minutes }
        case screens: gallery.sorted { $0.minutes > $1.minutes }
        default: nil
        }
    }

    static func reply(_ line: Line, parent: Line) -> JSONValue {
        .object([
            "seal": .object([
                "id": .string(id(line)),
                "parent-id": .string(id(parent)),
                "reacts": .object(line.reacts),
            ]),
            "reply-essay": .object([
                "content": .array(line.content),
                "author": line.author,
                "sent": .int(millis(line.minutes)),
            ]),
        ])
    }

    static func post(_ line: Line, kind: String, withReplies: Bool) -> JSONValue {
        let replies: JSONValue
        if !withReplies {
            replies = .null
        } else if line.tupleReplies {
            replies = .array(line.replies.map { JSONValue.array([.string(dotted($0)), reply($0, parent: line)]) })
        } else {
            var entries: [String: JSONValue] = [:]
            for item in line.replies {
                entries[dotted(item)] = reply(item, parent: line)
            }
            replies = .object(entries)
        }
        var repliers: [JSONValue] = []
        for item in line.replies.reversed() where !repliers.contains(item.author) {
            repliers.append(item.author)
        }
        return .object([
            "seal": .object([
                "id": .string(id(line)),
                "reacts": .object(line.reacts),
                "replies": replies,
                "meta": .object([
                    "replyCount": .int(Int64(line.replies.count)),
                    "lastRepliers": .array(repliers),
                    "lastReply": line.replies.last.map { JSONValue.int(millis($0.minutes)) } ?? JSONValue.null,
                ]),
            ]),
            "essay": .object([
                "author": line.author,
                "sent": .int(millis(line.minutes)),
                "kind": .string(kind),
                "content": .array(line.content),
                "meta": .object([
                    "title": .string(line.title),
                    "image": .string(line.image),
                    "cover": .string(""),
                    "description": .string(""),
                ]),
                "blob": .null,
            ]),
            "revision": .string("0"),
            "type": .string("post"),
        ])
    }

    static func page(_ lines: [Line], kind: String, older: Line?) -> JSONValue {
        var posts: [String: JSONValue] = [:]
        for line in lines {
            posts[dotted(line)] = line.deleted ? .null : post(line, kind: kind, withReplies: false)
        }
        return .object([
            "posts": .object(posts),
            "newer": .null,
            "older": older.map { JSONValue.string(dotted($0)) } ?? JSONValue.null,
            "total": .int(Int64(lines.count)),
            "newest": .int(Int64(lines.count)),
        ])
    }

    static func respond(_ path: ShipPath, scene: GroupsScene = .thread) throws -> JSONValue {
        let knots = path.knots
        guard knots.count >= 6, knots[0] == "v5", knots[4] == "posts" else { throw AeroError.closed }
        let nest = knots[1...3].joined(separator: "/")
        guard var all = lines(nest, scene: scene) else { throw AeroError.closed }
        if scene == .live {
            all.removeAll { line in
                line.content.contains { verse in
                    guard case let .object(fields) = verse, case let .object(block) = fields["block"] else { return false }
                    return block["image"] != nil
                }
            }
        }
        let mark = kind(nest)
        switch knots[5] {
        case "newest":
            let pageSize = scene == .unread ? 10 : newestPage
            guard nest == GroupsFixture.workshop, all.count > pageSize else {
                return page(all, kind: mark, older: nil)
            }
            let split = all.count - pageSize
            return page(Array(all[split...]), kind: mark, older: all[split - 1])
        case "older":
            guard knots.count >= 7, let cursor = PostID(knots[6]) else { throw AeroError.closed }
            let older = all.filter { line in PostID(id(line)).map { $0 <= cursor } ?? false }
            return page(older, kind: mark, older: nil)
        case "post":
            guard knots.count >= 7, let target = PostID(knots[6]),
                  let line = all.first(where: { PostID(id($0)) == target }), !line.deleted
            else { throw AeroError.http(status: 404, body: "") }
            return post(line, kind: mark, withReplies: true)
        default:
            throw AeroError.closed
        }
    }

    static func firstWithReplies(_ nest: String) -> PostID? {
        lines(nest)?.first { !$0.replies.isEmpty }.flatMap { PostID(id($0)) }
    }
}
#endif
