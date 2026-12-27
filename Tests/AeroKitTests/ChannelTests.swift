import Foundation
import Testing
@testable import AeroKit

@Test func parserAcceptsASplitCarriageReturnAndTwoDataLines() throws {
    var parser = SSEParser()
    #expect(parser.append(Data("id: 3\r".utf8)).isEmpty)
    #expect(parser.append(Data("\ndata: {\"n\":1}\r\ndata: {\"m\":2}\r".utf8)).isEmpty)
    let frames = parser.append(Data("\n\r\n: keep\n\n".utf8))
    #expect(frames.count == 1)
    let frame = try #require(frames.first)
    #expect(frame.id == "3")
    #expect(String(decoding: frame.data, as: UTF8.self) == "{\"n\":1}\n{\"m\":2}")
}

@Test func expiredSessionLogsInOnceAndResubscribes() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    fake.expireSessions()
    fake.dropStreams()
    try await waitFor { fake.requests().filter { $0.path == "/~/login" }.count == 2 }
    try await waitFor { subscribeCount(fake) >= 2 }
    fake.pushFact(.string("back"))
    let fact = try await eventAfterRebind(subscription)
    #expect(fact == .fact(id: 1, json: .string("back"), mark: nil))
}

@Test func subscribeSendsAShipKnotAndADottedKnot() async throws {
    let (fake, session) = try await loggedIn()
    defer { fake.stop() }
    let path = try ShipPath("/groups/~zod/1.2.3")
    let subscription = try await session.subscribe(app: try Term("groups"), path: path)
    defer { withExtendedLifetime(subscription) {} }
    let put = try #require(fake.requests().last { $0.body.contains("subscribe") })
    #expect(put.body.contains("\"path\":\"/groups/~zod/1.2.3\""))
    let scry = try ShipPath("/~/negotiate/status/json")
    _ = try await session.scry(app: try Term("groups"), path: scry)
    let got = try #require(fake.requests().last { $0.method == "GET" })
    #expect(got.path == "/~/scry/groups/~/negotiate/status/json.json")
}

@Test func rejectedResubscribeFailsTheOpenStream() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    fake.setSubscribeErrors(1)
    fake.failNextChannelGets([404])
    fake.dropStreams()
    #expect(try await firstEvent(subscription) == .interrupted(id: 1))
    await #expect(throws: AeroError.subscribeRejected("no")) {
        try await firstEvent(subscription)
    }
}

@Test func pokeForbiddenOnceIsRetriedAfterLogin() async throws {
    let (fake, session) = try await loggedIn(ackTimeout: .seconds(10))
    defer { fake.stop() }
    fake.failNextChannelPuts([403])
    fake.setHoldLogin(true)
    let poke = Task {
        try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("again"))
    }
    try await waitFor { fake.requests().filter { $0.path == "/~/login" }.count == 2 }
    fake.holdNextPuts(1)
    fake.releaseLogin()
    try await waitFor { fake.heldPutCount() == 1 }
    fake.releaseHeldPuts()
    try await poke.value
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 2)
    let pokes = fake.requests().filter { $0.body.contains("\"action\":\"poke\"") }
    #expect(pokes.count == 2)
    #expect(pokes.last?.headers["cookie"] == "urbauth-~sampel-palnet=0vsession.2")
    let retry = try #require(pokes.last)
    let first = try #require(fake.requests().first { $0.path == retry.path })
    #expect(first.method == "PUT")
}

@Test func loginAfterCloseStaysClosed() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(
        shipURL: fake.url,
        ackTimeout: .seconds(2),
        ackClock: ManualClock(),
        reconnectBaseMS: 30,
        ackEvery: 20
    )
    fake.setHoldLogin(true)
    let login = Task { try await session.login(code: "lidlut-tabwed-pillex-ridrup") }
    try await waitFor { fake.requests().contains { $0.path == "/~/login" } }
    try await session.close()
    fake.releaseLogin()
    await #expect(throws: AeroError.closed) { try await login.value }
    #expect(await session.ship == nil)

    let (ship, open) = try await loggedIn(ackEvery: 100)
    defer { ship.stop() }
    let subscription = try await open.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    defer { withExtendedLifetime(subscription) {} }
    ship.setHoldLogin(true)
    ship.failNextChannelGets([403])
    ship.dropStreams()
    try await waitFor { ship.requests().filter { $0.path == "/~/login" }.count >= 2 }
    try await open.close()
    ship.releaseLogin()
    try await waitFor { await open.isSettled }
    #expect(await open.ship == nil)
    #expect(ship.liveChannelCount() == 0)
}

@Test func stalePutFailureDoesNotResetTheNewChannel() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    fake.holdNextPuts(1)
    let poke = Task {
        try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("late"))
    }
    try await waitFor { fake.heldPutCount() == 1 }
    fake.failNextChannelGets([404])
    fake.dropStreams()
    try await waitFor { subscribeCount(fake) >= 2 }
    fake.pushFact(.string("replacement ready"))
    #expect(try await eventAfterRebind(subscription) == .fact(id: 1, json: .string("replacement ready"), mark: nil))
    fake.releaseHeldPuts(status: 403)
    await #expect(throws: AeroError.outcomeUnknown) { try await poke.value }
    #expect(fake.pokeExecutions().isEmpty)
    try await waitFor { await session.isSettled }
    try await waitFor { await session.pendingCleanups == 0 }
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 1)
    fake.pushFact(.string("still"))
    let fact = try await firstEvent(subscription)
    #expect(fact == .fact(id: 1, json: .string("still"), mark: nil))
    try await session.close()
}

@Test func unsubscribeDuringRecoveryIsNotRestored() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    let first = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let second = try await session.subscribe(app: try Term("groups"), path: try ShipPath("/groups"))
    fake.holdNextPuts(1)
    fake.failNextChannelGets([404])
    fake.dropStreams()
    try await waitFor { fake.heldPutCount() == 1 }
    #expect(try await firstEvent(second) == .interrupted(id: 2))
    try await session.unsubscribe(second)
    fake.releaseHeldPuts()
    try await waitFor { await session.isSettled }
    fake.pushFact(.string("kept"))
    #expect(try await eventAfterRebind(first) == .fact(id: 1, json: .string("kept"), mark: nil))
    #expect(try await firstEvent(second) == nil)
    #expect(fake.subscriptionIDs() == [1])
    #expect(subscribeCount(fake) == 3)
    try await session.close()
}

@Test func recoveryTimesOutAnAcknowledgedWatchWaitingBehindAHeldSubscribe() async throws {
    let clock = ManualClock()
    let cap = Duration.milliseconds(1250)
    let (fake, session) = try await loggedIn(ackEvery: 100, ackTimeout: .seconds(1), firstAckCap: cap, ackClock: clock)
    defer { fake.stop() }
    let first = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let second = try await session.subscribe(app: try Term("groups"), path: try ShipPath("/groups"))
    fake.holdNextPuts(1)
    fake.failNextChannelGets([404])
    fake.dropStreams()
    try await waitFor { fake.heldPutCount() == 1 }
    #expect(try await firstEvent(second) == .interrupted(id: 2))
    clock.advance(by: cap)
    await #expect(throws: AeroError.subscribeTimedOut) { try await firstEvent(second) }
    fake.releaseHeldPuts()
    withExtendedLifetime(first) {}
    try await session.close()
}

@Test func repeatedRecoveryRestartsKeepTheCapOfAWatchThatIsNeverReached() async throws {
    let clock = ManualClock()
    let cap = Duration.milliseconds(1250)
    let (fake, session) = try await loggedIn(ackEvery: 100, ackTimeout: .seconds(1), firstAckCap: cap, ackClock: clock)
    defer { fake.stop() }
    let first = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let second = try await session.subscribe(app: try Term("groups"), path: try ShipPath("/groups"))
    fake.holdNextPuts(1)
    fake.failNextChannelGets([404])
    fake.dropStreams()
    try await waitFor { fake.heldPutCount() == 1 }
    #expect(try await firstEvent(second) == .interrupted(id: 2))
    fake.holdNextPuts(1)
    fake.releaseHeldPuts(status: 403)
    try await waitFor { fake.heldPutCount() == 1 }
    clock.advance(by: cap)
    await #expect(throws: AeroError.subscribeTimedOut) { try await firstEvent(second) }
    fake.releaseHeldPuts()
    withExtendedLifetime(first) {}
    try await session.close()
}

@Test func cancellingAPokeAndASubscribeStopsTheWait() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(
        shipURL: fake.url,
        ackTimeout: .seconds(2),
        ackClock: ManualClock(),
        reconnectBaseMS: 30,
        ackEvery: 100
    )
    try await session.login(code: "lidlut-tabwed-pillex-ridrup")
    fake.setHoldPokeAck(true)
    let poke = Task { try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("hi")) }
    try await waitFor { fake.requests().contains { $0.body.contains("\"action\":\"poke\"") } }
    poke.cancel()
    await #expect(throws: CancellationError.self) { try await poke.value }

    fake.setHoldWatchAck(true)
    let watch = Task { try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges")) }
    try await waitFor { subscribeCount(fake) >= 1 }
    watch.cancel()
    await #expect(throws: CancellationError.self) { try await watch.value }
}

@Test func unsubscribeFailureStaysRetryable() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    fake.failNextChannelPuts([500])
    await #expect(throws: AeroError.http(status: 500, body: "no")) {
        try await session.unsubscribe(subscription)
    }
    try await waitForRenewalAndRetryUnsubscribe(fake, session, subscription)
}

@Test func unsubscribeLostResponseStaysRetryable() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    fake.failNextAcceptedChannelPutResponse(status: 500)
    await #expect(throws: AeroError.http(status: 500, body: "upstream response lost")) {
        try await session.unsubscribe(subscription)
    }
    try await waitForRenewalAndRetryUnsubscribe(fake, session, subscription)
}

private func waitForRenewalAndRetryUnsubscribe(
    _ fake: FakeEyre, _ session: AeroSession, _ subscription: Subscription
) async throws {
    try await waitFor {
        let ids = fake.subscriptionIDs()
        return subscribeCount(fake) == 2 && ids.count == 1 && ids.first != 1
    }
    try await session.unsubscribe(subscription)
    try await waitFor { fake.subscriptionIDs().isEmpty }
}

@Test func malformedEventFailsTheStreamAndIsStillAcked() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 0)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    fake.pushRaw(#"{"id":1}"#)
    await #expect(throws: AeroError.malformedEvent("response")) {
        try await firstEvent(subscription)
    }
    try await waitFor { ackBodies(fake).contains { $0.contains("\"event-id\":1") } }
}

@Test func closeWaitsForThePokeThatWouldRecreateTheChannel() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    fake.holdNextPuts(1)
    let poke = Task { try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("late")) }
    try await waitFor { fake.heldPutCount() == 1 }
    let closed = Task { try await session.close() }
    try await waitFor { await session.ship == nil }
    fake.releaseHeldPuts()
    try await closed.value
    await #expect(throws: AeroError.closed) { try await poke.value }
    #expect(fake.liveChannelCount() == 0)
}

@Test func shipRemembersAcksUnsubscribesAndReaps() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 20)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    try await waitFor { fake.subscriptionIDs() == [1] }
    for number in 1...20 {
        fake.pushFact(.int(Int64(number)))
    }
    try await waitFor { fake.ackedEvent() == 20 }
    try await session.unsubscribe(subscription)
    try await waitFor { fake.subscriptionIDs().isEmpty }
    let recoveries = await session.recoveries
    fake.reap()
    fake.dropStreams()
    #expect(fake.liveChannelCount() == 0)
    try await waitFor { await session.recoveries > recoveries }
    fake.failNextChannelPuts([403])
    try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("hi"))
    #expect(fake.liveChannelCount() == 1)
}

@Test func reapedWatchDoesNotTimeOutTheReplacement() async throws {
    let clock = ManualClock()
    let (fake, session) = try await loggedIn(ackTimeout: .seconds(1), ackClock: clock)
    defer { fake.stop() }
    fake.setHoldWatchAck(true)
    fake.holdNextSubscribeResponse()
    let watch = Task {
        try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    }
    defer { watch.cancel() }
    try await waitFor { fake.heldSubscribeResponseCount() == 1 }
    let oldUID = try #require(channelUID(fake.requests()))
    clock.advance(by: .milliseconds(750))
    fake.reap()
    fake.releaseSubscribeResponses()

    try await waitFor { subscribeCount(fake) == 2 }
    let replacement = try #require(fake.requests().last { $0.body.contains("\"subscribe\"") })
    let uid = String(replacement.path.dropFirst("/~/channel/".count))
    try #require(uid != oldUID)
    clock.advance(by: .milliseconds(500))
    try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .null)

    fake.releaseWatchAcks()
    let subscription = try await watch.value
    clock.advance(by: .seconds(3))
    fake.pushFact(.string("replacement"), uid: uid, subscription: 1)
    #expect(try await firstEvent(subscription) == .fact(id: 1, json: .string("replacement"), mark: nil))
    try await session.close()
}

@Test func repeatedRebindsCannotExtendTheFirstAckPastItsCap() async throws {
    let clock = ManualClock()
    let (fake, session) = try await loggedIn(ackTimeout: .seconds(1), firstAckCap: .milliseconds(1250), ackClock: clock)
    defer { fake.stop() }
    try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .null)
    fake.setHoldWatchAck(true)
    let finished = CloseFlag()
    let watch = Task {
        defer { finished.done = true }
        return try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    }
    defer { watch.cancel() }
    try await waitFor { subscribeCount(fake) == 1 }

    try await rebindUntilJustBeforeAckCap(fake, clock)
    #expect(!finished.done)
    clock.advance(by: .milliseconds(1))
    try await waitFor { finished.done }
    await #expect(throws: AeroError.subscribeTimedOut) { try await watch.value }
    try await session.close()
}

@Test func repeatedRebindsCannotExtendTheRenewalAckPastItsCap() async throws {
    let clock = ManualClock()
    let (fake, session) = try await loggedIn(ackTimeout: .seconds(1), firstAckCap: .milliseconds(1250), ackClock: clock)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    clock.advance(by: .seconds(5))
    fake.setHoldWatchAck(true)
    fake.dropStreams()
    #expect(try await firstEvent(subscription) == .interrupted(id: 1))
    try await waitFor { subscribeCount(fake) == 2 }

    try await rebindUntilJustBeforeAckCap(fake, clock)
    clock.advance(by: .milliseconds(1))
    await #expect(throws: AeroError.subscribeTimedOut) { try await firstEvent(subscription) }
    try await session.close()
}

private func rebindUntilJustBeforeAckCap(_ fake: FakeEyre, _ clock: ManualClock) async throws {
    for step in [500, 500, 249] {
        let before = subscribeCount(fake)
        clock.advance(by: .milliseconds(step))
        fake.dropStreams()
        try await waitFor { subscribeCount(fake) == before + 1 }
    }
}

