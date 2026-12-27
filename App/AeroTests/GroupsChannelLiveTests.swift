import AeroKit
import Foundation
import Testing
@testable import Aero

private func liveFixture(_ name: String) throws -> JSONValue {
    let data = try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures/Groups/\(name)"))
    return try JSONValue.parse(data)
}

private let testNest = "chat/~master-littel-wolfur/aero-post-test"
private let olderID = "170141184508151640521238865797726601216"
private let liveID = "170141184508160000000000000000000000000"
private let replyID = "170141184508170000000000000000000000000"

private func fact(_ name: String) throws -> ChannelFact {
    try #require(GroupsChannelWire.fact(try liveFixture(name)))
}

private func loadedThread() throws -> ChannelThread {
    ChannelThread.merged(try GroupsPostsWire.page(try liveFixture("posts-master-newest.json")), previous: nil)
}

private typealias Firehose = AsyncThrowingStream<ChannelEvent, Error>

private actor WatchAccess: ShipAccess {
    nonisolated let watches = AsyncStream<String>.makeStream()
    nonisolated let reads = AsyncStream<String>.makeStream()
    private(set) var unsubscribed = 0
    private(set) var scries: [String] = []
    private var feeds: [String: Firehose.Continuation] = [:]
    private var gate: AsyncStream<Void>?
    private var groupGate: AsyncStream<Void>?
    private var groups: JSONValue = .object([:])

    private var heads: JSONValue = .object([:])
    private var newestFailures: [AeroError] = []
    private var activityFailures: [AeroError] = []

    func setGroups(_ json: JSONValue) { groups = json }
    func setHeads(_ json: JSONValue) { heads = json }
    func failNewest(_ errors: [AeroError]) { newestFailures = errors }
    func failActivity(_ errors: [AeroError]) { activityFailures = errors }
    func blockNewest(_ stream: AsyncStream<Void>) { gate = stream }
    func blockGroups(_ stream: AsyncStream<Void>) { groupGate = stream }
    func send(_ event: ChannelEvent, on feed: GroupsFeed) { feeds[feed.rawValue]?.yield(event) }

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse { throw AeroError.closed }
    func fetchJSON(path: ShipPath) async throws -> JSONValue { throw AeroError.closed }

    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription {
        let (events, feed) = Firehose.makeStream()
        feeds[app.value] = feed
        watches.continuation.yield("\(app.value)\(path.wire)")
        return Subscription(events: events)
    }

    func unsubscribe(_ subscription: Subscription) async throws { unsubscribed += 1 }

    func scry(app: Term, path: ShipPath) async throws -> JSONValue {
        let key = app.value + path.wire
        scries.append(key)
        reads.continuation.yield(key)
        switch app.value {
        case "groups":
            let result = groups
            if let groupGate {
                self.groupGate = nil
                for await _ in groupGate { break }
            }
            return result
        case "chat": return .array([])
        case "activity":
            if !activityFailures.isEmpty { throw activityFailures.removeFirst() }
            return .object([:])
        case "groups-ui": return heads
        case "channels" where path.wire.contains("/posts/post/"):
            return try liveFixture("post-master-single.json")
        case "channels":
            if let gate {
                self.gate = nil
                for await _ in gate { break }
            }
            if !newestFailures.isEmpty { throw newestFailures.removeFirst() }
            return try liveFixture("posts-master-newest.json")
        default: throw AeroError.closed
        }
    }
}

private actor FrameClock {
    nonisolated let scheduled = AsyncStream<Duration>.makeStream()
    nonisolated let ticks = AsyncStream<Void>.makeStream()
    private(set) var delays: [Duration] = []

    func pause(_ duration: Duration) async {
        delays.append(duration)
        scheduled.continuation.yield(duration)
        for await _ in ticks.stream { break }
    }

    nonisolated func advance() { ticks.continuation.yield(()) }
}

@MainActor
private struct LiveSession {
    let access = WatchAccess()
    let clock = FrameClock()
    var state: GroupsState { live.state }
    var threads: GroupsThreads { live.threads }
    let live: GroupsLive

