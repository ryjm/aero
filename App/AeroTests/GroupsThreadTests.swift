import AeroKit
import Foundation
import Testing
@testable import Aero

private func threadFixture(_ name: String) throws -> JSONValue {
    let data = try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures/Groups/\(name)"))
    return try JSONValue.parse(data)
}

private func utc() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
    calendar.locale = Locale(identifier: "en_US_POSIX")
    return calendar
}

private let threadNow = Date(timeIntervalSince1970: 1_795_545_600)

private func message(_ ship: String, _ seconds: TimeInterval, id: Int) throws -> Message {
    Message(
        id: try #require(PostID(String(id))),
        author: Author(ship: try #require(Ship(ship))),
        sent: threadNow.addingTimeInterval(seconds),
        content: [.inline([.text("hi")])],
        reactions: []
    )
}

private actor ScryLog {
    private(set) var paths: [String] = []

    func add(_ path: String) {
        paths.append(path)
    }
}

private struct RecordingAccess: ShipAccess {
    let log: ScryLog
    let answer: @Sendable (String) throws -> JSONValue

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse { throw AeroError.closed }
    func fetchJSON(path: ShipPath) async throws -> JSONValue { throw AeroError.closed }
    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription { throw AeroError.closed }
    func unsubscribe(_ subscription: Subscription) async throws {}

    func scry(app: Term, path: ShipPath) async throws -> JSONValue {
        let wire = "\(app.value)\(path.wire)"
        await log.add(wire)
        return try answer(wire)
    }
}

@Test func postIDsPrintAsDottedUD() throws {
    let long = try #require(PostID("170141184508151640521238865797726601216"))
    #expect(long.dotted == "170.141.184.508.151.640.521.238.865.797.726.601.216")
    #expect(try #require(PostID("1")).dotted == "1")
    #expect(try #require(PostID("999")).dotted == "999")
    #expect(try #require(PostID("1000")).dotted == "1.000")
    #expect(try #require(PostID("12345678")).dotted == "12.345.678")
    #expect(PostID(long.dotted) == long)
}

@Test func theCapturedNewestPageParses() throws {
    let page = try GroupsPostsWire.page(try threadFixture("posts-master-newest.json"))
    #expect(page.total == 1)
    #expect(page.older == nil)
    #expect(page.newer == nil)
    #expect(page.deleted.isEmpty)
    #expect(page.skipped == 0)
    let post = try #require(page.posts.first)
    #expect(page.posts.count == 1)
    #expect(post.id.digits == "170141184508151640521238865797726601216")
    #expect(post.author.ship.name == "~master-littel-wolfur")
    #expect(post.author.bot == false)
    #expect(post.kind == .chat)
    #expect(post.content == [.inline([.text("yo ")])])
    #expect(abs(post.sent.timeIntervalSince1970 - 1_788_904_992.206) < 0.001)
    #expect(post.reactions.isEmpty)
    #expect(post.replies == .empty)
    #expect(post.title == nil)
    #expect(post.cover == nil)
}

@Test func theCapturedSinglePostParsesWithItsEmptyReplies() throws {
    let post = try GroupsPostsWire.single(try threadFixture("post-master-single.json"))
    #expect(post.id.dotted == "170.141.184.508.151.640.521.238.865.797.726.601.216")
    #expect(post.thread.isEmpty)
    #expect(post.replies.count == 0)
    #expect(Story.plain(post.content) == "yo")
}

@Test func theRichPageKeepsLivePostsSkipsDeletedAndMalformedOnes() throws {
    let page = try GroupsPostsWire.page(try threadFixture("posts-rich.json"))
    #expect(page.posts.map { String($0.id.digits.suffix(3)) } == ["101", "102", "104", "106"])
    #expect(page.deleted.count == 1)
    #expect(page.skipped == 1)
    #expect(page.total == 6)
    #expect(page.older?.dotted == "170.141.184.508.000.000.000.000.000.000.000.000.100")
    #expect(throws: GroupsWireError.self) { try GroupsPostsWire.page(.array([])) }
}

@Test func everyInlineKindParses() throws {
    let page = try GroupsPostsWire.page(try threadFixture("posts-rich.json"))
    let post = try #require(page.posts.first)
    let nec = try #require(Ship("~nec"))
    #expect(post.content == [.inline([
        .text("plain "),
        .bold([.text("bold "), .italic([.text("both")])]),
        .italic([.text("italic")]),
        .strike([.text("gone")]),
        .mention(nec),
        .role("admin"),
        .role(nil),
        .lineBreak,
        .code("let x = 1"),
        .code("y"),
        .blockquote([.text("quoted")]),
        .blockReference(index: 0, text: "file.txt"),
        .tag("lantern"),
        .link(href: "https://example.com/a", content: "example"),
        .task(checked: true, content: [.text("done")]),
        .unsupported("sparkle"),
    ])])
}

