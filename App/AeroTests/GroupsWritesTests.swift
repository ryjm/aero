import AeroKit
import Foundation
import Testing
@testable import Aero

private struct SentPoke: Equatable, Sendable {
    let app: String
    let mark: String
    let json: JSONValue
}

private actor PokeLog {
    private(set) var pokes: [SentPoke] = []
    private var failing: Set<String> = []
    private var failure = AeroError.pokeRejected("nack")

    func fail(_ marks: Set<String>, with error: AeroError = .pokeRejected("nack")) {
        failing = marks
        failure = error
    }

    func record(_ poke: SentPoke) throws {
        pokes.append(poke)
        if failing.contains(poke.mark) { throw failure }
    }
}

private struct Gate: Sendable {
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

private struct PokingAccess: ShipAccess {
    let log: PokeLog
    var gate: Gate?
    let answer: @Sendable (String, String) async throws -> JSONValue

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse { throw AeroError.closed }
    func fetchJSON(path: ShipPath) async throws -> JSONValue { throw AeroError.closed }
    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription { throw AeroError.closed }
    func unsubscribe(_ subscription: Subscription) async throws {}

    func scry(app: Term, path: ShipPath) async throws -> JSONValue {
        try await answer(app.value, path.wire)
    }

    func poke(app: Term, mark: Term, json: JSONValue) async throws {
        try await log.record(SentPoke(app: app.value, mark: mark.value, json: json))
        if let gate { await gate.wait() }
    }
}

private let writeNest = ChannelNest("chat/~dister-littel-wolfur/workshop")
private let writeFlag = GroupFlag("~dister-littel-wolfur/tidepool")
private let sentAt = Date(timeIntervalSince1970: 1_795_545_600.123)
private let sentMillis: Int64 = 1_795_545_600_123
private let longID = "170141184508151640521238865797726601216"
private let longDotted = "170.141.184.508.151.640.521.238.865.797.726.601.216"
private let replyID = "170141184508151640521238865797726601300"
private let replyDotted = "170.141.184.508.151.640.521.238.865.797.726.601.300"

private func ship(_ name: String) throws -> Ship {
    try #require(Ship(name))
}

private func story(_ inlines: [JSONValue]) -> JSONValue {
    .array([.object(["inline": .array(inlines)])])
}

private func channelAction(_ action: JSONValue) -> JSONValue {
    .object(["channel": .object(["nest": .string("chat/~dister-littel-wolfur/workshop"), "action": action])])
}

private func postJSON(id: String, author: String, sent: Int64, text: String, reacts: [String: String] = [:]) -> JSONValue {
    var reactions: [String: JSONValue] = [:]
    for (who, emoji) in reacts { reactions[who] = .string(emoji) }
    return .object([
        "seal": .object([
            "id": .string(id),
            "replies": .object([:]),
            "reacts": .object(reactions),
            "meta": .object(["replyCount": .int(0), "lastReply": .null, "lastRepliers": .array([])]),
        ]),
        "essay": .object([
            "author": .string(author),
            "sent": .int(sent),
            "kind": .string("/chat"),
            "blob": .null,
            "content": story([.string(text)]),
            "meta": .null,
        ]),
    ])
}

private func pageJSON(_ posts: [String: JSONValue]) -> JSONValue {
    .object([
        "posts": .object(posts),
        "total": .int(Int64(posts.count)),
        "newer": .null,
        "older": .null,
        "newest": .int(Int64(posts.count)),
    ])
}

@MainActor
private func settle(_ done: () async -> Bool) async {
    for _ in 0..<10_000 {
        if await done() { return }
        await Task.yield()
    }
}

@Test func aPostAddsChatContentAsOurShipAtTheSentTime() throws {
    let nest = try #require(writeNest)
    let write = try #require(GroupsWrites.post(nest: nest, text: "hello there", author: try ship("~sampel-palnet"), sent: sentAt))
    #expect(write.app == "channels")
    #expect(write.mark == "channel-action-2")
    #expect(write.json == channelAction(.object(["post": .object(["add": .object([
        "content": story([.string("hello there")]),
        "author": .string("~sampel-palnet"),
        "sent": .int(sentMillis),
        "kind": .string("/chat"),
        "meta": .null,
        "blob": .null,
    ])])])))
}