    init(me: Ship? = nil) {
        live = GroupsLive(
            client: GroupsClient(access), me: me,
            clock: { Date(timeIntervalSince1970: 1_795_545_600) },
            pause: clock.pause
        )
    }

    func advance() async {
        let frame = live.frame
        clock.advance()
        await frame?.value
    }
}

@Test func aChannelResponsePostAddParses() throws {
    let parsed = try fact("channel-response-post-add.json")
    #expect(parsed.nest == ChannelNest(testNest))
    guard case let .upsertPost(post) = parsed.update else {
        Issue.record("expected a post upsert, got \(parsed.update)")
        return
    }
    #expect(post.id.digits == liveID)
    #expect(post.author.ship == Ship("~master-littel-wolfur"))
    #expect(Story.plain(post.content) == "live hello")
}

@Test func aChannelResponseTombstoneParsesAsADelete() throws {
    let parsed = try fact("channel-response-post-delete.json")
    #expect(parsed.update == .deletePost(try #require(PostID(liveID))))
}

@Test func aChannelResponseReactParses() throws {
    let parsed = try fact("channel-response-react.json")
    #expect(parsed.nest == ChannelNest(testNest))
    guard case let .setReacts(id, reactions) = parsed.update else {
        Issue.record("expected reacts, got \(parsed.update)")
        return
    }
    #expect(id.digits == olderID)
    #expect(reactions.map(\.emoji) == ["👍"])
    #expect(reactions.first?.ships == [try #require(Ship("~master-littel-wolfur"))])
}

@Test func aChannelResponseReplyAddParses() throws {
    let parsed = try fact("channel-response-reply-add.json")
    guard case let .upsertReply(parent, reply, summary) = parsed.update else {
        Issue.record("expected a reply upsert, got \(parsed.update)")
        return
    }
    #expect(parent.digits == olderID)
    #expect(reply.id.digits == replyID)
    #expect(reply.message.author.ship == Ship("~master-littel-wolfur"))
    #expect(Story.plain(reply.message.content) == "live reply")
    #expect(summary?.count == 1)
}

@Test func ignoredOrMalformedChannelResponsesYieldNothing() throws {
    #expect(GroupsChannelWire.fact(try liveFixture("channel-response-ignored.json")) == nil)
    #expect(GroupsChannelWire.fact(.null) == nil)
    #expect(GroupsChannelWire.fact(.object(["nest": .string("nope"), "response": .object([:])])) == nil)
    #expect(GroupsChannelWire.fact(.object([
        "nest": .string(testNest),
        "response": .object(["post": .object(["id": .string(liveID), "r-post": .object(["set": .string("junk")])])]),
    ])) == nil)
}

@Test func applyingALivePostAppendsItOnceAndADeleteRemovesIt() throws {
    var thread = try loadedThread()
    let before = thread.posts.map(\.id)
    #expect(!before.isEmpty)
    let add = try fact("channel-response-post-add.json").update
    thread.apply(add)
    #expect(thread.posts.map(\.id.digits) == before.map(\.digits) + [liveID])
    let added = thread
    thread.apply(add)
    #expect(thread == added)
    thread.apply(try fact("channel-response-post-delete.json").update)
    #expect(thread.posts.map(\.id) == before)
}

@Test func applyingLiveReactsAndRepliesUpdatesTheParent() throws {
    var thread = try loadedThread()
    thread.apply(try fact("channel-response-react.json").update)
    thread.apply(try fact("channel-response-reply-add.json").update)
    let parent = try #require(thread.posts.first { $0.id.digits == olderID })
    #expect(parent.reactions.map(\.emoji) == ["👍"])
    #expect(parent.replies.count == 1)
}

@Test func aCapturedLivePostAddParsesAndApplies() throws {
    let parsed = try fact("channel-response-post-add-captured.json")
    #expect(parsed.nest == ChannelNest(testNest))
    guard case let .upsertPost(post) = parsed.update else {
        Issue.record("expected a post upsert, got \(parsed.update)")
        return
    }
    #expect(post.id.digits == "170141184508276036032649515782987841536")
    #expect(post.author.ship == Ship("~master-littel-wolfur"))
    #expect(Story.plain(post.content) == "aero live sub 2026-11-25T15:14:45-0800")
    var added = try loadedThread()
    added.apply(parsed.update)
    #expect(added.posts.map(\.id.digits).last == post.id.digits)
}

