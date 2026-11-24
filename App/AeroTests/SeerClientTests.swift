import Foundation
import Testing
@testable import Aero
@testable import AeroKit

private func client(_ ship: SeerTestShip) throws -> SeerClient {
    SeerClient(access: ship, our: try #require(Ship("~zod")), pause: { _ in })
}

private func practiceShip() throws -> SeerTestShip {
    try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
}

@Test(.timeLimit(.minutes(1)))
func seerAnswerPostsTheBrowserFormWithItsEnvelope() async throws {
    let ship = try practiceShip()
    let card = try seerCard("~nec", "practice", "reviewed")
    let operation = SeerOperationID(rawValue: "aero-test-1")
    let receipt = try await client(ship).perform(.answer(card, .hard), operation: operation)
    let posts = await ship.posts
    #expect(posts == [SeerTestShip.Post(route: "answer", form: [
        "owner": "~nec", "stack": "practice", "item": "reviewed", "answer": "hard",
        "operation-id": "aero-test-1", "idempotency-epoch": "~2026.11.23..21.00.00",
    ])])
    #expect(receipt.isOK)
    #expect(receipt.action == "answered-item")
    #expect(receipt.outcome == "Your recall rating was saved.")
    #expect(receipt.title == "Record review answer")
    #expect(await ship.queue.isEmpty)
}

@Test(.timeLimit(.minutes(1)), arguments: [SeerTestShip.Drop.beforeShip, .afterApply])
func seerDroppedPostIsResentWithTheSameOperationAndAppliesOnce(drop: SeerTestShip.Drop) async throws {
    let ship = try practiceShip()
    await ship.drop(drop)
    let receipt = try await client(ship).perform(.answer(try seerCard("~nec", "practice", "reviewed"), .good))
    #expect(receipt.isOK)
    let posts = await ship.posts
    #expect(posts.count == (drop == .beforeShip ? 1 : 2))
    #expect(Set(posts.map { $0.form["operation-id"] }).count == 1)
    #expect(await ship.applied.count == 1)
}

@Test(.timeLimit(.minutes(1)))
func seerUnreachableShipLeavesTheAnswerUnconfirmed() async throws {
    let ship = try practiceShip()
    await ship.drop(.beforeShip, .beforeShip, .beforeShip)
    let operation = SeerOperationID(rawValue: "aero-test-unreachable")
    await #expect(throws: SeerWriteError.unconfirmed(operation)) {
        try await client(ship).perform(.answer(try seerCard("~nec", "practice", "reviewed"), .good), operation: operation)
    }
    #expect(await ship.applied.isEmpty)
}

@Test(.timeLimit(.minutes(1)))
func seerRetiredEpochIsReadAgainAndTheActionSentOnce() async throws {
    let ship = try practiceShip()
    let seer = try client(ship)
    #expect(try await seer.epoch().rawValue == "~2026.11.23..21.00.00")
    await ship.retire(to: "~2026.11.24..08.00.00")
    let receipt = try await seer.perform(.answer(try seerCard("~nec", "practice", "reviewed"), .easy))
    #expect(receipt.isOK)
    #expect(receipt.epoch == "~2026.11.24..08.00.00")
    let posts = await ship.posts
    #expect(posts.map { $0.form["idempotency-epoch"] } == ["~2026.11.23..21.00.00", "~2026.11.24..08.00.00"])
    #expect(await ship.applied.count == 1)
}

@Test(.timeLimit(.minutes(1)))
func seerRefusedActionReturnsTheShipsReasonInItsWords() async throws {
    let ship = try practiceShip()
    await ship.refuse("answer", status: "unauthorized", reason: "operator-entrypoint-required")
    let receipt = try await client(ship).perform(.answer(try seerCard("~nec", "practice", "reviewed"), .again))
    #expect(!receipt.isOK)
    #expect(receipt.outcome == "This request does not have the required permission. Use Seer for manual actions.")
    #expect(receipt.state == "Permission needed")
    #expect(await ship.queue.count == 1)
}

@Test(.timeLimit(.minutes(1)))
func seerMissingRouteIsUnsupportedNotUncertain() async throws {
    let ship = try practiceShip()
    await ship.remove(route: "answer")
    await #expect(throws: SeerWriteError.unsupported("answer")) {
        try await client(ship).perform(.answer(try seerCard("~nec", "practice", "reviewed"), .good))
    }
}

@Test(.timeLimit(.minutes(1)))
func seerStampRendersTheReviewPage() async throws {
    let ship = try practiceShip()
    try await client(ship).stampReview()
    #expect(await ship.stamps == 1)
}

@Test(.timeLimit(.minutes(1)))
func seerFormEscapesEveryReservedByte() {
    let form = SeerForm([("front", "a+b c&d=e\nf~g.h_i-j é")])
    #expect(String(decoding: form.encoded(), as: UTF8.self) == "front=a%2Bb%20c%26d%3De%0Af~g.h_i-j%20%C3%A9")
    #expect(SeerTestShip.decode(form.encoded()) == ["front": "a+b c&d=e\nf~g.h_i-j é"])
}

@Test(.timeLimit(.minutes(1)))
func seerReceiptTextFollowsTheShipsRules() {
    func receipt(_ action: String, _ status: String, _ reason: String, _ effect: String) -> SeerReceipt {
        SeerReceipt(epoch: "~2026.1.1", operation: "x", action: action, status: status, reason: reason, effect: effect)
    }
    #expect(receipt("new-stack", "ok", "no-change", "none").outcome == "No change was needed.")
    #expect(receipt("new-stack", "ok", "no-change", "none").state == "No change needed")
    #expect(receipt("unknown", "outcome-unknown", "receipt-not-found", "unknown").state == "Result unavailable")
    #expect(receipt("ask-card", "ok", "ok", "unknown").state == "Outcome uncertain")
    #expect(receipt("stage-card", "ok", "ok", "staged").outcome == "The card draft was saved for review. Approve it to add the card to your library.")
    #expect(receipt("future-action", "ok", "ok", "staged").outcome == SeerOutcomeText.stagedOutcome)
    #expect(receipt("future-action", "ok", "ok", "none").outcome == SeerOutcomeText.recordedOutcome)
    #expect(receipt("new-stack", "conflict", "stack-id-in-use", "none").outcome == "A stack already uses this identifier. Open that stack, or choose a different identifier for the new stack.")
    #expect(receipt("new-stack", "conflict", "a-reason-from-the-future", "none").outcome == SeerOutcomeText.problemDefault)
    #expect(receipt("begin-capture", "ok", "ok", "none").state == "Draft recorded")
    #expect(receipt("future-action", "ok", "ok", "none").title == "Action")
}

@Test(.timeLimit(.minutes(1)))
func seerReceiptLookupErrorsAreDecodeErrors() {
    #expect(throws: SeerDecodeError.self) {
        try SeerReceipt(.object(["code": .string("invalid-query"), "value": .string("operation receipt")]))
    }
}
