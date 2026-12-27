import AeroKit
import Foundation
import Testing
@testable import Aero

private func noteFixture(_ name: String) throws -> JSONValue {
    let data = try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures/Groups/\(name)"))
    return try JSONValue.parse(data)
}

private func parsed(_ text: String) throws -> JSONValue {
    try JSONValue.parse(Data(text.utf8))
}

private func inline(_ parts: [JSONValue]) -> JSONValue {
    .object(["inline": .array(parts)])
}

private func block(_ tag: String, _ payload: JSONValue) -> JSONValue {
    .object(["block": .object([tag: payload])])
}

private func tagged(_ tag: String, _ payload: JSONValue) -> JSONValue {
    .object([tag: payload])
}

private let lineBreak: JSONValue = .object(["break": .null])

private func list(_ type: String, _ items: [[JSONValue]]) -> JSONValue {
    block("listing", .object(["list": .object([
        "type": .string(type),
        "items": .array(items.map { JSONValue.object(["item": .array($0)]) }),
        "contents": .array([]),
    ])]))
}

private func link(_ href: String, _ content: String) -> JSONValue {
    tagged("link", .object(["href": .string(href), "content": .string(content)]))
}

private let noteNest = ChannelNest("diary/~dister-littel-wolfur/notices")
private let chatNest = ChannelNest("chat/~dister-littel-wolfur/workshop")
private let heapNest = ChannelNest("heap/~dister-littel-wolfur/screens")
private let noteFlag = GroupFlag("~dister-littel-wolfur/tidepool")
private let noteSent = Date(timeIntervalSince1970: 1_795_545_600.123)
private let noteID = "170.141.184.508.151.640.521.238.865.797.726.601.216"
private let olderID = "170.141.184.508.151.640.521.238.865.797.726.600.000"
private let newerID = "170.141.184.508.151.640.521.238.865.797.726.602.000"

private func me() throws -> Ship {
    try #require(Ship("~sampel-palnet"))
}

@Test func anEmptyBodyIsAnEmptyStory() {
    #expect(GroupsNoteMarkdown.story("") == .array([]))
    #expect(GroupsNoteMarkdown.story(" \n\n\t\n") == .array([]))
}

@Test func blankLinesSplitParagraphsAndLinesBreakInsideThem() {
    #expect(GroupsNoteMarkdown.story("first line\nsecond line\n\nnext paragraph\n") == .array([
        inline([.string("first line"), lineBreak, .string("second line")]),
        inline([.string("next paragraph")]),
    ]))
}

@Test func hashesBecomeHeaders() {
    #expect(GroupsNoteMarkdown.story("# One\n## Two\n### Three") == .array([
        block("header", .object(["tag": .string("h1"), "content": .array([.string("One")])])),
        block("header", .object(["tag": .string("h2"), "content": .array([.string("Two")])])),
        block("header", .object(["tag": .string("h3"), "content": .array([.string("Three")])])),
    ]))
    #expect(GroupsNoteMarkdown.story("#hashtag") == .array([inline([.string("#hashtag")])]))
    #expect(GroupsNoteMarkdown.story("## **Lit** rooms") == .array([
        block("header", .object(["tag": .string("h2"), "content": .array([tagged("bold", .array([.string("Lit")])), .string(" rooms")])])),
    ]))
}

@Test func quoteLinesBecomeOneBlockquote() {
    #expect(GroupsNoteMarkdown.story("before\n> light on two sides\n> of every room\nafter") == .array([
        inline([.string("before")]),
        inline([tagged("blockquote", .array([.string("light on two sides"), lineBreak, .string("of every room")]))]),
        inline([.string("after")]),
    ]))
}

@Test func dashesStarsAndNumbersBecomeLists() {
    #expect(GroupsNoteMarkdown.story("- porch\n* reading room") == .array([
        list("unordered", [[.string("porch")], [.string("reading room")]]),
    ]))
    #expect(GroupsNoteMarkdown.story("1. light\n2. air\n- garden") == .array([
        list("ordered", [[.string("light")], [.string("air")]]),
        list("unordered", [[.string("garden")]]),
    ]))
    #expect(GroupsNoteMarkdown.story("- **bold** item") == .array([
        list("unordered", [[tagged("bold", .array([.string("bold")])), .string(" item")]]),
    ]))
}