@Test func everyBlockKindParsesAndUnknownOnesBecomeUnsupported() throws {
    let page = try GroupsPostsWire.page(try threadFixture("posts-rich.json"))
    let post = page.posts[1]
    let nested = Listing.list(style: .unordered, items: [.item([.text("nested")])], contents: [.text("sub")])
    let cite = Cite.post(nest: try #require(ChannelNest("chat/~zod/porch")), post: try #require(PostID("1")), reply: nil)
    #expect(post.content == [
        .block(.image(src: URL(string: "https://example.com/i.png"), width: 800, height: 600, alt: "harbour")),
        .block(.cite(cite)),
        .block(.listing(.list(style: .ordered, items: [.item([.text("one")]), nested], contents: []))),
        .block(.listing(.item([.text("lone item")]))),
        .block(.header(level: 3, content: [.text("Heading")])),
        .block(.rule),
        .block(.code(code: "fn main() {}", language: "rust")),
        .block(.link(LinkPreview(
            url: URL(string: "https://example.com/page"),
            raw: "https://example.com/page",
            title: "Example",
            description: "An example page",
            site: "Example Site"
        ))),
        .block(.unsupported("poll")),
        .block(.unsupported("shelf")),
    ])
}

@Test func listingsFlattenToIndentedRows() {
    let listing = Listing.list(style: .ordered, items: [
        .item([.text("one")]),
        .list(style: .unordered, items: [.item([.text("nested")])], contents: [.text("sub")]),
    ], contents: [])
    #expect(listing.rows == [
        ListRow(depth: 0, marker: "1.", content: [.text("one")]),
        ListRow(depth: 0, marker: "2.", content: [.text("sub")]),
        ListRow(depth: 1, marker: "•", content: [.text("nested")]),
    ])
}

@Test func repliesParseFromTheMapAndTheTupleForms() throws {
    let page = try GroupsPostsWire.page(try threadFixture("posts-rich.json"))
    let mapped = page.posts[0]
    func idSuffix(_ reply: Reply) -> String {
        let suffix: Substring = reply.id.digits.suffix(3)
        return String(suffix)
    }
    let replyIDs = mapped.thread.map(idSuffix)
    let first = mapped.thread.first
    let content: [Verse] = [.inline([.text("first")])]
    let reactions = first?.message.reactions.map(\.emoji)
    #expect(replyIDs == ["201", "202"])
    #expect(first?.message.author.ship.name == "~zod")
    #expect(first?.message.content == content)
    #expect(first?.parent == mapped.id)
    #expect(reactions == ["❤️"])
    #expect(mapped.replies.count == 2)
    let lastRepliers = mapped.replies.lastRepliers.map { GroupsNames().name($0) }
    #expect(lastRepliers == ["~nec", "Zod"])
    #expect(mapped.replies.lastReply == Date(timeIntervalSince1970: 1_795_545_000))
    let tupled = page.posts[1]
    let tupleIDs = tupled.thread.map(idSuffix)
    let messages: [String] = tupled.thread.map { Story.plain($0.message.content) }
    #expect(tupleIDs == ["301", "302"])
    #expect(messages == ["tuple one", "tuple two"])
    #expect(page.posts[2].thread.isEmpty)
}

