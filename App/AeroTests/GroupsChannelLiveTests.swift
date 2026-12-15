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

private actor WatchLog {
    private(set) var subscribed: [String] = []
    private(set) var unsubscribed = 0
    private(set) var scries: [String] = []

    func subscribe(_ path: String) { subscribed.append(path) }
    func unsubscribe() { unsubscribed += 1 }
    func scry(_ path: String) { scries.append(path) }
}

private actor ScryGate {
    private(set) var count = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func began() async {
        count += 1
        if count >= 2 {
            await withCheckedContinuation { waiting.append($0) }
        }
    }

    func release() {
        for item in waiting { item.resume() }
        waiting.removeAll()
    }
}

private struct WatchAccess: ShipAccess {
    let log: WatchLog
    let events: AsyncThrowingStream<ChannelEvent, Error>
    let page: JSONValue
    var gate: ScryGate? = nil

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse { throw AeroError.closed }
    func fetchJSON(path: ShipPath) async throws -> JSONValue { throw AeroError.closed }

    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription {
        await log.subscribe("\(app.value)\(path.wire)")
        return Subscription(events: events)
    }

    func unsubscribe(_ subscription: Subscription) async throws {
        await log.unsubscribe()
    }

    func scry(app: Term, path: ShipPath) async throws -> JSONValue {
        await log.scry("\(app.value)\(path.wire)")
        await gate?.began()
        return page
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

@MainActor @Test func listenAppliesFactsForItsNestOnlyAndDropsTheEchoedPending() async throws {
    let nest = try #require(ChannelNest(testNest))
    let me = try #require(Ship("~master-littel-wolfur"))
    let log = WatchLog()
    let (events, feed) = AsyncThrowingStream<ChannelEvent, Error>.makeStream()
    let access = WatchAccess(log: log, events: events, page: try liveFixture("posts-master-newest.json"))
    let sent = Date(timeIntervalSince1970: 1_795_545_600)
    let threads = GroupsThreads(client: GroupsClient(access), me: me, clock: { sent })
    await threads.load(nest)
    threads.hold("live hello", state: .sending, in: .channel(nest))
    #expect(threads.pending(.channel(nest)).count == 1)

    var other = try liveFixture("channel-response-reply-add.json")
    if case var .object(fields) = other {
        fields["nest"] = .string("chat/~zod/elsewhere")
        other = .object(fields)
    }
    feed.yield(.watchAck(id: 1, result: .ok))
    feed.yield(.fact(id: 1, json: other, mark: "channel-response-5"))
    feed.yield(.fact(id: 1, json: try liveFixture("channel-response-post-add.json"), mark: "channel-response-5"))
    feed.yield(.fact(id: 1, json: try liveFixture("channel-response-post-add.json"), mark: "channel-response-5"))
    feed.finish()
    await threads.listen(nest)

    #expect(await log.subscribed == ["channels/v4/\(testNest)"])
    let posts = try #require(threads.channel(nest)?.value?.posts)
    #expect(posts.filter { $0.id.digits == liveID }.count == 1)
    #expect(posts.first { $0.id.digits == olderID }?.replies.count == 0)
    #expect(threads.pending(.channel(nest)).isEmpty)
    #expect(await log.scries.count == 1)
}

@MainActor @Test func cancellingListenUnsubscribes() async throws {
    let nest = try #require(ChannelNest(testNest))
    let log = WatchLog()
    let (events, feed) = AsyncThrowingStream<ChannelEvent, Error>.makeStream()
    let access = WatchAccess(log: log, events: events, page: try liveFixture("posts-master-newest.json"))
    let threads = GroupsThreads(client: GroupsClient(access))
    feed.yield(.watchAck(id: 1, result: .ok))
    let task = Task { await threads.listen(nest) }
    var spins = 0
    while await log.subscribed.isEmpty, spins < 1000 {
        spins += 1
        await Task.yield()
    }
    #expect(await log.subscribed.count == 1)
    task.cancel()
    await task.value
    #expect(await log.unsubscribed == 1)
}

@MainActor @Test func aReconnectAckRefetchesTheNewestPageOnce() async throws {
    let nest = try #require(ChannelNest(testNest))
    let log = WatchLog()
    let (events, feed) = AsyncThrowingStream<ChannelEvent, Error>.makeStream()
    let access = WatchAccess(log: log, events: events, page: try liveFixture("posts-master-newest.json"))
    let threads = GroupsThreads(client: GroupsClient(access))
    feed.yield(.watchAck(id: 1, result: .ok))
    feed.yield(.interrupted(id: 1))
    feed.yield(.watchAck(id: 2, result: .ok))
    feed.finish()
    await threads.listen(nest)
    let scries = await log.scries
    #expect(scries.count == 1)
    #expect(scries.first?.contains("/posts/newest/") == true)
}

@MainActor @Test func aFirstWatchAckDoesNotScry() async throws {
    let nest = try #require(ChannelNest(testNest))
    let log = WatchLog()
    let (events, feed) = AsyncThrowingStream<ChannelEvent, Error>.makeStream()
    let access = WatchAccess(log: log, events: events, page: try liveFixture("posts-master-newest.json"))
    let threads = GroupsThreads(client: GroupsClient(access))
    feed.yield(.watchAck(id: 1, result: .ok))
    feed.finish()
    await threads.listen(nest)
    #expect(await log.scries.isEmpty)
    #expect(await log.unsubscribed == 1)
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

@MainActor @Test func aLivePostThatArrivesDuringRefreshIsKept() async throws {
    let nest = try #require(ChannelNest(testNest))
    let log = WatchLog()
    let gate = ScryGate()
    let (events, feed) = AsyncThrowingStream<ChannelEvent, Error>.makeStream()
    let access = WatchAccess(log: log, events: events, page: try liveFixture("posts-master-newest.json"), gate: gate)
    let threads = GroupsThreads(client: GroupsClient(access))
    await threads.load(nest)
    #expect(await log.scries.count == 1)
    #expect(threads.channel(nest)?.value?.posts.contains { $0.id.digits == liveID } != true)

    feed.yield(.watchAck(id: 1, result: .ok))
    let listening = Task { await threads.listen(nest) }
    var spins = 0
    while await log.subscribed.isEmpty, spins < 1000 {
        spins += 1
        await Task.yield()
    }
    #expect(await log.subscribed.count == 1)

    let refresh = Task { await threads.refresh(nest) }
    spins = 0
    while await gate.count < 2, spins < 1000 {
        spins += 1
        await Task.yield()
    }
    #expect(await gate.count == 2)

    feed.yield(.fact(id: 1, json: try liveFixture("channel-response-post-add.json"), mark: "channel-response-5"))
    spins = 0
    while threads.channel(nest)?.value?.posts.contains(where: { $0.id.digits == liveID }) != true, spins < 1000 {
        spins += 1
        await Task.yield()
    }
    #expect(threads.channel(nest)?.value?.posts.contains { $0.id.digits == liveID } == true)

    await gate.release()
    await refresh.value
    let posts = try #require(threads.channel(nest)?.value?.posts)
    #expect(posts.filter { $0.id.digits == liveID }.count == 1)

    feed.finish()
    await listening.value
}

private func livePost(_ id: Int, text: String = "hello") throws -> Post {
    let message = Message(
        id: try #require(PostID(String(id))),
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
