import AeroKit
import Foundation
import Testing
@testable import Aero

private func chan(_ nest: String, _ location: String) -> JSONValue {
    .object(["chan": .object(["nest": .string(nest), "where": .string(location)])])
}

private func post(_ raw: String) throws -> PostID {
    try #require(PostID(raw))
}

private func nest(_ raw: String) throws -> ChannelNest {
    try #require(ChannelNest(raw))
}

@Test func aChatCiteParsesToAPost() throws {
    let cite = GroupsCite.parse(chan("chat/~zod/porch", "/msg/170141184508151640521238865797726601216"))
    #expect(cite == .post(nest: try nest("chat/~zod/porch"), post: try post("170141184508151640521238865797726601216"), reply: nil))
}

@Test func aChatCiteWithAReplyKeepsBothIDs() throws {
    let cite = GroupsCite.parse(chan("chat/~zod/porch", "/msg/1000/2000"))
    #expect(cite == .post(nest: try nest("chat/~zod/porch"), post: try post("1000"), reply: try post("2000")))
}

@Test func noteAndCurioCitesParse() throws {
    #expect(GroupsCite.parse(chan("diary/~zod/notes", "/note/42")) == .post(nest: try nest("diary/~zod/notes"), post: try post("42"), reply: nil))
    #expect(GroupsCite.parse(chan("heap/~zod/links", "/curio/43")) == .post(nest: try nest("heap/~zod/links"), post: try post("43"), reply: nil))
}

@Test func dottedIDsAreAcceptedLeniently() throws {
    let cite = GroupsCite.parse(chan("chat/~zod/porch", "/msg/170.141.184.508.151.640.521.238.865.797.726.601.216"))
    #expect(cite == .post(nest: try nest("chat/~zod/porch"), post: try post("170141184508151640521238865797726601216"), reply: nil))
}

@Test func aBadIDBecomesOther() {
    #expect(GroupsCite.parse(chan("chat/~zod/porch", "/msg/abc")) == .other("chat/~zod/porch"))
    #expect(GroupsCite.parse(chan("chat/~zod/porch", "/msg/012")) == .other("chat/~zod/porch"))
    #expect(GroupsCite.parse(chan("chat/~zod/porch", "/msg")) == .other("chat/~zod/porch"))
    #expect(GroupsCite.parse(chan("chat/~zod/porch", "/song/12")) == .other("chat/~zod/porch"))
}

@Test func groupDeskAndBaitCitesParse() throws {
    #expect(GroupsCite.parse(.object(["group": .string("~zod/tidepool")])) == .group(try #require(GroupFlag("~zod/tidepool"))))
    #expect(GroupsCite.parse(.object(["desk": .object(["flag": .string("~zod/landscape"), "where": .string("/apps/docs")])]))
        == .desk(flag: "~zod/landscape", path: "/apps/docs"))
    let bait: JSONValue = .object(["bait": .object([
        "group": .string("~zod/old"),
        "graph": .string("~zod/chat-123"),
        "where": .string("/1/2"),
    ])])
    #expect(GroupsCite.parse(bait) == .other("~zod/chat-123"))
    #expect(GroupsCite.parse(.object(["mystery": .null])) == .other("mystery"))
}

