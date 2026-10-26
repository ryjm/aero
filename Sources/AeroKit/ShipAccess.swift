public protocol ShipAccess: Sendable {
    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse
    func scry(app: Term, path: ShipPath) async throws -> JSONValue
    func fetchJSON(path: ShipPath) async throws -> JSONValue
    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription
    func unsubscribe(_ subscription: Subscription) async throws
}

extension ShipAccess {
    public func request(_ request: ShipRequest, path: ShipPath) async throws -> ShipResponse {
        try await self.request(request, route: ShipRoute(path))
    }
}

extension AeroSession: ShipAccess {}