@Test func acknowledgedRenewalStartsAFreshAckWindowOnTheNextRebind() async throws {
    let clock = ManualClock()
    let cap = Duration.milliseconds(1250)
    let (fake, session) = try await loggedIn(ackTimeout: .seconds(1), firstAckCap: cap, ackClock: clock)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    func acknowledgeAndReadFact(_ value: Int64) async throws {
        fake.releaseWatchAcks()
        fake.pushFact(.int(value))
        let event = try await eventAfterRebind(subscription)
        let id = try #require(fake.subscriptionIDs().first)
        #expect(event == .fact(id: id, json: .int(value), mark: nil))
    }

    fake.setHoldWatchAck(true)
    fake.dropStreams()
    try await waitFor { subscribeCount(fake) == 2 }
    try await acknowledgeAndReadFact(1)
    clock.advance(by: cap + .milliseconds(300))

    fake.setHoldWatchAck(true)
    fake.dropStreams()
    try await waitFor { subscribeCount(fake) == 3 }
    clock.advance(by: .milliseconds(999))
    try await acknowledgeAndReadFact(2)
    try await session.close()
}

@Test func proxyAndAuthErrorsRestartTheEventStream() async throws {
    let (fake, session) = try await loggedIn()
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    for status in [503, 401] {
        fake.failNextChannelGets([status])
        let before = channelGets(fake)
        fake.dropStreams()
        try await waitFor { channelGets(fake) > before }
        if status == 401 {
            try await waitFor { fake.requests().filter { $0.path == "/~/login" }.count >= 2 }
            try await waitFor { subscribeCount(fake) >= 2 }
        } else {
            try await waitFor { channelGets(fake) > before + 1 }
        }
        try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("hi"))
    }
    try await session.close()
    #expect(try await eventAfterRebind(subscription) == nil)
    let gets = fake.requests().filter { $0.method == "GET" && $0.path.hasPrefix("/~/channel/") }
    #expect(gets.count >= 3)
}

@Test func pokeBeforeLoginSendsNothing() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    await #expect(throws: AeroError.notAuthenticated) {
        try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("hi"))
    }
    #expect(fake.requests().isEmpty)
}

@Test func pokeAckResolvesAndNamesTheShip() async throws {
    let (fake, session) = try await loggedIn()
    defer { fake.stop() }
    try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("hi"))
    let put = try #require(fake.requests().last { $0.method == "PUT" })
    #expect(put.body.contains("\"ship\":\"sampel-palnet\""))
    #expect(put.body.contains("\"action\":\"poke\""))
    #expect(put.headers["cookie"] == "urbauth-~sampel-palnet=0vsession.1")
}

@Test func pokeErrorRejects() async throws {
    let (fake, session) = try await loggedIn()
    defer { fake.stop() }
    fake.setNextPokeError("nope")
    await #expect(throws: AeroError.pokeRejected("nope")) {
        try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("hi"))
    }
}

@Test func pokeAckTimeoutFailsThePoke() async throws {
    let clock = ManualClock()
    let timeout = Duration.milliseconds(200)
    let (fake, session) = try await loggedIn(ackEvery: 20, ackTimeout: timeout, ackClock: clock)
    defer { fake.stop() }
    fake.setHoldPokeAck(true)
    let pending = Task {
        try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("hi"))
    }
    defer { pending.cancel() }
    try await waitFor { fake.pokeExecutions() == ["hi"] }
    clock.advance(by: timeout)
    await #expect(throws: AeroError.pokeTimedOut) { try await pending.value }
}

@Test func subscribeAckTimeoutFailsTheWatch() async throws {
    let clock = ManualClock()
    let timeout = Duration.milliseconds(200)
    let (fake, session) = try await loggedIn(ackEvery: 20, ackTimeout: timeout, ackClock: clock)
    defer { fake.stop() }
    fake.setHoldWatchAck(true)
    let pending = Task {
        try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    }
    defer { pending.cancel() }
    try await waitFor { subscribeCount(fake) == 1 }
    clock.advance(by: timeout)
    await #expect(throws: AeroError.subscribeTimedOut) { try await pending.value }
}

@Test func subscribeYieldsFactThenKickEndsTheStream() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 20)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    fake.pushFact(.object(["n": .int(1)]))
    let fact = try await firstEvent(subscription)
    #expect(fact == .fact(id: 1, json: .object(["n": .int(1)]), mark: nil))
    fake.pushKick()
    let kick = try await firstEvent(subscription)
    #expect(kick == .kick(id: 1))
    let done = try await firstEvent(subscription)
    #expect(done == nil)
}

@Test func ackFiresOnceWhenTheGapPassesTwenty() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 20)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    for number in 1...19 {
        fake.pushFact(.int(Int64(number)))
        let fact = try await firstEvent(subscription)
        #expect(fact == .fact(id: 1, json: .int(Int64(number)), mark: nil))
    }
    #expect(ackBodies(fake).isEmpty)
    fake.pushFact(.int(20))
    try await waitFor { !ackBodies(fake).isEmpty }
    #expect(ackBodies(fake) == [#"[{"action":"ack","event-id":20}]"#])
}

@Test func reconnectDropsAnEventItAlreadyApplied() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    fake.pushFact(.string("a"))
    let first = try await firstEvent(subscription)
    #expect(first == .fact(id: 1, json: .string("a"), mark: nil))
    fake.setResendPrevious(true)
    fake.dropStreams()
    #expect(try await firstEvent(subscription) == .interrupted(id: 1))
    try await waitFor {
        fake.requests().contains { $0.headers["last-event-id"] == "1" }
    }
    // The reopened stream renews the watch as subscription 2; the resent fact is neither new nor its.
    try await waitFor { subscribeCount(fake) == 2 && fake.subscriptionIDs() == [2] }
    fake.pushFact(.string("b"))
    #expect(try await firstEvent(subscription) == .watchAck(id: 2, result: .ok))
    let second = try await firstEvent(subscription)
    #expect(second == .fact(id: 2, json: .string("b"), mark: nil))
}

@Test func reapedChannelOpensANewOneWithoutLoggingIn() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let firstUID = try #require(channelUID(fake.requests()))
    fake.failNextChannelGets([404])
    fake.dropStreams()
    try await waitFor { subscribeCount(fake) >= 2 }
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 1)
    let subscribes = fake.requests().filter { $0.body.contains("\"action\":\"subscribe\"") }
    let secondUID = String(try #require(subscribes.last).path.dropFirst("/~/channel/".count))
    #expect(secondUID != firstUID)
    fake.pushFact(.string("later"))
    let fact = try await eventAfterRebind(subscription)
    #expect(fact == .fact(id: 1, json: .string("later"), mark: nil))
}

@Test func reboundWatchReportsItsNewAckBeforeLaterFacts() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    fake.pushFact(.string("before"))
    #expect(try await firstEvent(subscription) == .fact(id: 1, json: .string("before"), mark: nil))
    fake.failNextChannelGets([404])
    fake.dropStreams()
    try await waitFor { subscribeCount(fake) >= 2 }
    #expect(try await firstEvent(subscription) == .interrupted(id: 1))
    let ack = try await firstEvent(subscription)
    guard case .watchAck(_, .ok)? = ack else {
        Issue.record("expected the rebind ack, got \(String(describing: ack))")
        return
    }
    fake.pushFact(.string("after"))
    #expect(try await firstEvent(subscription) == .fact(id: 1, json: .string("after"), mark: nil))
    try await session.close()
}

/// An established watch hears that its channel is gone before the session signs in again or
/// resubscribes; only the replacement ack says it is live again.
@Test(arguments: [404, 403])
func lostWatchReportsTheInterruptionBeforeItsReplacement(_ status: Int) async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer {
        fake.releaseLogin()
        fake.releaseHeldPuts()
        fake.stop()
    }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    fake.pushFact(.string("before"))
    #expect(try await firstEvent(subscription) == .fact(id: 1, json: .string("before"), mark: nil))
    let oldUID = try #require(channelUID(fake.requests()))
    fake.setHoldWatchAck(true)
    if status == 403 {
        fake.setHoldLogin(true)
    } else {
        fake.holdNextPuts(1)
    }
    fake.failNextChannelGets([status])
    fake.dropStreams()
    #expect(try await firstEvent(subscription) == .interrupted(id: 1))
    if status == 403 {
        // The sign-in is held, so no replacement subscribe can have been sent yet.
        #expect(subscribeCount(fake) == 1)
        try await waitFor { fake.requests().filter { $0.path == "/~/login" }.count == 2 }
        #expect(subscribeCount(fake) == 1)
        fake.releaseLogin()
    } else {
        // The replacement subscribe is held, so the loss was not inferred from its success.
        try await waitFor { fake.heldPutCount() == 1 }
        #expect(subscribeCount(fake) == 2)
        fake.releaseHeldPuts()
    }
    try await waitFor { subscribeCount(fake) == 2 }
    let replacement = try #require(fake.requests().last { $0.body.contains("\"subscribe\"") })
    let uid = String(replacement.path.dropFirst("/~/channel/".count))
    #expect(uid != oldUID)
    try await waitFor { fake.hasStream(uid) && fake.subscriptionIDs() == [1] }
    fake.releaseWatchAcks()
    #expect(try await firstEvent(subscription) == .watchAck(id: 1, result: .ok))
    fake.pushFact(.string("after"))
    #expect(try await firstEvent(subscription) == .fact(id: 1, json: .string("after"), mark: nil))
    try await session.close()
}

enum SecondLoss: Sendable {
    case reaped
    case idle
}

/// A second loss while a sibling's resubscribe is held reaches the watch that already reconciled on the
/// replacement at once, not when the held PUT lets the queued recovery run.
@Test(arguments: [SecondLoss.reaped, .idle])
func secondLossDuringRebindInterruptsTheReconciledWatchAtOnce(_ loss: SecondLoss) async throws {
    let (fake, session) = try await loggedIn(
        ackEvery: 100, ackTimeout: .seconds(10),
        idleLimit: loss == .idle ? .seconds(3) : .seconds(45)
    )
    defer {
        fake.releaseHeldPuts()
        fake.stop()
    }
    let first = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let second = try await session.subscribe(app: try Term("groups"), path: try ShipPath("/groups"))
    fake.holdThePutAfterNextAccepted()
    if loss == .reaped {
        fake.failNextChannelGets([404])
        fake.dropStreams()
    }
    try await waitFor { fake.heldPutCount() == 1 }
    #expect(try await firstEvent(first) == .interrupted(id: 1))
    #expect(try await firstEvent(first) == .watchAck(id: 1, result: .ok))
    let replacement = try #require(fake.requests().last { $0.body.contains("\"subscribe\"") })
    let uid = String(replacement.path.dropFirst("/~/channel/".count))
    fake.pushFact(.string("early"), uid: uid, subscription: 1)
    #expect(try await firstEvent(first) == .fact(id: 1, json: .string("early"), mark: nil))
    if loss == .reaped {
        fake.failNextChannelGets([404])
        fake.dropStreams()
    }
    #expect(try await firstEvent(first) == .interrupted(id: 1))
    #expect(fake.heldPutCount() == 1)
    #expect(subscribeCount(fake) == 4)
    fake.releaseHeldPuts()
    #expect(try await firstEvent(first) == .watchAck(id: 1, result: .ok))
    try await waitFor { await session.isSettled }
    let latest = try #require(fake.requests().last { $0.body.contains("\"subscribe\"") })
    let latestUID = String(latest.path.dropFirst("/~/channel/".count))
    #expect(latestUID != uid)
    #expect(subscribeCount(fake) == 6)
    fake.pushFact(.string("after"), uid: latestUID, subscription: 1)
    #expect(try await firstEvent(first) == .fact(id: 1, json: .string("after"), mark: nil))
    fake.pushFact(.string("second after"), uid: latestUID, subscription: 2)
    #expect(try await eventAfterRebind(second) == .fact(id: 2, json: .string("second after"), mark: nil))
    try await session.close()
}

/// A stream that drops and reconnects on the same channel interrupts its watch. The reopened stream's
/// 200 does not end the interruption: the watch subscribes again under a new id on the same channel and
/// resumes on that subscription's ack. The old subscription's buffered fact is never delivered.
@Test func droppedStreamInterruptsUntilTheSameChannelRenewsTheWatch() async throws {
    try await assertSameChannelReconnect(failingFirst: nil)
}

@Test func retryableStreamStatusInterruptsUntilTheSameChannelRenewsTheWatch() async throws {
    try await assertSameChannelReconnect(failingFirst: 503)
}

private func assertSameChannelReconnect(failingFirst status: Int?) async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer {
        fake.releaseStreamHeaders()
        fake.stop()
    }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let uid = try #require(channelUID(fake.requests()))
    fake.pushFact(.string("before"))
    #expect(try await firstEvent(subscription) == .fact(id: 1, json: .string("before"), mark: nil))
    if let status { fake.failNextChannelGets([status]) }
    fake.holdNextStreamHeaders(1)
    fake.dropStreams()
    try await waitFor { fake.heldStreamHeaderCount() == 1 }
    #expect(try await firstEvent(subscription) == .interrupted(id: 1))
    fake.pushFact(.string("missed"))
    // The reconnect is still held: the interruption did not wait for it.
    #expect(fake.heldStreamHeaderCount() == 1)
    #expect(subscribeCount(fake) == 1)
    fake.releaseStreamHeaders()
    #expect(try await firstEvent(subscription) == .watchAck(id: 2, result: .ok))
    fake.pushFact(.string("after"))
    #expect(try await firstEvent(subscription) == .fact(id: 2, json: .string("after"), mark: nil))
    let gets = fake.requests().filter { $0.method == "GET" && $0.path.hasPrefix("/~/channel/") }
    #expect(gets.count == (status == nil ? 2 : 3))
    #expect(gets.allSatisfy { $0.path == "/~/channel/\(uid)" })
    #expect(gets.dropFirst().allSatisfy { $0.headers["last-event-id"] == "1" })
    let renewal = try #require(fake.requests().last { $0.body.contains("\"action\":\"subscribe\"") })
    #expect(renewal.path == "/~/channel/\(uid)")
    #expect(renewal.body.contains("\"action\":\"unsubscribe\"") && renewal.body.contains("\"subscription\":1"))
    #expect(subscribeCount(fake) == 2)
    #expect(fake.subscriptionIDs() == [2])
    #expect(channelUID(fake.requests()) == uid)
    #expect(!fake.requests().contains { $0.body.contains("\"delete\"") })
    try await session.close()
}