@Test func aQuoteAfterTextCanBeOpenedAndRetriedFromTheMessage() throws {
    let first = Cite.post(nest: try nest("chat/~zod/porch"), post: try post("1"), reply: nil)
    let later = Cite.post(nest: try nest("chat/~zod/porch"), post: try post("2"), reply: nil)
    let group = Cite.group(try #require(GroupFlag("~zod/tidepool")))
    let verses: [Verse] = [.block(.cite(first)), .inline([.text("see also")]), .block(.cite(group)), .block(.cite(later))]
    #expect(QuoteAction.all(verses) { _ in .loading } == [.open(later)])
    #expect(QuoteAction.all(verses) { _ in .failed } == [.open(later), .retry(later)])
    #expect(QuoteAction.all([.block(.cite(first))]) { _ in .failed }.isEmpty)
}

@Test func aStoryCiteBlockParsesThroughTheWire() throws {
    let verse = GroupsPostsWire.verse(.object(["block": .object(["cite": chan("chat/~zod/porch", "/msg/1")])]))
    #expect(verse == .block(.cite(.post(nest: try nest("chat/~zod/porch"), post: try post("1"), reply: nil))))
}

@Test func snippetsFlattenAndLabelBlocks() throws {
    let verses: [Verse] = [
        .block(.cite(.other("x"))),
        .inline([.text("hello "), .bold([.text("world")]), .lineBreak, .mention(try #require(Ship("~zod")))]),
        .block(.image(src: nil, width: 1, height: 1, alt: "harbour")),
        .block(.code(code: "let x = 1", language: "swift")),
        .block(.rule),
    ]
    #expect(QuotedPost.snippet(verses) == "Quote hello world ~zod Image Code")
}

@Test func snippetsSpaceLineAndBlockBoundaries() {
    let verses: [Verse] = [
        .inline([.text("A room should have light on two sides."), .lineBreak, .text("so the detail column")]),
        .inline([.blockquote([.text("quoted")]), .text("after\nnext")]),
        .inline([.text("last")]),
    ]
    #expect(QuotedPost.snippet(verses) == "A room should have light on two sides. so the detail column quoted after next last")
}

@Test func snippetsAreCapped() {
    let long = String(repeating: "lantern ", count: 60)
    let snippet = QuotedPost.snippet([.inline([.text(long)])])
    #expect(snippet.count == QuotedPost.snippetLimit)
    #expect(snippet.hasSuffix("…"))
    #expect(snippet.hasPrefix("lantern lantern"))
}

private final class QuoteGate: Sendable {
    let stream: AsyncStream<Void>
    let continuation: AsyncStream<Void>.Continuation

    init() {
        (stream, continuation) = AsyncStream<Void>.makeStream()
    }

    func wait() async {
        for await _ in stream { return }
    }

    func open() {
        continuation.finish()
    }
}

private actor QuoteLog {
    private(set) var paths: [String] = []
    private var failures = 0

    init(failures: Int = 0) {
        self.failures = failures
    }

    func add(_ path: String) -> Bool {
        paths.append(path)
        guard failures > 0 else { return false }
        failures -= 1
        return true
    }
}

private struct QuoteAccess: ShipAccess {
    let log: QuoteLog
    var gate: QuoteGate?
    let posts: [String: JSONValue]

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse { throw AeroError.closed }
    func fetchJSON(path: ShipPath) async throws -> JSONValue { throw AeroError.closed }
    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription { throw AeroError.closed }
    func unsubscribe(_ subscription: Subscription) async throws {}

    func scry(app: Term, path: ShipPath) async throws -> JSONValue {
        let wire = "\(app.value)\(path.wire)"
        let fail = await log.add(wire)
        if let gate { await gate.wait() }
        if fail { throw AeroError.http(status: 500, body: "") }
        guard let found = posts[wire] else { throw AeroError.http(status: 404, body: "") }
        return found
    }
}

private let porch = "chat/~dister-littel-wolfur/porch"

private let parentLine = GroupsThreadFixture.Line(
    minutes: 60,
    author: GroupsThreadFixture.nocsyx,
    content: [GroupsThreadFixture.text("the lamp is lit")],
    replies: [GroupsThreadFixture.Line(minutes: 50, author: GroupsThreadFixture.hastuc, content: [GroupsThreadFixture.text("so it is")])]
)

private func parentID() throws -> PostID {
    try #require(PostID(GroupsThreadFixture.id(parentLine)))
}

private func replyID() throws -> PostID {
    try #require(PostID(GroupsThreadFixture.id(parentLine.replies[0])))
}

private func served() throws -> [String: JSONValue] {
    ["channels/v5/\(porch)/posts/post/\(try parentID().dotted)": GroupsThreadFixture.post(parentLine, kind: "/chat", withReplies: true)]
}

@MainActor
private func waitForState(_ quotes: GroupsQuotes, _ cite: Cite) async {
    while quotes.state(cite) == nil { await Task.yield() }
}

@MainActor
@Test func aQuoteGoesFromLoadingToLoaded() async throws {
    let gate = QuoteGate()
    let quotes = GroupsQuotes(
        client: GroupsClient(QuoteAccess(log: QuoteLog(), gate: gate, posts: try served())),
        title: { _ in "Front Porch" }
    )
    let cite = Cite.post(nest: try nest(porch), post: try parentID(), reply: nil)
    let running = Task { await quotes.load(cite) }
    await waitForState(quotes, cite)
    #expect(quotes.state(cite) == .loading)
    gate.open()
    await running.value
    guard case let .loaded(quoted)? = quotes.state(cite) else {
        Issue.record("expected a loaded quote")
        return
    }
    #expect(quoted.author.ship.name == "~nocsyx-lassul")
    #expect(quoted.snippet() == "the lamp is lit")
    #expect(quoted.channel == "Front Porch")
    #expect(quoted.replyMissing == false)
}

@MainActor
@Test func aMissingPostIsMissing() async throws {
    let quotes = GroupsQuotes(client: GroupsClient(QuoteAccess(log: QuoteLog(), posts: [:])))
    let cite = Cite.post(nest: try nest(porch), post: try post("1000"), reply: nil)
    await quotes.load(cite)
    #expect(quotes.state(cite) == .missing)
}

@MainActor
@Test func aFailedQuoteRetriesToLoaded() async throws {
    let log = QuoteLog(failures: 1)
    let quotes = GroupsQuotes(client: GroupsClient(QuoteAccess(log: log, posts: try served())))
    let cite = Cite.post(nest: try nest(porch), post: try parentID(), reply: nil)
    await quotes.load(cite)
    #expect(quotes.state(cite) == .failed)
    await quotes.load(cite)
    #expect(await log.paths.count == 1)
    await quotes.retry(cite)
    #expect(quotes.state(cite)?.quoted?.snippet() == "the lamp is lit")
    #expect(await log.paths.count == 2)
}

@MainActor
@Test func duplicateCitesFetchOnce() async throws {
    let gate = QuoteGate()
    let log = QuoteLog()
    let quotes = GroupsQuotes(client: GroupsClient(QuoteAccess(log: log, gate: gate, posts: try served())))
    let cite = Cite.post(nest: try nest(porch), post: try parentID(), reply: nil)
    let first = Task { await quotes.load(cite) }
    let second = Task { await quotes.load(cite) }
    await waitForState(quotes, cite)
    gate.open()
    await first.value
    await second.value
    await quotes.load(cite)
    #expect(await log.paths.count == 1)
    #expect(quotes.state(cite)?.quoted != nil)
}

@MainActor
@Test func aReplyQuoteFindsTheReplyInItsParent() async throws {
    let quotes = GroupsQuotes(client: GroupsClient(QuoteAccess(log: QuoteLog(), posts: try served())))
    let cite = Cite.post(nest: try nest(porch), post: try parentID(), reply: try replyID())
    await quotes.load(cite)
    let quoted = try #require(quotes.state(cite)?.quoted)
    #expect(quoted.author.ship.name == "~hastuc-dibtux")
    #expect(quoted.snippet() == "so it is")
    #expect(quoted.replyMissing == false)

    let lost = Cite.post(nest: try nest(porch), post: try parentID(), reply: try post("7"))
    await quotes.load(lost)
    let parent = try #require(quotes.state(lost)?.quoted)
    #expect(parent.snippet() == "the lamp is lit")
    #expect(parent.replyMissing)
}

@Test func aQuotePostWriteMatchesTheShipShape() throws {
    let sent = Date(timeIntervalSince1970: 1_700_000_000)
    let me = try #require(Ship("~zod"))
    let cite = Cite.post(nest: try nest("chat/~zod/porch"), post: try post("170.141.184.508"), reply: nil)
    let write = try #require(GroupsWrites.quote(nest: try nest("chat/~zod/porch"), cite: cite, text: "my reply", author: me, sent: sent))
    #expect(write.app == "channels")
    #expect(write.mark == GroupsWrites.channelMark)
    #expect(write.json == .object(["channel": .object([
        "nest": .string("chat/~zod/porch"),
        "action": .object(["post": .object(["add": .object([
            "content": .array([
                .object(["block": .object(["cite": .object(["chan": .object([
                    "nest": .string("chat/~zod/porch"),
                    "where": .string("/msg/170141184508"),
                ])])])]),
                .object(["inline": .array([.string("my reply")])]),
            ]),
            "author": .string("~zod"),
            "sent": .int(1_700_000_000_000),
            "kind": .string("/chat"),
            "meta": .null,
            "blob": .null,
        ])])]),
    ])]))
    #expect(GroupsWrites.quote(nest: try nest("chat/~zod/porch"), cite: .other("x"), text: "hi", author: me, sent: sent) == nil)
}