@Test func botAuthorsKeepTheirNickname() throws {
    let page = try GroupsPostsWire.page(try threadFixture("posts-rich.json"))
    let bot = page.posts[1].author
    #expect(bot.bot)
    #expect(bot.ship.name == "~dister-littel-wolfur")
    #expect(GroupsNames().name(bot) == "Lamplighter")
    #expect(GroupsNames(showNicknames: false).name(bot) == "~dister-littel-wolfur")
    #expect(bot.avatar == URL(string: "https://example.com/lamp.png"))
    #expect(GroupsNames().name(page.posts[0].author) == "~zod")
}

@Test func notesKeepTheirTitleCoverAndKind() throws {
    let page = try GroupsPostsWire.page(try threadFixture("posts-rich.json"))
    let note = page.posts[2]
    #expect(note.kind == .diary)
    #expect(note.title == "A note")
    #expect(note.cover == URL(string: "https://example.com/cover.png"))
    #expect(Story.firstParagraph(note.content) == "First paragraph.")
    #expect(page.posts[3].kind == .heap)
}

@Test func reactionsGroupByEmojiAcrossShortcodesAndAnyForm() throws {
    let page = try GroupsPostsWire.page(try threadFixture("posts-rich.json"))
    let reactions = page.posts[0].reactions
    #expect(reactions.map(\.emoji) == ["👍", ":octopus:", "🔥"])
    #expect(reactions.map(\.count) == [2, 1, 1])
    #expect(reactions.map(\.isShortcode) == [false, true, false])
    #expect(reactions.first?.ships.map(\.name) == ["~nec", "~zod"])
    let hearts = page.posts[3].reactions
    #expect(hearts.map(\.emoji) == ["❤️", "😂"])
    #expect(hearts.map(\.count) == [2, 1])
}

@Test func commonShortcodesMapToEmoji() {
    let expected = [":+1:": "👍", ":heart:": "❤️", ":joy:": "😂", ":fire:": "🔥", ":pray:": "🙏", ":eyes:": "👀", ":tada:": "🎉", ":100:": "💯"]
    for (code, emoji) in expected {
        #expect(Reaction.display(code).text == emoji)
        #expect(Reaction.display(code).shortcode == false)
    }
    #expect(Reaction.display(":octopus:").text == ":octopus:")
    #expect(Reaction.display(":octopus:").shortcode)
    #expect(Reaction.display("🐙").text == "🐙")
    #expect(Reaction.display("🐙").shortcode == false)
}

@Test func replySummariesReadAsCountAndLastReply() {
    let now = threadNow
    #expect(ReplySummary(count: 3, lastRepliers: [], lastReply: now.addingTimeInterval(-2 * 3600)).caption(now: now) == "3 replies, last 2h ago")
    #expect(ReplySummary(count: 1, lastRepliers: [], lastReply: now.addingTimeInterval(-30)).caption(now: now) == "1 reply, last just now")
    #expect(ReplySummary(count: 2, lastRepliers: [], lastReply: now.addingTimeInterval(-30 * 3600)).caption(now: now) == "2 replies, last yesterday")
    #expect(ReplySummary(count: 4, lastRepliers: [], lastReply: nil).caption(now: now) == "4 replies")
}

@Test func postsFromOneAuthorWithinFiveMinutesShareARun() throws {
    let messages = [
        try message("~zod", -3_600, id: 1),
        try message("~zod", -3_360, id: 2),
        try message("~zod", -2_940, id: 3),
        try message("~nec", -2_900, id: 4),
        try message("~zod", -2_880, id: 5),
    ]
    let items = ThreadLayout.items(messages, now: threadNow, calendar: utc())
    let runs: [[String]] = items.compactMap { item in
        guard case let .run(run) = item else { return nil }
        return run.messages.map(\.id.digits)
    }
    #expect(runs == [["1", "2"], ["3"], ["4"], ["5"]])
    guard case let .day(day)? = items.first else {
        Issue.record("A thread starts with its day")
        return
    }
    #expect(day.key == "2026-11-24")
    #expect(day.label == "Today")
}

