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
func seerStackFactDuringFullReadRecoversNewerStackAndOrder() async throws {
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
    let newer = try seerReplacing(root, ["pubs", "practice", "info", "title"], with: .string("Changed during GET"))
    await ship.replaceStacks(newer)
    let changed = try SeerCursor(newer).field("pubs").field("practice").value
    await ship.emitPrimary(.object(["update-stack": .object(["~zod": .object(["practice": changed])])]))
    await ship.setQueue([])
    await ship.emitPrimary()
    // EOF follows the fact on the same stream. Wait until both have reached
    // the store before allowing the old queue in the full snapshot to return.
    await ship.finishFeed("/seer-primary")
    try await seerUntil { store.feedProblem != nil }
    await ship.release(.library)
    try await seerUntil {
        store.library.value?.own[name]?.title == "Changed during GET" && store.library.value?.queue.isEmpty == true
    }
    #expect(await ship.stacksRequestCount == 3)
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
func seerValidFactsDuringQueueReadUseNewestFaceAndOrderedGETNotTheFactSet() async throws {
    let root = try seerFixture("stacks-synthetic.json")
    let ship = try SeerTestShip(stacks: root)
    let first = try seerCard("~zod", "practice", "new-card")
    let second = try seerCard("~zod", "practice", "reviewed")
    let store = try makeStore(ship, OpenedWeb())
    let running = Task { await store.run() }
    defer { running.cancel() }
    try await seerUntil { store.due == 1 }
    await ship.holdNext(.queue)
    await ship.emitPrimary()
    await ship.waitUntilHeld(.queue)
    let deck = try SeerCursor(root).field("pubs").field("practice").value
    let changed = try seerReplacing(deck, ["items", "new-card", "content", "back"], with: .string("Edited during GET"))
    await ship.emitPrimary(.object(["update-stack": .object(["~zod": .object(["practice": changed])])]))
    await ship.setQueue([second, first])
    await ship.emitPrimary(.object(["update-review": SeerTestShip.encode([first, second])]))
    await ship.finishFeed("/seer-primary")
    try await seerUntil { store.feedProblem != nil }
    await ship.release(.queue)
    #expect(await store.awaitCurrentSnapshot())
    #expect(store.library.value?.item(first)?.content.back == "Edited during GET")
    #expect(store.library.value?.queue == [second, first])
    #expect(await ship.stacksRequestCount == 1)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerFactsBehindALongStackWaitForIt() async throws {
    let root = try seerFixture("stacks-synthetic.json")
    let ship = try SeerTestShip(stacks: root)
    let store = try makeStore(ship, OpenedWeb())
    let name = try StackName("practice")
    let running = Task { await store.run() }
    defer { running.cancel() }
    try await seerUntil { store.due == 1 }
    let deck = try SeerCursor(root).field("pubs").field("practice").value
    let card = try SeerCursor(deck).field("items").field("new-card").value
    var cards = JSONObject()
    for number in 0..<1_000 { cards["card-\(number)"] = try seerReplacing(card, ["name"], with: .string("card-\(number)")) }
    let long = JSONValue.object(["update-stack": .object(["~zod": .object(["practice": try seerReplacing(deck, ["items"], with: .object(cards))])])])
    #expect(SeerPrimaryFact.isLong(long))
    await ship.emitPrimary(long)
    await ship.emitPrimary(.object(["delete-item": .object(["who": .string("~zod"), "stack": .string("practice"), "item": .string("card-7")])]))
    try await seerUntil { store.library.value?.own[name]?.cards.count == 999 }
    #expect(await ship.stacksRequestCount == 1)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerUnknownAndUndecodableFactsStillOweFullReadAfterValidFact() async throws {
    let root = try seerFixture("stacks-synthetic.json")
    for invalid in [JSONValue.object(["future-change": .null]), .object(["update-review": .object([:])])] {
        let ship = try SeerTestShip(stacks: root)
        let store = try makeStore(ship, OpenedWeb())
        let running = Task { await store.run() }
        defer { running.cancel() }
        try await seerUntil { store.due == 1 }
        await ship.holdNext(.queue)
        await ship.emitPrimary()
        await ship.waitUntilHeld(.queue)
        await ship.replaceStacks(try seerReplacing(root, ["pubs", "practice", "info", "title"], with: .string("Full read owed")))
        await ship.emitPrimary(invalid)
        await ship.emitPrimary()
        await ship.finishFeed("/seer-primary")
        try await seerUntil { store.feedProblem != nil }
        await ship.release(.queue)
        #expect(await store.awaitCurrentSnapshot())
        #expect(store.library.value?.own[try StackName("practice")]?.title == "Full read owed")
        #expect(await ship.stacksRequestCount == 2)
    }
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerLocalGradeFactsUpdateScheduleAndQueueWithoutFullGETPerGrade() async throws {
    let root = try seerFixture("stacks-synthetic.json")
    let items = try SeerCursor(root).field("pubs").field("practice").field("items").value
    let ship = try SeerTestShip(stacks: seerReplacing(root, ["pubs", "practice", "review-items"], with: items))
    let first = try seerCard("~zod", "practice", "new-card")
    let second = try seerCard("~zod", "practice", "reviewed")
    await ship.setQueue([first, second])
    let store = try makeStore(ship, OpenedWeb())
    let running = Task { await store.run() }
    defer { running.cancel() }
    try await seerUntil { store.due == 2 }
    for (card, grade, expectedBox, remaining) in [(first, SeerGrade.easy, 2, [second]), (second, .again, 0, [])] {
        let readsBefore = await ship.stacksRequestCount
        #expect(try await store.client.renderedHead().key == card)
        let envelope = try await store.client.prepare(.answer(card, grade))
        let watch = try #require(store.primaryWatch)
        guard case .confirmed = await store.client.perform(envelope, whileLive: watch) else { Issue.record("Grade not saved"); return }
        try await seerUntil { store.library.value?.queue == remaining && store.library.value?.item(card)?.learn.box == expectedBox }
        #expect(store.library.value?.stack(card.stackKey)?.queued.contains(card.item) == false)
        #expect(await ship.stacksRequestCount == readsBefore)
        let burst = Array(await ship.primaryFacts.suffix(3))
        #expect(try burst.map { try SeerCursor($0).object().keys.sorted() } == [["update-stack"], ["update-review"], ["update-stack"]])
        guard burst.count == 3 else { return }
        let before = try SeerCursor(burst[0]).field("update-stack").field("~zod").field("practice")
        let after = try SeerCursor(burst[2]).field("update-stack").field("~zod").field("practice")
        #expect(try before.field("review-items").object()[card.item.rawValue] == nil)
        #expect(try before.field("items").field(card.item.rawValue).value != after.field("items").field(card.item.rawValue).value)
    }
    #expect(await ship.primaryFacts.count == 6)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerFakeStopsApplyingAndRecordingNewOperationsAt4096ButRetainsTheLastReceipt() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let client = try makeStore(ship, OpenedWeb()).client
    let watch = try await ship.watchPrimary()
    let first = try seerCard("~zod", "practice", "new-card")
    let second = try seerCard("~zod", "practice", "reviewed")
    await ship.setQueue([first, second])
    await ship.fillReceiptBudget(leaving: 1)
    let last = try await client.prepare(.answer(first, .good))
    let result = await client.perform(last, whileLive: watch)
    guard case .confirmed = result else { Issue.record("Last slot rejected"); return }
    #expect(await ship.receiptCount == 4_096)
    let refused = try await client.prepare(.answer(second, .easy))
    guard case let .receiptLimit(receipt) = await client.perform(refused, whileLive: watch) else { Issue.record("Expected receipt limit"); return }
    #expect(receipt.action == "unknown")
    #expect(await client.lookup(refused) == .receiptLimit(receipt))
    #expect(await client.lookup(last) == result)
    #expect(await ship.revlog.map(\.card) == [first])
    #expect(await ship.receiptCount == 4_096)
    #expect(await ship.queue == [second])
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
func seerTileReconnectsOnceThenUsesQueueOnSecondKick() async throws {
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
    try await seerUntil { store.due == 0 && store.library.value?.queue.isEmpty == true }
    #expect(store.feedProblem == nil)
    await ship.emitTile(8)
    try await seerUntil { store.due == 8 }
    await ship.finishFeed("/seertile", with: .kick(id: 1))
    try await seerUntil { store.due == nil && store.library.value?.queue.isEmpty == true }
    #expect(store.feedProblem != nil)
    await ship.finishFeed("/seer-primary")
    await running.value
    #expect(await ship.subscriptions.filter { $0 == "/seertile" }.count == 2)
    #expect(await ship.activeWatches.isEmpty)
    #expect(web.count == 0)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerPrimaryReconnectReadsAcrossGapAfterAcknowledgementAndStopsAfterSecondKick() async throws {
    let root = try seerFixture("stacks-synthetic.json")
    let ship = try SeerTestShip(stacks: root)
    let store = try makeStore(ship, OpenedWeb())
    let running = Task { await store.run() }
    defer { running.cancel() }
    try await seerUntil { store.due == 1 }
    await ship.holdNext(.primaryWatch)
    await ship.finishFeed("/seer-primary", with: .kick(id: 2))
    await ship.waitUntilHeld(.primaryWatch)
    let joining = Task { await store.awaitCurrentSnapshot() }
    await ship.replaceStacks(try seerReplacing(root, ["pubs", "practice", "info", "title"], with: .string("Changed while disconnected")))
    await ship.setQueue([])
    #expect(store.feedProblem == nil)
    #expect(await ship.stacksRequestCount == 1)
    await ship.release(.primaryWatch)
    #expect(await joining.value)
    #expect(store.library.value?.own[try StackName("practice")]?.title == "Changed while disconnected")
    #expect(store.library.value?.queue.isEmpty == true)
    #expect(await ship.stacksRequestCount == 2)
    let next = try seerCard("~zod", "practice", "new-card")
    await ship.setQueue([next])
    await ship.emitPrimary()
    try await seerUntil { store.library.value?.queue == [next] }
    #expect(store.feedProblem == nil)
    await ship.finishFeed("/seer-primary", with: .kick(id: 2))
    try await seerUntil { store.feedProblem != nil }
    await ship.finishFeed("/seertile")
    await running.value
    #expect(await ship.subscriptions.filter { $0 == "/seer-primary" }.count == 2)
    #expect(await ship.activeWatches.isEmpty)
}

@Test(.timeLimit(.minutes(1)), arguments: [SeerTestShip.Endpoint.primaryWatch, .library]) @MainActor
func seerFailedPrimaryReconnectOrReconciliationStopsWithoutLoop(_ endpoint: SeerTestShip.Endpoint) async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let store = try makeStore(ship, OpenedWeb())
    let running = Task { await store.run() }
    defer { running.cancel() }
    try await seerUntil { store.due == 1 }
    await ship.failNext(endpoint)
    await ship.finishFeed("/seer-primary", with: .kick(id: 2))
    try await seerUntil { store.feedProblem != nil }
    await ship.finishFeed("/seertile")
    await running.value
    #expect(await ship.subscriptions.filter { $0 == "/seer-primary" }.count == 2)
    #expect(await ship.activeWatches.isEmpty)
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