@Test func citeJSONRoundTrips() throws {
    let reply = Cite.post(nest: try nest("diary/~zod/notes"), post: try post("12"), reply: try post("34"))
    #expect(GroupsCite.json(reply) == chan("diary/~zod/notes", "/note/12/34"))
    #expect(GroupsCite.json(reply).map(GroupsCite.parse) == reply)
}

@Test func tappingASameGroupQuoteOpensItsReplies() async throws {
    let home = try await GroupsClient(GroupsStageAccess(scene: .group)).home()
    var selection = GroupsSelection()
    selection.open(GroupFlag(GroupsFixture.tidepool))
    selection.select(ChannelNest(GroupsFixture.workshop))
    let target = Cite.post(nest: try nest(GroupsThreadFixture.notices), post: try post("1000"), reply: try post("2000"))
    guard case let .open(next) = QuoteRoute.tap(target, selection: selection, home: home) else {
        Issue.record("expected the quote to open in place")
        return
    }
    #expect(next.group == GroupFlag(GroupsFixture.tidepool))
    #expect(next.channel == ChannelNest(GroupsThreadFixture.notices))
    #expect(next.thread == PostID("1000"))
}

@Test func tappingAnotherGroupsQuoteOpensTheWeb() async throws {
    let home = try await GroupsClient(GroupsStageAccess(scene: .group)).home()
    var selection = GroupsSelection()
    selection.open(GroupFlag(GroupsFixture.tidepool))
    let elsewhere = Cite.post(nest: try nest("chat/~nocsyx-lassul/keepers"), post: try post("1000"), reply: nil)
    #expect(QuoteRoute.tap(elsewhere, selection: selection, home: home) == .web)
    #expect(QuoteRoute.tap(elsewhere, selection: GroupsSelection(), home: home) == .web)
}