@Test func aReplyNamesItsParentByDottedID() throws {
    let nest = try #require(writeNest)
    let parent = try #require(PostID(longID))
    let write = try #require(GroupsWrites.reply(nest: nest, parent: parent, text: "agreed", author: try ship("~sampel-palnet"), sent: sentAt))
    #expect(write.app == "channels")
    #expect(write.mark == "channel-action-2")
    #expect(write.json == channelAction(.object(["post": .object(["reply": .object([
        "id": .string(longDotted),
        "action": .object(["add": .object([
            "content": story([.string("agreed")]),
            "author": .string("~sampel-palnet"),
            "sent": .int(sentMillis),
            "blob": .null,
        ])]),
    ])])])))
}

@Test func reactionsOnPostsAndRepliesSendTheEmojiAndDottedIDs() throws {
    let nest = try #require(writeNest)
    let post = try #require(PostID(longID))
    let reply = try #require(PostID(replyID))
    let me = try ship("~sampel-palnet")
    let onPost = GroupsWrites.react(nest: nest, post: post, reply: nil, emoji: "🔥", ship: me)
    #expect(onPost.app == "channels")
    #expect(onPost.mark == "channel-action-2")
    #expect(onPost.json == channelAction(.object(["post": .object(["add-react": .object([
        "id": .string(longDotted),
        "ship": .string("~sampel-palnet"),
        "react": .string("🔥"),
    ])])])))
    let onReply = GroupsWrites.react(nest: nest, post: post, reply: reply, emoji: "👍", ship: me)
    #expect(onReply.json == channelAction(.object(["post": .object(["reply": .object([
        "id": .string(longDotted),
        "action": .object(["add-react": .object([
            "id": .string(replyDotted),
            "ship": .string("~sampel-palnet"),
            "react": .string("👍"),
        ])]),
    ])])])))
    let offPost = GroupsWrites.unreact(nest: nest, post: post, reply: nil, ship: me)
    #expect(offPost.mark == "channel-action-2")
    #expect(offPost.json == channelAction(.object(["post": .object(["del-react": .object([
        "id": .string(longDotted),
        "ship": .string("~sampel-palnet"),
    ])])])))
    let offReply = GroupsWrites.unreact(nest: nest, post: post, reply: reply, ship: me)
    #expect(offReply.json == channelAction(.object(["post": .object(["reply": .object([
        "id": .string(longDotted),
        "action": .object(["del-react": .object([
            "id": .string(replyDotted),
            "ship": .string("~sampel-palnet"),
        ])]),
    ])])])))
}

@Test func readingAChannelMarksAllOfItReadThroughActivity() throws {
    let nest = try #require(writeNest)
    let flag = try #require(writeFlag)
    let write = GroupsWrites.readChannel(nest: nest, group: flag)
    #expect(write.app == "activity")
    #expect(write.mark == "activity-action-2")
    #expect(write.json == .object(["read": .object([
        "source": .object(["channel": .object([
            "nest": .string("chat/~dister-littel-wolfur/workshop"),
            "group": .string("~dister-littel-wolfur/tidepool"),
        ])]),
        "action": .object(["all": .object(["time": .null, "deep": .bool(false)])]),
    ])]))
    #expect(GroupsWrites.readMarks == ["activity-action-2", "activity-action-1"])
}

@Test func linesBecomeInlinesSeparatedByBreaks() {
    #expect(GroupsWrites.story(from: "first line\nsecond line") == story([
        .string("first line"), .object(["break": .null]), .string("second line"),
    ]))
    #expect(GroupsWrites.story(from: "a\n\nb  \n \n") == story([
        .string("a"), .object(["break": .null]), .object(["break": .null]), .string("b"),
    ]))
    #expect(GroupsWrites.story(from: "  indented") == story([.string("  indented")]))
}

