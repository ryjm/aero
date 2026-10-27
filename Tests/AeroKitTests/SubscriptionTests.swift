import Foundation
import Testing
@testable import AeroKit

@Test func subscriptionsBuiltFromAStreamCarryDistinctHandlesAndTheirEvents() async throws {
    let (events, continuation) = AsyncThrowingStream<ChannelEvent, Error>.makeStream()
    let first = Subscription(events: events)
    let second = Subscription(events: AsyncThrowingStream { $0.finish() })
    #expect(first.token != second.token)
    continuation.yield(.watchAck(id: 1, result: .ok))
    continuation.yield(.kick(id: 1))
    continuation.finish()
    var seen: [ChannelEvent] = []
    for try await event in first.events { seen.append(event) }
    #expect(seen == [.watchAck(id: 1, result: .ok), .kick(id: 1)])
}

@Test func moduleScopeUnsubscribesAStreamBuiltSubscriptionOnce() async throws {
    let access = StreamBuiltAccess()
    let scope = ModuleScope(access)
    let watch = try await scope.subscribe(app: try Term("urgit"), path: try ShipPath("/peer/activity"), ship: nil)
    try await scope.unsubscribe(watch)
    #expect(await access.unsubscribed.count == 1)
    #expect(await access.unsubscribed.first == access.handed)
}

private actor StreamBuiltAccess: ShipAccess {
    private(set) var handed: UUID?
    private(set) var unsubscribed: [UUID] = []

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse { throw AeroError.closed }
    func scry(app: Term, path: ShipPath) async throws -> JSONValue { .null }
    func fetchJSON(path: ShipPath) async throws -> JSONValue { .null }

    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription {
        let subscription = Subscription(events: AsyncThrowingStream { _ in })
        handed = subscription.token
        return subscription
    }

    func unsubscribe(_ subscription: Subscription) async throws {
        unsubscribed.append(subscription.token)
    }
}