@Test func aNewDayBreaksARunAndAddsADivider() throws {
    let midnight = Date(timeIntervalSince1970: 1_795_478_400)
    let messages = [
        try message("~zod", midnight.timeIntervalSince(threadNow) - 60, id: 1),
        try message("~zod", midnight.timeIntervalSince(threadNow) + 60, id: 2),
    ]
    let items = ThreadLayout.items(messages, now: threadNow, calendar: utc())
    #expect(items.map(\.id) == ["day-2026-11-23", "run-1", "day-2026-11-24", "run-2"])
}

@Test func dayDividersSayTodayYesterdayWeekdayOrDate() {
    let calendar = utc()
    let hour: TimeInterval = 3_600
    #expect(ThreadLayout.dayLabel(threadNow.addingTimeInterval(-8 * hour), now: threadNow, calendar: calendar) == "Today")
    #expect(ThreadLayout.dayLabel(threadNow.addingTimeInterval(-24 * hour), now: threadNow, calendar: calendar) == "Yesterday")
    #expect(ThreadLayout.dayLabel(threadNow.addingTimeInterval(-72 * hour), now: threadNow, calendar: calendar) == "Saturday")
    let older = ThreadLayout.dayLabel(threadNow.addingTimeInterval(-14 * 24 * hour), now: threadNow, calendar: calendar)
    #expect(older.contains("Nov"))
    #expect(older.contains("10"))
    #expect(!older.contains("2026"))
    let lastYear = ThreadLayout.dayLabel(threadNow.addingTimeInterval(-379 * 24 * hour), now: threadNow, calendar: calendar)
    #expect(lastYear.contains("2025"))
    #expect(ThreadLayout.dayKey(threadNow, calendar: calendar) == "2026-11-24")
}

@Test func quotesAndUnsupportedInlinesSplitOutOfFlowingText() {
    let segments = InlineSegment.split([
        .text("a"),
        .lineBreak,
        .blockquote([.text("q")]),
        .lineBreak,
        .text("b"),
        .unsupported("sparkle"),
    ])
    #expect(segments == [.text([.text("a")]), .quote([.text("q")]), .text([.text("b")]), .unsupported("sparkle")])
}

@Test func longLinksShortenWithoutTheScheme() {
    #expect(LinkText.short("https://www.example.com/") == "example.com")
    let long = LinkText.short("https://example.com/a/very/long/path/that/keeps/going/and/going")
    #expect(long.count == 40)
    #expect(long.hasSuffix("…"))
    #expect(!long.hasPrefix("https"))
}

@MainActor
@Test func spokenPostsReadAuthorTimeTextReactionsAndReplies() throws {
    let page = try GroupsPostsWire.page(try threadFixture("posts-rich.json"))
    let post = page.posts[3]
    let spoken = PostSpeech.label(post.message, replies: ReplySummary(count: 3, lastRepliers: [], lastReply: nil), now: threadNow, names: GroupsNames())
    #expect(spoken.hasPrefix("~nec, "))
    #expect(spoken.contains("reactions: ❤️ 2, 😂 1"))
    #expect(spoken.hasSuffix("3 replies"))
}

@Test func clientScriesUseDottedPostIDs() async throws {
    let log = ScryLog()
    let page = try threadFixture("posts-rich.json")
    let single = try threadFixture("post-master-single.json")
    let client = GroupsClient(RecordingAccess(log: log) { path in
        path.contains("/posts/post/") ? single : page
    })
    let nest = try #require(ChannelNest("chat/~zod/porch"))
    let id = try #require(PostID("170141184508151640521238865797726601216"))
    _ = try await client.posts(nest: nest)
    _ = try await client.older(nest: nest, cursor: id)
    _ = try await client.post(nest: nest, id: id)
    let paths = await log.paths
    #expect(paths == [
        "channels/v5/chat/~zod/porch/posts/newest/50/post",
        "channels/v5/chat/~zod/porch/posts/older/170.141.184.508.151.640.521.238.865.797.726.601.216/50/post",
        "channels/v5/chat/~zod/porch/posts/post/170.141.184.508.151.640.521.238.865.797.726.601.216",
    ])
}