/// The reopened stream's 200 proves the channel, not the subscription: while the stream was down the
/// ship may have queued a fact and then a quit for it. The watch hears nothing at the headers, nothing of
/// the superseded subscription, and resumes only on the ack of the subscription made after the reopen.
@Test func reopenedStreamResumesOnlyOnTheRenewedSubscriptionsAck() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100, ackTimeout: .seconds(5))
    defer {
        fake.releaseStreamBodies()
        fake.stop()
    }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let uid = try #require(channelUID(fake.requests()))
    let log = EventLog(subscription)
    fake.pushFact(.string("before"))
    let before = ChannelEvent.fact(id: 1, json: .string("before"), mark: nil)
    try await waitFor { log.events == [before] }
    fake.holdNextStreamBodies(1)
    fake.dropStreams()
    try await waitFor { log.events == [before, .interrupted(id: 1)] }
    fake.pushRaw(#"{"id":1,"json":"stale","response":"diff"}"#)
    fake.pushRaw(#"{"id":1,"response":"quit"}"#)
    // The reconnect's headers are sent; its body, carrying the fact and the quit, is held.
    try await waitFor { fake.heldStreamBodyCount() == 1 }
    try await waitFor { subscribeCount(fake) == 2 || log.events.count > 2 }
    #expect(log.events == [before, .interrupted(id: 1)])
    let renewal = try #require(fake.requests().last { $0.body.contains("\"action\":\"subscribe\"") })
    #expect(renewal.path == "/~/channel/\(uid)")
    #expect(renewal.body.contains("\"action\":\"unsubscribe\"") && renewal.body.contains("\"subscription\":1"))
    try await waitFor { fake.subscriptionIDs() == [2] }
    fake.releaseStreamBodies()
    try await waitFor { log.events.count == 3 }
    fake.pushFact(.string("after"))
    try await waitFor { log.events.count == 4 }
    #expect(log.events == [
        before,
        .interrupted(id: 1),
        .watchAck(id: 2, result: .ok),
        .fact(id: 2, json: .string("after"), mark: nil),
    ])
    #expect(!fake.requests().contains { $0.body.contains("\"delete\"") })
    try await session.close()
}

/// A fact of the superseded subscription that arrives after the resume, for instance a replayed
/// `add-stack` after the consumer's full read, is dropped; the renewed subscription's facts pass.
@Test func supersededSubscriptionFactAfterTheResumeIsDropped() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let log = EventLog(subscription)
    fake.dropStreams()
    try await waitFor { log.events.contains { if case .watchAck = $0 { true } else { false } } }
    fake.pushRaw(#"{"id":1,"json":"stale","response":"diff"}"#)
    fake.pushFact(.string("fresh"))
    try await waitFor { log.events.contains { if case .fact(_, .string("fresh"), _) = $0 { true } else { false } } }
    #expect(log.events == [
        .interrupted(id: 1),
        .watchAck(id: 2, result: .ok),
        .fact(id: 2, json: .string("fresh"), mark: nil),
    ])
    try await session.close()
}

/// A once-only form that names a watch is sent only while the session holds that watch live. An outage
/// the session has already seen refuses the form unsent, though nothing has read the event that reports
/// it; once the subscription made after the outage is acknowledged, the form is sent.
@Test func onceOnlyFormIsRefusedUnsentWhileItsWatchIsInterrupted() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer {
        fake.releaseStreamHeaders()
        fake.stop()
    }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let saved = ShipResponse(status: 200, contentType: "text/html", body: Data("saved".utf8))
    fake.scriptRoute("/apps/seer/actions/answer", method: "POST", responses: [saved, saved])
    let path = try ShipPath("/apps/seer/actions/answer")
    let form = ShipRequest.postOnce(Data("answer=good".utf8), contentType: "application/x-www-form-urlencoded", whileLive: subscription.id)
    func forms() -> Int { fake.requests().filter { $0.path == "/apps/seer/actions/answer" }.count }
    #expect(try await session.request(form, path: path) == saved)
    #expect(forms() == 1)
    fake.holdNextStreamHeaders(1)
    fake.dropStreams()
    // The session has read the drop once it reconnects; no event is read from the subscription here.
    try await waitFor { fake.heldStreamHeaderCount() == 1 }
    await #expect(throws: ShipRequestNotSent(reason: .watchNotLive)) { try await session.request(form, path: path) }
    #expect(forms() == 1)
    // A subscription the session does not hold is not live either.
    let foreign = Subscription(events: AsyncThrowingStream { $0.finish() })
    await #expect(throws: ShipRequestNotSent(reason: .watchNotLive)) {
        try await session.request(.postOnce(Data("answer=good".utf8), contentType: "application/x-www-form-urlencoded",
                                            whileLive: foreign.id), path: path)
    }
    #expect(forms() == 1)
    fake.releaseStreamHeaders()
    #expect(try await firstEvent(subscription) == .interrupted(id: 1))
    #expect(try await firstEvent(subscription) == .watchAck(id: 2, result: .ok))
    #expect(try await session.request(form, path: path) == saved)
    #expect(forms() == 2)
    try await session.close()
}

/// Two drops in a row. The first reopen renews the watch as 2, but the stream drops again before 2's ack is
/// read. The ship may have acked 2 and then ended it: the next stream's replay carries that ack, and the quit
/// can come later. That ack proves nothing. Forms that need the watch are refused until it resumes on the
/// ack of the subscription made after the second reopen, and 2's late quit is nothing to it.
@Test func ackOfARenewalCutOffByASecondDropProvesNothing() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100, ackTimeout: .seconds(5))
    defer {
        fake.releaseStreamBodies()
        fake.releaseStreamHeaders()
        fake.stop()
    }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let log = EventLog(subscription)
    let saved = ShipResponse(status: 200, contentType: "text/html", body: Data("saved".utf8))
    fake.scriptRoute("/apps/seer/actions/answer", method: "POST", responses: [saved])
    let path = try ShipPath("/apps/seer/actions/answer")
    let form = ShipRequest.postOnce(Data("answer=good".utf8), contentType: "application/x-www-form-urlencoded", whileLive: subscription.id)
    func forms() -> Int { fake.requests().filter { $0.path == "/apps/seer/actions/answer" }.count }
    // The first reopen sends its headers, so the watch is renewed as 2, but holds its body: 2's ack, queued
    // by the ship, is not read on it.
    fake.holdNextStreamBodies(1)
    fake.dropStreams()
    try await waitFor { fake.heldStreamBodyCount() == 1 && fake.subscriptionIDs() == [2] }
    // The second drop comes before that ack is read. The next reopen holds its headers, then its body.
    fake.holdNextStreamHeaders(1)
    fake.holdNextStreamBodies(1)
    fake.dropStreams()
    try await waitFor { fake.heldStreamHeaderCount() == 1 }
    await #expect(throws: ShipRequestNotSent(reason: .watchNotLive)) { try await session.request(form, path: path) }
    fake.releaseStreamHeaders()
    // The second reopen renews the watch again, as 4, before anything of its replay is read.
    try await waitFor { fake.heldStreamBodyCount() == 1 && fake.subscriptionIDs() == [4] }
    await #expect(throws: ShipRequestNotSent(reason: .watchNotLive)) { try await session.request(form, path: path) }
    #expect(log.events == [.interrupted(id: 1)])
    fake.releaseStreamBodies()
    // The replay carries 2's ack, then 4's: only 4's ends the outage.
    try await waitFor { log.events.count >= 2 }
    #expect(log.events == [.interrupted(id: 1), .watchAck(id: 4, result: .ok)])
    fake.pushRaw(#"{"id":2,"response":"quit"}"#)
    fake.pushFact(.string("after"))
    try await waitFor { log.events.count >= 3 }
    #expect(log.events == [
        .interrupted(id: 1),
        .watchAck(id: 4, result: .ok),
        .fact(id: 4, json: .string("after"), mark: nil),
    ])
    #expect(forms() == 0)
    #expect(try await session.request(form, path: path) == saved)
    #expect(forms() == 1)
    try await session.close()
}

/// A subscription whose first ack is still unread when the stream drops. While the stream is down the ship
/// acks it and then ends it; the next stream's replay carries both. The replayed ack completes nothing: the
/// subscribe call resumes on the ack of the subscription made after the reopen, and the quit is nothing to it.
@Test func firstAckReplayedAfterADropDoesNotCompleteTheSubscribe() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100, ackTimeout: .seconds(5))
    defer {
        fake.releaseStreamHeaders()
        fake.stop()
    }
    fake.setHoldWatchAck(true)
    let pending = Task { try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges")) }
    try await waitFor { channelUID(fake.requests()).map { fake.hasStream($0) } == true && fake.subscriptionIDs() == [1] }
    fake.holdNextStreamHeaders(1)
    fake.dropStreams()
    try await waitFor { fake.heldStreamHeaderCount() == 1 }
    fake.releaseWatchAcks()
    fake.pushRaw(#"{"id":1,"response":"quit"}"#)
    fake.releaseStreamHeaders()
    let subscription = try await pending.value
    fake.pushFact(.string("live"))
    #expect(try await firstEvent(subscription) == .fact(id: 2, json: .string("live"), mark: nil))
    #expect(fake.subscriptionIDs() == [2])
    let renewal = try #require(fake.requests().last { $0.body.contains("\"action\":\"subscribe\"") })
    #expect(renewal.body.contains("\"action\":\"unsubscribe\"") && renewal.body.contains("\"subscription\":1"))
    try await session.close()
}

/// The ship applied a removal but its reply was lost. An error does not show that the leave did not happen,
/// so the ack that arrived while the removal was pending proves nothing: the restored watch stays
/// interrupted, forms that need it are refused, and it resumes only on the ack of a new subscription.
@Test func removalWhoseReplyWasLostRestoresTheWatchOnlyOnANewSubscription() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100, ackTimeout: .seconds(5))
    defer {
        fake.releaseHeldPuts()
        fake.stop()
    }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let log = EventLog(subscription)
    let saved = ShipResponse(status: 200, contentType: "text/html", body: Data("saved".utf8))
    fake.scriptRoute("/apps/seer/actions/answer", method: "POST", responses: [saved])
    let path = try ShipPath("/apps/seer/actions/answer")
    let form = ShipRequest.postOnce(Data("answer=good".utf8), contentType: "application/x-www-form-urlencoded", whileLive: subscription.id)
    func forms() -> Int { fake.requests().filter { $0.path == "/apps/seer/actions/answer" }.count }
    // A drop renews the watch as 2; the ship holds 2's ack for now.
    fake.setHoldWatchAck(true)
    fake.dropStreams()
    try await waitFor { log.events == [.interrupted(id: 1)] && fake.subscriptionIDs() == [2] }
    try await waitFor { await session.pendingSubscribeAttempts == 0 }
    fake.holdNextPuts(1)
    let removal = Task { try await session.unsubscribe(subscription) }
    try await waitFor { fake.heldPutCount() == 1 }
    // 2's ack arrives while the removal is pending.
    let bytes = await session.receivedStreamBytes
    fake.releaseWatchAcks()
    try await waitFor { await session.receivedStreamBytes >= bytes + #"{"id":2,"ok":"ok","response":"subscribe"}"#.utf8.count }
    // The ship applies the leave of 2, and the reply is lost.
    fake.releaseHeldPutsApplied(respondingWith: 502)
    await #expect(throws: AeroError.http(status: 502, body: "upstream response lost")) { try await removal.value }
    await #expect(throws: ShipRequestNotSent(reason: .watchNotLive)) { try await session.request(form, path: path) }
    // The restored watch renews (leaving 2 again, subscribing as 5) and resumes on 5's ack.
    try await waitFor { log.events.count >= 2 }
    #expect(log.events == [.interrupted(id: 1), .watchAck(id: 5, result: .ok)])
    #expect(fake.subscriptionIDs() == [5])
    #expect(forms() == 0)
    #expect(try await session.request(form, path: path) == saved)
    #expect(forms() == 1)
    try await session.close()
}

/// Removal starts, the stream drops (before or during the removal) and reopens while the unsubscribe PUT
/// is outstanding, and that PUT fails. The restored watch has heard its interruption, by the time the
/// removal fails at the latest, gets nothing of the subscription it was leaving, resumes on its
/// renewal's ack, and keeps working across a later drop.
@Test(arguments: [true, false])
func failedRemovalAcrossAReopenRestoresAWatchOwedItsResume(_ dropBeforeRemoval: Bool) async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100, ackTimeout: .seconds(5))
    defer {
        fake.releaseStreamHeaders()
        fake.releaseHeldPuts()
        fake.stop()
    }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let log = EventLog(subscription)
    fake.holdNextStreamHeaders(1)
    if dropBeforeRemoval {
        fake.dropStreams()
        try await waitFor { log.events == [.interrupted(id: 1)] }
    }
    fake.holdNextPuts(1)
    let removal = Task { try await session.unsubscribe(subscription) }
    try await waitFor { fake.heldPutCount() == 1 }
    if !dropBeforeRemoval {
        fake.dropStreams()
    }
    try await waitFor { fake.heldStreamHeaderCount() == 1 }
    // A watch whose removal is pending hears nothing of the outage yet.
    #expect(log.events == (dropBeforeRemoval ? [.interrupted(id: 1)] : []))
    // The ship's buffered fact for the subscription being removed.
    let stale = #"{"id":1,"json":"during removal","response":"diff"}"#
    fake.pushRaw(stale)
    let bytes = await session.receivedStreamBytes
    fake.releaseStreamHeaders()
    try await waitFor { await session.receivedStreamBytes >= bytes + stale.utf8.count }
    fake.releaseHeldPuts(status: 500)
    await #expect(throws: AeroError.http(status: 500, body: "no")) { try await removal.value }
    // The failed unsubscribe used id 2, so the renewal subscribes as 3.
    try await waitFor { log.events.count >= 2 }
    #expect(log.events == [.interrupted(id: 1), .watchAck(id: 3, result: .ok)])
    fake.pushFact(.string("restored"))
    try await waitFor { log.events.count >= 3 }
    fake.dropStreams()
    try await waitFor { log.events.count >= 5 }
    fake.pushFact(.string("again"))
    try await waitFor { log.events.count >= 6 }
    #expect(log.events == [
        .interrupted(id: 1),
        .watchAck(id: 3, result: .ok),
        .fact(id: 3, json: .string("restored"), mark: nil),
        .interrupted(id: 3),
        .watchAck(id: 5, result: .ok),
        .fact(id: 5, json: .string("again"), mark: nil),
    ])
    #expect(fake.subscriptionIDs() == [5])
    try await session.close()
}

@Test func forbiddenChannelLogsInOnceAndResubscribes() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    fake.failNextChannelGets([403])
    fake.dropStreams()
    try await waitFor { fake.requests().filter { $0.path == "/~/login" }.count == 2 }
    try await waitFor { subscribeCount(fake) >= 2 }
    fake.pushFact(.string("again"))
    let fact = try await eventAfterRebind(subscription)
    #expect(fact == .fact(id: 1, json: .string("again"), mark: nil))
    let puts = fake.requests().filter { $0.method == "PUT" && $0.body.contains("subscribe") }
    #expect(puts.count >= 2)
    #expect(puts.last?.headers["cookie"] == "urbauth-~sampel-palnet=0vsession.2")
}