@Test func blankLinesBetweenNumberedItemsKeepOneList() {
    #expect(GroupsNoteMarkdown.story("1. light\n\n2. air\n\n\n3. shade\n") == .array([
        list("ordered", [[.string("light")], [.string("air")], [.string("shade")]]),
    ]))
    #expect(GroupsNoteMarkdown.story("1. light\n\nthen\n\n- garden\n\n- porch") == .array([
        list("ordered", [[.string("light")]]),
        inline([.string("then")]),
        list("unordered", [[.string("garden")]]),
        list("unordered", [[.string("porch")]]),
    ]))
}

@Test func fencesBecomeCodeBlocksWithTheirTextUntouched() {
    #expect(GroupsNoteMarkdown.story("```\nlet lit = **true**\n  indent()\n```") == .array([
        block("code", .object(["code": .string("let lit = **true**\n  indent()"), "lang": .string("plaintext")])),
    ]))
    #expect(GroupsNoteMarkdown.story("```Swift\nx\n```") == .array([
        block("code", .object(["code": .string("x"), "lang": .string("swift")])),
    ]))
    #expect(GroupsNoteMarkdown.story("```c++\nx\n```") == .array([
        block("code", .object(["code": .string("x"), "lang": .string("plaintext")])),
    ]))
    #expect(GroupsNoteMarkdown.story("```objective-c\nx\n```") == .array([
        block("code", .object(["code": .string("x"), "lang": .string("objective-c")])),
    ]))
    #expect(GroupsNoteMarkdown.story("```\nnever closed") == .array([
        inline([.string("```"), lineBreak, .string("never closed")]),
    ]))
}

@Test func aLoneTripleDashIsARule() {
    #expect(GroupsNoteMarkdown.story("above\n---\nbelow") == .array([
        inline([.string("above")]),
        block("rule", .null),
        inline([.string("below")]),
    ]))
}

@Test func aLineThatIsOnlyAnImageBecomesAnImageBlock() {
    #expect(GroupsNoteMarkdown.story("![The harbour at dusk](https://example.com/harbour.jpg)") == .array([
        block("image", .object([
            "src": .string("https://example.com/harbour.jpg"),
            "height": .int(0),
            "width": .int(0),
            "alt": .string("The harbour at dusk"),
        ])),
    ]))
    let notWeb = GroupsNoteMarkdown.story("![x](ftp://example.com/a.jpg)")
    if case let .array(verses) = notWeb {
        #expect(verses.count == 1)
        #expect(verses.first?.isInline == true)
    }
}

@Test func inlineMarksBecomeTheirStoryInlines() {
    #expect(GroupsNoteMarkdown.inlines("a **bold** and *soft* and _quiet_ word") == [
        .string("a "), tagged("bold", .array([.string("bold")])),
        .string(" and "), tagged("italics", .array([.string("soft")])),
        .string(" and "), tagged("italics", .array([.string("quiet")])),
        .string(" word"),
    ])
    #expect(GroupsNoteMarkdown.inlines("~~gone~~ and `code()`") == [
        tagged("strike", .array([.string("gone")])), .string(" and "), tagged("inline-code", .string("code()")),
    ])
    #expect(GroupsNoteMarkdown.inlines("read [the pattern](https://www.patternlanguage.com) now") == [
        .string("read "), link("https://www.patternlanguage.com", "the pattern"), .string(" now"),
    ])
    #expect(GroupsNoteMarkdown.inlines("see https://example.com/a_b. thanks ~sampel-palnet") == [
        .string("see "), link("https://example.com/a_b", "https://example.com/a_b"),
        .string(". thanks "), tagged("ship", .string("~sampel-palnet")),
    ])
    #expect(GroupsNoteMarkdown.inlines("**lit *warm* rooms**") == [
        tagged("bold", .array([.string("lit "), tagged("italics", .array([.string("warm")])), .string(" rooms")])),
    ])
}

@Test func boldAndItalicCombineOnTheSameWords() {
    let both = tagged("bold", .array([tagged("italics", .array([.string("word")]))]))
    #expect(GroupsNoteMarkdown.inlines("***word***") == [both])
    #expect(GroupsNoteMarkdown.inlines("**lit *warm***") == [
        tagged("bold", .array([.string("lit "), tagged("italics", .array([.string("warm")]))])),
    ])
    for order in [[NoteFormat.bold, .italic], [.italic, .bold]] {
        var edit = NoteEdit(text: "word", selection: 0..<4)
        for format in order { edit = format.apply(to: edit.text, selection: edit.selection) }
        #expect(edit == NoteEdit(text: "***word***", selection: 3..<7))
        for format in order { edit = format.apply(to: edit.text, selection: edit.selection) }
        #expect(edit == NoteEdit(text: "word", selection: 0..<4))
    }
}