@Test func refreshingKeepsOlderPagesAndOlderPagesPrependOnce() throws {
    func post(_ id: Int) throws -> Post {
        Post(message: try message("~zod", Double(id), id: id), kind: .chat, title: nil, cover: nil, replies: .empty, thread: [])
    }
    let cursor = try #require(PostID("10"))
    let previous = try #require(PostID("19"))
    var thread = ChannelThread(posts: [try post(20), try post(21)], older: previous, total: 5)
    thread.prepend(ThreadPage(posts: [try post(18), try post(19), try post(20)], older: cursor, newer: nil, total: 5, deleted: [], skipped: 0), cursor: previous)
    #expect(thread.posts.map(\.id.digits) == ["18", "19", "20", "21"])
    #expect(thread.older == cursor)
    thread.prepend(ThreadPage(posts: [], older: cursor, newer: nil, total: 5, deleted: [], skipped: 0), cursor: cursor)
    #expect(thread.older == nil)
    let refreshed = ChannelThread.merged(
        ThreadPage(posts: [try post(21), try post(22)], older: PostID("20"), newer: nil, total: 6, deleted: [], skipped: 0),
        previous: thread
    )
    #expect(refreshed.posts.map(\.id.digits) == ["18", "19", "20", "21", "22"])
    let gap = ChannelThread.merged(
        ThreadPage(posts: [try post(40)], older: PostID("39"), newer: nil, total: 40, deleted: [], skipped: 0),
        previous: thread
    )
    #expect(gap.posts.map(\.id.digits) == ["18", "19", "20", "21", "40"])
    #expect(gap.seams.contains(try #require(PostID("40"))))
    #expect(gap.older?.digits == "39")
}

private func numbered(_ id: Int, text: String = "hi") throws -> Post {
    let message = Message(
        id: try #require(PostID(String(id))), author: Author(ship: try #require(Ship("~zod"))),
        sent: Date(timeIntervalSince1970: Double(id)), content: [.inline([.text(text)])], reactions: []
    )
    return Post(message: message, kind: .chat, title: nil, cover: nil, replies: .empty, thread: [])
}

private func numberedPage(_ ids: ClosedRange<Int>, older: Int?, text: String = "hi") throws -> ThreadPage {
    ThreadPage(
        posts: try ids.map { try numbered($0, text: text) }, older: older.flatMap { PostID(String($0)) },
        newer: nil, total: 200, deleted: [], skipped: 0
    )
}