@Test func secondForbiddenChannelStops() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    fake.failNextChannelGets([403, 403])
    fake.dropStreams()
    #expect(try await firstEvent(subscription) == .interrupted(id: 1))
    await #expect(throws: AeroError.forbidden) {
        try await firstEvent(subscription)
    }
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 2)
}

@Test func unsubscribeTellsTheShip() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    try await session.unsubscribe(subscription)
    try await waitFor { fake.requests().contains { $0.body.contains("unsubscribe") } }
    let body = try #require(fake.requests().last { $0.body.contains("unsubscribe") }?.body)
    #expect(body.contains("\"subscription\":1"))
}

@Test func closeDeletesTheChannelOnce() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    defer { withExtendedLifetime(subscription) {} }
    try await session.close()
    try await session.close()
    let deletes = fake.requests().filter { $0.body.contains("\"delete\"") }
    #expect(deletes.count == 1)
    #expect(deletes[0].method == "PUT")
}

@Test func cancelledSubscribeDoesNotKillTheRemappedSibling() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("hi"))
    fake.setHoldWatchAck(true)
    let first = Task {
        try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    }
    let second = Task {
        try await session.subscribe(app: try Term("groups"), path: try ShipPath("/groups"))
    }
    try await waitFor { subscribeCount(fake) >= 2 }
    let oldUID = try #require(channelUID(fake.requests()))
    try await waitFor { fake.hasStream(oldUID) && fake.subscriptionIDs().count == 2 }
    fake.failNextChannelGets([404])
    fake.dropStreams()
    try await waitFor { subscribeCount(fake) >= 4 }
    let replacement = try #require(fake.requests().last { $0.body.contains("\"subscribe\"") })
    let uid = String(replacement.path.dropFirst("/~/channel/".count))
    #expect(uid != oldUID)
    try await waitFor { fake.hasStream(uid) && fake.subscriptionIDs().count == 2 }
    first.cancel()
    await #expect(throws: CancellationError.self) { try await first.value }
    fake.releaseWatchAcks()
    let subscription = try await second.value
    try await waitFor { fake.subscriptionIDs().count == 1 }
    let id = try #require(fake.subscriptionIDs().first)
    fake.pushFact(.string("sibling"), uid: uid, subscription: id)
    guard case let .fact(_, json, _) = try await firstEvent(subscription) else {
        Issue.record("remapped sibling ended")
        return
    }
    #expect(json == .string("sibling"))
    try await session.close()
}

@Test func staleUnsubscribeDoesNotDropTheReplacement() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    let kept = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let leaving = try await session.subscribe(app: try Term("groups"), path: try ShipPath("/groups"))
    fake.holdNextPuts(1)
    let unsub = Task { try await session.unsubscribe(leaving) }
    try await waitFor { fake.heldPutCount() == 1 }
    fake.failNextChannelGets([404])
    fake.dropStreams()
    try await waitFor { subscribeCount(fake) >= 3 }
    fake.pushFact(.string("replacement ready"))
    #expect(try await eventAfterRebind(kept) == .fact(id: 1, json: .string("replacement ready"), mark: nil))
    fake.releaseHeldPuts()
    try await unsub.value
    #expect(try await firstEvent(leaving) == nil)
    fake.pushFact(.string("kept"))
    let fact = try await firstEvent(kept)
    #expect(fact == .fact(id: 1, json: .string("kept"), mark: nil))
}

@Test func cancelDuringForbiddenRecoverySkipsTheRetry() async throws {
    let (fake, session) = try await loggedIn()
    defer { fake.stop() }
    fake.failNextChannelPuts([403])
    fake.setHoldLogin(true)
    let poke = Task {
        try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("late"))
    }
    try await waitFor { fake.requests().filter { $0.path == "/~/login" }.count >= 2 }
    poke.cancel()
    await #expect(throws: CancellationError.self) { try await poke.value }
    fake.releaseLogin()
    try await waitFor { await session.isSettled }
    let pokes = fake.requests().filter { $0.body.contains("\"action\":\"poke\"") }
    #expect(pokes.count == 1)
}

@Test func retiredPutCannotRecreateTheChannelAfterDelete() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let oldUID = try #require(channelUID(fake.requests()))
    fake.holdNextPuts(1)
    let poke = Task {
        try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("late"))
    }
    try await waitFor { fake.heldPutCount() == 1 }
    fake.failNextChannelGets([404])
    fake.dropStreams()
    try await waitFor { subscribeCount(fake) >= 2 }
    fake.pushFact(.string("replacement ready"))
    #expect(try await eventAfterRebind(subscription) == .fact(id: 1, json: .string("replacement ready"), mark: nil))
    #expect(fake.requests().contains { $0.path == "/~/channel/\(oldUID)" && $0.body.contains("\"delete\"") } == false)
    fake.releaseHeldPuts()
    try await waitFor {
        fake.requests().contains { $0.path == "/~/channel/\(oldUID)" && $0.body.contains("\"delete\"") }
    }
    try await waitFor { !fake.channelLive(oldUID) }
    await #expect(throws: AeroError.outcomeUnknown) { try await poke.value }
    #expect(fake.pokeExecutions() == ["late"])
    #expect(fake.requests().filter { $0.body.contains("\"action\":\"poke\"") }.count == 1)
    try await session.close()
}

@Test func repeatedUnauthorizedFailsTheOpenSubscription() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    fake.failNextChannelGets([401, 401])
    fake.dropStreams()
    #expect(try await firstEvent(subscription) == .interrupted(id: 1))
    await #expect(throws: AeroError.unauthorized) {
        try await firstEvent(subscription)
    }
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 2)
}

@Test(arguments: [false, true])
func malformedFactUnsubscribesOnlyItsWatch(_ rejectUnsubscribe: Bool) async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    let broken = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let healthy = try await session.subscribe(app: try Term("groups"), path: try ShipPath("/groups"))
    let uid = try #require(channelUID(fake.requests()))
    if rejectUnsubscribe { fake.failNextChannelPuts([503]) }
    fake.pushRaw(#"{"id":1,"response":"diff"}"#)
    await #expect(throws: AeroError.malformedEvent("json")) {
        try await firstEvent(broken)
    }
    try await waitFor {
        fake.requests().contains {
            $0.path == "/~/channel/\(uid)"
                && $0.body.contains("\"action\":\"unsubscribe\"")
                && $0.body.contains("\"subscription\":1")
        }
    }
    if rejectUnsubscribe {
        #expect(fake.subscriptionIDs() == [1, 2])
    } else {
        try await waitFor { fake.subscriptionIDs() == [2] }
    }
    fake.pushFact(.string("other"))
    #expect(try await firstEvent(healthy) == .fact(id: 2, json: .string("other"), mark: nil))
    #expect(channelUID(fake.requests()) == uid)
    try await session.close()
    #expect(fake.liveChannelCount() == 0)
    #expect(fake.requests().contains { $0.path == "/~/channel/\(uid)" && $0.body.contains("\"delete\"") })
}

@Test func cancelSubscribeUnsubscribesOnTheShip() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    fake.setHoldWatchAck(true)
    let watch = Task {
        try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    }
    try await waitFor { subscribeCount(fake) >= 1 }
    watch.cancel()
    await #expect(throws: CancellationError.self) { try await watch.value }
    try await waitFor { fake.requests().contains { $0.body.contains("unsubscribe") } }
    #expect(fake.subscriptionIDs().isEmpty)
}

@Test func cancelReturnedSubscriptionStreamUnsubscribesOnTheShip() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    #expect(fake.subscriptionIDs() == [1])
    let reader = Task {
        for try await _ in subscription.events {}
    }
    reader.cancel()
    _ = await reader.result
    try await waitFor { fake.subscriptionIDs().isEmpty }
    #expect(fake.requests().contains {
        $0.method == "PUT"
            && $0.body.contains("\"action\":\"unsubscribe\"")
            && $0.body.contains("\"subscription\":1")
    })
    try await session.close()
}

@Test func unsubscribeBeforeSubscribePUTSettlesSendsOnlyOnce() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100, ackTimeout: .seconds(10))
    defer { fake.stop() }
    let initial = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    try await session.unsubscribe(initial)
    try await waitFor { await session.pendingSubscribeAttempts == 0 }
    fake.holdNextSubscribeResponse()
    let watch = try await session.subscribe(app: try Term("seer"), path: try ShipPath("/seertile"))
    #expect(fake.heldSubscribeResponseCount() == 1)
    #expect(await session.pendingSubscribeAttempts == 1)
    let id = try #require(fake.subscriptionIDs().first)
    try await session.unsubscribe(watch)
    #expect(fake.subscriptionIDs().isEmpty)
    fake.releaseSubscribeResponses()
    try await waitFor { await session.pendingSubscribeAttempts == 0 }
    let unsubscribes = fake.requests().filter {
        $0.method == "PUT"
            && $0.body.contains("\"action\":\"unsubscribe\"")
            && $0.body.contains("\"subscription\":\(id)")
    }
    #expect(unsubscribes.count == 1)
    #expect(fake.subscriptionIDs().isEmpty)
    #expect(try await firstEvent(watch) == nil)
    try await session.close()
}

@Test(arguments: [false, true])
func unsubscribeWaitsForReplacementWatchInstallation(_ throughScope: Bool) async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100, ackTimeout: .seconds(10))
    defer { fake.stop() }
    let first = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let scope = ModuleScope(session)
    let access: any ShipAccess = throughScope ? scope : session
    let second = try await access.subscribe(app: try Term("seer"), path: try ShipPath("/seertile"), ship: nil)
    fake.holdThePutAfterNextAccepted()
    fake.failNextChannelGets([404])
    fake.dropStreams()
    try await waitFor { fake.heldPutCount() == 1 }
    #expect(try await firstEvent(second) == .interrupted(id: 2))
    let replacement = try #require(fake.requests().last { $0.body.contains("\"action\":\"subscribe\"") })
    let finished = CloseFlag()
    let cleanup = Task {
        defer { finished.done = true }
        if throughScope {
            await scope.end()
        } else {
            try await session.unsubscribe(second)
        }
    }
    try await waitFor { await session.deferredUnsubscribes == 1 || finished.done }
    #expect(!fake.requests().contains {
        $0.path == replacement.path && $0.body.contains("\"action\":\"unsubscribe\"")
    })
    #expect(fake.subscriptionIDs() == [1])
    fake.releaseHeldPuts()
    try await cleanup.value
    try await waitFor { await session.pendingSubscribeAttempts == 0 }
    try await waitFor { await session.isSettled }
    #expect(fake.subscriptionIDs() == [1])
    let unsubscribes = fake.requests().filter {
        $0.path == replacement.path
            && $0.body.contains("\"action\":\"unsubscribe\"")
            && $0.body.contains("\"subscription\":2")
    }
    #expect(unsubscribes.count == 1)
    #expect(try await firstEvent(second) == nil)
    fake.pushFact(.string("still live"), uid: String(replacement.path.dropFirst("/~/channel/".count)), subscription: 1)
    #expect(try await eventAfterRebind(first) == .fact(id: 1, json: .string("still live"), mark: nil))
    try await session.close()
}

@Test func initialSubscribeCancellationDefersUnsubscribeUntilPUTSettles() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100, ackTimeout: .seconds(10))
    defer { fake.stop() }
    fake.holdNextPuts(1)
    let pending = Task {
        try await session.subscribe(app: try Term("seer"), path: try ShipPath("/seertile"))
    }
    try await waitFor { fake.heldPutCount() == 1 }
    pending.cancel()
    await #expect(throws: CancellationError.self) { try await pending.value }
    #expect(!fake.requests().contains { $0.body.contains("\"action\":\"unsubscribe\"") })
    fake.releaseHeldPuts()
    try await waitFor { await session.pendingSubscribeAttempts == 0 }
    #expect(fake.subscriptionIDs().isEmpty)
    #expect(fake.requests().filter {
        $0.body.contains("\"action\":\"unsubscribe\"") && $0.body.contains("\"subscription\":1")
    }.count == 1)
    try await session.close()
}

@Test func deferredUnsubscribeFailureRemainsRetryable() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100, ackTimeout: .seconds(10))
    defer { fake.stop() }
    let first = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let second = try await session.subscribe(app: try Term("seer"), path: try ShipPath("/seertile"))
    fake.holdThePutAfterNextAccepted()
    fake.failNextChannelGets([404])
    fake.dropStreams()
    try await waitFor { fake.heldPutCount() == 1 }
    #expect(try await firstEvent(second) == .interrupted(id: 2))
    let finished = CloseFlag()
    let cleanup = Task {
        defer { finished.done = true }
        try await session.unsubscribe(second)
    }
    try await waitFor { await session.deferredUnsubscribes == 1 || finished.done }
    #expect(await session.deferredUnsubscribes == 1)
    fake.holdNextPuts(1)
    fake.releaseHeldPuts()
    try await waitFor { fake.heldPutCount() == 1 }
    fake.releaseHeldPuts(status: 500)
    await #expect(throws: AeroError.http(status: 500, body: "no")) { try await cleanup.value }
    // The rebind ack reached the watch while its removal was pending, but a failed removal may have reached
    // the ship, so that ack proves nothing: the restored watch renews (leaving 2, subscribing as 4) and
    // resumes on that subscription's ack. The removal can still be retried.
    #expect(try await firstEvent(second) == .watchAck(id: 4, result: .ok))
    #expect(fake.subscriptionIDs() == [1, 4])
    try await session.unsubscribe(second)
    #expect(fake.subscriptionIDs() == [1])
    #expect(try await firstEvent(second) == nil)
    try await session.close()
    #expect(try await eventAfterRebind(first) == nil)
}

@Test func firstResubscribeAckIsNotStuckBehindTheNextPut() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    let first = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let second = try await session.subscribe(app: try Term("groups"), path: try ShipPath("/groups"))
    fake.holdThePutAfterNextAccepted()
    fake.failNextChannelGets([404])
    fake.dropStreams()
    try await waitFor { fake.heldPutCount() == 1 }
    fake.pushFact(.string("early"))
    let fact = try await eventAfterRebind(first)
    #expect(fact == .fact(id: 1, json: .string("early"), mark: nil))
    fake.releaseHeldPuts()
    try await waitFor { await session.isSettled }
    let replacement = try #require(fake.requests().last { $0.body.contains("\"subscribe\"") })
    let uid = String(replacement.path.dropFirst("/~/channel/".count))
    fake.pushFact(.string("second ready"), uid: uid, subscription: 2)
    #expect(try await eventAfterRebind(second) == .fact(id: 2, json: .string("second ready"), mark: nil))
    try await session.close()
}

