import Foundation
import Testing
@testable import Aero
@testable import AeroKit

private let artifact = SeerTestShip.rwkvArtifact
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
    let (ship, store, visit, batchForm) = try await predictionFixture()
    let batch = try SeerPredictionBatch(rwkvForm: batchForm)
    await ship.holdNext(.receipt)
    await ship.drop(.beforeShip)
    let send = try #require(store.submitPredictions(batch, from: visit))
    await ship.waitUntilHeld(.receipt)
    #expect(!store.mutationPending && store.mutationMessage == nil && store.acceptsLibraryWrites)
    #expect(store.submitPredictions(batch, from: visit) == nil)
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
    let (ship, store, visit, batchForm) = try await predictionFixture()
    await ship.nextPost(ShipResponse(status: 400, contentType: "application/json", body: JSONValue.object(["code": .string(code)]).utf8()))
    let send = try #require(store.submitPredictions(try SeerPredictionBatch(rwkvForm: batchForm), from: visit))
    await send.value
    #expect(await ship.posts.map(\.body) == [Data(batchForm.utf8)])
    #expect(await ship.receiptQueries.isEmpty)
    #expect(store.checkMutation() == nil && store.mutationMessage == nil && store.acceptsLibraryWrites)
}

@Test @MainActor func seerFailedPredictionReadKeepsTheOrderedSnapshotAndLearnerSlot() async throws {
    let (ship, store, visit, batchForm) = try await predictionFixture()
    #expect(await store.refreshLibrary())
    let before = try #require(store.settledLibrary)
    let receipt: JSONValue = .object([
        "idempotency_epoch": .string("~2026.11.23"), "operation_id": .string("rwkv-4-1720000000000"),
        "action": .string("rwkv-predictions"), "status": .string("ok"), "reason": .string("ok"), "effect": .string("none"),
    ])
    await ship.nextPost(ShipResponse(status: 200, contentType: "application/json", body: receipt.utf8()))
    await ship.holdNext(.queue)
    await ship.failNext(.queue)
    let delivery = try #require(store.submitPredictions(try SeerPredictionBatch(rwkvForm: batchForm), from: visit))
    await ship.waitUntilHeld(.queue)
    #expect(store.settledLibrary == before && !store.mutationPending)
    await ship.release(.queue)
    await delivery.value
    #expect(store.settledLibrary == before && store.readProblem == nil && store.mutationMessage == nil)
    #expect(store.acceptsLibraryWrites)
}

@MainActor private func predictionFixture() async throws -> (SeerTestShip, SeerStore, UUID, String) {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"), epoch: "~2026.11.23")
    let card = try #require(await ship.queue.first)
    for _ in 0..<4 { await ship.logAnswerElsewhere(card) }
    let store = SeerStore(client: SeerClient(access: ship, our: card.owner), openWeb: {
        Issue.record("An optional queue read left native Seer")
    })
    #expect(await store.refreshLibrary())
    let visit = UUID()
    store.review.enter(store, visit: visit)
    try await seerUntil { store.review.page != .loading }
    return (ship, store, visit, try await predictionForm(on: ship, cards: [card], timestamp: 1_720_000_000_000))
}

/// The loader's batch for `ship`'s replay input now, in its current epoch, as `URLSearchParams` encodes it.
func batch(on ship: SeerTestShip) async throws -> SeerPredictionBatch {
    let cards = await Set(ship.revlog.map(\.card)).sorted { $0.address < $1.address }
    return try await SeerPredictionBatch(rwkvForm: predictionForm(on: ship, cards: cards))
}

