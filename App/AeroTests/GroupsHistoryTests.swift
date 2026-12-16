import AeroKit
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Aero

private let historyNow = Date(timeIntervalSince1970: 1_795_545_600)

private func utc() -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
    calendar.locale = Locale(identifier: "en_US_POSIX")
    return calendar
}

private func post(_ ship: String, minute: Int, id: Int) throws -> Post {
    let message = Message(
        id: try #require(PostID(String(id))),
        author: Author(ship: try #require(Ship(ship))),
        sent: historyNow.addingTimeInterval(TimeInterval(minute * 60)),
        content: [.inline([.text("hi \(id)")])],
        reactions: []
    )
    return Post(message: message, kind: .chat, title: nil, cover: nil, replies: .empty, thread: [])
}

private func page(_ posts: [Post], older: PostID?) -> ThreadPage {
    ThreadPage(posts: posts, older: older, newer: nil, total: posts.count, deleted: [], skipped: 0)
}

@Test func anOlderPageOnlyAddsRowsAboveTheOnesAlreadyShown() throws {
    let cursor = try #require(PostID("19"))
    var thread = ChannelThread(
        posts: [try post("~zod", minute: -50, id: 20), try post("~zod", minute: -49, id: 21), try post("~nec", minute: -48, id: 22)],
        older: cursor,
        total: 6
    )
    let before = ThreadLayout.items(thread: thread, now: historyNow, calendar: utc())
    thread.prepend(
        page([try post("~nec", minute: -60, id: 17), try post("~zod", minute: -52, id: 18), try post("~zod", minute: -51, id: 19)], older: nil),
        cursor: cursor
    )
    let after = ThreadLayout.items(thread: thread, now: historyNow, calendar: utc())
    #expect(Array(after.suffix(before.count)) == before)
    #expect(after.count > before.count)
    guard case .day? = after.first else {
        Issue.record("A thread with nothing older starts with its day")
        return
    }
}

@Test func theOldestDayWaitsForItsStartWhileOlderPagesRemain() throws {
    let thread = ChannelThread(posts: [try post("~zod", minute: -50, id: 20)], older: try #require(PostID("19")), total: 2)
    let items = ThreadLayout.items(thread: thread, now: historyNow, calendar: utc())
    #expect(items.map(\.id) == ["run-20"])
}

@Test func refreshingKeepsPageSeams() throws {
    let cursor = try #require(PostID("19"))
    var thread = ChannelThread(posts: [try post("~zod", minute: -50, id: 20)], older: cursor, total: 3)
    thread.prepend(page([try post("~zod", minute: -51, id: 19)], older: nil), cursor: cursor)
    let refreshed = ChannelThread.merged(page([try post("~zod", minute: -50, id: 20), try post("~nec", minute: -40, id: 21)], older: cursor), previous: thread)
    let runs = ThreadLayout.items(thread: refreshed, now: historyNow, calendar: utc()).compactMap { item -> [String]? in
        guard case let .run(run) = item else { return nil }
        return run.messages.map(\.id.digits)
    }
    #expect(runs == [["19"], ["20"], ["21"]])
}

@Test func olderPostsPrefetchWhenTheFirstVisibleRowIsNearTheTop() {
    let ids = (0..<40).map { "run-\($0)" }
    #expect(OlderPrefetch.due(first: "run-0", ids: ids))
    #expect(OlderPrefetch.due(first: "run-\(OlderPrefetch.rows - 1)", ids: ids))
    #expect(!OlderPrefetch.due(first: "run-\(OlderPrefetch.rows)", ids: ids))
    #expect(!OlderPrefetch.due(first: "run-39", ids: ids))
    #expect(!OlderPrefetch.due(first: "run-missing", ids: ids))
    #expect(!OlderPrefetch.due(first: nil, ids: ids))
    #expect(OlderPrefetch.due(first: nil, ids: Array(ids.prefix(3))))
}

@MainActor
private func height(_ view: some View, width: CGFloat = 320) -> CGFloat {
    let host = UIHostingController(rootView: view.frame(width: width))
    return host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
}

@MainActor
@Test func aLoadingQuoteIsAsTallAsTheSmallestLoadedOne() throws {
    let author = Author(ship: try #require(Ship("~sampel-palnet")))
    let short = QuotedPost(author: author, sent: historyNow, snippet: "ok", channel: "Workshop")
    let bare = QuotedPost(author: author, sent: historyNow, snippet: "", channel: "Workshop")
    let long = QuotedPost(author: author, sent: historyNow, snippet: String(repeating: "a longer quoted post ", count: 20), channel: "Workshop")
    let loading = height(QuoteFace(state: .loading, footer: "Workshop", retry: {}))
    let smallest = height(QuoteFace(state: .loaded(short), footer: "Workshop", retry: {}))
    #expect(loading > 0)
    #expect(abs(loading - smallest) < 0.5)
    for state in [QuoteState.loaded(bare), .loaded(long), .missing, .failed] {
        #expect(height(QuoteFace(state: state, footer: "Workshop", retry: {})) >= loading - 0.5)
    }
}

@MainActor
@Test func unsizedImagesReserveAFourByThreeFrame() {
    let fourByThree = CGFloat(4.0 / 3.0)
    let unsizedRatio = ImageBlock.ratio(width: 0, height: 0)
    let heightless = ImageBlock.ratio(width: 640, height: 0)
    #expect(abs(unsizedRatio - fourByThree) < 0.0001, "ratio(0, 0) was \(unsizedRatio)")
    #expect(abs(heightless - fourByThree) < 0.0001, "ratio(640, 0) was \(heightless)")
    #expect(ImageBlock.ratio(width: 800, height: 1200) == CGFloat(800.0 / 1200.0))
    let unsized = height(ImageBlock(src: nil, ratio: ImageBlock.ratio(width: 0, height: 0), alt: ""))
    #expect(abs(unsized - 240) < 0.5)
}

#if DEBUG
@MainActor
@Test func theHistorySceneServesFixedPagesWithRunsAcrossTheirSeams() async throws {
    let threads = GroupsThreads(client: GroupsClient(GroupsStageAccess(scene: .history)))
    let nest = try #require(GroupsStage.selection(.history).channel)
    await threads.load(nest)
    let first = try #require(threads.channel(nest)?.value)
    #expect(first.posts.count == GroupsHistoryFixture.pageSize)
    let before = ThreadLayout.items(thread: first, now: GroupsFixture.now, calendar: utc())
    await threads.loadOlder(nest)
    let second = try #require(threads.channel(nest)?.value)
    #expect(second.posts.count == 2 * GroupsHistoryFixture.pageSize)
    #expect(second.older != nil)
    let after = ThreadLayout.items(thread: second, now: GroupsFixture.now, calendar: utc())
    #expect(Array(after.suffix(before.count)) == before)

    let seam = second.posts[GroupsHistoryFixture.pageSize]
    let last = second.posts[GroupsHistoryFixture.pageSize - 1]
    #expect(seam.author.ship == last.author.ship)
    #expect(seam.sent.timeIntervalSince(last.sent) <= ThreadLayout.runWindow)

    let verses = second.posts.flatMap(\.content)
    #expect(verses.contains { if case let .block(.image(_, width, height, _)) = $0 { width > 0 && height > 0 } else { false } })
    #expect(verses.contains { if case .block(.image(_, 0, 0, _)) = $0 { true } else { false } })
    #expect(verses.contains { if case .block(.cite) = $0 { true } else { false } })
    #expect(GroupsHistoryFixture.lines.count == 400)
    #expect(GroupsHistoryFixture.lines.map(\.minutes) == GroupsHistoryFixture.lines.map(\.minutes).sorted(by: >))
}
#endif

@Test func unreadOpeningNeedsThePostBeforeTheBoundary() throws {
    let first = try post("~zod", minute: -3, id: 10)
    let last = try post("~nec", minute: -1, id: 11)
    var thread = ChannelThread(posts: [first, last], older: PostID("9"), total: 3)
    #expect(thread.opening(newSince: nil) == .latest)
    #expect(thread.opening(newSince: PostID("12")) == .latest)
    #expect(thread.opening(newSince: first.id) == .earlier)
    #expect(thread.opening(newSince: PostID("7")) == .earlier)
    thread.older = nil
    #expect(thread.opening(newSince: first.id) == .unread(ChatUnread(lastRead: nil, first: first.id, count: 2)))
    #expect(thread.opening(newSince: last.id) == .unread(ChatUnread(lastRead: first.id, first: last.id, count: 1)))
}

@Test func onlyASettledUnreadRangeCountsDown() throws {
    let start = ContinuousClock.now
    let batch = ChatArrivals(first: try #require(PostID("10")), count: 3)
    let unread = ChatRead.unread(batch)
    #expect(ChatRead.opening.updated(in: .allUnread, at: start) == .opening)
    #expect(unread.updated(in: .away, at: start) == unread)
    #expect(unread.updated(in: .bottom, at: start) == unread)
    let visible = unread.updated(in: .allUnread, at: start)
    #expect(visible.updated(in: .allUnread, at: start + .milliseconds(2_999)) == visible)
    #expect(visible.updated(in: .allUnread, at: start + .seconds(3)) == .latest)
    let away = visible.updated(in: .away, at: start + .seconds(2))
    #expect(away.deadline == nil)
    #expect(away.updated(in: .allUnread, at: start + .seconds(4)).deadline == start + .seconds(7))
}

@Test func leavingAndReturningStartsANewThreeSecondDelay() throws {
    let start = ContinuousClock.now
    let batch = ChatArrivals(first: try #require(PostID("10")), count: 1)
    var read = ChatRead.unread(batch).updated(in: .allUnread, at: start)
    read = read.updated(in: .allUnread, at: start + .seconds(2))
    read.scroll(forward: false)
    #expect(read.deadline == nil)
    let returned = start + .seconds(10)
    read = read.updated(in: .allUnread, at: returned)
    #expect(read.updated(in: .allUnread, at: returned + .seconds(2)).arrivals == batch)
    #expect(read.updated(in: .allUnread, at: returned + .seconds(3)) == .latest)
}

@Test func catchingUpOffersOneReadAndDraggingRearmsAnUnclearedEntry() throws {
    let last = try #require(PostID("11"))
    let entry = ActivityEntry(unread: Unread(count: 2, notify: false), recency: nil, oldestUnread: PostID("10"))
    var read = ChatRead.unread(ChatArrivals(first: try #require(PostID("10")), count: 2))
    func pending(_ visibility: ChatRead.Visibility) -> ActivityEntry? {
        read.pendingRead(in: visibility, entry: entry, through: last)
    }

    read.scroll(forward: true)
    #expect(pending(.bottom) == nil)
    read = read.updated(in: .bottom, at: .now)
    #expect(pending(.bottom) == entry)
    #expect(pending(.allUnread) == pending(.bottom))
    #expect(pending(.away) == nil)
    read.scroll(forward: true)
    #expect(pending(.bottom) == entry)
    #expect(pending(.inactive) == nil)
    #expect(read.pendingRead(in: .bottom, entry: entry, through: PostID("9")) == nil)
    #expect(read.pendingRead(in: .bottom, entry: ActivityEntry(unread: .zero, recency: nil), through: last) == nil)
}

@Test func arrivalsBeforeLayoutLeavePositioningToTheOpeningRange() throws {
    let first = try post("~zod", minute: -2, id: 10)
    let next = try post("~nec", minute: -1, id: 11)
    var read = ChatRead.opening
    read.receive(ChatArrivals(first: next.id, count: 1))
    #expect(read == .opening)
    let thread = ChannelThread(posts: [first, next], older: nil, total: 2)
    #expect(thread.opening(newSince: first.id) == .unread(ChatUnread(lastRead: nil, first: first.id, count: 2)))
    #expect(thread.opening(newSince: nil) == .latest)
}

@Test func theBackgroundDoesNotCountAsReadingTime() throws {
    let start = ContinuousClock.now
    let batch = ChatArrivals(first: try #require(PostID("10")), count: 1)
    let visible = ChatRead.unread(batch).updated(in: .allUnread, at: start)
    let paused = visible.updated(in: .inactive, at: start + .seconds(2))
    #expect(paused.deadline == nil)
    #expect(paused.updated(in: .inactive, at: start + .seconds(20)) == paused)
    let resumed = paused.updated(in: .allUnread, at: start + .seconds(20))
    #expect(resumed.deadline == start + .seconds(21))
    #expect(resumed.updated(in: .allUnread, at: start + .seconds(21)) == .latest)
}

@Test func newPostsRestartTheDelayButAnExplicitCatchUpDoesNotWait() throws {
    let start = ContinuousClock.now
    let batch = ChatArrivals(first: try #require(PostID("10")), count: 1)
    let more = ChatArrivals(first: try #require(PostID("11")), count: 2)
    var read = ChatRead.unread(batch).updated(in: .allUnread, at: start)
    read.receive(more)
    #expect(read.arrivals == batch.adding(more))
    read = read.updated(in: .allUnread, at: start + .seconds(2))
    #expect(read.updated(in: .allUnread, at: start + .seconds(3)) == read)
    #expect(read.updated(in: .allUnread, at: start + .seconds(5)) == .latest)
    read.scroll(forward: true)
    #expect(read.updated(in: .away, at: start) == read)
    #expect(read.updated(in: .bottom, at: start) == .latest)
    read.scroll(forward: false)
    #expect(read.updated(in: .bottom, at: start).arrivals == batch.adding(more))
}

@Test func aPageOfTombstonesOnlyStopsTheSearchIfTheCursorStopsMoving() throws {
    let cursor = try #require(PostID("19"))
    let next = try #require(PostID("9"))
    var thread = ChannelThread(posts: [], older: cursor, total: 20)
    thread.prepend(page([], older: next), cursor: cursor)
    #expect(thread.older == next)
    #expect(thread.opening(newSince: next) == .earlier)
    thread.prepend(page([], older: cursor), cursor: next)
    #expect(thread.older == nil)
    #expect(thread.opening(newSince: next) == .latest)
}

@Test func aDeletedUnreadPointSplitsARunAtTheNextSurvivingPost() throws {
    let posts = [
        try post("~zod", minute: -10, id: 8),
        try post("~zod", minute: -5, id: 10),
        try post("~zod", minute: 0, id: 11),
    ]
    let thread = ChannelThread(posts: posts, older: nil, total: posts.count)
    let unread = ChatUnread(lastRead: posts[0].id, first: posts[1].id, count: 2)
    #expect(thread.opening(newSince: PostID("9")) == .unread(unread))
    let items = ThreadLayout.items(thread: thread, now: historyNow, calendar: utc(), unread: unread)
    #expect(items.map(\.id) == ["day-2026-11-24", "run-8", "new-10", "run-10"])
    #expect(items[2] == .unread(unread))
    #expect(ThreadLayout.items(thread: thread, now: historyNow, calendar: utc()).count == 2)
}

@Test func aNewDayPrecedesItsUnreadDivider() throws {
    let previous = try post("~zod", minute: -1_440, id: 1)
    let first = try post("~zod", minute: -1, id: 2)
    let thread = ChannelThread(posts: [previous, first], older: nil, total: 2)
    let unread = ChatUnread(lastRead: previous.id, first: first.id, count: 1)
    let items = ThreadLayout.items(thread: thread, now: historyNow, calendar: utc(), unread: unread)
    #expect(items.map(\.id) == ["day-2026-11-23", "run-1", "day-2026-11-24", "new-2", "run-2"])
}

#if DEBUG
@MainActor
@Test func openingUnreadHistoryKeepsTheChannelUnreadUntilCaughtUp() async throws {
    let client = GroupsClient(GroupsStageAccess(scene: .unread))
    let state = GroupsState(client: client)
    let threads = GroupsThreads(client: client)
    let selection = GroupsStage.selection(.unread)
    let nest = try #require(selection.channel)
    let group = try #require(selection.group)
    await state.load()
    await state.enter(nest, group: group)
    let point = try #require(state.visit?.newSince)
    #expect(state.visit?.channelRead == false)
    #expect(state.phase.home?.activity.channels[nest]?.unread.count == 48)
    await threads.load(nest)
    #expect(threads.channel(nest)?.value?.opening(newSince: point) == .earlier)
    await threads.loadOlder(nest)
    let lastRead = PostID("1795527600000")
    let boundary = ChatUnread(lastRead: lastRead, first: point, count: 48)
    #expect(threads.channel(nest)?.value?.opening(newSince: point) == .unread(boundary))
    state.leave(nest)
    await state.enter(nest, group: group)
    #expect(state.visit?.newSince == point)
    #expect(state.visit?.channelRead == false)
    await state.markRead(nest, group: group)
    #expect(state.visit?.channelRead == true)
    #expect(state.phase.home?.activity.channels[nest]?.unread.count == 0)

    var batch = GroupsBatch()
    let entry = ActivityEntry(unread: Unread(count: 2, notify: false), recency: GroupsFixture.now)
    batch.append(.activity([.summary(.channel(nest), entry)]))
    state.apply(batch)
    #expect(state.phase.home?.activity.channels[nest]?.unread.count == 2)
    await state.markRead(nest, group: group)
    #expect(state.phase.home?.activity.channels[nest]?.unread.count == 0)
}
#endif

@MainActor
@Test func onlyTheReadersMentionGetsAHighlightEvenInsideFormatting() throws {
    let me = try #require(Ship("~zod"))
    let other = try #require(Ship("~nec"))
    let content: [Inline] = [.italic([.mention(me)]), .text(" and "), .mention(other)]
    let text = RichInline.attributed(content, reader: me)
    let lit = text.runs.filter { $0.backgroundColor != nil }
    #expect(lit.count == 1)
    let run = try #require(lit.first)
    #expect(String(text[run.range].characters) == me.name)
    #expect(run.inlinePresentationIntent?.contains(.emphasized) == true)
    #expect(RichInline.attributed(content).runs.allSatisfy { $0.backgroundColor == nil })
}

@MainActor
@Test func mediaKeepsItsDeclaredAspectRatioBeforeDownload() {
    for ratio: CGFloat in [0.8, 1, 1.5, 2] {
        let placeholder = ImageBlock(src: nil, ratio: ratio, alt: "")
        let loading = ImageBlock(src: URL(string: "https://example.invalid/image"), ratio: ratio, alt: "")
        #expect(abs(height(placeholder, width: 240) - 240 / ratio) < 0.5)
        #expect(height(loading, width: 240) == height(placeholder, width: 240))
    }
}

@Test func liveCountsIgnoreEditsReactionsDeletesHistoryAndOurOwnPosts() throws {
    let posts = try (1...6).map { try post("~nec", minute: $0, id: $0) }
    let me = try #require(Ship("~zod"))
    let tail = posts[3].id
    var thread = ChannelThread(posts: Array(posts[1...3]), older: posts[0].id, total: 4)
    thread.prepend(page([posts[0]], older: nil), cursor: posts[0].id)
    thread.apply(.setReacts(posts[1].id, Reaction.grouped([me: "👍"])))
    thread.apply(.setEssay(posts[2].id, try post("~nec", minute: 10, id: 3)))
    thread.apply(.deletePost(tail))
    #expect(ChatArrivals.batch(after: tail, posts: thread.posts, me: me) == nil)
    for post in posts[4...] {
        thread.apply(.upsertPost(post))
        thread.apply(.upsertPost(post))
    }
    thread.apply(.upsertPost(try post("~zod", minute: 7, id: 7)))
    let batch = try #require(ChatArrivals.batch(after: tail, posts: thread.posts, me: me))
    #expect(batch == ChatArrivals(first: posts[4].id, count: 2))
    let opening = ChatArrivals(first: posts[1].id, count: 3)
    #expect(opening.adding(batch) == ChatArrivals(first: posts[1].id, count: 5))
    #expect(ChatArrivals.batch(after: posts[5].id, posts: thread.posts, me: me) == nil)
}

@Test func anchorSurvivesPagesRegroupingAndRecoveryOrMovesToANeighbor() throws {
    let posts = try (1...6).map { try post($0 == 3 ? "~zod" : "~nec", minute: $0, id: $0) }
    let cursor = posts[0].id
    var thread = ChannelThread(posts: Array(posts[1...4]), older: cursor, total: 5)
    func choice(_ thread: ChannelThread) -> ChatAnchor {
        ChatAnchor.choose(atBottom: false, sending: false, first: posts[3].id.digits, posts: thread.posts)
    }
    thread.prepend(page([posts[0]], older: nil), cursor: cursor)
    #expect(choice(thread) == .keep)
    thread.apply(.deletePost(posts[2].id))
    #expect(choice(thread) == .keep)
    let visible = VisiblePosts(thread)
    #expect(!visible.heading(posts[3], firstUnread: nil, now: historyNow, calendar: utc()).author)
    #expect(visible.heading(posts[3], firstUnread: posts[3].id, now: historyNow, calendar: utc()).author)
    thread = ChannelThread.merged(page(Array(posts[3...]), older: nil), previous: thread)
    #expect(choice(thread) == .keep)
    thread.apply(.deletePost(posts[3].id))
    #expect(choice(thread) == .replace(posts[4].id))
    thread.apply(.deletePost(posts[4].id))
    thread.apply(.deletePost(posts[5].id))
    #expect(choice(thread) == .replace(posts[1].id))
}

@Test func chatWaitsForThePanDecelerationAndBothRubberBands() {
    func settled(_ offset: CGFloat, dragging: Bool = false, decelerating: Bool = false) -> Bool {
        ChatAnchor.settled(dragging: dragging, decelerating: decelerating, offset: offset, top: -8, bottom: 640)
    }
    #expect(!settled(200, dragging: true))
    #expect(!settled(640, decelerating: true))
    #expect(!settled(650))
    #expect(!settled(-28))
    #expect(settled(-8))
    #expect(settled(640))
    #expect(settled(200))
    #expect(ChatAnchor.settled(dragging: false, decelerating: false, offset: -8, top: -8, bottom: -350))
}

@Test func loadingAndRefreshingTheSamePostsDoNotRestoreTheAnchor() throws {
    let cursor = try #require(PostID("9"))
    let posts = [try post("~zod", minute: -1, id: 10)]
    let original = ChannelThread(posts: posts, older: cursor, total: 2)
    var thread = original
    thread.loadingOlder = true
    #expect(!ChatAnchor.layoutChanged(from: original, to: thread))
    let refreshed = ChannelThread.merged(page(posts, older: cursor), previous: original)
    #expect(!ChatAnchor.layoutChanged(from: original, to: refreshed))
    thread.prepend(page([try post("~nec", minute: -2, id: 9)], older: nil), cursor: cursor)
    #expect(ChatAnchor.layoutChanged(from: original, to: thread))
    var live = original
    live.apply(.upsertPost(try post("~nec", minute: 0, id: 11)))
    #expect(ChatAnchor.layoutChanged(from: original, to: live))
}

@Test func theReadingAnchorRestoresTheSameOffsetInsideAVariableHeightRow() throws {
    for (y, height) in [(180.0, 140.0), (230, 60), (-170, 800)] {
        let frame = CGRect(x: 0, y: y, width: 320, height: height)
        let fraction = try #require(ChatAnchor.fraction(frame: frame, viewport: 600, spacing: 16))
        #expect(abs((600 - height) * fraction - y) < 0.001)
    }
    #expect(ChatAnchor.fraction(frame: .zero, viewport: 600, spacing: 16) == nil)
    #expect(ChatAnchor.fraction(frame: CGRect(x: 0, y: 0, width: 320, height: 600), viewport: 600, spacing: 16) == nil)
}
