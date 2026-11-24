import Foundation
import Testing
@testable import Aero
@testable import AeroKit

private let artifact = String(repeating: "a", count: 64)
private let batchForm = "idempotency-epoch=%7E2026.11.23&operation-id=rwkv-4-1720000000000&head=4&artifact=\(artifact)&predictions=%5B%5D"

@Test(arguments: ["&head=4", "&action=answer", "&operation-id=another", "&%68ead=5", "&%61ction=answer"])
func seerPredictionBatchRejectsAmbiguousForms(_ extra: String) {
    #expect(throws: SeerPredictionBatch.InvalidForm.self) { try SeerPredictionBatch(rwkvForm: batchForm + extra) }
}

@Test func seerPredictionBatchPreservesExtensionBytes() throws {
    let extended = batchForm + "&model=v2%2fLite+%2B&note=&tag=a&tag=b"
    let batch = try SeerPredictionBatch(rwkvForm: extended)
    #expect(batch.body == Data(extended.utf8))
    #expect(batch.head == 4)
}

@Test @MainActor func seerUncertainPredictionKeepsLoaderBytesAndChecksOnlyItsOriginalEpoch() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"), epoch: "~2026.11.23")
    let store = SeerStore(client: SeerClient(access: ship, our: try #require(Ship("~zod"))), openWeb: {})
    let batch = try SeerPredictionBatch(rwkvForm: batchForm)
    await ship.holdNext(.receipt)
    await ship.drop(.beforeShip)
    let send = try #require(store.submitPredictions(batch))
    await ship.waitUntilHeld(.receipt)
    #expect(!store.mutationPending && store.mutationMessage == nil && store.acceptsLibraryWrites)
    #expect(store.submitPredictions(batch) == nil)
    #expect(store.submit(.rwkvPredictions(batch)) == nil)
    await ship.holdNext(.receipt)
    await ship.release(.receipt)
    await ship.waitUntilHeld(.receipt)
    await ship.retire(to: "~2026.11.24")
    await ship.release(.receipt)
    await send.value
    #expect(store.checkMutation() == nil && store.mutationMessage == nil && store.acceptsLibraryWrites)
    let posts = await ship.posts
    #expect(posts.map(\.route) == ["rwkv-predictions"])
    #expect(posts.map(\.body) == [Data(batchForm.utf8)])
    let identity = ["idempotency-epoch": "~2026.11.23", "operation-id": "rwkv-4-1720000000000"]
    #expect(await ship.receiptQueries == [identity, identity])
    #expect(await !ship.reads.contains("/~/scry/seer/agent-context.json"))
}

@Test(arguments: ["invalid-predictions", "invalid-operation"])
@MainActor func seerInvalidPredictionNeedsNoReceiptRecovery(_ code: String) async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let store = SeerStore(client: SeerClient(access: ship, our: try #require(Ship("~zod"))), openWeb: {})
    await ship.nextPost(ShipResponse(status: 400, contentType: "application/json", body: JSONValue.object(["code": .string(code)]).utf8()))
    let send = try #require(store.submitPredictions(try SeerPredictionBatch(rwkvForm: batchForm)))
    await send.value
    #expect(await ship.posts.map(\.body) == [Data(batchForm.utf8)])
    #expect(await ship.receiptQueries.isEmpty)
    #expect(store.checkMutation() == nil && store.mutationMessage == nil && store.acceptsLibraryWrites)
}

@Test @MainActor func seerFailedPredictionReadKeepsTheOrderedSnapshotAndLearnerSlot() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let store = SeerStore(client: SeerClient(access: ship, our: try #require(Ship("~zod"))), openWeb: {
        Issue.record("An optional queue read left native Seer")
    })
    #expect(await store.refreshLibrary())
    let before = try #require(store.settledLibrary)
    let receipt: JSONValue = .object([
        "idempotency_epoch": .string("~2026.11.23"), "operation_id": .string("rwkv-4-1720000000000"),
        "action": .string("rwkv-predictions"), "status": .string("ok"), "reason": .string("ok"), "effect": .string("none"),
    ])
    await ship.nextPost(ShipResponse(status: 200, contentType: "application/json", body: receipt.utf8()))
    await ship.holdNext(.queue)
    await ship.failNext(.queue)
    let delivery = try #require(store.submitPredictions(try SeerPredictionBatch(rwkvForm: batchForm)))
    await ship.waitUntilHeld(.queue)
    #expect(store.settledLibrary == before && !store.mutationPending)
    await ship.release(.queue)
    await delivery.value
    #expect(store.settledLibrary == before && store.readProblem == nil && store.mutationMessage == nil)
    #expect(store.acceptsLibraryWrites)
}