@Test func aLinkKeepsTheParenthesesInItsAddress() {
    let page = "https://example.com/wiki/Lantern_(film)"
    #expect(GroupsNoteMarkdown.inlines("[Lantern](\(page)) tonight") == [link(page, "Lantern"), .string(" tonight")])
    #expect(GroupsNoteMarkdown.inlines("([Lantern](\(page)))") == [.string("("), link(page, "Lantern"), .string(")")])
    #expect(GroupsNoteMarkdown.inlines("[a](https://example.com/(b)") == [link("https://example.com/(b", "a")])
}

@Test func unclosedOrStrayMarkersStayLiteral() {
    for text in [
        "**open", "*open", "~~open", "`open", "[text](", "[text] (x)", "snake_case_name",
        "2 * 3 * 4", "~zzzzzz", "~2024", "price ~5", "trailing *", "_", "**", "``",
    ] {
        #expect(GroupsNoteMarkdown.inlines(text) == [.string(text)], "\(text)")
    }
}

@Test func plainTextIsNeverDropped() {
    let text = "Notes from the circle: pattern 179, alcoves (and 180, window place)."
    #expect(GroupsNoteMarkdown.story(text) == .array([inline([.string(text)])]))
}

@Test func draftsNeedATitleThenABodyThenAWebCover() {
    #expect(NoteDraft(title: "  \n ", cover: "", body: "words").validate() == .failure(.missingTitle))
    #expect(NoteDraft(title: "", cover: "", body: "").validate() == .failure(.missingTitle))
    #expect(NoteDraft(title: "Lantern hours", cover: "", body: " \n\n ").validate() == .failure(.missingBody))
    for cover in ["ftp://example.com/a.jpg", "not a link", "https://", "HTTPS://EXAMPLE.COM/A.JPG", "https://exa mple.com"] {
        #expect(NoteDraft(title: "Lantern hours", cover: cover, body: "words").validate() == .failure(.invalidCover), "\(cover)")
    }
    #expect(NoteDraftIssue.missingTitle.reason == "Add a title")
    #expect(NoteDraft(title: "x", cover: "ftp://a", body: "").issue == .missingBody)
}

@Test func aValidDraftBecomesAnEssayWithItsStory() throws {
    let draft = NoteDraft(title: "  Lantern\nhours ", cover: " https://picsum.photos/id/1040/1600/900 ", body: "Lit **late**.")
    let essay = try draft.validate().get()
    #expect(essay.title == "Lantern hours")
    #expect(essay.cover == URL(string: "https://picsum.photos/id/1040/1600/900"))
    #expect(essay.story == GroupsNoteMarkdown.story("Lit **late**."))
    let bare = try NoteDraft(title: "Bare", cover: "", body: "words").validate().get()
    #expect(bare.cover == nil)
    #expect(NoteDraft().isBlank)
    #expect(!NoteDraft(title: "", cover: "", body: "x").isBlank)
}

@Test func aNotePostMatchesTheFixtureTheShipParses() throws {
    let nest = try #require(noteNest)
    let draft = NoteDraft(
        title: "Lantern hours",
        cover: "https://picsum.photos/id/1040/1600/900",
        body: "The lanterns are lit from **dusk** until the last guest leaves.\nAsk ~sampel-palnet for a key.\n\n## Rooms\n- Front porch\n- Reading room"
    )
    let write = GroupsWrites.note(nest: nest, essay: try draft.validate().get(), author: try me(), sent: noteSent)
    #expect(write.app == "channels")
    #expect(write.mark == "channel-action-2")
    let fixture = try noteFixture("note-post-add.json")
    #expect(write.json.jsonText() == fixture.jsonText())
}

@Test func aNoteWithoutACoverSendsEmptyImage() throws {
    let nest = try #require(noteNest)
    let essay = try NoteDraft(title: "Plain", cover: "", body: "words").validate().get()
    let write = GroupsWrites.note(nest: nest, essay: essay, author: try me(), sent: noteSent)
    guard case let .object(root) = write.json, case let .object(channel) = root["channel"],
          case let .object(action) = channel["action"], case let .object(post) = action["post"],
          case let .object(add) = post["add"]
    else {
        Issue.record("unexpected shape")
        return
    }
    #expect(add["meta"] == .object([
        "title": .string("Plain"), "description": .string(""), "image": .string(""), "cover": .string(""),
    ]))
    #expect(add["kind"] == .string("/diary"))
}

