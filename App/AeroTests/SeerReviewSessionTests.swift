import Foundation
import Testing
@testable import Aero
@testable import AeroKit

@MainActor
private struct ReviewDesk {
    let first: CardKey
    let next: CardKey
    let ship: SeerTestShip
    let store: SeerStore
    let running: Task<Void, Never>
    var review: SeerReviewSession { store.review }

    init(twoCards: Bool = false, openWeb: @escaping @MainActor () async -> Void = { Issue.record("unexpected web handoff") }) async throws {
        first = try seerCard("~zod", "practice", "reviewed")
        next = try seerCard("~zod", "practice", "new-card")
        ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
        await ship.setQueue(twoCards ? [first, next] : [first])
        let store = SeerStore(client: SeerClient(access: ship, our: first.owner), openWeb: openWeb)
        self.store = store
        running = Task { await store.run() }
        try await seerUntil { store.library.value != nil }
    }

    func waitForFace(_ key: CardKey, revealed: Bool = false) async throws {
        try await seerUntil {
            if case let .card(face, showingAnswer) = review.page { return face.key == key && showingAnswer == revealed }
            return false
        }
    }

    func openAndReveal() async throws {
        review.enter(store)
        try await waitForFace(first)
        #expect(review.grade(.easy) == nil, "numeric and accessibility grades cannot bypass the front")
        review.flip()
        try await waitForFace(first, revealed: true)
    }