@Test func emptyAndWhitespaceMessagesAreNeverSent() throws {
    let nest = try #require(writeNest)
    let me = try ship("~sampel-palnet")
    for text in ["", " ", "\n\n", " \t\n "] {
        #expect(GroupsWrites.story(from: text) == nil)
        #expect(GroupsWrites.post(nest: nest, text: text, author: me, sent: sentAt) == nil)
        #expect(GroupsWrites.reply(nest: nest, parent: try #require(PostID("1")), text: text, author: me, sent: sentAt) == nil)
    }
}

@Test func emojiAndUnicodeTextPassThroughUntouched() {
    #expect(GroupsWrites.story(from: "🔥 café ❤️") == story([.string("🔥 café ❤️")]))
}

@MainActor
@Test func sendingShowsAPendingPostUntilTheRefreshedPageHasIt() async throws {
    let nest = try #require(writeNest)
    let me = try ship("~sampel-palnet")
    let log = PokeLog()
    let gate = Gate()
    let echoed = pageJSON([longDotted: postJSON(id: longID, author: "~sampel-palnet", sent: sentMillis, text: "hello\nworld")])
    let access = PokingAccess(log: log, gate: gate) { _, _ in echoed }
    let threads = GroupsThreads(client: GroupsClient(access), me: me, clock: { sentAt })
    let sending = Task { await threads.send("hello\nworld", to: .channel(nest)) }
    await settle { await log.pokes.isEmpty == false }
    let expected = try #require(GroupsWrites.post(nest: nest, text: "hello\nworld", author: me, sent: sentAt))
    #expect(await log.pokes == [SentPoke(app: expected.app, mark: expected.mark, json: expected.json)])
    let pending = threads.pending(.channel(nest))
    #expect(pending.count == 1)
    #expect(pending.first?.text == "hello\nworld")
    #expect(pending.first?.state == .sending)
    gate.release()
    await sending.value
    #expect(threads.pending(.channel(nest)).isEmpty)
    #expect(threads.channel(nest)?.value?.posts.map(\.id) == [try #require(PostID(longID))])
    #expect(await log.pokes.count == 1)
}

@MainActor
@Test func aFailedSendKeepsItsTextAndRetrySendsItAgain() async throws {
    let nest = try #require(writeNest)
    let log = PokeLog()
    await log.fail(["channel-action-2"])
    let access = PokingAccess(log: log) { _, _ in pageJSON([:]) }
    let threads = GroupsThreads(client: GroupsClient(access), me: try ship("~sampel-palnet"), clock: { sentAt })
    threads.setDraft("keep this", for: .channel(nest))
    await threads.sendDraft(.channel(nest))
    #expect(threads.draft(.channel(nest)) == "")
    let failed = try #require(threads.pending(.channel(nest)).first)
    #expect(failed.state == .failed)
    #expect(failed.text == "keep this")
    await log.fail([])
    await threads.retry(failed.id, in: .channel(nest))
    #expect(await log.pokes.count == 2)
    #expect(threads.pending(.channel(nest)).first?.state == .sending)
    threads.discard(failed.id, in: .channel(nest))
    #expect(threads.pending(.channel(nest)).isEmpty)
}

private actor ChannelPages {
    private(set) var page: JSONValue? = pageJSON([:])

    func set(_ page: JSONValue?) { self.page = page }
    func read() throws -> JSONValue {
        guard let page else { throw AeroError.http(status: 503, body: "") }
        return page
    }
}

