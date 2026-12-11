import Testing
@testable import AeroKit

@Test func scopeForwardsReadsAndExplicitUnsubscribe() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = try await scopeSession(fake)
    let scope = ModuleScope(session)
    fake.setScryBody(#"{"due":165}"#)
    fake.setFile("/seer/stacks.json", body: #"{"stacks":10}"#)
    #expect(try await scope.scry(app: try Term("seer"), path: try ShipPath("/agent-context")) == .object(["due": .int(165)]))
    #expect(try await scope.fetchJSON(path: try ShipPath("/seer/stacks.json")) == .object(["stacks": .int(10)]))
    let watch = try await scope.subscribe(app: try Term("seer"), path: try ShipPath("/seertile"), ship: nil)
    fake.pushFact(.int(165))
    #expect(try await firstEvent(watch) == .fact(id: 1, json: .int(165), mark: nil))
    try await scope.unsubscribe(watch)
    #expect(fake.subscriptionIDs().isEmpty)
    #expect(try await firstEvent(watch) == nil)
    let before = scopeUnsubscribes(fake)
    #expect(before.count == 1)
    await scope.end()
    #expect(scopeUnsubscribes(fake) == before)
    try await session.close()
}

@Test func scopeEndUnsubscribesEveryWatchAndFinishesStreams() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = try await scopeSession(fake)
    let scope = ModuleScope(session)
    let first = try await scope.subscribe(app: try Term("seer"), path: try ShipPath("/seertile"), ship: nil)
    let second = try await scope.subscribe(app: try Term("docket"), path: try ShipPath("/charges"), ship: nil)
    #expect(fake.subscriptionIDs() == [1, 2])
    await scope.end()
    #expect(fake.subscriptionIDs().isEmpty)
    #expect(try await firstEvent(first) == nil)
    #expect(try await firstEvent(second) == nil)
    let unsubscribes = scopeUnsubscribes(fake)
    #expect(unsubscribes.count == 2)
    for id in [1, 2] {
        #expect(unsubscribes.contains { $0.body.contains("\"subscription\":\(id)") })
    }
    await scope.end()
    #expect(scopeUnsubscribes(fake) == unsubscribes)
    try await session.close()
}

@Test func endedScopeRejectsEveryOperationWithoutRequests() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = try await scopeSession(fake)
    let scope = ModuleScope(session)
    let watch = try await scope.subscribe(app: try Term("seer"), path: try ShipPath("/seertile"), ship: nil)
    await scope.end()
    let before = fake.requests()
    await #expect(throws: AeroError.closed) {
        try await scope.scry(app: try Term("seer"), path: try ShipPath("/agent-context"))
    }
    await #expect(throws: AeroError.closed) {
        try await scope.fetchJSON(path: try ShipPath("/seer/stacks.json"))
    }
    await #expect(throws: AeroError.closed) {
        try await scope.subscribe(app: try Term("seer"), path: try ShipPath("/seertile"), ship: nil)
    }
    await #expect(throws: AeroError.closed) { try await scope.unsubscribe(watch) }
    #expect(fake.requests() == before)
    try await session.close()
}

@Test func scopeEndCleansUpAnInFlightSubscribe() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = try await scopeSession(fake)
    let scope = ModuleScope(session)
    fake.setHoldWatchAck(true)
    let pending = Task {
        try await scope.subscribe(app: try Term("seer"), path: try ShipPath("/seertile"), ship: nil)
    }
    try await waitFor { fake.subscriptionIDs() == [1] }
    await scope.end()
    fake.releaseWatchAcks()
    await #expect(throws: AeroError.closed) { try await pending.value }
    #expect(fake.subscriptionIDs().isEmpty)
    #expect(scopeUnsubscribes(fake).count == 1)
    try await session.close()
}

