import Foundation
import Testing
@testable import Aero
@testable import AeroKit

@MainActor
private final class OpenedWeb {
    var count = 0
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerRetryRestartsBothWatchesAfterTheInitialReadFails() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let web = OpenedWeb()
    let store = try makeStore(ship, web)
    await ship.failNext(.library)
    await store.run()
    #expect(store.library == .failed("Seer could not be reached. Check your connection, then try again."))
    store.retry()
    let running = Task { await store.run() }
    defer { running.cancel() }
    try await seerUntil { store.due == 1 }
    let initialSnapshots = await ship.reads.filter { $0 == "/seer/stacks.json" }.count
    #expect(store.library.value?.queue.count == 1)
    await ship.emitTile(7)
    try await seerUntil { store.due == 7 }
    await ship.setQueue([])
    await ship.emitPrimary()
    try await seerUntil { store.library.value?.queue.isEmpty == true }
    #expect(await ship.reads.filter { $0 == "/seer/stacks.json" }.count == initialSnapshots, "a queue change reads only the queue")
    let renamed = try seerReplacing(seerFixture("stacks-synthetic.json"), ["pubs", "practice", "info", "title"], with: .string("Renamed"))
    await ship.replaceStacks(renamed)
    await ship.emitPrimary(.object(["update-stack": .object([:])]))
    try await seerUntil { store.library.value?.own[try! StackName("practice")]?.title == "Renamed" }
    #expect(await ship.reads.filter { $0 == "/seer/stacks.json" }.count == initialSnapshots + 1)
    #expect(web.count == 0)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerStoreOpensTheWebWhenTheShipsFormatIsUnknown() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    await ship.replaceStacks(.object(["pubs": .array([])]))
    let web = OpenedWeb()
    let store = try makeStore(ship, web)
    await store.run()
    #expect(web.count == 1)
    #expect(store.library == .loading)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerPrimaryFactsDuringTheInitialSnapshotAreNotLost() async throws {
    let root = try seerFixture("stacks-synthetic.json")
    let ship = try SeerTestShip(stacks: root)
    let store = try makeStore(ship, OpenedWeb())
    let name = try StackName("practice")
    await ship.holdNext(.library)
    let running = Task { await store.run() }
    defer { running.cancel() }
    await ship.waitUntilHeld(.library)
    await ship.replaceStacks(try seerReplacing(root, ["pubs", "practice", "info", "title"], with: .string("New title")))
    await ship.emitPrimary(.object(["update-stack": .object([:])]))
    await ship.release(.library)
    try await seerUntil { store.library.value?.own[name]?.title == "New title" }
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerQueueFactDuringHeldRenamePublishesBothChanges() async throws {
    let root = try seerFixture("stacks-synthetic.json")
    let ship = try SeerTestShip(stacks: root)
    let store = try makeStore(ship, OpenedWeb())
    let name = try StackName("practice")
    let running = Task { await store.run() }
    defer { running.cancel() }
    try await seerUntil { store.due == 1 }
    await ship.replaceStacks(try seerReplacing(root, ["pubs", "practice", "info", "title"], with: .string("Renamed")))
    await ship.holdNext(.library)
    await ship.emitPrimary(.object(["update-stack": .object([:])]))
    await ship.waitUntilHeld(.library)
    await ship.setQueue([])
    await ship.emitPrimary()
    // EOF follows the fact on the same stream. Wait until both have reached
    // the store before allowing the old queue in the full snapshot to return.
    await ship.finishFeed("/seer-primary")
    try await seerUntil { store.feedProblem != nil }
    await ship.release(.library)
    try await seerUntil {
        store.library.value?.own[name]?.title == "Renamed" && store.library.value?.queue.isEmpty == true
    }
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerQueueRefreshRecoversAnUnpublishedFullChange() async throws {
    let root = try seerFixture("stacks-synthetic.json")
    let ship = try SeerTestShip(stacks: root)
    let web = OpenedWeb()
    let store = try makeStore(ship, web)
    let name = try StackName("practice")
    #expect(await store.refreshLibrary())
    await ship.replaceStacks(try seerReplacing(root, ["pubs", "practice", "info", "title"], with: .string("New title")))
    await ship.failNext(.library, with: .unauthorized)
    #expect(await store.refreshLibrary() == false)
    #expect(store.readProblem == "This ship did not accept the saved sign-in. Sign in to the ship again.")
    #expect(store.library.value?.own[name]?.title == "Practice")
    #expect(await store.refreshQueue())
    #expect(store.library.value?.own[name]?.title == "New title")
    #expect(store.readProblem == nil)
    #expect(web.count == 0)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerNonJSONLibraryOpensTheScopedWeb() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let web = OpenedWeb()
    let store = try makeStore(ship, web)
    // fetchJSON rejects a successful HTTP response containing HTML at this boundary.
    await ship.failNext(.library, with: .invalidJSON("unexpected HTML"))
    #expect(await store.refreshLibrary() == false)
    #expect(web.count == 1)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerWrongShapedReviewQueueOpensTheScopedWeb() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let web = OpenedWeb()
    let store = try makeStore(ship, web)
    #expect(await store.refreshLibrary())
    await ship.setQueueResponse(.object(["review": .array([])]))
    #expect(await store.refreshQueue() == false)
    #expect(store.library.value?.queue.count == 1)
    #expect(web.count == 1)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerIncompatibleTileStopsShowingTheOldCountAndOpensTheScopedWeb() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let web = OpenedWeb()
    let store = try makeStore(ship, web)
    let running = Task { await store.run() }
    defer { running.cancel() }
    try await seerUntil { store.due == 1 }
    await ship.emitTile(.object(["review": .string("seven")]))
    try await seerUntil { web.count == 1 }
    #expect(store.due == nil)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerTileKickUsesFreshQueueRatherThanTheLastLiveCount() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let web = OpenedWeb()
    let store = try makeStore(ship, web)
    let running = Task { await store.run() }
    defer { running.cancel() }
    try await seerUntil { store.due == 1 }
    await ship.emitTile(7)
    try await seerUntil { store.due == 7 }
    await ship.setQueue([])
    await ship.finishFeed("/seertile", with: .kick(id: 1))
    try await seerUntil { store.due == nil && store.library.value?.queue.isEmpty == true }
    #expect(store.feedProblem != nil)
    #expect(web.count == 0)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerEndingTheScopeDiscardsAHeldSnapshot() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let store = try makeStore(ship, OpenedWeb())
    await ship.holdNext(.library)
    let reading = Task { await store.refreshLibrary() }
    await ship.waitUntilHeld(.library)
    store.endScope()
    await ship.release(.library)
    #expect(await reading.value == false)
    #expect(store.library == .loading)
}

@MainActor
private func makeStore(_ ship: SeerTestShip, _ web: OpenedWeb) throws -> SeerStore {
    SeerStore(client: SeerClient(access: ship, our: try #require(Ship("~zod"))), openWeb: { web.count += 1 })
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
