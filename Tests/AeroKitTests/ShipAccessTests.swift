import Testing
@testable import AeroKit

@Test func sessionProvidesShipAccess() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await fake.login(session)
    let access: any ShipAccess = session
    fake.setScryBody(#"{"due":165}"#)
    fake.setFile("/seer/stacks.json", body: #"{"stacks":10}"#)
    #expect(try await access.scry(app: try Term("seer"), path: try ShipPath("/agent-context")) == .object(["due": .int(165)]))
    #expect(try await access.fetchJSON(path: try ShipPath("/seer/stacks.json")) == .object(["stacks": .int(10)]))
    let watch = try await access.subscribe(app: try Term("seer"), path: try ShipPath("/seertile"), ship: nil)
    fake.pushFact(.int(165))
    #expect(try await firstEvent(watch) == .fact(id: 1, json: .int(165), mark: nil))
    try await access.unsubscribe(watch)
    #expect(fake.subscriptionIDs().isEmpty)
    #expect(try await firstEvent(watch) == nil)
    try await session.close()
}
