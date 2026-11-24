import Foundation
import Testing
@testable import Aero
@testable import AeroKit

@MainActor
private final class OpenedWeb {
    var count = 0
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerStoreFollowsTheTileAndReadsTheLibraryAgainOnChange() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let web = OpenedWeb()
    let store = SeerStore(client: SeerClient(access: ship, our: try #require(Ship("~zod")), pause: { _ in }), openWeb: { web.count += 1 })
    let running = Task { await store.run() }
    defer { running.cancel() }
    try await seerUntil { store.due == 1 }
    #expect(store.library.value?.queue.count == 1)
    await ship.emitTile(7)
    try await seerUntil { store.due == 7 }
    await ship.setQueue([])
    await ship.emitPrimary()
    try await seerUntil { store.library.value?.queue.isEmpty == true }
    #expect(await ship.reads.filter { $0 == "/seer/stacks.json" }.count == 1, "a queue change reads only the queue")
    let renamed = try seerReplacing(seerFixture("stacks-synthetic.json"), ["pubs", "practice", "info", "title"], with: .string("Renamed"))
    await ship.replaceStacks(renamed)
    await ship.emitPrimary(.object(["update-stack": .object([:])]))
    try await seerUntil { store.library.value?.own[try! StackName("practice")]?.title == "Renamed" }
    #expect(await ship.reads.filter { $0 == "/seer/stacks.json" }.count == 2)
    #expect(web.count == 0)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerStoreOpensTheWebWhenTheShipsFormatIsUnknown() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    await ship.replaceStacks(.object(["pubs": .array([])]))
    let web = OpenedWeb()
    let store = SeerStore(client: SeerClient(access: ship, our: try #require(Ship("~zod")), pause: { _ in }), openWeb: { web.count += 1 })
    await store.run()
    #expect(web.count == 1)
    #expect(store.library == .loading)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerStoreShowsAnUnreachableShipAndRetries() async throws {
    let access = UnreachableSeer()
    let web = OpenedWeb()
    let store = SeerStore(client: SeerClient(access: access, our: try #require(Ship("~zod")), pause: { _ in }), openWeb: { web.count += 1 })
    await store.run()
    #expect(store.library == .failed("Seer could not be reached. Check your connection, then try again."))
    #expect(web.count == 0)
}

private actor UnreachableSeer: ShipAccess {
    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse { throw AeroError.http(status: 0, body: "") }
    func scry(app: Term, path: ShipPath) async throws -> JSONValue { throw AeroError.http(status: 0, body: "") }
    func fetchJSON(path: ShipPath) async throws -> JSONValue { throw AeroError.http(status: 0, body: "") }
    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription { throw AeroError.http(status: 0, body: "") }
    func unsubscribe(_ subscription: Subscription) async throws {}
}

@MainActor
func seerUntil(_ condition: @MainActor () -> Bool, timeout: Duration = .seconds(5)) async throws {
    let deadline = ContinuousClock.now + timeout
    while !condition() {
        guard ContinuousClock.now < deadline else {
            Issue.record("condition did not hold in time")
            return
        }
        try await Task.sleep(for: .milliseconds(10))
    }
}