@MainActor
@Test(arguments: [AeroError.outcomeUnknown, .pokeTimedOut])
func retryingAPostThatMayHaveLandedLooksForItBeforeSendingAgain(_ failure: AeroError) async throws {
    let nest = try #require(writeNest)
    let log = PokeLog()
    let pages = ChannelPages()
    let access = PokingAccess(log: log) { _, _ in try await pages.read() }
    var now = sentAt
    let threads = GroupsThreads(client: GroupsClient(access), me: try ship("~sampel-palnet"), clock: {
        defer { now += 60 }
        return now
    })
    threads.channelsLive = true
    await threads.load(nest)
    await log.fail(["channel-action-2"], with: failure)
    await threads.send("hello", to: .channel(nest))
    let failed = try #require(threads.pending(.channel(nest)).first)
    #expect(failed.state == .failed)
    await log.fail([])

    await pages.set(nil)
    await threads.retry(failed.id, in: .channel(nest))
    #expect(threads.pending(.channel(nest)).map(\.state) == [.failed])
    #expect(await log.pokes.count == 1)

    await pages.set(pageJSON([longDotted: postJSON(id: longID, author: "~sampel-palnet", sent: sentMillis, text: "hello")]))
    await threads.retry(failed.id, in: .channel(nest))
    #expect(threads.pending(.channel(nest)).isEmpty)
    #expect(threads.channel(nest)?.value?.posts.count == 1)
    #expect(await log.pokes.count == 1)
}

@MainActor
@Test func retryingAPostThatDidNotLandSendsTheSameTextAgain() async throws {
    let nest = try #require(writeNest)
    let me = try ship("~sampel-palnet")
    let log = PokeLog()
    let access = PokingAccess(log: log) { _, _ in pageJSON([:]) }
    var now = sentAt
    let threads = GroupsThreads(client: GroupsClient(access), me: me, clock: {
        defer { now += 60 }
        return now
    })
    await log.fail(["channel-action-2"], with: .outcomeUnknown)
    await threads.send("hello", to: .channel(nest))
    let failed = try #require(threads.pending(.channel(nest)).first)
    await log.fail([])
    await threads.retry(failed.id, in: .channel(nest))
    let resent = try #require(GroupsWrites.post(nest: nest, text: "hello", author: me, sent: sentAt + 60))
    #expect(await log.pokes.last == SentPoke(app: resent.app, mark: resent.mark, json: resent.json))
    await threads.retry(failed.id, in: .channel(nest))
    #expect(await log.pokes.count == 2)
}

@MainActor
@Test func aFailedFirstPostShowsInAnEmptyChannel() async throws {
    let nest = try #require(writeNest)
    let log = PokeLog()
    await log.fail(["channel-action-2"])
    let access = PokingAccess(log: log) { _, _ in pageJSON([:]) }
    let threads = GroupsThreads(client: GroupsClient(access), me: try ship("~sampel-palnet"), clock: { sentAt })
    await threads.load(nest)
    #expect(threads.channel(nest)?.value?.posts.isEmpty == true)
    #expect(EmptyChannel(nest.kind, pending: threads.pending(.channel(nest))) == .notice("No posts yet."))
    await threads.send("keep this", to: .channel(nest))
    let failed = try #require(threads.pending(.channel(nest)).first)
    #expect(failed.state == .failed)
    #expect(EmptyChannel(nest.kind, pending: threads.pending(.channel(nest))) == .pending([failed]))
}

@MainActor
@Test func theComposerCanSendAgainOnceTheShipAcceptsAPostItsHostHasNotEchoed() async throws {
    let nest = try #require(writeNest)
    let log = PokeLog()
    let gate = Gate()
    let access = PokingAccess(log: log, gate: gate) { _, _ in pageJSON([:]) }
    let threads = GroupsThreads(client: GroupsClient(access), me: try ship("~sampel-palnet"), clock: { sentAt })
    threads.channelsLive = true
    let composer = ComposerModel(place: .channel(nest), threads: threads)
    composer.text = "first"
    let sending = try #require(composer.submit())
    await settle { await log.pokes.isEmpty == false }
    composer.text = "second"
    #expect(!composer.showsSend)
    gate.release()
    await sending.value
    #expect(threads.pending(.channel(nest)).map(\.text) == ["first"])
    #expect(composer.showsSend)
}