@Test func aGapWiderThanAPageLoadsFromItsEdgeAndThenResumesPaging() throws {
    let before = ChannelThread(posts: try (20...60).map { try numbered($0) }, older: PostID("19"), total: 60)
    #expect(VisiblePosts(before).prefetchRows == OlderPrefetch.rows)
    var thread = ChannelThread.merged(try numberedPage(121...170, older: 120), previous: before)
    let rows = VisiblePosts(thread)
    #expect(OlderPrefetch.due(first: "125", ids: rows.prefetch, within: rows.prefetchRows))
    #expect(!OlderPrefetch.due(first: "140", ids: rows.prefetch, within: rows.prefetchRows))
    #expect(thread.opening(newSince: PostID("61")) == .earlier)
    #expect(thread.opening(newSince: PostID("121")) != .earlier)

    thread.prepend(try numberedPage(71...120, older: 70), cursor: try #require(thread.older))
    #expect(thread.gap != nil)
    thread.prepend(try numberedPage(21...70, older: 20, text: "edited"), cursor: try #require(thread.older))
    #expect(thread.gap == nil)
    #expect(thread.posts.map(\.id.digits) == (20...170).map(String.init))
    #expect(thread.older == PostID("19"))
    let kept = try #require(thread.posts.first { $0.id == PostID("60") })
    #expect(Story.plain(kept.content) == "edited")
    #expect(VisiblePosts(thread).prefetchRows == OlderPrefetch.rows)
    guard case let .unread(unread) = thread.opening(newSince: PostID("61")) else {
        Issue.record("the first unread post is loaded now")
        return
    }
    #expect(unread.first == PostID("61"))
    #expect(unread.count == 110)
}

@Test func aSecondGapDropsThePostsBelowTheFirst() throws {
    let before = ChannelThread(posts: try (20...60).map { try numbered($0) }, older: PostID("19"), total: 60)
    let first = ChannelThread.merged(try numberedPage(121...170, older: 120), previous: before)
    let second = ChannelThread.merged(try numberedPage(301...350, older: 300), previous: first)
    #expect(second.posts.first?.id == PostID("121"))
    #expect(second.gap == ThreadGap(below: try #require(PostID("170")), resume: PostID("120")))
}

@Test func backFromRepliesReturnsToTheThread() throws {
    let flag = try #require(GroupFlag("~zod/plaza"))
    let nest = try #require(ChannelNest("chat/~zod/porch"))
    let id = try #require(PostID("170141184508151640521238865797726601216"))
    var selection = GroupsSelection()
    selection.openThread(id)
    #expect(selection.thread == nil)
    selection.open(flag)
    selection.select(nest)
    selection.openThread(id)
    #expect(selection == GroupsSelection(group: flag, channel: nest, thread: id))
    selection.back()
    #expect(selection == GroupsSelection(group: flag, channel: nest, thread: nil))
    selection.openThread(id)
    let other = try #require(ChannelNest("chat/~zod/tea"))
    selection.select(other)
    #expect(selection.thread == nil)
}

@Test @MainActor func theOpenReplyThreadIsTheDeepestPageFoldedAndTheDetailOpen() throws {
    let flag = try #require(GroupFlag("~zod/plaza"))
    let nest = try #require(ChannelNest("chat/~zod/porch"))
    let id = try #require(PostID("170141184508151640521238865797726601216"))
    let selection = GroupsSelection(group: flag, channel: nest, thread: id)
    let stack = GroupsPages.visible(selection: selection, layout: .stack)
    let split = GroupsPages.visible(selection: selection, layout: .split)
    #expect(stack.last == .replies(flag, nest, id))
    #expect(stack == [.replies(flag, nest, id)])
    #expect(split == [.rail, .group(flag), .replies(flag, nest, id)])
    var layout = GroupsLayout.split
    for _ in 0..<4 {
        layout = layout == .split ? .stack : .split
        let pages = GroupsPages.visible(selection: selection, layout: layout)
        #expect(pages.last == .replies(flag, nest, id))
    }
    #expect(selection == GroupsSelection(group: flag, channel: nest, thread: id))
    #expect(GroupsScreen.column(.replies(flag, nest, id), total: 669).min == GroupsLayout.detailMin)
}

@Test func repliesShareTheChannelToolbar() {
    #expect(GroupsToolbar(.thread, hosted: false).visible == [.back, .nextUnread, .openWeb])
    for place in [GroupsPlace.channel, .thread] {
        let toolbar = GroupsToolbar(place, hosted: true, groupCount: 2, channelCount: 2)
        #expect(toolbar.visible == [.back, .appSwitcher, .nextUnread, .shellMenu])
        #expect(toolbar.overflow.isEmpty)
    }
}

@Test func galleriesUseOneColumnFoldedAndAtAccessibilitySizes() {
    #expect(GalleryColumns.count(layout: .split, accessibility: false) == 2)
    #expect(GalleryColumns.count(layout: .stack, accessibility: false) == 1)
    #expect(GalleryColumns.count(layout: .split, accessibility: true) == 1)
}

#if DEBUG
@MainActor
@Test func foldingAndUnfoldingNeverScriesAgain() async throws {
    let log = ScryLog()
    let access = RecordingAccess(log: log) { path in
        try GroupsThreadFixture.respond(try ShipPath(String(path.dropFirst("channels".count))))
    }
    let threads = GroupsThreads(client: GroupsClient(access))
    let selection = GroupsStage.selection(.replies)
    let nest = try #require(selection.channel)
    let id = try #require(selection.thread)
    var channel = selection
    channel.back()
    for page in GroupsPages.visible(selection: channel, layout: .split) {
        await threads.show(page)
    }
    for page in GroupsPages.visible(selection: selection, layout: .split) {
        await threads.show(page)
    }
    let loaded = await log.paths
    #expect(loaded.count == 2)
    let posts = try #require(threads.channel(nest)?.value)
    let thread = try #require(threads.thread(nest: nest, id: id)?.value)
    #expect(thread.thread.count == 3)
    for layout in [GroupsLayout.stack, .split, .stack, .split, .stack] {
        for page in GroupsPages.visible(selection: selection, layout: layout) {
            await threads.show(page)
        }
        for page in GroupsPages.visible(selection: channel, layout: layout) {
            await threads.show(page)
        }
        #expect(threads.channel(nest)?.value == posts)
        #expect(threads.thread(nest: nest, id: id)?.value == thread)
        #expect(threads.post(nest: nest, id: id)?.id == id)
    }
    let after = await log.paths
    #expect(after == loaded)
}

@MainActor
@Test func theWorkshopSceneLoadsEveryPostThroughTheRealParser() async throws {
    let threads = GroupsThreads(client: GroupsClient(GroupsStageAccess(scene: .thread)))
    let nest = try #require(GroupsStage.selection(.thread).channel)
    await threads.load(nest)
    let first = try #require(threads.channel(nest)?.value)
    #expect(first.older != nil)
    await threads.loadOlder(nest)
    let full = try #require(threads.channel(nest)?.value)
    let live = GroupsThreadFixture.workshop.filter { !$0.deleted }
    #expect(full.posts.count == live.count)
    #expect(full.posts.count >= 35)
    #expect(full.older == nil)
    #expect(Set(full.posts.map(\.author.ship)).count >= 5)
    #expect(full.posts.filter { $0.replies.count > 0 }.count == 2)
    #expect(full.posts.contains { $0.author.bot })
    let verses = full.posts.flatMap(\.content)
    #expect(verses.contains { if case .block(.unsupported) = $0 { true } else { false } })
    #expect(verses.contains { if case .block(.image) = $0 { true } else { false } })
    #expect(verses.contains { if case .block(.code) = $0 { true } else { false } })
    #expect(verses.contains { if case .block(.link) = $0 { true } else { false } })
    #expect(verses.contains { if case .block(.cite) = $0 { true } else { false } })
    #expect(verses.contains { if case .block(.listing) = $0 { true } else { false } })
    #expect(verses.contains { if case .block(.rule) = $0 { true } else { false } })
    #expect(verses.contains { if case .block(.header) = $0 { true } else { false } })
    #expect(full.posts.contains { !$0.reactions.isEmpty })
    let days = Set(full.posts.map { Calendar.current.startOfDay(for: $0.sent) })
    #expect(days.count >= 3)
}

@MainActor
@Test func theNotesAndGalleryScenesLoadTheirChannels() async throws {
    for scene in [GroupsScene.notes, .gallery] {
        let threads = GroupsThreads(client: GroupsClient(GroupsStageAccess(scene: scene)))
        let nest = try #require(GroupsStage.selection(scene).channel)
        await threads.load(nest)
        let thread = try #require(threads.channel(nest)?.value)
        #expect(!thread.posts.isEmpty)
        #expect(thread.posts.allSatisfy { $0.kind == nest.kind })
    }
}
#endif

@Test func sendingOrFollowingUsesTheEndEvenWithNoConfirmedPosts() {
    #expect(ChatAnchor.choose(atBottom: false, sending: true, first: "1", posts: []) == .latest)
    #expect(ChatAnchor.choose(atBottom: true, sending: false, first: "1", posts: []) == .latest)
    #expect(ChatAnchor.choose(atBottom: false, sending: false, first: nil, posts: []) == .keep)
}

private final class NewestPage: @unchecked Sendable {
    private let lock = NSLock()
    private var posts: [(id: Int, sent: Date, text: String)]

    init(_ posts: [(id: Int, sent: Date, text: String)]) {
        self.posts = posts
    }

    func set(_ posts: [(id: Int, sent: Date, text: String)]) {
        lock.withLock { self.posts = posts }
    }

    var json: JSONValue {
        let posts = lock.withLock { self.posts }
        var entries: [String: JSONValue] = [:]
        for post in posts {
            guard let id = PostID(String(post.id)) else { continue }
            entries[id.dotted] = .object([
                "revision": .string("0"),
                "seal": .object([
                    "id": .string(String(post.id)),
                    "replies": .object([:]),
                    "reacts": .object([:]),
                    "seq": .int(Int64(post.id)),
                    "meta": .object(["replyCount": .int(0), "lastReply": .null, "lastRepliers": .array([])]),
                ]),
                "essay": .object([
                    "author": .string("~ricsul-bilwyt"),
                    "sent": .int(Int64((post.sent.timeIntervalSince1970 * 1000).rounded())),
                    "kind": .string("/chat"),
                    "blob": .null,
                    "content": .array([.object(["inline": .array([.string(post.text)])])]),
                    "meta": .object(["image": .string(""), "title": .string(""), "cover": .string(""), "description": .string("")]),
                ]),
                "type": .string("post"),
            ])
        }
        return .object([
            "newest": .int(Int64(posts.count)),
            "posts": .object(entries),
            "total": .int(Int64(posts.count)),
            "newer": .null,
            "older": .null,
        ])
    }
}

@MainActor
@Test func reopeningAChannelWhoseHeadIsNewerFetchesTheNewPost() async throws {
    let flag = try #require(GroupFlag("~zod/catacombs"))
    let nest = try #require(ChannelNest("chat/~zod/news"))
    let morning = threadNow.addingTimeInterval(-4 * 3600)
    let newest = NewestPage([
        (id: 1001, sent: morning, text: "I don't like this"),
        (id: 1002, sent: morning.addingTimeInterval(36 * 60), text: "can't deport human aliens but no problem blowing up ETs. smdh"),
    ])
    let log = ScryLog()
    let access = RecordingAccess(log: log) { _ in newest.json }
    let threads = GroupsThreads(client: GroupsClient(access))
    let tail = morning.addingTimeInterval(36 * 60)
    await threads.show(.channel(flag, nest), latest: tail)
    #expect(await log.paths.count == 1)
    await threads.show(.channel(flag, nest), latest: tail)
    await threads.show(.channel(flag, nest))
    #expect(await log.paths.count == 1)
    let fresh = threadNow.addingTimeInterval(-6 * 60)
    newest.set([
        (id: 1002, sent: tail, text: "can't deport human aliens but no problem blowing up ETs. smdh"),
        (id: 1003, sent: fresh, text: "What did he do now?"),
    ])
    await threads.show(.channel(flag, nest), latest: fresh)
    let paths = await log.paths
    #expect(paths.count == 2)
    #expect(paths.last?.contains("/posts/newest/") == true)
    let posts = try #require(threads.channel(nest)?.value?.posts)
    #expect(posts.map { Story.plain($0.content) }.last == "What did he do now?")
    #expect(posts.map(\.id.digits) == ["1001", "1002", "1003"])
    await threads.show(.channel(flag, nest), latest: fresh)
    #expect(await log.paths.count == 2)
}