private func livePost(_ id: Int, text: String = "hello", prefix: String = "") throws -> Post {
    let message = Message(
        id: try #require(PostID(prefix + String(id))),
        author: Author(ship: try #require(Ship("~nec"))),
        sent: Date(timeIntervalSince1970: Double(id)),
        content: [.inline([.text(text)])],
        reactions: []
    )
    return Post(message: message, kind: .chat, title: nil, cover: nil, replies: .empty, thread: [])
}

@Test func channelUpdatesStayOrderedAndIdempotent() throws {
    var thread = ChannelThread(posts: [], older: nil, total: 0)
    for id in [10, 4, 6, 99, 2, 2, 10] { thread.apply(.upsertPost(try livePost(id))) }
    let post = try livePost(6, text: "replaced")
    thread.apply(.upsertPost(post))
    #expect(thread.posts.map(\.id.digits) == ["2", "4", "6", "10", "99"])
    #expect(thread.posts[2] == post)
    #expect(thread.total == 5)
    let reactions = Reaction.grouped([post.author.ship: "🔥"])
    let reply = Reply(message: try livePost(12).message, parent: post.id)
    let summary = ReplySummary(count: 1, lastRepliers: [post.author], lastReply: reply.message.sent)
    let updates: [ChannelUpdate] = [
        .upsertReply(parent: post.id, reply, summary),
        .setReplyReacts(parent: post.id, reply.id, reactions),
        .setReacts(post.id, reactions),
        .setEssay(post.id, try livePost(6, text: "edited")),
    ]
    for _ in 0..<2 {
        for update in updates { thread.apply(update) }
    }
    let edited = thread.posts[2]
    #expect(edited.replies == summary)
    #expect(edited.thread.map(\.message.reactions) == [reactions])
    #expect(edited.reactions == reactions)
    #expect(Story.plain(edited.content) == "edited")
    for _ in 0..<2 { thread.apply(.deleteReply(parent: post.id, reply.id, .empty)) }
    #expect(thread.posts[2].replies == .empty)
    #expect(thread.posts[2].thread.isEmpty)
    for _ in 0..<2 { thread.apply(.deletePost(post.id)) }
    #expect(thread.total == 4)
    #expect(thread.posts.map(\.id.digits) == ["2", "4", "10", "99"])
}

@Test func aThousandAppendsKeepTheOriginalSortedBuffer() throws {
    var thread = ChannelThread(posts: try (1...5000).map { try livePost($0) }, older: nil, total: 5000)
    thread.posts.reserveCapacity(6000)
    let start = thread.posts.withUnsafeBufferPointer { UInt(bitPattern: $0.baseAddress) }
    for id in 5001...6000 {
        thread.apply(.upsertPost(try livePost(id)))
        #expect(thread.posts.withUnsafeBufferPointer { UInt(bitPattern: $0.baseAddress) } == start)
    }
    #expect(thread.posts.map(\.id.digits) == (1...6000).map(String.init))
    #expect(thread.total == 6000)
}

@MainActor @Test func oneFramePublishesOneChangePerLoadedChannel() async throws {
    let session = LiveSession()
    let nests = try ["one", "two", "three"].map { name in try #require(ChannelNest("chat/~zod/\(name)")) }
    for nest in nests { await session.threads.load(nest) }
    let counts = nests.map { nest in GroupsChanges { _ = session.threads.channel(nest) } }
    for index in 0..<1000 {
        let post = try livePost(index + 1)
        session.live.enqueue(.channel(ChannelFact(nest: nests[index % 3], update: .upsertPost(post))))
    }
    #expect(counts.map(\.count) == [0, 0, 0])
    await session.advance()
    #expect(await session.clock.delays == [.milliseconds(16)])
    #expect(counts.map(\.count) == [1, 1, 1])
    #expect(nests.map { session.threads.channel($0)?.value?.posts.count } == [335, 334, 334])
    let other = try #require(ChannelNest("chat/~zod/other"))
    session.live.enqueue(.channel(ChannelFact(nest: other, update: .upsertPost(try livePost(22)))))
    session.live.enqueue(.channel(ChannelFact(nest: nests[0], update: .upsertPost(try livePost(1001)))))
    await session.advance()
    #expect(session.threads.channel(other) == nil)
    #expect(counts.map(\.count) == [2, 1, 1])
    #expect(await session.access.scries.count == 3)
}

@MainActor @Test func replyStoresObserveOnlyTheirOwnParentAndClearOnDeletion() async throws {
    let session = LiveSession()
    let nest = try #require(ChannelNest(testNest))
    let parent = try #require(PostID(olderID))
    let other = try #require(ChannelNest("chat/~zod/other"))
    let reply = try #require(PostID(replyID))
    for channel in [nest, other] {
        await session.threads.load(channel)
        await session.threads.loadReplies(nest: channel, id: parent)
    }
    let target = GroupsChanges { _ = session.threads.thread(nest: nest, id: parent) }
    let untouched = GroupsChanges { _ = session.threads.thread(nest: other, id: parent) }
    let reacts = Reaction.grouped([try #require(Ship("~nec")): "🔥"])
    let add = try fact("channel-response-reply-add.json").update
    session.threads.apply([add, add, .setReplyReacts(parent: parent, reply, reacts)], to: nest)
    #expect(target.count == 1)
    let full = try #require(session.threads.thread(nest: nest, id: parent)?.value)
    #expect(full.thread.map(\.message.reactions) == [reacts])
    #expect(full.replies.count == 1)
    #expect(session.threads.channel(nest)?.value?.posts.first == full)
    session.threads.apply([.deleteReply(parent: parent, reply, .empty)], to: nest)
    #expect(session.threads.thread(nest: nest, id: parent)?.value?.replies == .empty)
    session.threads.apply([.deletePost(parent)], to: nest)
    #expect(session.threads.thread(nest: nest, id: parent)?.value == nil)
    #expect(session.threads.post(nest: nest, id: parent) == nil)
    #expect(untouched.count == 0)
}

@MainActor @Test func aGroupsSessionOwnsFourWatchesAndRetriesAKick() async throws {
    let me = try #require(Ship("~master-littel-wolfur"))
    let session = LiveSession(me: me)
    let nest = try #require(ChannelNest(testNest))
    let task = Task { await session.live.run() }
    defer { task.cancel() }
    var watches = session.access.watches.stream.makeAsyncIterator()
    var reads = session.access.reads.stream.makeAsyncIterator()
    var delays = session.clock.scheduled.stream.makeAsyncIterator()
    var paths: [String] = []
    for _ in 0..<4 {
        let path = await watches.next()
        paths.append(try #require(path))
    }
    #expect(paths.sorted() == ["activity/v6", "channels/v4", "chat/v4", "groups/v1/groups"])
    _ = await reads.next()
    await session.live.recovery?.value
    #expect(await session.access.scries.count == 7)
    await session.threads.load(nest)
    session.threads.hold("live hello", state: .sending, in: .channel(nest))
    await session.access.send(.watchAck(id: 1, result: .ok), on: .channels)
    await session.access.send(.fact(id: 1, json: try liveFixture("channel-response-post-add.json"), mark: "channel-response-5"), on: .channels)
    let window = await delays.next()
    #expect(window == .milliseconds(16))
    await session.advance()
    #expect(session.threads.pending(.channel(nest)).isEmpty)
    #expect(session.threads.channel(nest)?.value?.posts.last?.id.digits == liveID)
    #expect(await session.access.scries.count == 8)
    await session.access.send(.kick(id: 1), on: .channels)
    let delay = await delays.next()
    #expect(delay == .seconds(1))
    session.clock.advance()
    let rebound = await watches.next()
    #expect(rebound == "channels/v4")
    let recoveryWindow = await delays.next()
    #expect(recoveryWindow == .milliseconds(16))
    await session.advance()
    await session.live.recovery?.value
    #expect(await session.access.scries.count == 16)
    task.cancel()
    await task.value
    #expect(await session.access.unsubscribed == 5)
    #expect(!session.threads.channelsLive)
}

@MainActor @Test func reconnectReplaysTheBurstAfterOneSnapshot() async throws {
    let session = LiveSession()
    let nest = try #require(ChannelNest(testNest))
    let other = try #require(ChannelNest("chat/~zod/other"))
    var reads = session.access.reads.stream.makeAsyncIterator()
    await session.threads.load(nest)
    await session.threads.load(other)
    session.threads.hold("pending", state: .sending, in: .channel(nest))
    _ = await reads.next()
    _ = await reads.next()
    let gate = AsyncStream<Void>.makeStream()
    await session.access.blockNewest(gate.stream)
    for feed in GroupsFeed.allCases {
        session.live.connected(feed)
        session.live.disconnected(feed)
    }
    #expect(session.live.frame == nil)
    for feed in GroupsFeed.allCases {
        session.live.connected(feed)
        session.live.connected(feed)
    }
    await session.advance()
    for _ in 0..<9 { _ = await reads.next() }
    let add = try fact("channel-response-post-add.json")
    session.live.enqueue(.channel(add))
    session.live.enqueue(.channel(add))
    session.live.enqueue(.channel(try fact("channel-response-react.json")))
    let entry = ActivityEntry(unread: Unread(count: 2, notify: true), recency: nil, oldestUnread: PostID(liveID))
    session.live.enqueue(.activity([.summary(.channel(nest), entry)]))
    #expect(session.live.frame == nil)
    gate.continuation.finish()
    await session.live.recovery?.value
    let posts = try #require(session.threads.channel(nest)?.value?.posts)
    #expect(posts.map(\.id.digits) == [olderID, liveID])
    #expect(posts.first?.reactions.map(\.emoji) == ["👍"])
    #expect(session.state.phase.home?.activity.channels[nest] == entry)
    #expect(session.threads.pending(.channel(nest)).count == 1)
    #expect(await session.access.scries.count == 11)
    #expect(await session.access.scries.filter { $0 == "groups/v3/groups" }.count == 1)
    session.live.activate()
    #expect(session.live.frame == nil)
    session.live.background()
    session.live.activate()
    session.live.activate()
    await session.advance()
    await session.live.recovery?.value
    #expect(await session.access.scries.count == 20)
}

@MainActor @Test func recoveryReadsAReplyThreadThatNoNewestPageCovers() async throws {
    let session = LiveSession()
    let nest = try #require(ChannelNest(testNest))
    let flag = try #require(GroupFlag("~master-littel-wolfur/v2im5thq"))
    let shown = try #require(PostID("12"))
    let left = try #require(PostID("13"))
    let covered = try #require(PostID(olderID))
    await session.threads.load(nest)
    for id in [left, covered, shown] { await session.threads.show(.replies(flag, nest, id)) }
    func reads() async -> [String] {
        await session.access.scries.filter { $0.contains("/posts/post/") }.map { String($0.split(separator: "/").last ?? "") }
    }
    #expect(await reads() == ["13", covered.dotted, "12"])
    await session.threads.resync()
    #expect(await reads() == ["13", covered.dotted, "12", "12"])
    await session.threads.show(.replies(flag, nest, left))
    #expect(await reads() == ["13", covered.dotted, "12", "12", "13"])
    await session.threads.show(.replies(flag, nest, left))
    await session.threads.show(.replies(flag, nest, covered))
    #expect(await reads().count == 5)
}

@MainActor @Test func aThreadWhoseParentIsDeletedIsNotAFailedRead() async throws {
    let session = LiveSession()
    let nest = try #require(ChannelNest(testNest))
    let parent = try #require(PostID(olderID))
    let key = ThreadKey(nest: nest, post: parent)
    await session.threads.loadReplies(nest: nest, id: parent)
    #expect(!session.threads.deleted.contains(key))
    session.threads.apply([.deletePost(parent)], to: nest)
    #expect(session.threads.thread(nest: nest, id: parent)?.value == nil)
    #expect(session.threads.deleted == [key])
    session.threads.apply([.deletePost(try #require(PostID("12")))], to: nest)
    #expect(session.threads.deleted == [key])
}

@MainActor @Test func aCancelledRefreshDoesNotDiscardTheLoadItOvertook() async throws {
    let session = LiveSession()
    let gate = AsyncStream<Void>.makeStream()
    await session.access.setGroups(try liveFixture("groups-master.json"))
    await session.access.blockGroups(gate.stream)
    let recovery = Task { await session.state.load() }
    for await key in session.access.reads.stream where key == "groups/v3/groups" { break }
    let refresh = Task { await session.state.load() }
    await Task.yield()
    refresh.cancel()
    gate.continuation.finish()
    _ = await refresh.value
    _ = await recovery.value
    #expect(session.state.phase.home?.groups.count == 1)
}

@MainActor @Test func factsFromBeforeASecondGapDoNotUndoWhatRecoveryReads() async throws {
    let session = LiveSession()
    let nest = try #require(ChannelNest(testNest))
    let post = try #require(PostID(olderID))
    for feed in GroupsFeed.allCases { session.live.connected(feed) }
    await session.threads.load(nest)
    #expect(session.threads.post(nest: nest, id: post)?.reactions.isEmpty == true)
    let gate = AsyncStream<Void>.makeStream()
    await session.access.blockNewest(gate.stream)
    session.live.disconnected(.channels)
    session.live.connected(.channels)
    await session.advance()
    let first = try #require(session.live.recovery)
    let stale = Reaction.grouped([try #require(Ship("~zod")): "🔥"])
    session.live.enqueue(.channel(ChannelFact(nest: nest, update: .setReacts(post, stale))))
    session.live.disconnected(.channels)
    session.live.connected(.channels)
    gate.continuation.finish()
    await first.value
    await session.live.recovery?.value
    #expect(session.threads.post(nest: nest, id: post)?.reactions.isEmpty == true)
}

@MainActor @Test(arguments: [(AeroError.http(status: 502, body: ""), 4), (.http(status: 404, body: ""), 2)])
func recoveryReadsAgainOnlyWhatMayAnswerShortly(_ failure: AeroError, _ expected: Int) async throws {
    let session = LiveSession()
    let nest = try #require(ChannelNest(testNest))
    for feed in GroupsFeed.allCases { session.live.connected(feed) }
    await session.threads.load(nest)
    await session.access.failNewest([failure, failure])
    session.live.disconnected(.channels)
    session.live.connected(.channels)
    await session.advance()
    await session.live.recovery?.value
    while let retry = session.live.recoveryRetry {
        session.clock.advance()
        await retry.value
        await session.advance()
        await session.live.recovery?.value
    }
    #expect(await session.access.scries.filter { $0.contains("/posts/newest/") }.count == expected)
    let backoffs = await session.clock.delays.filter { $0 >= .seconds(1) }
    #expect(backoffs == (expected == 4 ? [.seconds(1), .seconds(2)] : []))
}

@MainActor @Test func recoveryReadsAgainWhenOnlyPartOfTheHomeFailed() async throws {
    let session = LiveSession()
    for feed in GroupsFeed.allCases { session.live.connected(feed) }
    await session.state.load()
    await session.access.failActivity([.http(status: 502, body: "")])
    session.live.disconnected(.channels)
    session.live.connected(.channels)
    await session.advance()
    await session.live.recovery?.value
    let retry = try #require(session.live.recoveryRetry)
    session.clock.advance()
    await retry.value
    await session.advance()
    await session.live.recovery?.value
    #expect(session.live.recoveryRetry == nil)
    #expect(await session.access.scries.filter { $0.hasPrefix("activity") }.count == 3)
}

@MainActor @Test func structuralChangesCoalesceAndKeepActivity() async throws {
    let session = LiveSession()
    await session.state.load()
    await session.access.setGroups(try liveFixture("groups-master.json"))
    let nest = try #require(ChannelNest("chat/~master-littel-wolfur/v2im5thv"))
    let entry = ActivityEntry(unread: Unread(count: 7, notify: true), recency: nil, oldestUnread: PostID("123"))
    session.live.enqueue(.activity([.summary(.channel(nest), entry)]))
    for _ in 0..<100 { session.live.enqueue(.groupsChanged) }
    await session.advance()
    await session.live.structure?.value
    #expect(session.state.phase.home?.groups.first?.channels[nest] != nil)
    #expect(session.state.phase.home?.groups.first?.unread == entry.unread)
    #expect(session.state.phase.store?.channels[nest]?.value.entry == entry)
    #expect(await session.access.scries.count == 8)
    #expect(await session.access.scries.last == "groups/v3/groups")
    await session.access.setGroups(.object([:]))
    session.live.enqueue(.groupsChanged)
    await session.advance()
    await session.live.structure?.value
    #expect(session.state.phase.home?.isEmpty == true)
}

@MainActor @Test func aLivePostThatArrivesDuringRefreshIsKept() async throws {
    let session = LiveSession()
    let nest = try #require(ChannelNest(testNest))
    var reads = session.access.reads.stream.makeAsyncIterator()
    await session.threads.load(nest)
    _ = await reads.next()
    let gate = AsyncStream<Void>.makeStream()
    await session.access.blockNewest(gate.stream)
    let refresh = Task { await session.threads.refresh(nest) }
    _ = await reads.next()
    session.live.enqueue(.channel(try fact("channel-response-post-add.json")))
    await session.advance()
    #expect(session.threads.channel(nest)?.value?.posts.last?.id.digits == liveID)
    gate.continuation.finish()
    _ = await refresh.value
    #expect(session.threads.channel(nest)?.value?.posts.map(\.id.digits) == [olderID, liveID])
}

@Test func aRecoveryPageDropsTombstonesEvenBeforeItsFirstVisiblePost() throws {
    let raw = #"""
    {"posts":{
        "2":{"id":"2","type":"tombstone","deleted-at":3000,"author":"~nec","seq":2},
        "3":{"seal":{"id":"3","replies":{},"reacts":{}},
             "essay":{"author":"~nec","sent":4000,"kind":"/chat","content":[{"inline":["new"]}]}}
    },"older":"1","total":3}
    """#
    let page = try GroupsPostsWire.page(JSONValue.parse(Data(raw.utf8)))
    var previous = ChannelThread(posts: [try livePost(1), try livePost(2)], older: nil, total: 2)
    let deleted = try #require(PostID("2"))
    previous.seams.insert(deleted)
    let recovered = ChannelThread.merged(page, previous: previous)
    #expect(page.deleted == [deleted])
    #expect(recovered.posts.map(\.id.digits) == ["1", "3"])
    #expect(recovered.seams.isEmpty)
}

@MainActor @Test func duplicateAndOutOfPageFactsLeaveLoadedRowsAlone() async throws {
    let session = LiveSession()
    let nest = try #require(ChannelNest(testNest))
    await session.threads.load(nest)
    let post = try #require(session.threads.channel(nest)?.value?.posts.first)
    let count = GroupsChanges { _ = session.threads.channel(nest) }
    let missing = try #require(PostID("12"))
    session.threads.apply([.upsertPost(post), .deletePost(missing), .setReacts(missing, [])], to: nest)
    #expect(count.count == 0)
}

@MainActor @Test func olderHomeReadCannotUndoALiveJoin() async throws {
    let session = LiveSession()
    let gate = AsyncStream<Void>.makeStream()
    await session.access.blockGroups(gate.stream)
    let load = Task { await session.state.load() }
    for await key in session.access.reads.stream where key == "groups/v3/groups" { break }
    await session.access.setGroups(try liveFixture("groups-master.json"))
    let nest = try #require(ChannelNest("chat/~master-littel-wolfur/v2im5thv"))
    let entry = ActivityEntry(unread: Unread(count: 3, notify: false), recency: nil, oldestUnread: PostID("12"))
    session.live.enqueue(.groupsChanged)
    session.live.enqueue(.activity([.summary(.channel(nest), entry)]))
    await session.advance()
    await session.live.structure?.value
    gate.continuation.finish()
    await load.value
    #expect(session.state.phase.home?.groups.first?.channels[nest] != nil)
    #expect(session.state.phase.home?.groups.first?.unread == entry.unread)
    #expect(session.state.phase.store?.channels[nest]?.value.entry == entry)
}

#if DEBUG
@MainActor @Test(arguments: [true, false])
func deletingTheNewestPostShowsTheOneBeforeIt(loaded: Bool) async throws {
    let session = LiveSession()
    let nest = try #require(ChannelNest(GroupsFixture.workshop))
    await session.access.setGroups(GroupsFixture.groups)
    await session.access.setHeads(GroupsFixture.heads)
    await session.state.load()
    let home = try #require(session.state.phase.store)
    let first = try #require(home.channels[nest]?.value.head)
    if loaded {
        await session.threads.load(nest)
        session.live.enqueue(.channel(ChannelFact(nest: nest, update: .upsertPost(try livePost(1, text: "before", prefix: liveID)))))
    }
    let post = try livePost(2, text: "newest", prefix: liveID)
    session.live.enqueue(.channel(ChannelFact(nest: nest, update: .upsertPost(post))))
    await session.advance()
    #expect(home.channels[nest]?.value.head?.id == post.id)
    session.live.enqueue(.channel(ChannelFact(nest: nest, update: .deletePost(post.id))))
    await session.advance()
    await session.live.heads?.value
    let head = try #require(home.channels[nest]?.value.head)
    if loaded {
        #expect(Story.plain(head.preview) == "before")
    } else {
        #expect(head == first)
    }
    #expect(home.inboxOrder.contains(.room(nest)))
}

@MainActor @Test func aThousandMixedEventsPublishOncePerStoreAndVisibleModel() async throws {
    let session = LiveSession()
    let nest = try #require(ChannelNest(GroupsFixture.workshop))
    let parent = try #require(PostID(olderID))
    await session.access.setGroups(GroupsFixture.groups)
    await session.state.load()
    await session.threads.load(nest)
    await session.threads.loadReplies(nest: nest, id: parent)
    let home = try #require(session.state.phase.store)
    let flag = try #require(GroupFlag(GroupsFixture.tidepool))
    let initial = try (1...4999).map { ChannelUpdate.upsertPost(try livePost($0)) }
    session.threads.apply(initial, to: nest)
    #expect(session.threads.visiblePosts(nest)?.thread.posts.count == 5000)
    let computations = GroupsChanges { _ = session.threads.visiblePosts(nest) }
    let channel = GroupsChanges { _ = session.threads.channel(nest) }
    let replies = GroupsChanges { _ = session.threads.thread(nest: nest, id: parent) }
    let preview = GroupsChanges { _ = home.channels[nest]?.value }
    let group = GroupsChanges { _ = home.groups[flag]?.value }
    let other = try #require(home.channels.keys.first { $0 != nest })
    let untouched = GroupsChanges { _ = home.channels[other]?.value }
    let reacts = Reaction.grouped([try #require(Ship("~zod")): "👍"])
    for index in 1...200 {
        let post = try livePost(1000 + index, prefix: liveID)
        let updates: [ChannelUpdate] = [
            .upsertPost(post), .setReacts(parent, index.isMultiple(of: 2) ? reacts : []),
            .setEssay(parent, try livePost(index, text: "edit \(index)")),
            .deletePost(try #require(PostID(String(5000 - index))))
        ]
        for update in updates { session.live.enqueue(.channel(ChannelFact(nest: nest, update: update))) }
        let entry = ActivityEntry(unread: Unread(count: index, notify: false), recency: post.sent)
        session.live.enqueue(.activity([.summary(.channel(nest), entry)]))
    }
    #expect(channel.count == 0)
    await session.advance()
    #expect(await session.clock.delays == [.milliseconds(16)])
    #expect(channel.count == 1)
    #expect(replies.count == 1)
    #expect(preview.count == 1)
    #expect(group.count == 1)
    #expect(untouched.count == 0)
    let visible = try #require(session.threads.visiblePosts(nest))
    #expect(visible.thread.posts.count == 5000)
    #expect(visible.thread.posts.last?.id.digits == liveID + "1200")
    #expect(home.channels[nest]?.value.head?.id == visible.thread.posts.last?.id)
    #expect(home.groups[flag]?.value.unread.count == 200)
    #expect(session.threads.thread(nest: nest, id: parent)?.value?.reactions == reacts)
    #expect(computations.count == 1)
}
#endif