@Test func scopeEndLeavesUnderlyingSessionUsable() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = try await scopeSession(fake)
    let scope = ModuleScope(session)
    let scoped = try await scope.subscribe(app: try Term("seer"), path: try ShipPath("/seertile"), ship: nil)
    await scope.end()
    #expect(try await firstEvent(scoped) == nil)
    fake.setScryBody(#"{"due":165}"#)
    #expect(try await session.scry(app: try Term("seer"), path: try ShipPath("/agent-context")) == .object(["due": .int(165)]))
    let watch = try await session.subscribe(app: try Term("seer"), path: try ShipPath("/seertile"))
    let id = try #require(fake.subscriptionIDs().first)
    fake.pushFact(.int(164))
    #expect(try await firstEvent(watch) == .fact(id: id, json: .int(164), mark: nil))
    try await session.close()
}

@Test func endingOneScopeLeavesTheOtherWatchLive() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = try await scopeSession(fake)
    let first = ModuleScope(session)
    let second = ModuleScope(session)
    let other = try await first.subscribe(app: try Term("docket"), path: try ShipPath("/charges"), ship: nil)
    let watch = try await second.subscribe(app: try Term("seer"), path: try ShipPath("/seertile"), ship: nil)
    await first.end()
    #expect(try await firstEvent(other) == nil)
    #expect(fake.subscriptionIDs() == [2])
    fake.pushFact(.int(165))
    #expect(try await firstEvent(watch) == .fact(id: 2, json: .int(165), mark: nil))
    await second.end()
    #expect(fake.subscriptionIDs().isEmpty)
    try await session.close()
}

@Test func scopeEndContinuesAfterUnsubscribeFailure() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = try await scopeSession(fake)
    let scope = ModuleScope(session)
    let first = try await scope.subscribe(app: try Term("seer"), path: try ShipPath("/seertile"), ship: nil)
    let second = try await scope.subscribe(app: try Term("docket"), path: try ShipPath("/charges"), ship: nil)
    fake.failNextChannelPuts([500])
    await scope.end()
    // One removal failed, and a failed removal may still have reached the ship: that watch is interrupted
    // and renews as 4, leaving its old id again. The other removal went through and its watch ended.
    let firstHeard = try await firstEvent(first)
    let secondHeard = try await firstEvent(second)
    let failedFirst = firstHeard != nil
    #expect([firstHeard, secondHeard] == (failedFirst ? [.interrupted(id: 1), nil] : [nil, .interrupted(id: 2)]))
    #expect(try await firstEvent(failedFirst ? first : second) == .watchAck(id: 4, result: .ok))
    #expect(fake.subscriptionIDs() == [4])
    #expect(scopeUnsubscribes(fake).count == 3)
    await scope.end()
    #expect(scopeUnsubscribes(fake).count == 3)
    try await session.close()
    #expect(fake.subscriptionIDs().isEmpty)
    #expect(try await firstEvent(first) == nil)
    #expect(try await firstEvent(second) == nil)
}

@Test func failedExplicitUnsubscribeRemainsOwnedByScope() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = try await scopeSession(fake)
    let scope = ModuleScope(session)
    let watch = try await scope.subscribe(app: try Term("seer"), path: try ShipPath("/seertile"), ship: nil)
    fake.failNextChannelPuts([500])
    await #expect(throws: AeroError.http(status: 500, body: "no")) {
        try await scope.unsubscribe(watch)
    }
    // A failed removal may still have reached the ship, so the watch the scope keeps is interrupted until a
    // new subscription, 3, is acknowledged.
    #expect(try await firstEvent(watch) == .interrupted(id: 1))
    #expect(try await firstEvent(watch) == .watchAck(id: 3, result: .ok))
    #expect(fake.subscriptionIDs() == [3])
    await scope.end()
    #expect(fake.subscriptionIDs().isEmpty)
    #expect(scopeUnsubscribes(fake).count == 3)
    #expect(try await firstEvent(watch) == nil)
    try await session.close()
}

