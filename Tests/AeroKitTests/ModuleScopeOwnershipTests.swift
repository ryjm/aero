import Foundation
import Testing
@testable import AeroKit

@Test func explicitScopeUnsubscribeRemovesOwnershipBeforeAwaiting() async throws {
    let access = CountingShipAccess(holdUnsubscribe: true)
    let scope = ModuleScope(access)
    let watch = try await scope.subscribe(app: try Term("seer"), path: try ShipPath("/seertile"), ship: nil)
    let pending = Task { try await scope.unsubscribe(watch) }
    try await waitFor { await access.unsubscribeWaiterCount == 1 }
    #expect(await scope.subscriptionCount == 0)
    #expect(await access.unsubscribeTokens == [watch.token])
    await access.releaseUnsubscribes()
    try await pending.value
    await scope.end()
    #expect(await access.unsubscribeTokens == [watch.token])
    #expect(try await firstEvent(watch) == nil)
}

@Test(arguments: [false, true])
func underlyingSubscribeErrorPassesThroughScope(_ endWhilePending: Bool) async throws {
    let access = CountingShipAccess(holdSubscribe: true, subscribeError: .forbidden)
    let scope = ModuleScope(access)
    let pending = Task {
        try await scope.subscribe(app: try Term("seer"), path: try ShipPath("/seertile"), ship: nil)
    }
    try await waitFor { await access.subscribeWaiterCount == 1 }
    if endWhilePending { await scope.end() }
    await access.releaseSubscribes()
    await #expect(throws: AeroError.forbidden) { try await pending.value }
    #expect(await scope.subscriptionCount == 0)
    await scope.end()
    #expect(await access.unsubscribeTokens.isEmpty)
}

@Test(arguments: [false, true])
func overlappingScopeEndsDoNotDuplicateCleanup(_ cancelFirst: Bool) async throws {
    let access = CountingShipAccess(holdUnsubscribe: true)
    let scope = ModuleScope(access)
    let first = try await scope.subscribe(app: try Term("seer"), path: try ShipPath("/seertile"), ship: nil)
    let second = try await scope.subscribe(app: try Term("docket"), path: try ShipPath("/charges"), ship: nil)
    let ending = Task { await scope.end() }
    try await waitFor { await access.unsubscribeWaiterCount == 1 }
    if cancelFirst { ending.cancel() }
    await scope.end()
    #expect(await access.unsubscribeTokens.count == 1)
    #expect(await scope.subscriptionCount == 0)
    await #expect(throws: AeroError.closed) {
        try await scope.fetchJSON(path: try ShipPath("/seer/stacks.json"))
    }
    await access.releaseUnsubscribes()
    await ending.value
    let tokens = await access.unsubscribeTokens
    #expect(tokens.count == 2)
    #expect(Set(tokens) == Set([first.token, second.token]))
    await scope.end()
    #expect(await access.unsubscribeTokens == tokens)
    await access.finishStreams()
    #expect(try await firstEvent(first) == nil)
    #expect(try await firstEvent(second) == nil)
}

@Test func cancelledLateScopeSubscribeStillAttemptsCleanup() async throws {
    let access = CountingShipAccess(holdSubscribe: true)
    let scope = ModuleScope(access)
    let pending = Task {
        try await scope.subscribe(app: try Term("seer"), path: try ShipPath("/seertile"), ship: nil)
    }
    try await waitFor { await access.subscribeWaiterCount == 1 }
    await scope.end()
    pending.cancel()
    await access.releaseSubscribes()
    await #expect(throws: AeroError.closed) { try await pending.value }
    #expect(await access.unsubscribeTokens.count == 1)
    #expect(await scope.subscriptionCount == 0)
    await access.finishStreams()
}

@Test func underlyingStreamEndPrunesScopeOwnership() async throws {
    let access = CountingShipAccess()
    let scope = ModuleScope(access)
    let watch = try await scope.subscribe(app: try Term("seer"), path: try ShipPath("/seertile"), ship: nil)
    await access.finishStreams()
    #expect(try await firstEvent(watch) == nil)
    try await waitFor { await scope.subscriptionCount == 0 }
    try await waitFor { await access.unsubscribeTokens == [watch.token] }
    await scope.end()
    #expect(await access.unsubscribeTokens == [watch.token])
}