@Test func overlappingForbiddenPokesEachRetryOnce() async throws {
    let (fake, session) = try await loggedIn()
    defer { fake.stop() }
    fake.failNextChannelPuts([403, 403])
    let first = Task {
        try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("one"))
    }
    let second = Task {
        try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("two"))
    }
    _ = try await first.value
    _ = try await second.value
    let pokes = fake.requests().filter { $0.body.contains("\"action\":\"poke\"") }
    #expect(pokes.count == 4)
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 2)
}

@Test func reapedChannelReportsParkedPokeAsUnknownWithoutReplay() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let oldUID = try #require(channelUID(fake.requests()))
    fake.setHoldPokeAck(true)
    let poke = Task {
        try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("parked"))
    }
    try await waitFor { fake.pokeExecutions() == ["parked"] }
    try await waitFor { await session.acceptedPokeCount == 1 }
    fake.failNextChannelGets([404])
    fake.dropStreams()
    await #expect(throws: AeroError.outcomeUnknown) { try await poke.value }
    try await waitFor { subscribeCount(fake) == 2 }
    let replacement = try #require(fake.requests().last { $0.body.contains("\"subscribe\"") })
    let uid = String(replacement.path.dropFirst("/~/channel/".count))
    #expect(uid != oldUID)
    try await waitFor { fake.hasStream(uid) }
    fake.pushFact(.string("recovered"), uid: uid, subscription: 1)
    #expect(try await eventAfterRebind(subscription) == .fact(id: 1, json: .string("recovered"), mark: nil))
    try await session.close()
    #expect(fake.pokeExecutions() == ["parked"])
    #expect(fake.requests().filter { $0.body.contains("\"action\":\"poke\"") }.count == 1)
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 1)
}

@Test func missingStreamHeadersRecoverOnANewChannelBeforeAckTimeout() async throws {
    let fake = FakeEyre()
    defer {
        fake.releaseStreamHeaders()
        fake.stop()
    }
    let session = AeroSession(
        shipURL: fake.url,
        ackTimeout: .seconds(5),
        ackClock: ManualClock(),
        reconnectBaseMS: 30,
        ackEvery: 100,
        idleLimit: .seconds(3)
    )
    try await fake.login(session)
    fake.holdNextStreamHeaders(1)
    fake.setSubscribeTrailingEvents([#"{"id":1,"response":"diff","json":"headers recovered"}"#])
    let watch = Task {
        try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    }
    try await waitFor { fake.heldStreamHeaderCount() == 1 }
    let first = try #require(fake.requests().first { $0.body.contains("\"subscribe\"") })
    try await waitFor { subscribeCount(fake) == 2 }
    let replacement = try #require(fake.requests().last { $0.body.contains("\"subscribe\"") })
    #expect(replacement.path != first.path)
    let subscription = try await watch.value
    #expect(try await firstEvent(subscription) == .fact(id: 1, json: .string("headers recovered"), mark: nil))
    #expect(fake.requests().filter { $0.method == "GET" && $0.path == first.path }.count == 1)
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 1)
    fake.releaseStreamHeaders()
    try await session.close()
}

@Test func secondCloseWaitsForTheSameDelete() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    fake.holdNextPuts(1)
    let poke = Task {
        try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("late"))
    }
    try await waitFor { fake.heldPutCount() == 1 }
    fake.holdNextDeletes(1)
    let flag = CloseFlag()
    let first = Task { try await session.close() }
    try await waitFor { await session.closeWaiterCount == 1 }
    let second = Task {
        try await session.close()
        flag.done = true
    }
    try await waitFor { await session.closeWaiterCount == 2 }
    #expect(flag.done == false)
    fake.releaseHeldPuts()
    try await waitFor { fake.heldPutCount() == 1 }
    #expect(await session.closeWaiterCount == 2)
    #expect(!flag.done)
    fake.releaseHeldPuts()
    try await first.value
    try await second.value
    #expect(flag.done)
    #expect(fake.liveChannelCount() == 0)
    await #expect(throws: AeroError.closed) { try await poke.value }
    #expect(fake.requests().filter { $0.body.contains("\"delete\"") }.count == 1)
}

@Test func deleteRetriesAServerFailure() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    fake.failNextChannelPuts([500])
    try await session.close()
    #expect(try await firstEvent(subscription) == nil)
    let deletes = fake.requests().filter { $0.body.contains("\"delete\"") }
    #expect(deletes.count == 2)
    #expect(fake.liveChannelCount() == 0)
}

@Test func acceptedPokeIsNotReplayedWhenTheSessionExpires() async throws {
    let (fake, session) = try await loggedIn()
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    defer { withExtendedLifetime(subscription) {} }
    fake.setHoldPokeAck(true)
    let accepted = Task {
        try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("accepted"))
    }
    try await waitFor { fake.pokeExecutions() == ["accepted"] }
    try await waitFor { await session.acceptedPokeCount == 1 }
    fake.holdNextPuts(1)
    let rejected = Task {
        try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("rejected"))
    }
    try await waitFor { fake.heldPutCount() == 1 }
    fake.expireSessions()
    fake.dropStreams()
    try await waitFor { fake.requests().filter { $0.path == "/~/login" }.count == 2 }
    fake.setHoldPokeAck(false)
    fake.releaseHeldPuts(status: 401)
    try await rejected.value
    #expect(fake.pokeExecutions() == ["accepted", "rejected"])
    await #expect(throws: AeroError.outcomeUnknown) { try await accepted.value }
}

@Test func inFlightPokeAckIsNotReplayedAfterExpiry() async throws {
    let (fake, session) = try await loggedIn()
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    fake.holdNextPuts(1)
    let poke = Task {
        try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("once"))
    }
    try await waitFor { fake.heldPutCount() == 1 }
    let recoveries = await session.recoveries
    fake.expireSessions()
    fake.dropStreams()
    try await waitFor { await session.recoveries > recoveries }
    fake.releaseHeldPutsAsAccepted()
    await #expect(throws: AeroError.outcomeUnknown) { try await poke.value }
    #expect(fake.pokeExecutions() == ["once"])
    #expect(fake.requests().filter { $0.body.contains("\"json\":\"once\"") }.count == 1)
    fake.pushFact(.string("healthy"))
    #expect(try await eventAfterRebind(subscription) == .fact(id: 1, json: .string("healthy"), mark: nil))
    try await session.close()
    #expect(try await firstEvent(subscription) == nil)
}

@Test func expiredChannelDeleteLetsCloseFinish() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let oldUID = try #require(channelUID(fake.requests()))
    fake.expireSessions()
    fake.dropStreams()
    try await waitFor { fake.requests().filter { $0.path == "/~/login" }.count == 2 }
    try await waitFor { subscribeCount(fake) >= 2 }
    defer { withExtendedLifetime(subscription) {} }
    let revived = try #require(fake.requests().last { $0.body.contains("\"action\":\"subscribe\"") })
    let newUID = String(revived.path.dropFirst("/~/channel/".count))
    try await session.close()
    try await session.close()
    #expect(await session.ship == nil)
    #expect(fake.channelLive(newUID) == false)
    #expect(fake.requests().filter { $0.path == "/~/channel/\(oldUID)" && $0.body.contains("\"delete\"") }.count == 1)
    await #expect(throws: AeroError.closed) {
        try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("later"))
    }
}

@Test func transientStreamStatusStaysOnTheChannel() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let uid = try #require(channelUID(fake.requests()))
    fake.failNextChannelGets([504, 429])
    fake.dropStreams()
    try await waitFor { channelGets(fake) >= 4 }
    #expect(fake.requests().filter { $0.method == "GET" && $0.path == "/~/channel/\(uid)" }.count >= 4)
    #expect(fake.requests().contains { $0.body.contains("\"delete\"") } == false)
    try await waitFor { fake.subscriptionIDs() == [2] }
    fake.pushFact(.string("still"))
    #expect(try await firstEvent(subscription) == .interrupted(id: 1))
    #expect(try await firstEvent(subscription) == .watchAck(id: 2, result: .ok))
    let fact = try await firstEvent(subscription)
    #expect(fact == .fact(id: 2, json: .string("still"), mark: nil))
}

@Test func terminalStreamStatusDeletesTheChannel() async throws {
    let (fake, session) = try await loggedIn()
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let uid = try #require(channelUID(fake.requests()))
    fake.failNextChannelGets([406])
    fake.dropStreams()
    // The drop is reported before the reconnect learns the status is terminal.
    #expect(try await firstEvent(subscription) == .interrupted(id: 1))
    await #expect(throws: AeroError.http(status: 406, body: "")) {
        try await firstEvent(subscription)
    }
    try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("next"))
    try await session.close()
    #expect(fake.channelLive(uid) == false)
    #expect(fake.liveChannelCount() == 0)
}

@Test func cancelBeforeSubscribeSettlesStillUnsubscribes() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    fake.holdNextPuts(2)
    let watch = Task {
        try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    }
    try await waitFor { fake.heldPutCount() == 1 }
    watch.cancel()
    await #expect(throws: CancellationError.self) { try await watch.value }
    let earlyUnsubscribe: Bool
    do {
        try await waitFor(timeout: .milliseconds(500)) { fake.heldPutCount() == 2 }
        earlyUnsubscribe = true
    } catch {
        earlyUnsubscribe = false
    }
    if earlyUnsubscribe {
        fake.releaseNewestHeldPut()
        fake.releaseNewestHeldPut()
    } else {
        fake.releaseNewestHeldPut()
        try await waitFor { fake.heldPutCount() == 1 }
        fake.releaseNewestHeldPut()
    }
    #expect(fake.subscriptionIDs().isEmpty)
}

@Test func timeoutBeforeSubscribeSettlesStillUnsubscribes() async throws {
    let clock = ManualClock()
    let timeout = Duration.milliseconds(200)
    let (fake, session) = try await loggedIn(ackEvery: 100, ackTimeout: timeout, ackClock: clock)
    defer { fake.stop() }
    fake.holdNextPuts(1)
    let watch = Task {
        try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    }
    try await waitFor { fake.heldPutCount() == 1 }
    clock.advance(by: timeout)
    await #expect(throws: AeroError.subscribeTimedOut) { try await watch.value }
    fake.releaseHeldPuts()
    try await waitFor { fake.requests().contains { $0.body.contains("unsubscribe") } }
    #expect(fake.subscriptionIDs().isEmpty)
}

@Test func oneExpiryIsOneLoginAcrossScryAndStream() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let gets = channelGets(fake)
    fake.setHoldLogin(true)
    fake.failNextChannelGets([401])
    fake.dropStreams()
    try await waitFor { channelGets(fake) > gets }
    try await waitFor { fake.requests().filter { $0.path == "/~/login" }.count == 2 }
    fake.failNextScrys([401])
    let scry = Task {
        try await session.scry(app: try Term("docket"), path: try ShipPath("/charges"))
    }
    try await waitFor { await session.sharedLogins >= 1 }
    fake.releaseLogin()
    _ = try await scry.value
    try await waitFor { subscribeCount(fake) >= 2 }
    fake.pushFact(.string("kept"))
    let fact = try await eventAfterRebind(subscription)
    #expect(fact == .fact(id: 1, json: .string("kept"), mark: nil))
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 2)
}

@Test func closeFinishesSubscriptionStreamsCleanly() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    fake.holdNextPuts(1)
    let poke = Task {
        try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("late"))
    }
    try await waitFor { fake.heldPutCount() == 1 }
    let closed = Task { try await session.close() }
    try await waitFor { await session.ship == nil }
    fake.releaseHeldPuts()
    try await closed.value
    #expect(try await firstEvent(subscription) == nil)
    await #expect(throws: AeroError.closed) { try await poke.value }
}

@Test func silentDeleteOpensANewChannelWithoutLoggingIn() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(
        shipURL: fake.url,
        ackTimeout: .seconds(5),
        ackClock: ManualClock(),
        reconnectBaseMS: 30,
        ackEvery: 100,
        idleLimit: .milliseconds(800)
    )
    try await session.login(code: "lidlut-tabwed-pillex-ridrup")
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let uid = try #require(channelUID(fake.requests()))
    fake.setHoldPokeAck(true)
    let poke = Task {
        try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("accepted"))
    }
    try await waitFor { fake.pokeExecutions() == ["accepted"] }
    try await waitFor { await session.acceptedPokeCount == 1 }
    let received = await session.receivedStreamBytes
    fake.writeHeartbeat()
    try await waitFor { await session.receivedStreamBytes > received }
    let recoveries = await session.recoveries
    fake.reap()
    #expect(fake.requests().filter { $0.method == "GET" && $0.path == "/~/channel/\(uid)" }.count == 1)
    try await waitFor(timeout: .seconds(4)) { await session.recoveries > recoveries }
    #expect(fake.requests().filter { $0.method == "GET" && $0.path == "/~/channel/\(uid)" }.count == 1)
    try await waitFor { subscribeCount(fake) >= 2 }
    let revived = try #require(fake.requests().last { $0.body.contains("\"action\":\"subscribe\"") })
    #expect(revived.path != "/~/channel/\(uid)")
    await #expect(throws: AeroError.outcomeUnknown) { try await poke.value }
    #expect(fake.requests().filter { $0.body.contains("\"json\":\"accepted\"") }.count == 1)
    let revivedUID = String(revived.path.dropFirst("/~/channel/".count))
    fake.pushFact(.string("later"), uid: revivedUID, subscription: 1)
    #expect(try await eventAfterRebind(subscription) == .fact(id: 1, json: .string("later"), mark: nil))
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 1)
    #expect(fake.channelLive(uid) == false)
    try await session.close()
}

@Test func idleGateDrainsBufferedSignalsInOrderAcrossLateDeliveriesBeforeEnding() async {
    let count = 10_000
    let now = ContinuousClock.now
    let gate = IdleGate(limit: .zero, now: now, watchdogs: WatchdogTasks())
    for number in 0..<count {
        gate.deliver(.status(number), now: now)
    }
    for expected in 0..<count / 2 {
        guard case .signal(.status(expected)) = await gate.next() else {
            Issue.record("Expected buffered status \(expected)")
            return
        }
    }
    for number in count..<count + count / 2 {
        gate.deliver(.status(number), now: now)
    }
    gate.finish()

    for expected in count / 2..<count + count / 2 {
        guard case .signal(.status(expected)) = await gate.next() else {
            Issue.record("Expected buffered status \(expected)")
            return
        }
    }
    guard case .ended = await gate.next() else {
        Issue.record("Expected the gate to end after the last signal")
        return
    }
}

