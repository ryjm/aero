public protocol ShipAccess: Sendable {
    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse
    func scry(app: Term, path: ShipPath) async throws -> JSONValue
    func fetchJSON(path: ShipPath) async throws -> JSONValue
    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription
    func unsubscribe(_ subscription: Subscription) async throws
    func poke(app: Term, mark: Term, json: JSONValue) async throws
}

extension ShipAccess {
    public func request(_ request: ShipRequest, path: ShipPath) async throws -> ShipResponse {
        try await self.request(request, route: ShipRoute(path))
    }

    public func poke(app: Term, mark: Term, json: JSONValue) async throws {
        throw AeroError.pokeRejected("this access does not poke")
    }
}

extension AeroSession: ShipAccess {
    public func poke(app: Term, mark: Term, json: JSONValue) async throws {
        try await poke(app: app, mark: mark, json: json, ship: nil)
    }
}