@MainActor
@Test func whitespaceDraftsSendNothing() async throws {
    let nest = try #require(writeNest)
    let log = PokeLog()
    let access = PokingAccess(log: log) { _, _ in pageJSON([:]) }
    let threads = GroupsThreads(client: GroupsClient(access), me: try ship("~sampel-palnet"), clock: { sentAt })
    await threads.send("  \n ", to: .channel(nest))
    #expect(threads.pending(.channel(nest)).isEmpty)
    #expect(await log.pokes.isEmpty)
}

@MainActor
@Test func reactingTogglesOursOnThenOffAndRollsBackOnFailure() async throws {
    let nest = try #require(writeNest)
    let me = try ship("~sampel-palnet")
    let post = try #require(PostID(longID))
    let log = PokeLog()
    let page = pageJSON([longDotted: postJSON(id: longID, author: "~nocsyx-lassul", sent: sentMillis, text: "hi", reacts: ["~hastuc-dibtux": "👍"])])
    let access = PokingAccess(log: log) { _, _ in page }
    let threads = GroupsThreads(client: GroupsClient(access), me: me, clock: { sentAt })
    await threads.load(nest)
    let target = ReactTarget(post: post, reply: nil)
    await threads.toggleReaction("👍", on: target, in: nest)
    let lit = try #require(threads.post(nest: nest, id: post)?.reactions.first { $0.emoji == "👍" })
    #expect(lit.ships.contains(me))
    #expect(lit.count == 2)
    await threads.toggleReaction("👍", on: target, in: nest)
    #expect(threads.post(nest: nest, id: post)?.reactions.first { $0.emoji == "👍" }?.ships.contains(me) == false)
    let on = GroupsWrites.react(nest: nest, post: post, reply: nil, emoji: "👍", ship: me)
    let off = GroupsWrites.unreact(nest: nest, post: post, reply: nil, ship: me)
    #expect(await log.pokes == [
        SentPoke(app: on.app, mark: on.mark, json: on.json),
        SentPoke(app: off.app, mark: off.mark, json: off.json),
    ])
    let before = threads.post(nest: nest, id: post)?.reactions
    await log.fail(["channel-action-2"])
    await threads.toggleReaction("🔥", on: target, in: nest)
    #expect(threads.post(nest: nest, id: post)?.reactions == before)
    #expect(await log.pokes.count == 3)
}

private actor PokeQueue {
    private var waiting: [CheckedContinuation<Void, Error>] = []
    var count: Int { waiting.count }

    func wait() async throws {
        try await withCheckedThrowingContinuation { waiting.append($0) }
    }

    func finishFirst(failing: Bool) {
        let next = waiting.removeFirst()
        if failing { next.resume(throwing: AeroError.pokeRejected("nack")) } else { next.resume() }
    }
}

private struct QueuedAccess: ShipAccess {
    let queue: PokeQueue
    let page: JSONValue

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse { throw AeroError.closed }
    func fetchJSON(path: ShipPath) async throws -> JSONValue { throw AeroError.closed }
    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription { throw AeroError.closed }
    func unsubscribe(_ subscription: Subscription) async throws {}
    func scry(app: Term, path: ShipPath) async throws -> JSONValue { page }
    func poke(app: Term, mark: Term, json: JSONValue) async throws { try await queue.wait() }
}