@Test func heartbeatsHoldTheChannelUntilTheyStop() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let idle = Duration.seconds(3)
    let session = AeroSession(
        shipURL: fake.url,
        ackTimeout: .seconds(2),
        ackClock: ManualClock(),
        reconnectBaseMS: 30,
        ackEvery: 100,
        idleLimit: idle
    )
    try await session.login(code: "lidlut-tabwed-pillex-ridrup")
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let uid = try #require(channelUID(fake.requests()))
    let recoveries = await session.recoveries
    let clock = ContinuousClock()
    let start = clock.now
    while clock.now - start < idle * 2 {
        let received = await session.receivedStreamBytes
        fake.writeHeartbeat()
        try await waitFor { await session.receivedStreamBytes > received }
        try await Task.sleep(for: .milliseconds(20))
    }
    try #require(await session.recoveries == recoveries)
    #expect(channelUID(fake.requests()) == uid)
    fake.setSubscribeTrailingEvents([#"{"id":1,"response":"diff","json":"held"}"#])
    try await waitFor { await session.recoveries > recoveries }
    let revived = try #require(fake.requests().last { $0.body.contains("\"action\":\"subscribe\"") })
    #expect(revived.path != "/~/channel/\(uid)")
    #expect(try await eventAfterRebind(subscription) == .fact(id: 1, json: .string("held"), mark: nil))
}

@Test func scryDuringAndAfterCloseSendsNothing() async throws {
    let (fake, session) = try await loggedIn()
    defer { fake.stop() }
    fake.holdNextPuts(1)
    let poke = Task {
        try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .null)
    }
    try await waitFor { fake.heldPutCount() == 1 }
    let closing = Task { try await session.close() }
    try await waitFor { await session.ship == nil }
    await #expect(throws: AeroError.closed) {
        try await session.scry(app: try Term("docket"), path: try ShipPath("/charges"))
    }
    fake.releaseHeldPuts()
    try await closing.value
    await #expect(throws: AeroError.closed) { try await poke.value }
    await #expect(throws: AeroError.closed) {
        try await session.scry(app: try Term("docket"), path: try ShipPath("/charges"))
    }
    #expect(!fake.requests().contains { $0.path.hasPrefix("/~/scry/") })
}

@Test func completedRetirementsDoNotAccumulateBeforeClose() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    for _ in 0..<3 {
        let uid = try #require(channelUID(fake.requests()))
        let count = subscribeCount(fake)
        fake.failNextChannelGets([404])
        fake.dropStreams()
        try await waitFor { subscribeCount(fake) > count && !fake.channelLive(uid) }
        try await waitFor { await session.pendingCleanups == 0 }
    }
    fake.pushFact(.string("survived"))
    #expect(try await eventAfterRebind(subscription) == .fact(id: 1, json: .string("survived"), mark: nil))
    try await session.close()
}

@Test func failedCleanupRemainsAvailableForCloseRetry() async throws {
    let (fake, session) = try await loggedIn()
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    fake.failNextChannelDeletes([500, 500])
    try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .null)
    await #expect(throws: AeroError.http(status: 500, body: "no")) {
        try await session.close()
    }
    #expect(await session.pendingCleanups == 1)
    #expect(fake.requests().filter { $0.body.contains("\"delete\"") }.count == 2)
    try await session.close()
    #expect(await session.pendingCleanups == 0)
    #expect(fake.liveChannelCount() == 0)
    #expect(fake.requests().filter { $0.body.contains("\"delete\"") }.count == 3)
    #expect(try await firstEvent(subscription) == nil)
}

@Test func closeSendsAgainTheDeleteThatFailedInTheBackground() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let oldUID = try #require(channelUID(fake.requests()))
    fake.failNextChannelDeletes([500, 500])
    fake.failNextChannelGets([404])
    fake.dropStreams()
    fake.pushFact(.string("rebuilt"))
    try await waitFor { subscribeCount(fake) == 2 }
    try await waitFor { fake.requests().filter { $0.body.contains("\"delete\"") }.count == 2 }
    try await waitFor { await session.deletesUnderway == 0 }
    try await session.close()
    #expect(!fake.channelLive(oldUID))
    #expect(fake.liveChannelCount() == 0)
    #expect(await session.pendingCleanups == 0)
    _ = subscription
}

@Test(arguments: ["{}", #"{"id":"bad"}"#, #"{"id":-1}"#, "{"])
func unattributableMalformedEventRecoversChannelConsumers(_ payload: String) async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    let first = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let second = try await session.subscribe(app: try Term("groups"), path: try ShipPath("/groups"))
    let oldUID = try #require(channelUID(fake.requests()))
    fake.setHoldPokeAck(true)
    let poke = Task {
        try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("pending"))
    }
    try await waitFor { await session.acceptedPokeCount == 1 }
    fake.pushRaw(payload)
    await #expect(throws: AeroError.outcomeUnknown) { try await poke.value }
    try await waitFor { subscribeCount(fake) == 4 }
    let replacement = try #require(fake.requests().last { $0.body.contains("\"subscribe\"") })
    let newUID = String(replacement.path.dropFirst("/~/channel/".count))
    #expect(newUID != oldUID)
    try await waitFor {
        !fake.channelLive(oldUID)
            && fake.requests().contains { $0.path == "/~/channel/\(oldUID)" && $0.body.contains("\"delete\"") }
    }
    #expect(fake.liveChannelCount() == 1)
    #expect(fake.subscriptionIDs() == [1, 2])
    fake.pushRaw(#"{"id":1,"response":"diff","json":"first recovered"}"#)
    fake.pushRaw(#"{"id":2,"response":"diff","json":"second recovered"}"#)
    #expect(try await eventAfterRebind(first) == .fact(id: 1, json: .string("first recovered"), mark: nil))
    #expect(try await eventAfterRebind(second) == .fact(id: 2, json: .string("second recovered"), mark: nil))
    #expect(fake.pokeExecutions() == ["pending"])
    #expect(fake.requests().filter { $0.body.contains("\"action\":\"poke\"") }.count == 1)
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 1)
    try await session.close()
}

/// An unattributable malformed event loses the channel at once, but its recovery starts only after a
/// backoff. A poke started inside that backoff waits for the replacement and is sent once, there; it is
/// never sent on the lost channel, whose acks the session no longer reads.
@Test func pokeStartedDuringMalformedBackoffRunsOnTheReplacement() async throws {
    let gate = RecoveryGate()
    let (fake, session) = try await loggedIn(
        ackEvery: 100, reconnectBaseMS: 800, ackTimeout: .seconds(10),
        recoveryStarting: { await gate.pauseOnce() }
    )
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let oldUID = try #require(channelUID(fake.requests()))
    let log = EventLog(subscription)
    fake.pushRaw("{}")
    try await waitFor { log.events == [.interrupted(id: 1)] }
    // Loss is detected and the backoff has not ended.
    #expect(!(await gate.reached))
    let poke = Task {
        try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("fresh"))
    }
    try await waitFor(timeout: .seconds(3)) { await gate.reached }
    #expect(!fake.requests().contains { $0.body.contains("\"action\":\"poke\"") })
    await gate.release()
    try await poke.value
    let pokes = fake.requests().filter { $0.body.contains("\"action\":\"poke\"") }
    #expect(pokes.count == 1)
    #expect(pokes.allSatisfy { $0.path != "/~/channel/\(oldUID)" })
    #expect(fake.pokeExecutions() == ["fresh"])
    try await waitFor { log.events.count == 2 }
    #expect(log.events == [.interrupted(id: 1), .watchAck(id: 1, result: .ok)])
    try await session.close()
}

/// The reader that meets an unattributable malformed event loses the channel in that turn, before the
/// stream is torn down. A poke started while the teardown is still running waits for the replacement and
/// is sent once, there, never on the channel whose acks nothing reads any more.
@Test func pokeStartedWhileAMalformedStreamIsTornDownRunsOnTheReplacement() async throws {
    let teardown = RecoveryGate()
    let (fake, session) = try await loggedIn(
        ackEvery: 100, ackTimeout: .seconds(10),
        streamTeardown: { await teardown.pauseOnce() }
    )
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let oldUID = try #require(channelUID(fake.requests()))
    fake.pushRaw("{}")
    try await waitFor { await teardown.reached }
    let form = ShipRequest.postOnce(Data("answer=good".utf8), contentType: "application/x-www-form-urlencoded", whileLive: subscription.id)
    await #expect(throws: ShipRequestNotSent(reason: .watchNotLive)) {
        try await session.request(form, path: try ShipPath("/apps/seer/actions/answer"))
    }
    let poke = Task {
        try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("fresh"))
    }
    try await waitFor { await session.parkedWork == 1 }
    #expect(!fake.requests().contains { $0.body.contains("\"action\":\"poke\"") })
    await teardown.release()
    try await poke.value
    let pokes = fake.requests().filter { $0.body.contains("\"action\":\"poke\"") }
    #expect(pokes.count == 1)
    #expect(pokes.allSatisfy { $0.path != "/~/channel/\(oldUID)" })
    #expect(fake.pokeExecutions() == ["fresh"])
    #expect(!fake.requests().contains { $0.path == "/apps/seer/actions/answer" })
    try await session.close()
}

/// The ship chooses event ids. One at `Int.max` before anything was acked is acked like any other gap
/// wider than the ack interval; computing that gap must not trap.
@Test func eventIDAtIntMaxBeforeAnyAckIsAcked() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    fake.respondToNextChannelGets([(status: 200, body: "id: \(Int.max)\ndata: {\"id\":1,\"ok\":\"ok\",\"response\":\"subscribe\"}\n\n")])
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    try await waitFor { fake.requests().contains { $0.method == "PUT" && $0.body.contains("\"ack\"") && $0.body.contains("\(Int.max)") } }
    _ = subscription
    try await session.close()
}

@Test func malformedEventsForUnknownWiresLeaveChannelHealthy() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 0)
    defer { fake.stop() }
    let leaving = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    try await session.unsubscribe(leaving)
    try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .null)
    let pokeRequest = try #require(fake.requests().last { $0.body.contains("\"poke\"") })
    let actions = try JSONValue.parse(Data(pokeRequest.body.utf8))
    guard case let .array(items) = actions, case let .object(fields) = items.first,
          case let .int(pokeID) = fields["id"] else {
        Issue.record("missing poke wire id")
        return
    }
    let kept = try await session.subscribe(app: try Term("groups"), path: try ShipPath("/groups"))
    let uid = try #require(channelUID(fake.requests()))
    for id in [Int64(999), 1, pokeID] {
        fake.pushRaw("{\"id\":\(id)}")
    }
    fake.pushFact(.string("healthy"))
    guard case let .fact(_, json, _) = try await firstEvent(kept) else {
        Issue.record("healthy subscription ended")
        return
    }
    #expect(json == .string("healthy"))
    #expect(channelUID(fake.requests()) == uid)
    try await session.close()
}

@Test(arguments: [408, 500, 502, 503, 504])
func executedPokeWithFailedResponseHasUnknownOutcome(_ status: Int) async throws {
    let (fake, session) = try await loggedIn()
    defer { fake.stop() }
    fake.failNextAcceptedChannelPutResponse(status: status)
    await #expect(throws: AeroError.outcomeUnknown) {
        try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("once"))
    }
    #expect(fake.pokeExecutions() == ["once"])
    #expect(fake.requests().filter { $0.body.contains("\"action\":\"poke\"") }.count == 1)
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 1)
    try await session.close()
}

@Test(arguments: [400, 404, 409, 422, 429])
func definitivelyRejectedPokeKeepsItsHTTPError(_ status: Int) async throws {
    let (fake, session) = try await loggedIn()
    defer { fake.stop() }
    fake.failNextChannelPuts([status])
    await #expect(throws: AeroError.http(status: status, body: "no")) {
        try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .null)
    }
    #expect(fake.pokeExecutions().isEmpty)
    #expect(fake.requests().filter { $0.body.contains("\"action\":\"poke\"") }.count == 1)
    try await session.close()
}

@Test func closeDeletesChannelWhoseFirstPutResponseFailed() async throws {
    let (fake, session) = try await loggedIn()
    defer { fake.stop() }
    fake.failNextAcceptedChannelPutResponse()
    await #expect(throws: AeroError.outcomeUnknown) {
        try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("executed"))
    }
    let uid = try #require(channelUID(fake.requests()))
    #expect(fake.pokeExecutions() == ["executed"])
    #expect(fake.channelLive(uid))
    #expect(channelGets(fake) == 0)
    try await session.close()
    #expect(!fake.channelLive(uid))
    #expect(fake.requests().filter { $0.path == "/~/channel/\(uid)" && $0.body.contains("\"delete\"") }.count == 1)
}

@Test(arguments: [false, true])
func closeReleasesRefreshCallersBeforeLoginReturns(_ joinedBeforeClose: Bool) async throws {
    let (fake, session) = try await loggedIn()
    defer {
        fake.releaseHeldScrys(status: 401)
        fake.releaseLogin()
        fake.stop()
    }
    fake.setHoldLogin(true)
    fake.failNextScrys([401])
    let firstDone = CloseFlag()
    let first = Task {
        defer { firstDone.done = true }
        return try await session.scry(app: try Term("docket"), path: try ShipPath("/charges"))
    }
    try await waitFor { fake.requests().filter { $0.path == "/~/login" }.count == 2 }
    fake.holdNextScrys(1)
    let secondDone = CloseFlag()
    let second = Task {
        defer { secondDone.done = true }
        return try await session.scry(app: try Term("docket"), path: try ShipPath("/charges"))
    }
    try await waitFor { fake.heldScryCount() == 1 }
    if joinedBeforeClose {
        fake.releaseHeldScrys(status: 401)
        try await waitFor { await session.sharedLogins == 1 }
    }
    try await session.close()
    if !joinedBeforeClose { fake.releaseHeldScrys(status: 401) }
    try await waitFor { firstDone.done && secondDone.done }
    await #expect(throws: AeroError.closed) { try await first.value }
    await #expect(throws: AeroError.closed) { try await second.value }
    #expect(fake.requests().filter { $0.path.hasPrefix("/~/scry/") }.count == 2)
    fake.releaseLogin()
    try await waitFor { await session.isSettled }
    #expect(await session.ship == nil)
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 2)
}

@Test func failureAfterRecoveryFinishesStartsAnotherRecovery() async throws {
    let gate = RecoveryGate()
    let (fake, session) = try await loggedIn(recoveryCompletion: { await gate.pauseOnce() })
    defer {
        Task { await gate.release() }
        fake.stop()
    }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    fake.failNextChannelGets([404])
    fake.dropStreams()
    try await waitFor { await gate.reached }
    fake.pushFact(.string("first recovery"))
    #expect(try await eventAfterRebind(subscription) == .fact(id: 1, json: .string("first recovery"), mark: nil))
    fake.failNextChannelGets([404])
    fake.dropStreams()
    try await waitFor { subscribeCount(fake) == 3 }
    fake.pushFact(.string("recovered twice"))
    #expect(try await eventAfterRebind(subscription) == .fact(id: 1, json: .string("recovered twice"), mark: nil))
    await gate.release()
    try await waitFor { await session.isSettled }
    #expect(await session.recoveries == 2)
    try await session.close()
}