@Test(arguments: [false, true])
func scopeEndDuringExplicitUnsubscribe(_ fail: Bool) async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = try await scopeSession(fake)
    let scope = ModuleScope(session)
    let watch = try await scope.subscribe(app: try Term("seer"), path: try ShipPath("/seertile"), ship: nil)
    fake.holdNextPuts(1)
    let pending = Task { try await scope.unsubscribe(watch) }
    try await waitFor { fake.heldPutCount() == 1 }
    await scope.end()
    #expect(scopeUnsubscribes(fake).count == 1)
    if fail { fake.failNextChannelPuts([500]) }
    fake.releaseNewestHeldPut()
    if fail {
        await #expect(throws: AeroError.http(status: 500, body: "no")) {
            try await pending.value
        }
    } else {
        try await pending.value
    }
    #expect(fake.subscriptionIDs().isEmpty)
    // A failed removal renews the watch (a PUT that leaves the old id again) before the scope's retry.
    #expect(scopeUnsubscribes(fake).count == (fail ? 3 : 1))
    if fail {
        // The watch heard that it was interrupted, never that it was live again.
        #expect(try await firstEvent(watch) == .interrupted(id: 1))
    }
    #expect(try await firstEvent(watch) == nil)
    try await session.close()
}

@Test func scopeCannotUnsubscribeAnotherScopesWatch() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = try await scopeSession(fake)
    let first = ModuleScope(session)
    let second = ModuleScope(session)
    let watch = try await first.subscribe(app: try Term("seer"), path: try ShipPath("/seertile"), ship: nil)
    try await second.unsubscribe(watch)
    #expect(scopeUnsubscribes(fake).isEmpty)
    #expect(fake.subscriptionIDs() == [1])
    fake.pushFact(.int(165))
    #expect(try await firstEvent(watch) == .fact(id: 1, json: .int(165), mark: nil))
    await second.end()
    #expect(fake.subscriptionIDs() == [1])
    await first.end()
    #expect(fake.subscriptionIDs().isEmpty)
    try await session.close()
}

@Test func droppingScopedStreamUnsubscribesWithoutAReader() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = try await scopeSession(fake)
    let scope = ModuleScope(session)
    try await createAndDropScopedWatch(scope)
    try await waitFor { fake.subscriptionIDs().isEmpty }
    try await waitFor { await scope.subscriptionCount == 0 }
    #expect(scopeUnsubscribes(fake).count == 1)
    await scope.end()
    try await session.close()
}

@Test func cancelledScopedReadersDoNotAccumulateRecords() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = try await scopeSession(fake)
    let scope = ModuleScope(session)
    for _ in 0..<10 {
        let watch = try await scope.subscribe(app: try Term("seer"), path: try ShipPath("/seertile"), ship: nil)
        let reader = Task {
            for try await _ in watch.events {}
        }
        reader.cancel()
        _ = await reader.result
        try await waitFor { fake.subscriptionIDs().isEmpty }
        try await waitFor { await scope.subscriptionCount == 0 }
    }
    #expect(scopeUnsubscribes(fake).count == 10)
    await scope.end()
    try await session.close()
}

private func createAndDropScopedWatch(_ scope: ModuleScope) async throws {
    let watch = try await scope.subscribe(app: try Term("seer"), path: try ShipPath("/seertile"), ship: nil)
    #expect(await scope.subscriptionCount == 1)
    withExtendedLifetime(watch) {}
}

@Test func scopeForwardsPokesAndRefusesThemOnceEnded() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = try await scopeSession(fake)
    let scope = ModuleScope(session)
    try await scope.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("aero"))
    #expect(fake.pokeExecutions() == ["aero"])
    await scope.end()
    let before = fake.requests()
    await #expect(throws: AeroError.closed) {
        try await scope.poke(app: try Term("hood"), mark: try Term("helm-hi"), json: .string("late"))
    }
    #expect(fake.requests() == before)
    #expect(fake.pokeExecutions() == ["aero"])
    try await session.close()
}

private func scopeSession(_ fake: FakeEyre) async throws -> AeroSession {
    let session = AeroSession(shipURL: fake.url, ackTimeout: .seconds(10), ackClock: ManualClock(), reconnectBaseMS: 30, ackEvery: 100)
    try await fake.login(session)
    return session
}

private func scopeUnsubscribes(_ fake: FakeEyre) -> [RecordedRequest] {
    fake.requests().filter { $0.method == "PUT" && $0.body.contains("\"action\":\"unsubscribe\"") }
}