@MainActor
@Test(arguments: [
    (["👍", "👍"], [true, true], nil as String?),
    (["👍", "🔥"], [true, true], nil),
    (["👍", "🔥"], [false, true], "👍"),
    (["👍", "🔥"], [true, false], "🔥"),
])
func overlappingReactionsSettleOnWhatTheShipAccepted(_ taps: [String], _ failing: [Bool], _ settled: String?) async throws {
    let nest = try #require(writeNest)
    let me = try ship("~sampel-palnet")
    let post = try #require(PostID(longID))
    let queue = PokeQueue()
    let page = pageJSON([longDotted: postJSON(id: longID, author: "~nocsyx-lassul", sent: sentMillis, text: "hi", reacts: ["~hastuc-dibtux": "👍"])])
    let threads = GroupsThreads(client: GroupsClient(QueuedAccess(queue: queue, page: page)), me: me, clock: { sentAt })
    await threads.load(nest)
    var running: [Task<Void, Never>] = []
    for (index, emoji) in taps.enumerated() {
        running.append(Task { await threads.toggleReaction(emoji, on: ReactTarget(post: post, reply: nil), in: nest) })
        await settle { await queue.count == index + 1 }
    }
    for (index, fails) in failing.enumerated() {
        await queue.finishFirst(failing: fails)
        await running[index].value
    }
    let reactions = try #require(threads.post(nest: nest, id: post)?.reactions)
    #expect(reactions.first { $0.ships.contains(me) }?.emoji == settled)
    #expect(reactions.contains { $0.ships.contains { $0.name == "~hastuc-dibtux" } })
}

#if DEBUG
private func homeAnswer(_ app: String, _ path: String) async throws -> JSONValue {
    try await GroupsStageAccess(scene: .channel).scry(app: try Term(app), path: try ShipPath(path))
}

@MainActor
@Test func markReadFallsBackToActivityActionOneAndRemembersIt() async throws {
    let workshop = try #require(ChannelNest(GroupsFixture.workshop))
    let tidepool = try #require(GroupFlag(GroupsFixture.tidepool))
    let patterns = try #require(GroupFlag("~master-littel-wolfur/patterns"))
    let general = try #require(ChannelNest("chat/~master-littel-wolfur/general"))
    let log = PokeLog()
    await log.fail(["activity-action-2"])
    let state = GroupsState(client: GroupsClient(PokingAccess(log: log, answer: homeAnswer)))
    await state.load()
    #expect(state.phase.home?.activity.channels[workshop]?.unread.count == 9)
    #expect(state.phase.home?.group(tidepool)?.unread.count == 12)
    await state.markRead(workshop, group: tidepool)
    let read = GroupsWrites.readChannel(nest: workshop, group: tidepool)
    #expect(await log.pokes == [
        SentPoke(app: "activity", mark: "activity-action-2", json: read.json),
        SentPoke(app: "activity", mark: "activity-action-1", json: read.json),
    ])
    #expect(state.phase.home?.activity.channels[workshop]?.unread.count == 0)
    #expect(state.phase.home?.group(tidepool)?.unread.count == 3)
    await state.markRead(general, group: patterns)
    let second = GroupsWrites.readChannel(nest: general, group: patterns)
    #expect(await log.pokes.count == 3)
    #expect(await log.pokes.last == SentPoke(app: "activity", mark: "activity-action-1", json: second.json))
    #expect(state.phase.home?.activity.channels[general]?.unread.count == 0)
}

@MainActor
@Test func markReadReportsFailureWhenNeitherMarkWorks() async throws {
    let workshop = try #require(ChannelNest(GroupsFixture.workshop))
    let tidepool = try #require(GroupFlag(GroupsFixture.tidepool))
    let log = PokeLog()
    await log.fail(["activity-action-2", "activity-action-1"])
    let client = GroupsClient(PokingAccess(log: log, answer: homeAnswer))
    await #expect(throws: AeroError.pokeRejected("nack")) {
        try await client.markRead(nest: workshop, group: tidepool)
    }
    let state = GroupsState(client: client)
    await state.load()
    await state.markRead(workshop, group: tidepool)
    #expect(state.phase.home?.activity.channels[workshop]?.unread.count == 9)
}

@MainActor
@Test func markReadIsNotSentForReadChannels() async throws {
    let tea = try #require(ChannelNest("chat/~dister-littel-wolfur/tea"))
    let tidepool = try #require(GroupFlag(GroupsFixture.tidepool))
    let log = PokeLog()
    let state = GroupsState(client: GroupsClient(PokingAccess(log: log, answer: homeAnswer)))
    await state.load()
    #expect(state.phase.home?.activity.channels[tea]?.unread.count == 0)
    await state.markRead(tea, group: tidepool)
    #expect(await log.pokes.isEmpty)
}