@Test func failedUnsubscribeAfterRetirementFinishesTheWatch() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer {
        fake.releaseHeldPuts(status: 500)
        fake.stop()
    }
    let leaving = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let kept = try await session.subscribe(app: try Term("groups"), path: try ShipPath("/groups"))
    let oldUID = try #require(channelUID(fake.requests()))
    fake.holdNextPuts(1)
    let unsubscribe = Task { try await session.unsubscribe(leaving) }
    try await waitFor { fake.heldPutCount() == 1 }
    fake.failNextChannelGets([404])
    fake.dropStreams()
    try await waitFor { subscribeCount(fake) == 3 }
    fake.pushFact(.string("kept"))
    #expect(try await eventAfterRebind(kept) == .fact(id: 1, json: .string("kept"), mark: nil))
    fake.releaseHeldPuts(status: 500)
    try await unsubscribe.value
    #expect(try await firstEvent(leaving) == nil)
    try await waitFor { !fake.channelLive(oldUID) }
    try await waitFor { await session.isSettled }
    #expect(subscribeCount(fake) == 3)
    fake.pushFact(.string("still kept"))
    #expect(try await firstEvent(kept) == .fact(id: 1, json: .string("still kept"), mark: nil))
    #expect(fake.subscriptionIDs() == [1])
    try await session.close()
}

@Test func failedRecoveryReportsUnsettledPokeAsOutcomeUnknown() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer {
        fake.releaseHeldPutsAsAccepted()
        fake.stop()
    }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    fake.holdNextPuts(1)
    let poke = Task {
        try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("once"))
    }
    try await waitFor { fake.heldPutCount() == 1 }
    fake.failNextLogin(503)
    fake.failNextChannelGets([401])
    fake.dropStreams()
    #expect(try await firstEvent(subscription) == .interrupted(id: 1))
    await #expect(throws: AeroError.http(status: 503, body: "no")) {
        try await firstEvent(subscription)
    }
    fake.releaseHeldPutsAsAccepted()
    await #expect(throws: AeroError.outcomeUnknown) { try await poke.value }
    #expect(fake.pokeExecutions() == ["once"])
    #expect(fake.requests().filter { $0.body.contains("\"poke\"") }.count == 1)
    try await session.close()
}

@Test func failedRecoveryPreservesFailureForRejectedPoke() async throws {
    let (fake, session) = try await loggedIn()
    defer { fake.stop() }
    fake.failNextChannelPuts([401])
    fake.failNextLogin(503)
    await #expect(throws: AeroError.http(status: 503, body: "no")) {
        try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .null)
    }
    #expect(fake.pokeExecutions().isEmpty)
    try await session.close()
}

@Test func aLoginThatFailedInTransitIsTriedAgainByTheNextRequest() async throws {
    let (fake, session) = try await loggedIn()
    defer { fake.stop() }
    fake.failNextScrys([401, 401])
    fake.failNextLogin(503)
    let app = try Term("docket")
    let path = try ShipPath("/charges")
    await #expect(throws: AeroError.http(status: 503, body: "no")) { try await session.scry(app: app, path: path) }
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 2)
    _ = try await session.scry(app: app, path: path)
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 3)
    try await session.close()
}

@Test func aRefusedLoginIsNotTriedAgain() async throws {
    let (fake, session) = try await loggedIn()
    defer { fake.stop() }
    fake.failNextScrys([401, 401])
    fake.failNextLogin(400)
    let app = try Term("docket")
    let path = try ShipPath("/charges")
    await #expect(throws: AeroError.loginRejected(status: 400)) { try await session.scry(app: app, path: path) }
    await #expect(throws: AeroError.unauthorized) { try await session.scry(app: app, path: path) }
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 2)
    try await session.close()
}

@Test(arguments: [401, 403])
func oldCookieSuccessDoesNotForgiveReplacementFailure(_ status: Int) async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer {
        fake.releaseHeldScrys(status: 200, body: "{}")
        fake.stop()
    }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    fake.holdNextScrys(1)
    let oldScry = Task {
        try await session.scry(app: try Term("docket"), path: try ShipPath("/charges"))
    }
    try await waitFor { fake.heldScryCount() == 1 }
    fake.setHoldWatchAck(true)
    fake.failNextChannelGets([status])
    fake.dropStreams()
    try await waitFor { subscribeCount(fake) == 2 }
    #expect(try await firstEvent(subscription) == .interrupted(id: 1))
    let replacement = try #require(channelUID(fake.requests()))
    try await waitFor { fake.hasStream(replacement) }
    fake.releaseHeldScrys(status: 200, body: "{}")
    #expect(try await oldScry.value == .object([:]))
    fake.failNextChannelGets([status])
    fake.dropStreams()
    let expected: AeroError = status == 401 ? .unauthorized : .forbidden
    await #expect(throws: expected) { try await firstEvent(subscription) }
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 2)
    try await session.close()
}

@Test func successfulReplacementCookieAllowsLaterRefresh() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    for count in 2...3 {
        fake.failNextChannelGets([401])
        fake.dropStreams()
        try await waitFor { subscribeCount(fake) == count }
        fake.pushFact(.int(Int64(count)))
        #expect(try await eventAfterRebind(subscription) == .fact(id: 1, json: .int(Int64(count)), mark: nil))
    }
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 3)
    try await session.close()
}

@Test(arguments: [408, 429, 502, 503, 504])
func persistentTransientStreamStatusExhaustsRetries(_ status: Int) async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100, reconnectBaseMS: 1)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let uid = try #require(channelUID(fake.requests()))
    fake.setHoldPokeAck(true)
    let poke = Task {
        try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("once"))
    }
    try await waitFor { fake.pokeExecutions() == ["once"] }
    fake.failNextChannelGets(Array(repeating: status, count: 6))
    fake.dropStreams()
    #expect(try await firstEvent(subscription) == .interrupted(id: 1))
    await #expect(throws: AeroError.http(status: status, body: "")) {
        try await firstEvent(subscription)
    }
    await #expect(throws: AeroError.outcomeUnknown) { try await poke.value }
    try await waitFor { await session.pendingCleanups == 0 }
    #expect(!fake.channelLive(uid))
    #expect(channelGets(fake) == 7)
    #expect(subscribeCount(fake) == 1)
    #expect(fake.pokeExecutions() == ["once"])
    fake.setHoldPokeAck(false)
    let next = try await session.subscribe(app: try Term("groups"), path: try ShipPath("/groups"))
    #expect(channelUID(fake.requests()) != uid)
    fake.pushFact(.string("usable"))
    #expect(try await firstEvent(next) == .fact(id: 1, json: .string("usable"), mark: nil))
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 1)
    #expect(fake.requests().filter { $0.method == "GET" && $0.path == "/~/channel/\(uid)" }.count == 7)
    try await session.close()
}

@Test func streamHeadersDoNotResetTransientRetryBudget() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100, reconnectBaseMS: 1)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    fake.respondToNextChannelGets(Array(repeating: (status: 503, body: "no"), count: 5)
        + [(status: 200, body: ""), (status: 503, body: "no")])
    fake.dropStreams()
    #expect(try await firstEvent(subscription) == .interrupted(id: 1))
    // The bare 200 reopened the stream and renewed the watch, but the stream ended before the renewal's
    // ack: the 200 alone never ends the outage.
    await #expect(throws: AeroError.http(status: 503, body: "")) {
        try await firstEvent(subscription)
    }
    #expect(channelGets(fake) == 8)
    try await session.close()
}

@Test func sseCommentBytesResetTransientRetryBudget() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100, reconnectBaseMS: 1)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let uid = try #require(channelUID(fake.requests()))
    let failures = Array(repeating: (status: 503, body: "no"), count: 5)
    fake.respondToNextChannelGets(failures + [(status: 200, body: ": heartbeat\n\n")] + failures)
    fake.dropStreams()
    // The heartbeat response reopened the stream and renewed the watch as 2, but that stream ended before
    // the renewal's ack. The live stream's replay of that ack proves nothing (2's quit could follow it), so
    // the live stream renews the watch again, as 4, and the watch resumes on 4's ack.
    #expect(try await firstEvent(subscription) == .interrupted(id: 1))
    #expect(try await firstEvent(subscription) == .watchAck(id: 4, result: .ok))
    #expect(channelGets(fake) == 13)
    #expect(fake.hasStream(uid))
    #expect(fake.subscriptionIDs() == [4])
    fake.pushFact(.string("reset"), uid: uid, subscription: 4)
    #expect(try await firstEvent(subscription) == .fact(id: 4, json: .string("reset"), mark: nil))
    #expect(subscribeCount(fake) == 3)
    try await session.close()
}

@Test func closeDeadlineReleasesCallersButPreservesPutDrain() async throws {
    let limit = Duration.seconds(1)
    let (fake, session) = try await loggedIn(ackEvery: 100, closeTimeout: limit)
    defer {
        fake.releaseHeldPutsAsAccepted()
        fake.stop()
    }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let uid = try #require(channelUID(fake.requests()))
    fake.holdNextPuts(1)
    let poke = Task {
        try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("late"))
    }
    try await waitFor { fake.heldPutCount() == 1 }
    let firstDone = CloseFlag()
    let secondDone = CloseFlag()
    let start = ContinuousClock.now
    let first = Task {
        defer { firstDone.done = true }
        try await session.close()
    }
    try await waitFor { await session.closeWaiterCount == 1 }
    let second = Task {
        defer { secondDone.done = true }
        try await session.close()
    }
    try await waitFor { await session.closeWaiterCount == 2 }
    try await waitFor(timeout: .seconds(3)) { firstDone.done && secondDone.done }
    #expect(ContinuousClock.now - start >= limit)
    await #expect(throws: AeroError.closeTimedOut) { try await first.value }
    await #expect(throws: AeroError.closeTimedOut) { try await second.value }
    #expect(await session.pendingCleanups == 1)
    #expect(!fake.requests().contains { $0.body.contains("\"delete\"") })
    await #expect(throws: AeroError.closed) { try await poke.value }
    #expect(try await firstEvent(subscription) == nil)
    await #expect(throws: AeroError.closed) {
        try await session.scry(app: try Term("docket"), path: try ShipPath("/charges"))
    }
    fake.releaseHeldPutsAsAccepted()
    try await waitFor { await session.pendingCleanups == 0 }
    #expect(fake.pokeExecutions() == ["late"])
    #expect(!fake.channelLive(uid))
    try await session.close()
    #expect(fake.requests().filter { $0.body.contains("\"delete\"") }.count == 1)
}

@Test func closeDeadlineIncludesDeleteAndLaterCloseSharesCleanup() async throws {
    let limit = Duration.seconds(1)
    let (fake, session) = try await loggedIn(ackEvery: 100, closeTimeout: limit)
    defer {
        fake.releaseHeldPuts()
        fake.stop()
    }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    fake.holdNextDeletes(1)
    let done = CloseFlag()
    let closing = Task {
        defer { done.done = true }
        try await session.close()
    }
    try await waitFor { fake.heldPutCount() == 1 }
    try await waitFor(timeout: .seconds(3)) { done.done }
    await #expect(throws: AeroError.closeTimedOut) { try await closing.value }
    #expect(await session.pendingCleanups == 1)
    #expect(fake.liveChannelCount() == 1)
    let later = Task { try await session.close() }
    try await waitFor { await session.closeWaiterCount == 1 }
    fake.releaseHeldPuts()
    try await later.value
    #expect(try await firstEvent(subscription) == nil)
    #expect(await session.pendingCleanups == 0)
    #expect(fake.liveChannelCount() == 0)
    #expect(fake.requests().filter { $0.body.contains("\"delete\"") }.count == 1)
}

@Test(arguments: [404, 500])
func channelResetReportsInFlightPokeAsUnknown(_ status: Int) async throws {
    try await assertInFlightPokeReset(status: status)
}

@Test func idleResetReportsInFlightPokeAsUnknown() async throws {
    try await assertInFlightPokeReset(status: nil)
}

private func assertInFlightPokeReset(status: Int?) async throws {
    let (fake, session) = try await loggedIn(
        ackEvery: 100, ackTimeout: .seconds(5),
        idleLimit: status == nil ? .milliseconds(800) : .seconds(45)
    )
    defer {
        fake.releaseHeldPutsAsAccepted()
        fake.stop()
    }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let uid = try #require(channelUID(fake.requests()))
    fake.holdNextPuts(1)
    let poke = Task {
        try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("late reset"))
    }
    try await waitFor { fake.heldPutCount() == 1 }
    if let status {
        fake.failNextChannelGets([status])
        fake.dropStreams()
    } else {
        fake.reap()
    }
    try await waitFor { subscribeCount(fake) == 2 }
    fake.pushFact(.string("replacement ready"))
    #expect(try await eventAfterRebind(subscription) == .fact(id: 1, json: .string("replacement ready"), mark: nil))
    #expect(!fake.requests().contains { $0.path == "/~/channel/\(uid)" && $0.body.contains("\"delete\"") })
    fake.releaseHeldPutsAsAccepted()
    await #expect(throws: AeroError.outcomeUnknown) { try await poke.value }
    #expect(fake.pokeExecutions() == ["late reset"])
    #expect(fake.requests().filter { $0.body.contains("\"action\":\"poke\"") }.count == 1)
    try await waitFor {
        !fake.channelLive(uid)
            && fake.requests().contains { $0.path == "/~/channel/\(uid)" && $0.body.contains("\"delete\"") }
    }
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 1)
    try await session.close()
}

@Test func queuedChannelResetPreservesRejectedPokeAuthRetry() async throws {
    let gate = RecoveryGate()
    let (fake, session) = try await loggedIn(
        ackEvery: 100, ackTimeout: .seconds(5),
        recoveryStarting: { await gate.pauseOnce() }
    )
    defer {
        Task { await gate.release() }
        fake.releaseHeldPuts(status: 401)
        fake.releaseLogin()
        fake.stop()
    }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    fake.setHoldLogin(true)
    fake.failNextScrys([401])
    let scry = Task {
        try await session.scry(app: try Term("docket"), path: try ShipPath("/charges"))
    }
    try await waitFor { fake.requests().filter { $0.path == "/~/login" }.count == 2 }
    fake.holdNextPuts(1)
    let poke = Task {
        try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("retry once"))
    }
    try await waitFor { fake.heldPutCount() == 1 }
    fake.failNextChannelGets([404])
    fake.dropStreams()
    try await waitFor { await gate.reached }
    fake.releaseHeldPuts(status: 401)
    try await waitFor { await session.queuedAuthRecovery }
    await gate.release()
    try await waitFor { await session.sharedLogins == 1 }
    fake.releaseLogin()
    _ = try await scry.value
    try await poke.value
    #expect(fake.pokeExecutions() == ["retry once"])
    #expect(fake.requests().filter { $0.body.contains("\"action\":\"poke\"") }.count == 2)
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 2)
    fake.pushFact(.string("healthy"))
    #expect(try await eventAfterRebind(subscription) == .fact(id: 1, json: .string("healthy"), mark: nil))
    try await session.close()
}

