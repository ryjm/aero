import Foundation

public actor ModuleScope: ShipAccess {
    private let access: any ShipAccess
    private var subscriptions: [UUID: Task<Void, Never>] = [:]
    private var unsubscribing: [UUID: Bool] = [:]
    private var ended = false

    var subscriptionCount: Int { subscriptions.count }
    var terminatedUnsubscribeCount: Int { unsubscribing.values.reduce(0) { $0 + ($1 ? 1 : 0) } }

    public init(_ access: any ShipAccess) {
        self.access = access
    }

    public func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse {
        if ended, case .postOnce = request {
            // Never forwarded, so the caller may treat the form as unsent.
            throw ShipRequestNotSent(reason: .refused(.closed))
        }
        try admit()
        return try await access.request(request, route: route)
    }

    public func scry(app: Term, path: ShipPath) async throws -> JSONValue {
        try admit()
        return try await access.scry(app: app, path: path)
    }

    public func fetchJSON(path: ShipPath) async throws -> JSONValue {
        try admit()
        return try await access.fetchJSON(path: path)
    }

    public func poke(app: Term, mark: Term, json: JSONValue) async throws {
        try admit()
        try await access.poke(app: app, mark: mark, json: json)
    }

    public func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription {
        try admit()
        let subscription = try await access.subscribe(app: app, path: path, ship: ship)
        guard !ended else {
            try? await access.unsubscribe(subscription)
            throw AeroError.closed
        }
        let token = subscription.token
        let (events, continuation) = AsyncThrowingStream<ChannelEvent, Error>.makeStream()
        let reader = Task {
            do {
                for try await event in subscription.events {
                    continuation.yield(event)
                }
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        subscriptions[token] = reader
        continuation.onTermination = { _ in
            Task { await self.subscriberEnded(token) }
        }
        return Subscription(events: events, token: token)
    }

    public func unsubscribe(_ subscription: Subscription) async throws {
        try admit()
        let token = subscription.token
        guard let owned = subscriptions.removeValue(forKey: token) else { return }
        unsubscribing[token] = false
        defer { unsubscribing[token] = nil }
        do {
            try await access.unsubscribe(Self.handle(token))
            owned.cancel()
        } catch {
            if ended || unsubscribing[token] == true {
                try? await access.unsubscribe(Self.handle(token))
                owned.cancel()
            } else {
                subscriptions[token] = owned
            }
            throw error
        }
    }

    public func end() async {
        guard !ended else { return }
        ended = true
        let pending = subscriptions
        subscriptions.removeAll()
        for (token, reader) in pending {
            do {
                try await access.unsubscribe(Self.handle(token))
                reader.cancel()
            } catch {}
        }
    }

    private func subscriberEnded(_ token: UUID) async {
        if unsubscribing[token] != nil {
            unsubscribing[token] = true
            return
        }
        guard let reader = subscriptions.removeValue(forKey: token) else { return }
        try? await access.unsubscribe(Self.handle(token))
        reader.cancel()
    }

    private static func handle(_ token: UUID) -> Subscription {
        Subscription(events: AsyncThrowingStream { $0.finish() }, token: token)
    }

    private func admit() throws {
        if ended { throw AeroError.closed }
    }
}