@MainActor
@Test func foldingAndUnfoldingSendsNothing() async throws {
    let log = PokeLog()
    let client = GroupsClient(PokingAccess(log: log) { app, path in
        if app == "channels" { return try GroupsThreadFixture.respond(try ShipPath(path)) }
        return try await homeAnswer(app, path)
    })
    let state = GroupsState(client: client)
    let threads = GroupsThreads(client: client, me: try ship("~sampel-palnet"))
    await state.load()
    let selection = GroupsStage.selection(.channel)
    let nest = try #require(selection.channel)
    let flag = try #require(selection.group)
    await state.markRead(nest, group: flag)
    #expect(await log.pokes.count == 1)
    for layout in [GroupsLayout.stack, .split, .stack, .split] {
        for page in GroupsPages.visible(selection: selection, layout: layout) {
            await threads.show(page)
        }
        await state.markRead(nest, group: flag)
    }
    #expect(await log.pokes.count == 1)
}

@MainActor
@Test func theComposeScenesSeedADraftAndAPendingMessage() throws {
    let nest = try #require(ChannelNest(GroupsFixture.workshop))
    let compose = GroupsThreads(client: GroupsClient(GroupsStageAccess(scene: .compose)), me: try ship("~sampel-palnet"))
    GroupsStage.seed(.compose)(compose)
    #expect(compose.draft(.channel(nest)).contains("\n"))
    #expect(compose.pending(.channel(nest)).map(\.state) == [.sending])
    let failed = GroupsThreads(client: GroupsClient(GroupsStageAccess(scene: .composeFailed)), me: try ship("~sampel-palnet"))
    GroupsStage.seed(.composeFailed)(failed)
    #expect(failed.pending(.channel(nest)).map(\.state) == [.failed])
    #expect(GroupsScene(rawValue: "compose-failed") == .composeFailed)
}
#endif

@MainActor
@Test func sendingWithAStagedQuotePostsTheCiteAndClearsTheQuote() async throws {
    let nest = try #require(writeNest)
    let me = try ship("~sampel-palnet")
    let author = try ship("~palfun-foslup")
    let post = try #require(PostID(longID))
    let cite: Cite = .post(nest: nest, post: post, reply: nil)
    let log = PokeLog()
    let access = PokingAccess(log: log) { _, _ in pageJSON([:]) }
    let threads = GroupsThreads(client: GroupsClient(access), me: me, clock: { sentAt })
    threads.stageQuote(StagedQuote(cite: cite, author: author, text: "the thread view"), for: .channel(nest))
    let model = ComposerModel(place: .channel(nest), threads: threads)
    model.text = "agreed"
    await model.submit()?.value
    let expected = try #require(GroupsWrites.quote(nest: nest, cite: cite, text: "agreed", author: me, sent: sentAt))
    #expect(await log.pokes == [SentPoke(app: expected.app, mark: expected.mark, json: expected.json)])
    #expect(threads.quote(.channel(nest)) == nil)
    #expect(model.text == "")
    #expect(threads.draft(.channel(nest)) == "")
}

@MainActor
@Test func sendingWithoutAQuotePostsPlainText() async throws {
    let nest = try #require(writeNest)
    let me = try ship("~sampel-palnet")
    let log = PokeLog()
    let access = PokingAccess(log: log) { _, _ in pageJSON([:]) }
    let threads = GroupsThreads(client: GroupsClient(access), me: me, clock: { sentAt })
    let model = ComposerModel(place: .channel(nest), threads: threads)
    model.text = "hello"
    await model.submit()?.value
    let expected = try #require(GroupsWrites.post(nest: nest, text: "hello", author: me, sent: sentAt))
    #expect(await log.pokes == [SentPoke(app: expected.app, mark: expected.mark, json: expected.json)])
    #expect(model.text == "")
}