@Test(arguments: [0, 1, 2])
func cancelledReaderDuringExplicitUnsubscribeDoesNotRestoreOwnership(_ failures: Int) async throws {
    let rejection = AeroError.http(status: 500, body: "no")
    let access = CountingShipAccess(
        holdUnsubscribe: true,
        unsubscribeFailures: Array(repeating: rejection, count: failures)
    )
    let scope = ModuleScope(access)
    let watch = try await scope.subscribe(app: try Term("seer"), path: try ShipPath("/seertile"), ship: nil)
    let reader = Task {
        for try await _ in watch.events {}
    }
    let pending = Task { try await scope.unsubscribe(watch) }
    try await waitFor { await access.unsubscribeWaiterCount == 1 }
    reader.cancel()
    _ = await reader.result
    try await waitFor { await scope.terminatedUnsubscribeCount == 1 }
    #expect(await scope.subscriptionCount == 0)
    await access.releaseUnsubscribes()
    if failures == 0 {
        try await pending.value
    } else {
        await #expect(throws: rejection) { try await pending.value }
    }
    try await waitFor { await access.terminatedTokens == [watch.token] }
    #expect(await scope.subscriptionCount == 0)
    #expect(await scope.terminatedUnsubscribeCount == 0)
    let expected = Array(repeating: watch.token, count: failures == 0 ? 1 : 2)
    #expect(await access.unsubscribeTokens == expected)
    await scope.end()
    #expect(await access.unsubscribeTokens == expected)
}

actor CountingShipAccess: ShipAccess {
    private(set) var requests: [ShipRequest] = []
    private(set) var requestRoutes: [ShipRoute] = []
    private let requestResponse: ShipResponse
    private let requestError: AeroError?
    private var holdSubscribe: Bool
    private var holdUnsubscribe: Bool
    private let subscribeError: AeroError?
    private var unsubscribeFailures: [AeroError]
    private var subscribeWaiters: [CheckedContinuation<Void, Never>] = []
    private var unsubscribeWaiters: [CheckedContinuation<Void, Never>] = []
    private var streams: [UUID: AsyncThrowingStream<ChannelEvent, Error>.Continuation] = [:]
    private(set) var unsubscribeTokens: [UUID] = []
    private(set) var terminatedTokens: [UUID] = []

    var subscribeWaiterCount: Int { subscribeWaiters.count }
    var unsubscribeWaiterCount: Int { unsubscribeWaiters.count }

    init(
        requestResponse: ShipResponse = ShipResponse(status: 200, contentType: nil, body: Data()),
        requestError: AeroError? = nil,
        holdSubscribe: Bool = false,
        holdUnsubscribe: Bool = false,
        subscribeError: AeroError? = nil,
        unsubscribeFailures: [AeroError] = []
    ) {
        self.requestResponse = requestResponse
        self.requestError = requestError
        self.holdSubscribe = holdSubscribe
        self.holdUnsubscribe = holdUnsubscribe
        self.subscribeError = subscribeError
        self.unsubscribeFailures = unsubscribeFailures
    }

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse {
        requests.append(request)
        requestRoutes.append(route)
        if let requestError { throw requestError }
        return requestResponse
    }

    func scry(app: Term, path: ShipPath) async throws -> JSONValue { .null }
    func fetchJSON(path: ShipPath) async throws -> JSONValue { .null }

    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription {
        if holdSubscribe {
            await withCheckedContinuation { subscribeWaiters.append($0) }
        }
        if let subscribeError { throw subscribeError }
        let token = UUID()
        let (events, continuation) = AsyncThrowingStream<ChannelEvent, Error>.makeStream()
        continuation.onTermination = { _ in
            Task { await self.streamTerminated(token) }
        }
        streams[token] = continuation
        return Subscription(events: events, token: token)
    }

    func unsubscribe(_ subscription: Subscription) async throws {
        unsubscribeTokens.append(subscription.token)
        if holdUnsubscribe {
            await withCheckedContinuation { unsubscribeWaiters.append($0) }
        }
        try Task.checkCancellation()
        if !unsubscribeFailures.isEmpty { throw unsubscribeFailures.removeFirst() }
        streams.removeValue(forKey: subscription.token)?.finish()
    }

    func releaseSubscribes() {
        holdSubscribe = false
        let waiters = subscribeWaiters
        subscribeWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }

    func releaseUnsubscribes() {
        holdUnsubscribe = false
        let waiters = unsubscribeWaiters
        unsubscribeWaiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }

    private func streamTerminated(_ token: UUID) {
        terminatedTokens.append(token)
        streams[token] = nil
    }

    func finishStreams() {
        for continuation in streams.values { continuation.finish() }
        streams.removeAll()
    }
}
