import Testing
@testable import AeroKit

@Test func fetchJSONUsesAuthenticatedShipRoute() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await fake.login(session)
    fake.setFile("/seer/stacks.json", contentType: "application/json", body: #"{"due":165}"#)
    let value = try await session.fetchJSON(path: try ShipPath("/seer/stacks.json"))
    #expect(value == .object(["due": .int(165)]))
    let gets = fake.requests().filter { $0.path == "/seer/stacks.json" }
    #expect(gets.map(\.method) == ["GET"])
    #expect(gets.first?.headers["cookie"] == "urbauth-~sampel-palnet=0vsession.1")
    try await session.close()
}

@Test(arguments: [401, 403])
func fetchJSONRefreshesAuthenticationOnce(_ status: Int) async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await fake.login(session)
    fake.setFile("/seer/stacks.json", body: #"{"due":165}"#)
    fake.failNextFiles(1, status: status)
    #expect(try await session.fetchJSON(path: try ShipPath("/seer/stacks.json")) == .object(["due": .int(165)]))
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 2)
    let gets = fake.requests().filter { $0.path == "/seer/stacks.json" }
    #expect(gets.map { $0.headers["cookie"] } == [
        "urbauth-~sampel-palnet=0vsession.1", "urbauth-~sampel-palnet=0vsession.2",
    ])
    try await session.close()
}

@Test(arguments: [401, 403])
func fetchJSONStopsAfterRejectedRefresh(_ status: Int) async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await fake.login(session)
    fake.setFile("/seer/stacks.json", body: "{}")
    fake.failNextFiles(2, status: status)
    await #expect(throws: status == 401 ? AeroError.unauthorized : AeroError.forbidden) {
        try await session.fetchJSON(path: try ShipPath("/seer/stacks.json"))
    }
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 2)
    #expect(fake.requests().filter { $0.path == "/seer/stacks.json" }.count == 2)
    try await session.close()
}

@Test(arguments: ["<html>not JSON</html>", "{"])
func fetchJSONRejectsInvalidJSON(_ body: String) async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await fake.login(session)
    fake.setFile("/seer/stacks.json", body: body)
    do {
        _ = try await session.fetchJSON(path: try ShipPath("/seer/stacks.json"))
        Issue.record("Expected invalid JSON")
    } catch let error as AeroError {
        guard case .invalidJSON = error else { throw error }
    }
    try await session.close()
}

@Test func fetchJSONEmptyBodyIsNull() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await fake.login(session)
    fake.setFile("/seer/stacks.json", status: 204, body: "")
    #expect(try await session.fetchJSON(path: try ShipPath("/seer/stacks.json")) == .null)
    try await session.close()
}

@Test(arguments: [404, 500])
func fetchJSONPreservesHTTPFailures(_ status: Int) async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await fake.login(session)
    fake.setFile("/seer/stacks.json", status: status, body: "no")
    await #expect(throws: AeroError.http(status: status, body: "no")) {
        try await session.fetchJSON(path: try ShipPath("/seer/stacks.json"))
    }
    try await session.close()
}

@Test func fetchJSONAfterCloseSendsNothing() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await fake.login(session)
    try await session.close()
    let before = fake.requests()
    await #expect(throws: AeroError.closed) {
        try await session.fetchJSON(path: try ShipPath("/seer/stacks.json"))
    }
    #expect(fake.requests() == before)
}

@Test func fetchJSONBeforeLoginSendsNothing() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    await #expect(throws: AeroError.notAuthenticated) {
        try await session.fetchJSON(path: try ShipPath("/seer/stacks.json"))
    }
    #expect(fake.requests().isEmpty)
}
