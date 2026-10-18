import Foundation

public actor ModuleScope: ShipAccess {
    private let access: any ShipAccess
    private var subscriptions: [UUID: Subscription] = [:]
    private var ended = false

    public init(_ access: any ShipAccess) {
        self.access = access
    }

    public func scry(app: Term, path: ShipPath) async throws -> JSONValue {
        try admit()
        return try await access.scry(app: app, path: path)
    }

    public func fetchJSON(path: ShipPath) async throws -> JSONValue {
        try admit()
        return try await access.fetchJSON(path: path)
    }

    public func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription {
        try admit()
        let subscription = try await access.subscribe(app: app, path: path, ship: ship)
        guard !ended else {
            try? await access.unsubscribe(subscription)
            throw AeroError.closed
        }
        subscriptions[subscription.token] = subscription
        return subscription
    }

    public func unsubscribe(_ subscription: Subscription) async throws {
        try admit()
        let owned = subscriptions.removeValue(forKey: subscription.token)
        do {
            try await access.unsubscribe(subscription)
        } catch {
            if let owned {
                if ended {
                    try? await access.unsubscribe(owned)
                } else {
                    subscriptions[owned.token] = owned
                }
            }
            throw error
        }
    }

    public func end() async {
        guard !ended else { return }
        ended = true
        let pending = subscriptions
        subscriptions.removeAll()
        for subscription in pending.values {
            try? await access.unsubscribe(subscription)
        }
    }

    private func admit() throws {
        if ended { throw AeroError.closed }
    }
}
