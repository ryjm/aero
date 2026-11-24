import Foundation
import Testing
@testable import Aero
@testable import AeroKit

private let artifact = String(repeating: "a", count: 64)
private let batchForm = "idempotency-epoch=%7E2026.11.23&operation-id=rwkv-4-1720000000000&head=4&artifact=\(artifact)&predictions=%5B%5D"

@Test(arguments: ["&head=4", "&action=answer", "&operation-id=another"])
func seerPredictionBatchRejectsAmbiguousForms(_ extra: String) {
    #expect(throws: SeerPredictionBatch.InvalidForm.self) { try SeerPredictionBatch(rwkvForm: batchForm + extra) }
}

@Test @MainActor func seerUncertainPredictionKeepsLoaderBytesAndChecksOnlyItsOriginalEpoch() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let store = SeerStore(client: SeerClient(access: ship, our: try #require(Ship("~zod"))), openWeb: {})
    let action = SeerAction.rwkvPredictions(try SeerPredictionBatch(rwkvForm: batchForm))
    await ship.drop(.beforeShip)
    let send = try #require(store.submit(action))
    #expect(await send.value == .unknown)
    #expect(store.submit(action) == nil)
    await ship.retire(to: "~2026.11.24")
    let check = try #require(store.checkMutation())
    #expect(await check.value == .unknown)
    let posts = await ship.posts
    #expect(posts.map(\.route) == ["rwkv-predictions"])
    #expect(posts.map(\.body) == [Data(batchForm.utf8)])
    let identity = ["idempotency-epoch": "~2026.11.23", "operation-id": "rwkv-4-1720000000000"]
    #expect(await ship.receiptQueries == [identity, identity])
    #expect(await !ship.reads.contains("/~/scry/seer/agent-context.json"))
}