@Test func twoRefusalsOfOneSignInStillRebindEveryWatch() async throws {
    let gate = RecoveryGate()
    let (fake, session) = try await loggedIn(
        ackEvery: 100, ackTimeout: .seconds(5),
        recoveryStarting: { await gate.pauseOnce() }
    )
    defer {
        Task { await gate.release() }
        fake.releaseHeldPuts(status: 401)
        fake.stop()
    }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    fake.holdNextPuts(2)
    let pokes = ["first", "second"].map { text in
        Task { try await session.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string(text)) }
    }
    try await waitFor { fake.heldPutCount() == 2 }
    fake.releaseHeldPuts(status: 401)
    try await waitFor { await gate.reached }
    try await waitFor { await session.queuedAuthRecovery }
    await gate.release()
    for poke in pokes { try await poke.value }
    try await waitFor { await session.isSettled }
    #expect(subscribeCount(fake) == 2)
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 2)
    try #require(fake.subscriptionIDs().count == 1)
    fake.pushFact(.string("healthy"))
    #expect(try await eventAfterRebind(subscription) == .fact(id: 1, json: .string("healthy"), mark: nil))
    try await session.close()
}

@Test func reconnectBackoffDoublesFromTheBaseUpToTheCap() {
    let delays = (1...8).map { AeroSession.backoff(attempt: $0, baseMS: 750, capMS: 5000) }
    #expect(delays == [750, 1500, 3000, 5000, 5000, 5000, 5000, 5000].map { Duration.milliseconds($0) })
    #expect(AeroSession.backoff(attempt: 0, baseMS: 30, capMS: 5000) == .milliseconds(30))
}

@Test func malformedFloodExhaustsSessionBudgetWithoutRefillingOnReacks() async throws {
    let limit = 5
    let timeout = Duration.seconds(25)
    let schedule: [Duration] = [.milliseconds(100), .milliseconds(200), .milliseconds(400), .milliseconds(500), .milliseconds(500)]
    let tolerance = Duration.milliseconds(10)
    let recorder = MalformedRecoveryStartRecorder()
    let (fake, session) = try await loggedIn(
        ackEvery: 100, reconnectBaseMS: 100, reconnectCapMS: 500, ackTimeout: timeout,
        recoveryStarting: { await recorder.record() }
    )
    defer { fake.stop() }
    let first = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let second = try await session.subscribe(app: try Term("groups"), path: try ShipPath("/groups"))
    let unknown = #"{"id":999,"response":"diff","json":"noise"}"#
    fake.setSubscribeTrailingEvents([unknown])
    let firstEnd = Task { try await eventAfterRebind(first, timeout: timeout) }
    let secondEnd = Task { try await eventAfterRebind(second, timeout: timeout) }
    fake.writeHeartbeat()
    fake.pushRaw(unknown)
    let firstMalformedAt = ContinuousClock.now
    fake.pushRaw("{}")
    for recovery in 1...limit {
        try await waitFor(timeout: timeout) { await session.recoveries >= recovery }
        #expect(subscribeCount(fake) >= 2 * (recovery + 1))
        fake.pushRaw("{}")
    }
    await #expect(throws: AeroError.malformedEvent("id")) { try await firstEnd.value }
    await #expect(throws: AeroError.malformedEvent("id")) { try await secondEnd.value }
    try await waitFor(timeout: timeout) {
        let pending = await session.pendingCleanups
        let settled = await session.isSettled
        return pending == 0 && settled
    }
    let subscribes = fake.requests().filter { $0.body.contains("\"action\":\"subscribe\"") }
    let paths = Set(subscribes.map(\.path))
    try #require(paths.count == limit + 1)
    #expect(subscribes.count == 2 * (limit + 1))
    #expect(Dictionary(grouping: subscribes, by: \.path).values.allSatisfy { $0.count == 2 })
    let recoveries = await session.recoveries
    #expect(recoveries == limit)
    let starts = await recorder.instants
    try #require(starts.count == limit)
    var previous = firstMalformedAt
    for (index, started) in starts.enumerated() {
        #expect(started - previous >= schedule[index] - tolerance)
        previous = started
    }
    #expect(previous - firstMalformedAt >= Duration.milliseconds(1_700) - tolerance)
    let lastPath = try #require(subscribes.last).path
    #expect(fake.requests().contains { $0.path == lastPath && $0.body.contains("\"delete\"") })
    #expect(fake.liveChannelCount() == 0)
    #expect(await session.openEventSessions == 0)
    #expect(await session.ship != nil)
    _ = try await session.scry(app: try Term("docket"), path: try ShipPath("/charges"))
    #expect(subscribeCount(fake) == subscribes.count)
    fake.setSubscribeTrailingEvents([unknown, "{}"])
    fake.setHoldWatchAck(true)
    await #expect(throws: AeroError.malformedEvent("id")) {
        try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    }
    #expect(subscribeCount(fake) == subscribes.count + 1)
    #expect(await session.recoveries == recoveries)
    fake.setSubscribeTrailingEvents([])
    fake.releaseWatchAcks()
    let next = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    fake.pushRaw("{}")
    try await waitFor(timeout: timeout) { await session.recoveries == recoveries + 1 }
    #expect(subscribeCount(fake) == subscribes.count + 3)
    fake.pushFact(.string("usable"))
    #expect(try await eventAfterRebind(next, timeout: timeout) == .fact(id: 1, json: .string("usable"), mark: nil))
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 1)
    try await session.close()
}

private actor MalformedRecoveryStartRecorder {
    private(set) var instants: [ContinuousClock.Instant] = []

    func record() {
        instants.append(ContinuousClock.now)
    }
}

@Test func attributedFactsRefillMalformedRecoveryBudget() async throws {
    let (fake, session) = try await loggedIn(ackEvery: 100, reconnectBaseMS: 1)
    defer { fake.stop() }
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    fake.setHoldWatchAck(true)
    var previous = try #require(fake.requests().last { $0.body.contains("\"subscribe\"") }).path
    for recovery in 1...6 {
        fake.pushRaw("{}")
        try await waitFor { await session.recoveries == recovery }
        #expect(subscribeCount(fake) == recovery + 1)
        let replacement = try #require(fake.requests().last { $0.body.contains("\"subscribe\"") }).path
        #expect(replacement != previous)
        previous = replacement
        #expect(await session.malformedAllowance == 4)
        fake.pushFact(.int(Int64(recovery)))
    }
    fake.pushKick()
    #expect(try await firstEvent(subscription) == .interrupted(id: 1))
    #expect(try await firstEvent(subscription) == .kick(id: 1))
    #expect(try await firstEvent(subscription) == nil)
    #expect(await session.malformedAllowance == 5)
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 1)
    try await session.close()
}

private actor RecoveryGate {
    private(set) var reached = false
    private var released = false
    private var waiter: CheckedContinuation<Void, Never>?

    func pauseOnce() async {
        guard !reached else { return }
        reached = true
        if released { return }
        await withCheckedContinuation { waiter = $0 }
    }

    func release() {
        released = true
        waiter?.resume()
        waiter = nil
    }
}


private final class CloseFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = false
    var done: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }
        set {
            lock.lock()
            stored = newValue
            lock.unlock()
        }
    }
}

private func loggedIn(
    ackEvery: Int = 20,
    reconnectBaseMS: Int = 30,
    reconnectCapMS: Int = 5000,
    recoveryCompletion: (@Sendable () async -> Void)? = nil,
    closeTimeout: Duration = .seconds(30),
    ackTimeout: Duration = .seconds(2),
    firstAckCap: Duration? = nil,
    ackClock: ManualClock = ManualClock(),
    idleLimit: Duration = .seconds(45),
    recoveryStarting: (@Sendable () async -> Void)? = nil,
    streamTeardown: (@Sendable () async -> Void)? = nil
) async throws -> (FakeEyre, AeroSession) {
    let fake = FakeEyre()
    let session = AeroSession(
        shipURL: fake.url,
        ackTimeout: ackTimeout,
        firstAckCap: firstAckCap,
        ackClock: ackClock,
        reconnectBaseMS: reconnectBaseMS,
        reconnectCapMS: reconnectCapMS,
        ackEvery: ackEvery,
        idleLimit: idleLimit,
        recoveryCompletion: recoveryCompletion,
        closeTimeout: closeTimeout,
        recoveryStarting: recoveryStarting,
        streamTeardown: streamTeardown
    )
    try await fake.login(session)
    return (fake, session)
}

private func ackBodies(_ fake: FakeEyre) -> [String] {
    fake.requests().filter { $0.body.contains("\"ack\"") }.map(\.body)
}

private func subscribeCount(_ fake: FakeEyre) -> Int {
    fake.requests().filter { $0.body.contains("\"subscribe\"") }.count
}

private func channelGets(_ fake: FakeEyre) -> Int {
    fake.requests().filter { $0.method == "GET" && $0.path.hasPrefix("/~/channel/") }.count
}

private func channelUID<S: Sequence>(_ requests: S) -> String? where S.Element == RecordedRequest {
    requests.compactMap { request -> String? in
        guard request.method == "PUT", request.path.hasPrefix("/~/channel/") else { return nil }
        return String(request.path.dropFirst("/~/channel/".count))
    }.last
}

private struct WaitTimeout: Error {}

func firstEvent(_ subscription: Subscription, timeout: Duration = .seconds(20)) async throws -> ChannelEvent? {
    try await withThrowingTaskGroup(of: ChannelEvent?.self) { group in
        group.addTask {
            var iterator = subscription.events.makeAsyncIterator()
            return try await iterator.next()
        }
        group.addTask {
            try await Task.sleep(for: timeout)
            throw WaitTimeout()
        }
        let value = try await group.next() ?? nil
        group.cancelAll()
        return value
    }
}

/// The rebind oracle itself: each invalid order must record its own failure, so a weakened helper fails here.
@Test func rebindOracleRejectsAnAckWithNoInterruptionOwed() async throws {
    try await withKnownIssue {
        _ = try await eventAfterRebind(scripted([
            .interrupted(id: 1),
            .watchAck(id: 1, result: .ok),
            .watchAck(id: 1, result: .ok),
            .fact(id: 1, json: .null, mark: nil),
        ]))
    } matching: { issue in
        issue.comments.contains { $0.rawValue == "rebind ack arrived without an interruption it ends" }
    }
}

@Test func rebindOracleRejectsAFactBeforeItsResumeAck() async throws {
    try await withKnownIssue {
        _ = try await eventAfterRebind(scripted([
            .interrupted(id: 1),
            .watchAck(id: 1, result: .ok),
            .interrupted(id: 1),
            .fact(id: 1, json: .null, mark: nil),
        ]))
    } matching: { issue in
        issue.comments.contains { $0.rawValue == "event arrived before the ack ending its interruption" }
    }
}

@Test func rebindOracleRejectsAWatchThatNeverResumed() async throws {
    try await withKnownIssue {
        _ = try await eventAfterRebind(scripted([.fact(id: 1, json: .null, mark: nil)]))
    } matching: { issue in
        issue.comments.contains { $0.rawValue == "rebound watch reported no rebind ack" }
    }
}

@Test func rebindOracleRejectsASecondInterruptionBeforeTheAck() async throws {
    try await withKnownIssue {
        _ = try await eventAfterRebind(scripted([
            .interrupted(id: 1),
            .interrupted(id: 1),
            .watchAck(id: 1, result: .ok),
            .fact(id: 1, json: .null, mark: nil),
        ]))
    } matching: { issue in
        issue.comments.contains { $0.rawValue == "second interruption before the ack ending the first" }
    }
}

@Test func rebindOracleAcceptsAResumedWatch() async throws {
    let fact = ChannelEvent.fact(id: 2, json: .null, mark: nil)
    let event = try await eventAfterRebind(scripted([
        .interrupted(id: 1),
        .watchAck(id: 2, result: .ok),
        .interrupted(id: 2),
        .watchAck(id: 2, result: .ok),
        fact,
    ]))
    #expect(event == fact)
}

private func scripted(_ events: [ChannelEvent]) -> Subscription {
    let (stream, continuation) = AsyncThrowingStream<ChannelEvent, Error>.makeStream()
    for event in events { continuation.yield(event) }
    continuation.finish()
    return Subscription(events: stream)
}

/// Reads a subscription in the background, so a test can check what has arrived, and that nothing else
/// has, without ending the stream.
final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [ChannelEvent] = []

    init(_ subscription: Subscription) {
        Task { [self] in
            do {
                for try await event in subscription.events { append(event) }
            } catch {}
        }
    }

    var events: [ChannelEvent] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    private func append(_ event: ChannelEvent) {
        lock.lock()
        stored.append(event)
        lock.unlock()
    }
}

/// Skips the `.interrupted` and `.watchAck(_, .ok)` a rebound watch reports and returns the next event.
/// Each interruption must be ended by exactly one following ack before any other event, an ack with no
/// interruption owed is a failure, and at least one such ack must arrive.
func eventAfterRebind(
    _ subscription: Subscription,
    timeout: Duration = .seconds(20),
    sourceLocation: SourceLocation = #_sourceLocation
) async throws -> ChannelEvent? {
    let deadline = ContinuousClock.now + timeout
    var owed = false
    var acks = 0
    while true {
        let remaining = ContinuousClock.now.duration(to: deadline)
        guard remaining > .zero else { throw WaitTimeout() }
        let event = try await firstEvent(subscription, timeout: remaining)
        switch event {
        case .interrupted?:
            #expect(!owed, "second interruption before the ack ending the first", sourceLocation: sourceLocation)
            owed = true
        case .watchAck(_, .ok)?:
            #expect(owed, "rebind ack arrived without an interruption it ends", sourceLocation: sourceLocation)
            owed = false
            acks += 1
        default:
            #expect(acks > 0, "rebound watch reported no rebind ack", sourceLocation: sourceLocation)
            if event != nil {
                #expect(!owed, "event arrived before the ack ending its interruption", sourceLocation: sourceLocation)
            }
            return event
        }
    }
}

func waitFor(
    timeout: Duration = .seconds(20),
    _ predicate: () async -> Bool
) async throws {
    let clock = ContinuousClock()
    let start = clock.now
    while await !predicate() {
        if clock.now - start > timeout {
            throw WaitTimeout()
        }
        try await Task.sleep(for: .milliseconds(5))
    }
}

func waitFor(
    timeout: Duration = .seconds(20),
    _ predicate: () -> Bool
) async throws {
    let clock = ContinuousClock()
    let start = clock.now
    while !predicate() {
        if clock.now - start > timeout {
            throw WaitTimeout()
        }
        try await Task.sleep(for: .milliseconds(5))
    }
}