@Test func readingANoteThreadMatchesTheFixture() throws {
    let nest = try #require(noteNest)
    let flag = try #require(noteFlag)
    let post = try #require(PostID(noteID))
    let author = try #require(Ship("~dister-littel-wolfur"))
    let write = GroupsWrites.readThread(nest: nest, group: flag, post: post, author: author)
    #expect(write.app == "activity")
    #expect(write.mark == "activity-action-2")
    let fixture = try noteFixture("note-thread-read.json")
    #expect(write.json.jsonText() == fixture.jsonText())
}

@Test func theChannelSummaryKeepsItsOldestUnreadPost() throws {
    let activity = try GroupsWire.activity(try parsed("""
    {
      "channel/diary/~dister-littel-wolfur/notices": {"count": 3, "notify-count": 0, "notify": false, "recency": 1000,
        "unread": {"id": "\(noteID)", "count": 1}},
      "channel/chat/~dister-littel-wolfur/workshop": {"count": 1, "notify": false, "recency": 1000,
        "unread": {"id": "~nocsyx-lassul/\(olderID)", "time": "\(olderID)", "count": 1, "notify": false}},
      "channel/heap/~dister-littel-wolfur/screens": {"count": 0, "notify": false, "recency": 1000, "unread": null}
    }
    """))
    #expect(activity.channels[try #require(noteNest)]?.oldestUnread == PostID(noteID))
    #expect(activity.channels[try #require(noteNest)]?.unread.count == 3)
    #expect(activity.channels[try #require(chatNest)]?.oldestUnread == PostID(olderID))
    #expect(activity.channels[try #require(heapNest)]?.oldestUnread == nil)
}

@Test func theThreadsScryGivesEachNoteItsUnreads() throws {
    let nest = try #require(noteNest)
    let threads = try GroupsWire.threads(try parsed("""
    {
      "thread/diary/~dister-littel-wolfur/notices/\(noteID)": {"count": 2, "notify-count": 1, "notify": true, "recency": 1000, "unread": null},
      "thread/diary/~dister-littel-wolfur/notices/\(olderID)": {"count": 0, "notify-count": 0, "notify": false, "recency": 900, "unread": null},
      "thread/diary/~dister-littel-wolfur/other/\(newerID)": {"count": 5},
      "thread/diary/~dister-littel-wolfur/notices/not-an-id": {"count": 5}
    }
    """), in: nest)
    let note = try #require(PostID(noteID))
    let older = try #require(PostID(olderID))
    #expect(threads == [note: Unread(count: 2, notify: true), older: Unread.zero])
    #expect(throws: GroupsWireError.unexpectedShape("threads")) {
        try GroupsWire.threads(.array([]), in: nest)
    }
}

@Test func formattingWrapsTheSelectionAndTogglesBack() {
    let bold = NoteFormat.bold.apply(to: "a lit room", selection: 2..<5)
    #expect(bold == NoteEdit(text: "a **lit** room", selection: 4..<7))
    #expect(NoteFormat.bold.apply(to: bold.text, selection: bold.selection) == NoteEdit(text: "a lit room", selection: 2..<5))
    #expect(NoteFormat.italic.apply(to: "ab", selection: 1..<1) == NoteEdit(text: "a**b", selection: 2..<2))
    #expect(NoteFormat.code.apply(to: "run it", selection: 0..<3) == NoteEdit(text: "`run` it", selection: 1..<4))
    #expect(NoteFormat.link.apply(to: "see this", selection: 4..<8) == NoteEdit(text: "see [this](https://)", selection: 19..<19))
    #expect(NoteFormat.link.apply(to: "", selection: 0..<0) == NoteEdit(text: "[](https://)", selection: 1..<1))
}

@Test func lineFormatsPrefixTheCurrentLine() {
    #expect(NoteFormat.heading.apply(to: "one\ntwo", selection: 5..<5) == NoteEdit(text: "one\n## two", selection: 8..<8))
    #expect(NoteFormat.heading.apply(to: "one\n## two", selection: 8..<8) == NoteEdit(text: "one\ntwo", selection: 5..<5))
    #expect(NoteFormat.quote.apply(to: "light", selection: 0..<5) == NoteEdit(text: "> light", selection: 2..<7))
    #expect(NoteFormat.list.apply(to: "a\nb", selection: 3..<3) == NoteEdit(text: "a\n- b", selection: 5..<5))
}

@Test func withoutASelectionFormatsAppend() {
    #expect(NoteFormat.list.apply(to: "intro", selection: nil) == NoteEdit(text: "intro\n- ", selection: 8..<8))
    #expect(NoteFormat.heading.apply(to: "", selection: nil) == NoteEdit(text: "## ", selection: 3..<3))
    #expect(NoteFormat.bold.apply(to: "very", selection: nil) == NoteEdit(text: "very **bold**", selection: 7..<11))
    #expect(NoteFormat.link.apply(to: "", selection: nil) == NoteEdit(text: "[link](https://)", selection: 1..<5))
    #expect(NoteFormat.code.apply(to: "x", selection: nil) == NoteEdit(text: "x\n```\n\n```", selection: 6..<6))
}