    func waitForRefreshAction() async throws {
        try await seerUntil {
            if case .unavailable = review.page { return true }
            return false
        }
    }
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerRejectsAReorderBetweenQueueAndRender() async throws {
    let desk = try await ReviewDesk(twoCards: true)
    defer { desk.running.cancel() }
    await desk.ship.holdNext(.render)
    desk.review.enter(desk.store)
    await desk.ship.waitUntilHeld(.render)
    await desk.ship.setQueue([desk.next, desk.first])
    await desk.ship.release(.render)
    try await desk.waitForRefreshAction()
    desk.review.flip()
    #expect(desk.review.grade(.hard) == nil)
    #expect(await desk.ship.revlog.isEmpty)
    let shown = try #require(await desk.ship.shownAt[desk.next])
    desk.review.refresh()
    try await desk.waitForFace(desk.next)
    desk.review.flip()
    let write = try #require(desk.review.grade(.hard))
    await write.value
    try await desk.waitForFace(desk.first)
    let log = await desk.ship.revlog
    #expect(log.map(\.card) == [desk.next])
    #expect(log.first?.shownAt == shown)
    #expect(try #require(log.first).answeredAt > shown)
    #expect(desk.review.tally == "1 down · 1 to go")
    #expect(desk.review.progress == 0.5)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerRechecksTheHeadAfterTheAnswerPageRenders() async throws {
    let desk = try await ReviewDesk(twoCards: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.holdNext(.receipt)
    let write = try #require(desk.review.grade(.again))
    await desk.ship.waitUntilHeld(.receipt)
    #expect(await desk.ship.shownAt[desk.next] != nil, "answer POST rendered the other card")
    await desk.ship.setQueue([desk.first, desk.next])
    await desk.ship.failNext(.render, with: .http(status: 500, body: ""))
    await desk.ship.release(.receipt)
    await write.value
    try await desk.waitForRefreshAction()
    desk.review.flip()
    #expect(desk.review.grade(.again) == nil)
    #expect(desk.review.done == 1)
    desk.review.refresh()
    try await desk.waitForFace(desk.first)
    #expect(await desk.ship.shownAt[desk.first] != nil)
    #expect(await desk.ship.revlog.map(\.card) == [desk.first])
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerFailedPostGradeQueueNeverPromotesAPrediction() async throws {
    let desk = try await ReviewDesk(twoCards: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.failNext(.queue)
    let write = try #require(desk.review.grade(.good))
    await write.value
    try await desk.waitForRefreshAction()
    desk.review.flip()
    #expect(desk.review.grade(.good) == nil)
    #expect(desk.review.done == 1)
    desk.review.refresh()
    try await desk.waitForFace(desk.next)
    #expect(await desk.ship.posts.count == 1)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerResolvesANewQueueEntryFromAFreshLibrary() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    let name = "arrived"
    let card = try seerCard("~zod", "practice", name)
    let root = try seerFixture("stacks-synthetic.json")
    let items = ["pubs", "practice", "items"]
    let source = try SeerCursor(root).field("pubs").field("practice").field("items").field("new-card").value
    var newItem = try seerReplacing(source, ["content", "front"], with: .string("A newly arrived question"))
    newItem = try seerReplacing(newItem, ["name"], with: .string(name))
    await desk.ship.replaceStacks(try seerReplacing(root, items + [name], with: newItem))
    await desk.ship.setQueue([card])
    #expect(desk.store.library.value?.item(card) == nil)
    desk.review.enter(desk.store)
    try await desk.waitForFace(card)
    guard case let .card(face, false) = desk.review.page else { Issue.record("Expected a resolved front"); return }
    #expect(face.item.content.front == "A newly arrived question")
    #expect(await desk.ship.posts.isEmpty)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerPrimaryInvalidationLocksTheOldFaceEvenWhenTheReadFails() async throws {
    let desk = try await ReviewDesk(twoCards: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.holdNext(.queue)
    await desk.ship.setQueue([desk.next, desk.first])
    await desk.ship.emitPrimary()
    await desk.ship.waitUntilHeld(.queue)
    #expect(desk.review.grade(.hard) == nil)
    await desk.ship.failNext(.queue)
    await desk.ship.release(.queue)
    try await desk.waitForRefreshAction()
    #expect(desk.review.grade(.hard) == nil)
    desk.review.refresh()
    try await desk.waitForFace(desk.next)
    #expect(await desk.ship.revlog.isEmpty)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerInvalidatesARevealedFaceDuringEnvelopePreparation() async throws {
    let desk = try await ReviewDesk(twoCards: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.holdNext(.epoch)
    let write = try #require(desk.review.grade(.hard))
    await desk.ship.waitUntilHeld(.epoch)
    await desk.ship.setQueue([desk.next, desk.first])
    #expect(await desk.store.refreshQueue())
    await desk.ship.release(.epoch)
    await write.value
    try await desk.waitForFace(desk.next)
    #expect(desk.review.done == 0)
    #expect(await desk.ship.posts.isEmpty)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerPreflightFailureIsNotAnUnknownGrade() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.failNext(.epoch, with: .unauthorized)
    let firstTry = try #require(desk.review.grade(.easy))
    await firstTry.value
    try await desk.waitForFace(desk.first, revealed: true)
    #expect(await desk.ship.posts.isEmpty)
    #expect(!desk.review.hasPendingIntent)
    #expect(desk.review.message?.contains("not sent") == true)
    let secondTry = try #require(desk.review.grade(.hard))
    await secondTry.value
    try await seerUntil { desk.review.page == .empty }
    #expect(await desk.ship.revlog.map(\.grade) == [.hard])
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerReentryKeepsAnUncertainEnvelopeAndDefersTheWebHandoff() async throws {
    var handoffs = 0
    let desk = try await ReviewDesk(openWeb: { handoffs += 1 })
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.holdNext(.receipt)
    await desk.ship.nextReceipt(.missingField)
    let write = try #require(desk.review.grade(.easy))
    await desk.ship.waitUntilHeld(.receipt)
    #expect(await desk.ship.revlog.count == 1)
    await desk.store.handleReadError(SeerDecodeError(path: "review", reason: "incompatible"))
    desk.review.leave()
    desk.review.enter(desk.store)
    #expect(desk.review.hasPendingIntent)
    #expect(desk.review.grade(.good) == nil)
    #expect(desk.review.done == 0)
    #expect(handoffs == 0)
    await desk.ship.release(.receipt)
    await write.value
    guard case .unknown = desk.review.page else { Issue.record("Expected unknown after apply"); return }
    desk.review.flip()
    #expect(desk.review.grade(.hard) == nil)
    #expect(handoffs == 0)
    desk.review.checkResult()
    try await seerUntil { handoffs == 1 }
    #expect(desk.review.done == 1)
    #expect(await desk.ship.posts.count == 1)
    #expect(await desk.ship.revlog.count == 1)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerRetiredResultRequiresAnExplicitQueueReview() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.holdNext(.receipt)
    let write = try #require(desk.review.grade(.easy))
    await desk.ship.waitUntilHeld(.receipt)
    await desk.ship.retire(to: "~2026.11.24..08.00.00")
    await desk.ship.release(.receipt)
    await write.value
    guard case let .unknown(_, receipt) = desk.review.page else { Issue.record("Retirement did not preserve uncertainty"); return }
    #expect(receipt?.isExpired == true)
    #expect(desk.review.grade(.easy) == nil)
    desk.review.reviewAfterExpiry()
    try await seerUntil { desk.review.page == .empty }
    #expect(desk.review.done == 0)
    #expect(await desk.ship.posts.map { $0.form["idempotency-epoch"] } == ["~2026.11.23..21.00.00"])
    #expect(await desk.ship.revlog.count == 1)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerScopeEndDoesNotUndoAnAdmittedWriteOrPublishItsLateResult() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.holdNext(.receipt)
    let write = try #require(desk.review.grade(.again))
    await desk.ship.waitUntilHeld(.receipt)
    let readsBeforeEnd = await desk.ship.reads.filter { $0 == "/seer/update-review.json" }
    desk.store.endScope()
    await desk.ship.release(.receipt)
    await write.value
    #expect(await desk.ship.revlog.count == 1)
    #expect(desk.review.done == 0)
    #expect(await desk.ship.reads.filter { $0 == "/seer/update-review.json" } == readsBeforeEnd)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerMissingGradeCanFinishButNeverResendsAfterItsFaceChanges() async throws {
    let desk = try await ReviewDesk(twoCards: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.drop(.beforeShip, .beforeShip)
    let grade = try #require(desk.review.grade(.hard))
    await grade.value
    guard case let .unknown(submission, receipt?) = desk.review.page else {
        Issue.record("Two dropped attempts should leave a recoverable missing answer"); return
    }
    #expect(submission.envelope.canReplay(after: receipt))
    #expect(desk.review.grade(.easy) == nil)
    #expect(await desk.ship.revlog.isEmpty)

    await desk.ship.holdNext(.receipt)
    let retry = try #require(desk.review.resendMissingGrade())
    await desk.ship.waitUntilHeld(.receipt)
    await desk.ship.setQueue([desk.next, desk.first])
    #expect(await desk.store.refreshQueue())
    await desk.ship.release(.receipt)
    await retry.value
    #expect(await desk.ship.posts.count == 2, "The head changed while the receipt lookup was held")
    #expect(await desk.ship.revlog.isEmpty)
    await desk.ship.setQueue([desk.first, desk.next])
    let recovered = try #require(desk.review.resendMissingGrade())
    await recovered.value
    try await desk.waitForFace(desk.next)
    let posts = await desk.ship.posts
    #expect(posts.count == 3)
    #expect(posts.allSatisfy { $0.form["operation-id"] == submission.envelope.operation.rawValue && $0 == posts.first })
    #expect(await desk.ship.revlog.map(\.grade) == [.hard])
    #expect(desk.review.done == 1)
}