private func predictionForm(on ship: SeerTestShip, cards: [CardKey], hash: String = artifact,
                            timestamp: Int64 = 1_800_000_000_000) async throws -> String {
    let epoch = try #require(await ship.epoch.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._"))))
    let head = await ship.rwkvHead
    let rows = JSONValue.array(cards.map { card in
        .object(["owner": .string(card.owner.name), "stack": .string(card.stack.rawValue),
                 "item": .string(card.item.rawValue), "ppm": .int(500_000)])
    })
    let predictions = try #require(String(decoding: rows.utf8(), as: UTF8.self).addingPercentEncoding(withAllowedCharacters: .alphanumerics))
    return "idempotency-epoch=\(epoch)&operation-id=rwkv-\(head)-\(timestamp)&head=\(head)&artifact=\(hash)&predictions=\(predictions)"
}

@Test(arguments: ["epoch", "extra", "missing", "artifact", "matching"]) @MainActor
func seerPredictionRequiresMatchingReplayInput(_ variant: String) async throws {
    let desk = try await ReviewDesk(twoCards: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.logAnswerElsewhere(desk.first)
    await desk.ship.logAnswerElsewhere(desk.first)
    if variant == "missing" { await desk.ship.logAnswerElsewhere(desk.next) }
    let cards = variant == "extra" ? [desk.first, desk.next] : [desk.first]
    let hash = variant == "artifact" ? String(repeating: "b", count: 64) : artifact
    let form = try await predictionForm(on: desk.ship, cards: cards, hash: hash)
    if variant == "epoch" { await desk.ship.retire(to: "~2026.11.24") }
    let proposal = try SeerPredictionBatch(rwkvForm: form)
    let submission = try #require(desk.store.submitPredictions(proposal, from: desk.visit))
    await submission.value
    #expect(await desk.ship.reads.contains("/~/scry/seer/rwkv.json"))
    #expect(await desk.ship.posts.map(\.body) == (variant == "matching" ? [Data(form.utf8)] : []))
}

/// A batch whose reply was lost can still reach the ship: here it is delayed past the answer a plain grade would send, and
/// lands just before it, so the ship would serve its order, `new-card` first, when the answer to `reviewed` arrives. A ship
/// that does not check answers grades the card a plain answer names whatever the head is then, so plain grades wait for the
/// batch while its receipt is read, and while its outcome stays unknown. Check result reads the receipt and sends nothing;
/// once the receipt is found, the card the batch put first is presented, and graded.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerPredictionBatchThatCanStillLandHoldsPlainGrades() async throws {
    let desk = try await ReviewDesk(twoCards: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.rankAcceptedBatches([desk.next, desk.first])
    await desk.ship.drop(.delayed)
    await desk.ship.deliverDelayedPost(beforeNext: "answer")
    await desk.ship.holdNext(.receipt)
    let sending = try #require(desk.store.submitPredictions(try await batch(on: desk.ship), from: desk.visit))
    await desk.ship.waitUntilHeld(.receipt)
    #expect(desk.review.libraryHold == .predictionsSending)
    #expect(!desk.review.canGrade)
    let attempt = desk.grade(.good)
    await attempt?.value
    #expect(attempt == nil, "a plain grade went while the batch could still land")
    await desk.ship.release(.receipt)
    await sending.value
    #expect(desk.review.libraryHold == .predictionsUnconfirmed)
    #expect(desk.grade(.good) == nil)
    #expect(await desk.ship.revlog.isEmpty)

    let miss = try #require(desk.store.checkPredictions())
    await miss.value
    #expect(desk.review.libraryHold == .predictionsUnconfirmed, "a miss settles nothing while the batch can still land")
    #expect(desk.grade(.good) == nil)

    await desk.ship.deliverDelayedPost()
    #expect(await desk.ship.queue == [desk.next, desk.first])
    let found = try #require(desk.store.checkPredictions())
    await found.value
    #expect(desk.store.predictions == .idle)
    try await desk.waitForFace(desk.next)
    desk.flip()
    try await desk.waitForFace(desk.next, revealed: true)
    desk.clock.settle()
    try await seerUntil { desk.review.canGrade }
    let grade = try #require(desk.grade(.good))
    await grade.value
    #expect(await desk.ship.revlog.map(\.card) == [desk.next])
    #expect(await desk.ship.posts.map(\.route) == ["rwkv-predictions", "answer"])
}

/// On a ship that checks answers the same batch holds nothing: the answer cites the head's revision, and the ship refuses
/// it in the event that would record it once the batch has put another card first (desk `31c3f8f`, `app/seer.hoon:
/// 1762–1776`).
@Test(.timeLimit(.minutes(1))) @MainActor
func seerPredictionBatchOnTheWayHoldsNoCheckedGrade() async throws {
    let desk = try await ReviewDesk(twoCards: true, checksAnswers: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.rankAcceptedBatches([desk.next, desk.first])
    await desk.ship.holdNext(.postResponse)
    let sending = try #require(desk.store.submitPredictions(try await batch(on: desk.ship), from: desk.visit))
    await desk.ship.waitUntilHeld(.postResponse)
    #expect(desk.store.predictions == .sending)
    #expect(desk.review.libraryHold == nil)
    #expect(desk.review.canGrade)
    await desk.ship.release(.postResponse)
    await sending.value
    #expect(desk.store.predictions == .idle)
}

/// A plain answer that can still reach the ship grades the card it names whatever the head is when it arrives, and an
/// accepted batch can put another card first: here it would rank `reviewed` ahead of `new-card`, the card answered. So no
/// batch goes while the answer is pending (`pending`: its receipt is being read), nor while one the learner left
/// unconfirmed, delayed on the way, is unsettled (`left`). Once the answer lands, a batch made from the new replay input
/// goes.
@Test(.timeLimit(.minutes(1)), arguments: ["pending", "left"]) @MainActor
func seerPredictionsWaitForAPlainAnswerThatCanStillLand(_ answer: String) async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    // `new-card` is the only due card; an accepted batch would put `reviewed` first.
    let root = await desk.ship.stacks
    await desk.ship.replaceStacks(try seerReplacing(root, ["pubs", "practice", "review-items", "reviewed"], with: nil))
    await desk.ship.setQueue([desk.next])
    await desk.ship.rankAcceptedBatches([desk.first, desk.next])
    #expect(await desk.store.refreshLibrary())
    desk.review.enter(desk.store, visit: desk.visit)
    try await desk.waitForFace(desk.next)
    desk.flip()
    try await desk.waitForFace(desk.next, revealed: true)
    desk.clock.settle()
    try await seerUntil { desk.review.canGrade }
    await desk.ship.drop(.delayed)
    await desk.ship.holdNext(.receipt)
    let write = try #require(desk.grade(.good))
    await desk.ship.waitUntilHeld(.receipt)
    let early = try await batch(on: desk.ship)
    if answer == "left" {
        await desk.ship.upgrade()
        await desk.ship.release(.receipt)
        await write.value
        guard case let .unknown(_, miss?) = desk.review.page, miss.isLookupMiss else {
            Issue.record("Expected an unconfirmed answer: \(desk.review.page)"); return
        }
        desk.leaveUnconfirmed()
        try await desk.waitForFace(desk.next)
        #expect(desk.store.history.plainAnswers.count == 1)
    }
    let held = desk.store.submitPredictions(early, from: desk.visit)
    await held?.value
    #expect(await desk.ship.posts.map(\.route) == ["answer"], "a batch went while the answer could still land")
    #expect(await desk.ship.queue == [desk.next])
    await desk.ship.deliverDelayedPost()
    #expect(await desk.ship.revlog.map(\.card) == [desk.next], "the answer graded its card while it was first")
    if answer == "pending" {
        await desk.ship.release(.receipt)
        await write.value
        #expect(desk.review.done == 1)
    }
    let sent = try #require(desk.store.submitPredictions(try await batch(on: desk.ship), from: desk.visit))
    await sent.value
    #expect(await desk.ship.posts.map(\.route) == ["answer", "rwkv-predictions"])
    #expect(desk.store.history.plainAnswers.isEmpty)
    #expect(await desk.ship.queue.first == desk.first)
}
