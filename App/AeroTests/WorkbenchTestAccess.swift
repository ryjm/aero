import AeroKit
import Foundation
import Testing

struct WorkbenchCall: Equatable, Sendable {
    let request: ShipRequest
    let path: ShipPath
}

actor WorkbenchTestAccess: ShipAccess {
    private var responses: [ShipResponse]
    private(set) var calls: [WorkbenchCall] = []
    init(_ responses: [ShipResponse]) { self.responses = responses }

    static func fixture(_ name: String, status: Int = 200, contentType: String = "application/json") throws -> ShipResponse {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/\(name)")
        return ShipResponse(status: status, contentType: contentType, body: try Data(contentsOf: url))
    }

    static func json(_ text: String) -> ShipResponse {
        ShipResponse(status: 200, contentType: "application/json", body: Data(text.utf8))
    }

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse {
        guard let path = route.shipPath else {
            Issue.record("Non-path route \(route.target)")
            throw AeroError.invalidPath(route.target)
        }
        calls.append(WorkbenchCall(request: request, path: path))
        guard !responses.isEmpty else { Issue.record("Unexpected request"); throw AeroError.closed }
        return responses.removeFirst()
    }
    func scry(app: Term, path: ShipPath) async throws -> JSONValue { throw AeroError.closed }
    func fetchJSON(path: ShipPath) async throws -> JSONValue { throw AeroError.closed }
    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription { throw AeroError.closed }
    func unsubscribe(_ subscription: Subscription) async throws { throw AeroError.closed }
}