@Test func noteMarksPreferNewThenUnreadComments() throws {
    let nest = try #require(noteNest)
    let since = try #require(PostID(noteID))
    var visit = ChannelVisit(nest: nest, newSince: since)
    visit.threads = [try #require(PostID(olderID)): Unread(count: 3, notify: false)]
    #expect(visit.mark(since) == .new)
    #expect(visit.mark(try #require(PostID(newerID))) == .new)
    #expect(visit.mark(try #require(PostID(olderID))) == .comments(3))
    #expect(NoteMark.comments(3).label == "3 new comments")
    #expect(NoteMark.comments(1).label == "1 new comment")
    #expect(NoteMark.new.label == "New")
    #expect(NoteMark.none.label == nil)
    visit.opened.insert(since)
    #expect(visit.mark(since) == .none)
}

private struct LoggedPoke: Equatable, Sendable {
    let app: String
    let mark: String
    let json: JSONValue
}

private actor NotePokes {
    private(set) var pokes: [LoggedPoke] = []
    private(set) var scries: [String] = []
    private var failing: Set<String> = []

    func fail(_ marks: Set<String>) {
        failing = marks
    }

    func record(_ poke: LoggedPoke) throws {
        pokes.append(poke)
        if failing.contains(poke.mark) { throw AeroError.pokeRejected("nack") }
    }

    func scried(_ path: String) {
        scries.append(path)
    }
}

private struct NoteGate: Sendable {
    let stream: AsyncStream<Void>
    let continuation: AsyncStream<Void>.Continuation

    init() {
        (stream, continuation) = AsyncStream<Void>.makeStream()
    }

    func wait() async {
        for await _ in stream { return }
    }

    func release() {
        continuation.finish()
    }
}

private struct NoteAccess: ShipAccess {
    let log: NotePokes
    var gate: NoteGate?
    var pokeStarted: NoteGate?

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse { throw AeroError.closed }
    func fetchJSON(path: ShipPath) async throws -> JSONValue { throw AeroError.closed }
    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription { throw AeroError.closed }
    func unsubscribe(_ subscription: Subscription) async throws {}

    func poke(app: Term, mark: Term, json: JSONValue) async throws {
        pokeStarted?.release()
        if let gate { await gate.wait() }
        try await log.record(LoggedPoke(app: app.value, mark: mark.value, json: json))
    }

    func scry(app: Term, path: ShipPath) async throws -> JSONValue {
        await log.scried("\(app.value)\(path.wire)")
        switch (app.value, path.wire) {
        case ("groups", "/v3/groups"):
            return try parsed(Self.groups)
        case ("activity", "/v6/activity"):
            return try parsed(Self.activity)
        case ("activity", "/v6/activity/threads/~dister-littel-wolfur/tidepool/diary/~dister-littel-wolfur/notices"):
            return try parsed(Self.threads)
        case ("channels", "/v5/diary/~dister-littel-wolfur/notices/posts/newest/50/post"):
            return try parsed(Self.posted)
        default:
            throw AeroError.closed
        }
    }

    static let meta = #"{"title":"Room","description":"","image":"","cover":""}"#

    static let groups = """
    {"~dister-littel-wolfur/tidepool": {
      "meta": \(meta),
      "seats": {"~sampel-palnet": {"roles": [], "joined": 1}},
      "channels": {
        "diary/~dister-littel-wolfur/notices": {"meta": \(meta), "section": "main", "readers": []},
        "chat/~dister-littel-wolfur/workshop": {"meta": \(meta), "section": "main", "readers": []},
        "heap/~dister-littel-wolfur/screens": {"meta": \(meta), "section": "main", "readers": []}
      },
      "sections": {"main": {"meta": \(meta), "order": [
        "diary/~dister-littel-wolfur/notices", "chat/~dister-littel-wolfur/workshop", "heap/~dister-littel-wolfur/screens"
      ]}},
      "section-order": ["main"]
    }}
    """

    static let activity = """
    {
      "group/~dister-littel-wolfur/tidepool": {"count": 9, "notify-count": 0, "notify": false, "recency": 1000, "unread": null},
      "channel/diary/~dister-littel-wolfur/notices": {"count": 5, "notify-count": 0, "notify": false, "recency": 1000,
        "unread": {"id": "\(noteID)", "count": 1}},
      "channel/chat/~dister-littel-wolfur/workshop": {"count": 1, "notify-count": 0, "notify": false, "recency": 1000, "unread": null},
      "channel/heap/~dister-littel-wolfur/screens": {"count": 3, "notify-count": 0, "notify": false, "recency": 1000, "unread": null}
    }
    """

    static let threads = """
    {
      "thread/diary/~dister-littel-wolfur/notices/\(olderID)": {"count": 2, "notify-count": 0, "notify": false, "recency": 900, "unread": null}
    }
    """

    static let posted = """
    {"posts": {"\(newerID)": {
      "seal": {"id": "\(newerID)", "reacts": {}, "replies": null, "meta": {"replyCount": 0, "lastRepliers": [], "lastReply": null}},
      "essay": {"author": "~sampel-palnet", "sent": 1795545600123, "kind": "/diary",
        "content": [{"inline": ["Lit late."]}],
        "meta": {"title": "Lantern hours", "description": "", "image": "", "cover": ""}, "blob": null}
    }}, "newer": null, "older": null, "total": 1, "newest": 1}
    """
}

@MainActor
private func loadedState(_ log: NotePokes) async -> GroupsState {
    let state = GroupsState(client: GroupsClient(NoteAccess(log: log)))
    await state.load()
    return state
}

@MainActor
@Test func markReadPokesNotebooksAndGalleriesToo() async throws {
    let flag = try #require(noteFlag)
    let log = NotePokes()
    let state = await loadedState(log)
    for nest in [try #require(noteNest), try #require(heapNest)] {
        await state.markRead(nest, group: flag)
        #expect(state.phase.home?.activity.channels[nest]?.unread.count == 0)
    }
    #expect(await log.pokes == [
        LoggedPoke(app: "activity", mark: "activity-action-2", json: GroupsWrites.readChannel(nest: try #require(noteNest), group: flag).json),
        LoggedPoke(app: "activity", mark: "activity-action-2", json: GroupsWrites.readChannel(nest: try #require(heapNest), group: flag).json),
    ])
    #expect(state.phase.home?.group(flag)?.unread.count == 1)
}

@MainActor
@Test func enteringANotebookRemembersWhereUnreadBeganAndLoadsCommentCounts() async throws {
    let nest = try #require(noteNest)
    let flag = try #require(noteFlag)
    let log = NotePokes()
    let state = await loadedState(log)
    await state.enter(nest, group: flag)
    let visit = try #require(state.visit)
    #expect(visit.nest == nest)
    #expect(visit.mark(try #require(PostID(noteID))) == .new)
    #expect(visit.mark(try #require(PostID(newerID))) == .new)
    #expect(visit.mark(try #require(PostID(olderID))) == .comments(2))
    #expect(await log.scries.contains("activity/v6/activity/threads/~dister-littel-wolfur/tidepool/diary/~dister-littel-wolfur/notices"))
    #expect(await log.pokes.count == 1)
    await state.enter(nest, group: flag)
    #expect(await log.pokes.count == 1)
    #expect(state.visit?.mark(try #require(PostID(noteID))) == .new)
}

@MainActor
@Test func aLateNotebookReadCannotReplaceTheNextChatVisit() async throws {
    let notebook = try #require(noteNest)
    let chat = try #require(chatNest)
    let flag = try #require(noteFlag)
    let started = NoteGate()
    let gate = NoteGate()
    let access = NoteAccess(log: NotePokes(), gate: gate, pokeStarted: started)
    let state = GroupsState(client: GroupsClient(access))
    await state.load()
    let store = try #require(state.phase.store)
    try #require(store.snapshot.activity.channels[notebook]?.unread.count == 5)
    let first = try #require(PostID(noteID))
    let entry = ActivityEntry(unread: Unread(count: 1, notify: false), recency: nil, oldestUnread: first)
    store.apply([.summary(.channel(chat), entry)], posts: [:])

    let opening = Task { await state.enter(notebook, group: flag) }
    await started.wait()
    state.leave(notebook)
    await state.enter(chat, group: flag)
    gate.release()
    await opening.value
    #expect(state.visit?.nest == chat)
}

@MainActor
@Test func openingANoteReadsItsThreadOnceAndClearsItsMark() async throws {
    let nest = try #require(noteNest)
    let flag = try #require(noteFlag)
    let older = try #require(PostID(olderID))
    let author = try #require(Ship("~dister-littel-wolfur"))
    let log = NotePokes()
    let state = await loadedState(log)
    await state.markThreadRead(nest, group: flag, post: older, author: author)
    let read = GroupsWrites.readThread(nest: nest, group: flag, post: older, author: author)
    #expect(await log.pokes == [LoggedPoke(app: "activity", mark: "activity-action-2", json: read.json)])
    #expect(state.visit?.mark(older) == NoteMark.none)
    #expect(state.phase.home?.activity.channels[nest]?.unread.count == 5)
    await state.markThreadRead(nest, group: flag, post: older, author: author)
    #expect(await log.pokes.count == 1)
}

@MainActor
@Test func aThreadReadLowersTheChannelAndGroupByItsCount() async throws {
    let nest = try #require(noteNest)
    let flag = try #require(noteFlag)
    let older = try #require(PostID(olderID))
    let log = NotePokes()
    let state = await loadedState(log)
    await state.markThreadRead(nest, group: flag, post: try #require(PostID(noteID)), author: try me())
    await state.loadThreads(nest, group: flag)
    #expect(state.visit?.mark(older) == .comments(2))
    await state.markThreadRead(nest, group: flag, post: older, author: try me())
    #expect(state.visit?.mark(older) == NoteMark.none)
    #expect(state.phase.home?.activity.channels[nest]?.unread.count == 3)
    #expect(state.phase.home?.group(flag)?.unread.count == 7)
}

@MainActor
@Test func leavingANotebookEndsItsVisit() async throws {
    let nest = try #require(noteNest)
    let flag = try #require(noteFlag)
    let note = try #require(PostID(noteID))
    let log = NotePokes()
    let state = await loadedState(log)
    await state.enter(nest, group: flag)
    #expect(state.visit?.mark(note) == .new)
    state.leave(try #require(chatNest))
    #expect(state.visit?.nest == nest)
    state.leave(nest)
    #expect(state.visit == nil)
    await state.enter(nest, group: flag)
    #expect(state.visit?.mark(note) == NoteMark.none)
    #expect(await log.pokes.count == 1)
}

@MainActor
@Test func knownReadThreadsSendNothing() async throws {
    let nest = try #require(noteNest)
    let flag = try #require(noteFlag)
    let log = NotePokes()
    let state = await loadedState(log)
    await state.enter(nest, group: flag)
    let before = await log.pokes.count
    let quiet = try #require(PostID(noteID))
    await state.markThreadRead(nest, group: flag, post: quiet, author: try me())
    #expect(await log.pokes.count == before)
    #expect(state.visit?.mark(quiet) == NoteMark.none)
}

@MainActor
@Test func chatThreadsWithUnknownCountsAreReadOnOpen() async throws {
    let nest = try #require(chatNest)
    let flag = try #require(noteFlag)
    let post = try #require(PostID(noteID))
    let log = NotePokes()
    let state = await loadedState(log)
    await state.enter(nest, group: flag)
    await state.markThreadRead(nest, group: flag, post: post, author: try me())
    let read = GroupsWrites.readThread(nest: nest, group: flag, post: post, author: try me())
    #expect(await log.pokes.last == LoggedPoke(app: "activity", mark: "activity-action-2", json: read.json))
    #expect(!(await log.scries.contains { $0.contains("/threads/") }))
}

@MainActor
@Test func threadReadsFallBackAcrossReadMarksAndFailQuietly() async throws {
    let nest = try #require(noteNest)
    let flag = try #require(noteFlag)
    let older = try #require(PostID(olderID))
    let log = NotePokes()
    await log.fail(["activity-action-2", "activity-action-1"])
    let state = await loadedState(log)
    await state.loadThreads(nest, group: flag)
    await state.markThreadRead(nest, group: flag, post: older, author: try me())
    #expect(await log.pokes.map(\.mark) == ["activity-action-2", "activity-action-1"])
    #expect(state.visit?.mark(older) == .comments(2))
    await log.fail(["activity-action-2"])
    await state.markThreadRead(nest, group: flag, post: older, author: try me())
    #expect(await log.pokes.map(\.mark) == ["activity-action-2", "activity-action-1", "activity-action-2", "activity-action-1"])
    #expect(state.visit?.mark(older) == NoteMark.none)
    await state.markThreadRead(try chatNestValue(), group: flag, post: older, author: try me())
    #expect(await log.pokes.last?.mark == "activity-action-1")
}

private func chatNestValue() throws -> ChannelNest {
    try #require(chatNest)
}

@MainActor
private func desk(_ log: NotePokes, gate: NoteGate? = nil, announced: @escaping @MainActor (String) -> Void = { _ in })
    -> (GroupsNoteDesk, GroupsThreads) {
    let client = GroupsClient(NoteAccess(log: log, gate: gate))
    let threads = GroupsThreads(client: client, me: Ship("~sampel-palnet"))
    let desk = GroupsNoteDesk(
        client: client,
        me: Ship("~sampel-palnet"),
        clock: { noteSent },
        landed: { nest in await threads.refresh(nest) },
        announce: announced
    )
    return (desk, threads)
}

@MainActor
@Test func postingANoteDismissesRefreshesAndAnnounces() async throws {
    let nest = try #require(noteNest)
    let log = NotePokes()
    let spoken = Spoken()
    let (notes, threads) = desk(log) { spoken.lines.append($0) }
    notes.open(nest, title: "Notices")
    let draft = NoteDraft(title: "Lantern hours", cover: "", body: "Lit late.")
    notes.setDraft(draft, for: nest)
    #expect(notes.presented == NoteSheet(nest: nest, title: "Notices"))
    await notes.post(nest)
    let write = GroupsWrites.note(nest: nest, essay: try draft.validate().get(), author: try me(), sent: noteSent)
    #expect(await log.pokes == [LoggedPoke(app: write.app, mark: write.mark, json: write.json)])
    #expect(notes.presented == nil)
    #expect(notes.draft(nest).isBlank)
    #expect(notes.phase(nest) == .editing)
    #expect(spoken.lines == ["Note posted"])
    #expect(threads.channel(nest)?.value?.posts.first?.title == "Lantern hours")
}

@MainActor
@Test func aFailedNoteKeepsTheDraftAndRetries() async throws {
    let nest = try #require(noteNest)
    let log = NotePokes()
    await log.fail(["channel-action-2"])
    let (notes, threads) = desk(log)
    notes.open(nest, title: "Notices")
    let draft = NoteDraft(title: "Lantern hours", cover: "https://example.com/c.jpg", body: "Lit late.")
    notes.setDraft(draft, for: nest)
    await notes.post(nest)
    #expect(notes.phase(nest) == .failed)
    #expect(notes.draft(nest) == draft)
    #expect(notes.presented?.nest == nest)
    #expect(threads.channel(nest) == nil)
    await log.fail([])
    await notes.post(nest)
    #expect(await log.pokes.count == 2)
    #expect(notes.presented == nil)
    #expect(notes.phase(nest) == .editing)
}

@MainActor
@Test func anInvalidDraftCannotPostAndSaysWhy() async throws {
    let nest = try #require(noteNest)
    let log = NotePokes()
    let (notes, _) = desk(log)
    notes.open(nest, title: "Notices")
    notes.setDraft(NoteDraft(title: "", cover: "", body: "words"), for: nest)
    #expect(notes.draft(nest).issue == .missingTitle)
    await notes.post(nest)
    #expect(await log.pokes.isEmpty)
    #expect(notes.phase(nest) == .editing)
    #expect(notes.presented?.nest == nest)
}

@MainActor
@Test func postingLocksTheEditorUntilTheShipAnswers() async throws {
    let nest = try #require(noteNest)
    let log = NotePokes()
    let gate = NoteGate()
    let (notes, _) = desk(log, gate: gate)
    notes.open(nest, title: "Notices")
    notes.setDraft(NoteDraft(title: "Lantern hours", cover: "", body: "Lit late."), for: nest)
    let posting = Task { await notes.post(nest) }
    for _ in 0..<10_000 where notes.phase(nest) != .posting { await Task.yield() }
    #expect(notes.phase(nest) == .posting)
    await notes.post(nest)
    notes.close()
    notes.discard(nest)
    #expect(notes.presented?.nest == nest)
    #expect(!notes.draft(nest).isBlank)
    gate.release()
    await posting.value
    #expect(await log.pokes.count == 1)
    #expect(notes.presented == nil)
}

@MainActor
@Test func closingKeepsTheDraftAndDiscardingDropsIt() throws {
    let nest = try #require(noteNest)
    let (notes, _) = desk(NotePokes())
    let draft = NoteDraft(title: "Half", cover: "", body: "")
    notes.open(nest, title: "Notices")
    notes.setDraft(draft, for: nest)
    notes.close()
    #expect(notes.presented == nil)
    #expect(notes.draft(nest) == draft)
    notes.open(nest, title: "Notices")
    notes.discard(nest)
    #expect(notes.presented == nil)
    #expect(notes.draft(nest).isBlank)
}

private extension JSONValue {
    var isInline: Bool {
        if case let .object(fields) = self { return fields["inline"] != nil }
        return false
    }
}

@MainActor
private final class Spoken {
    var lines: [String] = []
}
