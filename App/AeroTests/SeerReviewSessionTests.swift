import Foundation
import SwiftUI
import Testing
@testable import Aero
@testable import AeroKit

@MainActor
final class GestureClock {
    var now = ContinuousClock.now
    func settle() { now += .seconds(1) }
}

/// `checksAnswers`: the desk that checks answers (9aa0d9d); otherwise the older desk.
@MainActor
struct ReviewDesk {
    let first: CardKey
    let next: CardKey
    let module: SeerModule
    let ship: SeerTestShip
    let store: SeerStore
    let running: Task<Void, Never>
    let clock: GestureClock
    let visit = UUID()
    var review: SeerReviewSession { store.review }

    init(reopening previous: ReviewDesk? = nil, twoCards: Bool = false, checksAnswers: Bool = false,
         pause: @escaping @MainActor (Duration) async throws -> Void = { _ in },
         settle: @escaping @MainActor (Duration) async throws -> Void = { _ in },
         openWeb: @escaping @MainActor () async -> Void = { Issue.record("unexpected web handoff") }) async throws {
        first = try seerCard("~zod", "practice", "reviewed")
        next = try seerCard("~zod", "practice", "new-card")
        if let previous {
            ship = previous.ship
            module = previous.module
        } else {
            ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"), checksAnswers: checksAnswers)
            await ship.setQueue(twoCards ? [first, next] : [first])
            module = try SeerModule()
        }
        let clock = GestureClock()
        self.clock = clock
        let review = SeerReviewSession(now: { clock.now }, pause: pause, settle: settle)
        let store = module.makeStore(client: SeerClient(access: ship, our: first.owner), review: review, openWeb: openWeb)
        self.store = store
        running = Task { await store.run() }
        try await seerUntil { store.library.value != nil }
    }

    func waitForFace(_ key: CardKey, revealed: Bool = false) async throws {
        try await seerUntil {
            if case let .card(face, showingAnswer, _) = review.page { return face.key == key && showingAnswer == revealed }
            return false
        }
    }

    func flip() { review.flip(from: review.page, visit: visit) }

    func grade(_ grade: SeerGrade) -> Task<Void, Never>? {
        review.grade(grade, from: review.page, visit: visit)
    }

    func openAndReveal() async throws {
        review.enter(store, visit: visit)
        try await waitForFace(first)
        #expect(grade(.easy) == nil, "numeric and accessibility grades cannot bypass the front")
        flip()
        try await waitForFace(first, revealed: true)
        clock.settle()
        try await seerUntil { review.canGrade }
    }

    func checkResult(visit: UUID? = nil) { review.checkResult(from: review.page, visit: visit ?? self.visit) }

    func resend(visit: UUID? = nil) -> Task<Void, Never>? {
        review.resendMissingGrade(from: review.page, visit: visit ?? self.visit)
    }

    func leaveUnconfirmed() { review.leaveUnconfirmed(from: review.page, visit: visit) }

    func reviewAfterExpiry() { review.reviewAfterExpiry(from: review.page, visit: visit) }

    func face() -> SeerReviewFace? {
        if case let .card(face, _, _) = review.page { return face }
        return nil
    }

    func waitForRefreshAction() async throws {
        try await seerUntil {
            if case .unavailable = review.page { return true }
            return false
        }
    }
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerUnknownLibraryResultDoesNotBlockAnUnrelatedGrade() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    #expect(desk.review.canGrade)

    await desk.ship.nextReceipt(.wrongOperation)
    let action = SeerAction.follow(ship: try #require(Ship("~nec")), stack: try StackName("shared"))
    let sending = try #require(desk.store.submit(action))
    #expect(desk.review.canGrade)
    #expect(await sending.value == .unknown)
    #expect(desk.store.mutationUnknown)
    #expect(desk.review.canGrade)
    let grade = try #require(desk.grade(.easy))
    await grade.value
    #expect(desk.review.done == 1)
    #expect(await desk.ship.revlog.map(\.card) == [desk.first])
    #expect(await desk.ship.revlog.map(\.grade) == [.easy])
    #expect(desk.store.mutationUnknown)

    let checking = try #require(desk.store.checkMutation())
    guard case .confirmed(_, refreshed: true) = await checking.value else {
        Issue.record("Checking the original receipt did not confirm the follow.")
        return
    }
    #expect(!desk.store.mutationPending)
    #expect(desk.store.mutationMessage?.contains("Shared") == true)
    #expect(await desk.ship.posts.map(\.route) == ["import", "answer"])
}

@Test(.timeLimit(.minutes(1)), arguments: [SeerTestShip.Endpoint.epoch, .receipt]) @MainActor
func seerHeldFollowAndGradeCanBothFinish(_ held: SeerTestShip.Endpoint) async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.holdNext(held)
    let follow = SeerAction.follow(ship: try #require(Ship("~nec")), stack: try StackName("shared"))
    let following = try #require(desk.store.submit(follow))
    await desk.ship.waitUntilHeld(held)
    #expect(desk.review.canGrade)
    await desk.ship.holdNext(.postResponse)
    let grade = try #require(desk.grade(.good))
    await desk.ship.waitUntilHeld(.postResponse)
    await desk.ship.release(held)
    let followed = await following.value
    await desk.ship.release(.postResponse)
    await grade.value
    guard case .confirmed(_, true) = followed else { Issue.record("Starting a grade cancelled the admitted Follow"); return }
    #expect(desk.review.done == 1)
    #expect(await desk.ship.revlog.map(\.grade) == [.good])
    #expect(await desk.ship.posts.map(\.route).sorted() == ["answer", "import"])
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerPendingDeletionOfPresentedStackPreventsGradeDispatch() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.holdNext(.epoch)
    let deleting = try #require(desk.store.submit(.deleteStack(desk.first.stack)))
    await desk.ship.waitUntilHeld(.epoch)
    #expect(!desk.review.canGrade)
    #expect(desk.grade(.easy) == nil)
    await desk.ship.failNext(.epoch)
    await desk.ship.release(.epoch)
    guard case .notSent = await deleting.value else { Issue.record("The delete should not have been dispatched"); return }
    #expect(desk.review.canGrade)
    #expect(await desk.ship.posts.isEmpty)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerQueueChangingFormsInAnotherStackBlockGradeDispatchUntilResolved() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    let notes = try StackName("field-notes")
    let root = await desk.ship.stacks
    var other = try SeerCursor(root).field("pubs").field("practice").value
    other = try seerReplacing(other, ["info", "filename"], with: .string(notes.rawValue))
    other = try seerReplacing(other, ["review-items"], with: .object([:]))
    await desk.ship.replaceStacks(try seerReplacing(root, ["pubs", notes.rawValue], with: other))
    #expect(await desk.store.refreshLibrary())
    try await desk.openAndReveal()

    let actions: [SeerAction] = [
        .raiseItem(stack: notes, item: desk.next.item),
        .newItem(stack: notes, id: try ItemName("orbit"), title: "Orbit", front: "Question", back: "Answer"),
        .reviewStack(notes),
    ]
    for action in actions {
        #expect(desk.review.canGrade)
        // A refused form leaves the revealed face intact, so no queue fact can account for the lock.
        await desk.ship.refuse(action.route, status: "unauthorized", reason: "operator-entrypoint-required")
        await desk.ship.holdNext(.receipt)
        let sending = try #require(desk.store.submit(action))
        await desk.ship.waitUntilHeld(.receipt)
        #expect(!desk.review.canGrade, "\(action.route) can change the head across stacks")
        #expect(desk.grade(.easy) == nil, "Admitted a grade during \(action.route)")
        await desk.ship.release(.receipt)
        guard case .refused = await sending.value else { Issue.record("Missing refusal for \(action.route)"); return }
    }
    let grade = try #require(desk.grade(.good))
    await grade.value
    #expect(await desk.ship.posts.map(\.route) == ["raise-item", "new-item", "review-stack", "answer"])
    #expect(await desk.ship.revlog.map(\.card) == [desk.first])
    #expect(await desk.ship.revlog.map(\.grade) == [.good])
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerHeldKeyPhasesCannotSubmitAfterTheRevealSettles() async throws {
    let desk = try await ReviewDesk(twoCards: true)
    defer { desk.running.cancel() }
    desk.review.enter(desk.store, visit: desk.visit)
    try await desk.waitForFace(desk.first)

    var write: Task<Void, Never>?
    @MainActor func send(_ key: KeyEquivalent, _ phase: KeyPress.Phases) {
        guard case let .card(_, revealed, _) = desk.review.page else { return }
        _ = dispatchSeerReviewKey(key, phase: phase, revealed: revealed, flip: desk.flip) { write = desk.grade($0) }
    }
    send(.space, .down)
    try await desk.waitForFace(desk.first, revealed: true)
    desk.clock.settle()
    for key: KeyEquivalent in [.space, "1", "2", "3", "4"] {
        send(key, .repeat)
        send(key, .up)
    }
    #expect(write == nil)
    #expect(await desk.ship.posts.isEmpty)
    send(.space, .down)
    let saved = try #require(write)
    await saved.value
    try await desk.waitForFace(desk.next)
    send(.space, .repeat)
    send(.space, .up)
    try await desk.waitForFace(desk.next)
    #expect(await desk.ship.revlog.map(\.grade) == [.good])
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerRejectsAReorderBetweenQueueAndRender() async throws {
    let desk = try await ReviewDesk(twoCards: true)
    defer { desk.running.cancel() }
    await desk.ship.holdNext(.render)
    desk.review.enter(desk.store, visit: desk.visit)
    await desk.ship.waitUntilHeld(.render)
    await desk.ship.setQueue([desk.next, desk.first])
    await desk.ship.release(.render)
    try await desk.waitForRefreshAction()
    desk.flip()
    #expect(desk.grade(.hard) == nil)
    #expect(await desk.ship.revlog.isEmpty)
    let shown = try #require(await desk.ship.shownAt[desk.next])
    desk.review.refresh()
    try await desk.waitForFace(desk.next)
    desk.flip()
    desk.clock.settle()
    let write = try #require(desk.grade(.hard))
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
    let write = try #require(desk.grade(.again))
    await desk.ship.waitUntilHeld(.receipt)
    #expect(await desk.ship.shownAt[desk.next] != nil, "answer POST rendered the other card")
    // The ship schedules the card again through its review snapshot (`add-review-item`, A:801–810).
    let stacks = await desk.ship.stacks
    let again = try SeerCursor(stacks).field("pubs").field("practice").field("items").field("reviewed").value
    await desk.ship.replaceStacks(try seerReplacing(stacks, ["pubs", "practice", "review-items", "reviewed"], with: again))
    await desk.ship.setQueue([desk.first, desk.next])
    await desk.ship.failNext(.render, with: .http(status: 500, body: ""))
    await desk.ship.release(.receipt)
    await write.value
    try await desk.waitForRefreshAction()
    desk.flip()
    #expect(desk.grade(.again) == nil)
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
    let before = try #require(desk.store.library.value?.item(desk.first))
    await desk.ship.holdNext(.postResponse)
    let write = try #require(desk.grade(.good))
    await desk.ship.waitUntilHeld(.postResponse)
    try await seerUntil { desk.store.library.value?.item(desk.first)?.lastReview != before.lastReview }
    #expect(await desk.store.awaitCurrentSnapshot())
    await desk.ship.failNext(.queue)
    await desk.ship.release(.postResponse)
    await write.value
    try await desk.waitForRefreshAction()
    desk.flip()
    #expect(desk.grade(.good) == nil)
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
    let deck = ["pubs", "practice"]
    let source = try SeerCursor(root).field("pubs").field("practice").field("items").field("new-card").value
    var newItem = try seerReplacing(source, ["content", "front"], with: .string("A newly arrived question"))
    newItem = try seerReplacing(newItem, ["name"], with: .string(name))
    // A new own card is queued through its review snapshot (`add-review-item`, A:801–810).
    var arrived = try seerReplacing(root, deck + ["items", name], with: newItem)
    arrived = try seerReplacing(arrived, deck + ["review-items", name], with: newItem)
    await desk.ship.replaceStacks(arrived)
    await desk.ship.setQueue([card])
    #expect(desk.store.library.value?.item(card) == nil)
    desk.review.enter(desk.store, visit: desk.visit)
    try await desk.waitForFace(card)
    guard case let .card(face, false, _) = desk.review.page else { Issue.record("Expected a resolved front"); return }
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
    #expect(desk.grade(.hard) == nil)
    await desk.ship.failNext(.queue)
    await desk.ship.release(.queue)
    try await desk.waitForRefreshAction()
    #expect(desk.grade(.hard) == nil)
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
    let write = try #require(desk.grade(.hard))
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
    let firstTry = try #require(desk.grade(.easy))
    await firstTry.value
    try await desk.waitForFace(desk.first, revealed: true)
    #expect(await desk.ship.posts.isEmpty)
    #expect(!desk.review.hasPendingIntent)
    #expect(desk.review.message?.contains("not sent") == true)
    let secondTry = try #require(desk.grade(.hard))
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
    let write = try #require(desk.grade(.easy))
    await desk.ship.waitUntilHeld(.receipt)
    #expect(await desk.ship.revlog.count == 1)
    await desk.store.handleReadError(SeerDecodeError(path: "review", reason: "incompatible"))
    desk.review.leave(visit: desk.visit)
    let newVisit = UUID()
    desk.review.enter(desk.store, visit: newVisit)
    #expect(desk.review.hasPendingIntent)
    #expect(desk.review.grade(.good, from: desk.review.page, visit: newVisit) == nil)
    #expect(desk.review.done == 0)
    #expect(handoffs == 0)
    await desk.ship.release(.receipt)
    await write.value
    guard case .unknown = desk.review.page else { Issue.record("Expected unknown after apply"); return }
    desk.review.flip(from: desk.review.page, visit: newVisit)
    #expect(desk.review.grade(.hard, from: desk.review.page, visit: newVisit) == nil)
    #expect(handoffs == 0)
    desk.checkResult(visit: newVisit)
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
    let write = try #require(desk.grade(.easy))
    await desk.ship.waitUntilHeld(.receipt)
    await desk.ship.retire(to: "~2026.11.24..08.00.00")
    await desk.ship.release(.receipt)
    await write.value
    guard case let .unknown(_, receipt) = desk.review.page else { Issue.record("Retirement did not preserve uncertainty"); return }
    #expect(receipt?.isExpired == true)
    #expect(desk.grade(.easy) == nil)
    desk.reviewAfterExpiry()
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
    let before = try #require(desk.store.library.value?.item(desk.first))
    await desk.ship.holdNext(.receipt)
    let write = try #require(desk.grade(.again))
    await desk.ship.waitUntilHeld(.receipt)
    try await seerUntil { desk.store.library.value?.item(desk.first)?.lastReview != before.lastReview }
    #expect(await desk.store.awaitCurrentSnapshot())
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
    let grade = try #require(desk.grade(.hard))
    await grade.value
    guard case let .unknown(submission, receipt?) = desk.review.page else {
        Issue.record("Two dropped attempts should leave a recoverable missing answer"); return
    }
    #expect(submission.envelope.canReplay(after: receipt))
    #expect(desk.grade(.easy) == nil)
    #expect(await desk.ship.revlog.isEmpty)

    await desk.ship.holdNext(.receipt)
    let retry = try #require(desk.resend())
    await desk.ship.waitUntilHeld(.receipt)
    await desk.ship.setQueue([desk.next, desk.first])
    #expect(await desk.store.refreshQueue())
    await desk.ship.release(.receipt)
    await retry.value
    #expect(await desk.ship.posts.count == 2, "The head changed while the receipt lookup was held")
    #expect(await desk.ship.revlog.isEmpty)
    await desk.ship.setQueue([desk.first, desk.next])
    #expect(desk.review.canLeaveUnconfirmed, "the page offers Leave unconfirmed, not Resend, once the changed head was published")
    #expect(desk.resend() == nil)
    #expect(await desk.ship.posts.count == 2)
    #expect(await desk.store.refreshQueue())
    #expect(!desk.review.canLeaveUnconfirmed && desk.review.canResend)
    let recovered = try #require(desk.resend())
    await recovered.value
    try await desk.waitForFace(desk.next)
    let posts = await desk.ship.posts
    #expect(posts.count == 3)
    #expect(posts.allSatisfy { $0.form["operation-id"] == submission.envelope.operation.rawValue && $0 == posts.first })
    #expect(await desk.ship.revlog.map(\.grade) == [.hard])
    #expect(desk.review.done == 1)
}

/// Only the review page's render stamps its head as shown (A:1727–1745); validation reads the library, which stamps
/// nothing (A:1058–1060). A grade whose visit ended while it was pending, with another card at the head by then,
/// sends nothing and leaves that card unstamped, even when an order read that raced the change still shows the
/// graded card first. That card's stamp, and so its answer's shown time, is its first real presentation.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerAdmissionCheckStampsNoCard() async throws {
    let desk = try await ReviewDesk(twoCards: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    #expect(await desk.ship.shownAt[desk.next] == nil)
    await desk.ship.holdNext(.epoch)
    let write = try #require(desk.grade(.good))
    await desk.ship.waitUntilHeld(.epoch)
    desk.review.leave(visit: desk.visit)
    await desk.ship.setQueue([desk.next, desk.first])
    await desk.ship.setQueueResponse(SeerTestShip.encode([desk.first, desk.next]))
    let renders = await desk.ship.reads.filter { $0 == "/apps/seer/review" }.count
    await desk.ship.release(.epoch)
    await write.value
    await desk.ship.setQueueResponse(nil)
    #expect(await desk.ship.reads.filter { $0 == "/apps/seer/review" }.count == renders, "validation renders nothing")
    #expect(await desk.ship.shownAt[desk.next] == nil)
    #expect(await desk.ship.posts.isEmpty)
    #expect(await desk.ship.unsentForms == 0)
    #expect(desk.review.message == "The card changed. No answer was sent.")
    desk.review.enter(desk.store, visit: desk.visit)
    try await desk.waitForFace(desk.next)
    #expect(await desk.ship.reads.filter { $0 == "/apps/seer/review" }.count == renders + 1)
    let stamped = try #require(await desk.ship.shownAt[desk.next], "the presentation's render stamps the card")
    desk.flip()
    desk.clock.settle()
    try await seerUntil { desk.review.canGrade }
    let again = try #require(desk.grade(.hard))
    await again.value
    let log = await desk.ship.revlog
    #expect(log.map(\.card) == [desk.next])
    #expect(log.map(\.shownAt) == [stamped])
}

/// A replay check that finds another card at the head stamps nothing and keeps the answer pending: the page keeps
/// the original submission until its result, so a delayed first delivery that commits later is still confirmed.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerReplayCheckFindingAnotherCardKeepsTheAnswerPending() async throws {
    let desk = try await ReviewDesk(twoCards: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let renders = await desk.ship.reads.filter { $0 == "/apps/seer/review" }.count
    await desk.ship.drop(.delayed)
    await desk.ship.holdNext(.receipt)
    let write = try #require(desk.grade(.hard))
    await desk.ship.waitUntilHeld(.receipt)
    await desk.ship.setQueue([desk.next, desk.first])
    await desk.ship.release(.receipt)
    await write.value
    guard case let .unknown(submission, receipt?) = desk.review.page else {
        Issue.record("Expected the original answer, unconfirmed: \(desk.review.page)"); return
    }
    #expect(submission.face.key == desk.first)
    #expect(submission.envelope.canReplay(after: receipt))
    #expect(desk.review.hasPendingIntent)
    #expect(desk.review.canLeaveUnconfirmed)
    #expect(desk.review.message == "The card changed. Check the original result.")
    #expect(await desk.ship.reads.filter { $0 == "/apps/seer/review" }.count == renders)
    #expect(await desk.ship.shownAt[desk.next] == nil)
    #expect(await desk.ship.posts.count == 1, "only the delayed original")
    #expect(await desk.ship.revlog.isEmpty)
    await desk.ship.deliverDelayedPost()
    desk.checkResult()
    try await seerUntil { desk.review.done == 1 && !desk.review.hasPendingIntent }
    let posts = await desk.ship.posts
    #expect(posts.count == 1)
    #expect(posts.allSatisfy { $0.body == submission.envelope.body })
    #expect(await desk.ship.revlog.map(\.card) == [desk.first])
}

/// The watch lost while a replay's check reads the library: nothing is sent again and no render runs, so a card
/// the ship put at the head meanwhile stays unstamped. The answer stays pending.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerReplayCheckThatLosesTheWatchStampsNoCard() async throws {
    let desk = try await ReviewDesk(twoCards: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let renders = await desk.ship.reads.filter { $0 == "/apps/seer/review" }.count
    await desk.ship.drop(.delayed)
    await desk.ship.holdNext(.receipt)
    let write = try #require(desk.grade(.hard))
    await desk.ship.waitUntilHeld(.receipt)
    await desk.ship.holdNext(.library)
    await desk.ship.release(.receipt)
    // The check's read has taken its snapshot: the graded card is still at its head.
    await desk.ship.waitUntilHeld(.library)
    await desk.ship.setQueue([desk.next, desk.first])
    await desk.ship.interruptPrimary()
    try await seerUntil { desk.store.primaryFeed == .connecting }
    await desk.ship.release(.library)
    await write.value
    guard case let .unknown(submission, _) = desk.review.page else {
        Issue.record("Expected the original answer, unconfirmed: \(desk.review.page)"); return
    }
    #expect(submission.face.key == desk.first)
    #expect(desk.review.message == "Live updates were interrupted, so the answer was not sent again.")
    #expect(await desk.ship.reads.filter { $0 == "/apps/seer/review" }.count == renders)
    #expect(await desk.ship.shownAt[desk.next] == nil)
    #expect(await desk.ship.posts.count == 1, "only the delayed original")
}

/// On a ship that checks answers, another card reaching the head after the lookup that finds the original missing
/// never takes the page from the pending answer, and never gets that answer graded: the replay resends the original
/// bytes, citing the revision the learner saw, and the ship refuses them as a moved head, recording nothing. The
/// delayed original then meets that stored result instead of being judged again, so nothing is logged or counted.
/// Only that result takes the page from the answer: the review says the card changed and shows the current one.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerHeadChangeAfterTheReplayCheckKeepsTheAnswerUntilItsResult() async throws {
    let desk = try await ReviewDesk(twoCards: true, checksAnswers: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let presented = try #require(await desk.ship.headRevision)
    await desk.ship.drop(.delayed)
    await desk.ship.holdNext(.receipt)
    let write = try #require(desk.grade(.hard))
    await desk.ship.waitUntilHeld(.receipt)
    guard case let .saving(submission) = desk.review.page else {
        Issue.record("Expected the answer in flight: \(desk.review.page)"); return
    }
    // The lookup is in flight: the ship puts the other card at the head, with no fact.
    await desk.ship.setQueue([desk.next, desk.first])
    await desk.ship.release(.receipt)
    await write.value
    #expect(desk.store.primaryFeed == .watched)
    let posts = await desk.ship.posts
    #expect(posts.count == 2, "the delayed original and one replay")
    #expect(posts.allSatisfy { $0.body == submission.envelope.body })
    #expect(posts.allSatisfy { $0.route == "conditional-answer" }, "a replay goes to the route of the first send")
    #expect(posts.allSatisfy { $0.form["head-revision"] == presented })
    let operation = submission.envelope.operation.rawValue
    #expect(await desk.ship.storedReceipt(operation) == ["conflict", "review-head-moved", "none"])
    #expect(desk.review.message == SeerReviewSession.cardChanged)
    try await desk.waitForFace(desk.next)
    #expect(!desk.review.hasPendingIntent)
    #expect(desk.review.done == 0)
    #expect(await desk.ship.revlog.isEmpty)
    await desk.ship.deliverDelayedPost()
    #expect(await desk.ship.revlog.isEmpty, "the delayed original meets the stored refusal")
    #expect(await desk.ship.storedReceipt(operation) == ["conflict", "review-head-moved", "none"])
    #expect(await desk.ship.posts.count == 2)
    #expect(desk.review.done == 0)
}

/// An older ship grades whatever card a form names: the stale grade that a ship that checks answers refuses (above)
/// still lands there, as before this desk change. What this pins is the client's side: another card reaching the
/// head after a replay's check read, with the watch live and that card cached with the text a render would show,
/// never takes the page from the pending answer; the replay goes out with the original envelope and its result is
/// received, so the answer counts once even when the delayed original also arrives.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerOlderShipHeadChangeAfterTheReplayCheckKeepsTheAnswerUntilItsResult() async throws {
    let desk = try await ReviewDesk(twoCards: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let cached = try #require(desk.store.library.value.flatMap { $0.item(desk.next) })
    await desk.ship.drop(.delayed)
    await desk.ship.holdNext(.receipt)
    let write = try #require(desk.grade(.hard))
    await desk.ship.waitUntilHeld(.receipt)
    guard case let .saving(submission) = desk.review.page else {
        Issue.record("Expected the answer in flight: \(desk.review.page)"); return
    }
    await desk.ship.holdNext(.library)
    await desk.ship.release(.receipt)
    // The check's read has taken its snapshot: the graded card is still at its head.
    await desk.ship.waitUntilHeld(.library)
    await desk.ship.setQueue([desk.next, desk.first])
    await desk.ship.release(.library)
    await write.value
    #expect(desk.store.primaryFeed == .watched)
    #expect(desk.store.library.value?.item(desk.next) == cached, "the new head is cached with the text the ship shows")
    if case let .card(face, _, _) = desk.review.page, face.key == desk.next {
        #expect(desk.review.hasPendingIntent || desk.review.done > 0, "the next card replaced the unresolved answer")
    }
    #expect(desk.review.done == 1)
    let posts = await desk.ship.posts
    #expect(posts.count == 2, "the delayed original and one replay")
    #expect(posts.allSatisfy { $0.body == submission.envelope.body })
    await desk.ship.deliverDelayedPost()
    #expect(await desk.ship.revlog.map(\.card) == [desk.first])
    #expect(await desk.ship.posts.count == 2)
    #expect(desk.review.done == 1)
}

/// The store hears of an interruption only when its event is consumed, so its `.watched` is no fence: the form names
/// the primary watch, and the session refuses it unsent once it knows that watch is not live.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerGradeSendsNothingWhileTheSessionKnowsThePrimaryWatchIsDown() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let lookups = await desk.ship.reads.filter { $0 == "/apps/seer/operation-result" }.count
    await desk.ship.interruptPrimaryUnheard()
    let write = try #require(desk.grade(.good))
    await write.value
    #expect(desk.store.primaryFeed == .watched, "the store has not heard of the interruption")
    #expect(await desk.ship.posts.isEmpty)
    #expect(await desk.ship.unsentForms == 1)
    #expect(await desk.ship.reads.filter { $0 == "/apps/seer/operation-result" }.count == lookups)
    #expect(!desk.review.hasPendingIntent)
    #expect(desk.review.message == "Answer not sent.")
    // Ordinary reads still work: the card is rendered again with its back open.
    try await desk.waitForFace(desk.first, revealed: true)
    await desk.ship.restorePrimaryUnheard()
    try await seerUntil { desk.review.canGrade }
    let again = try #require(desk.grade(.good))
    await again.value
    #expect(await desk.ship.posts.count == 1)
    #expect(await desk.ship.unsentForms == 1)
    #expect(await desk.ship.revlog.map(\.grade) == [.good])
    #expect(desk.review.done == 1)
}

/// Back changes the route before the outgoing review screen disappears. A Hard callback that screen retains has
/// no authority from that turn on; the page stays until the screen's `leave`, unless a newer visit entered first.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerBackRetiresTheVisitBeforeItsScreenDisappears() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let presented = desk.review.page
    desk.review.leaveRoute()
    #expect(desk.review.page == presented, "nothing changes while the screen animates out")
    #expect(desk.review.grade(.hard, from: presented, visit: desk.visit) == nil)
    #expect(desk.review.page == presented)
    desk.review.leave(visit: desk.visit)
    #expect(desk.review.page == .loading)
    #expect(desk.review.message == nil)
    #expect(await desk.ship.posts.isEmpty)
    #expect(await desk.ship.reads.filter { $0 == "/~/scry/seer/agent-context.json" }.isEmpty)

    let retired = UUID()
    desk.review.enter(desk.store, visit: retired)
    try await desk.waitForFace(desk.first)
    desk.review.leaveRoute()
    let current = UUID()
    desk.review.enter(desk.store, visit: current)
    try await desk.waitForFace(desk.first)
    let shown = desk.review.page
    desk.review.leave(visit: retired)
    #expect(desk.review.page == shown, "a retired visit's late leave cannot reset a newer visit's page")
    #expect(desk.review.visit == current)
}

/// A retained Resend callback after Back has no authority either: the missing answer is not sent again.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerBackRetiresAResendBeforeItsScreenDisappears() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.drop(.beforeShip, .beforeShip)
    let write = try #require(desk.grade(.hard))
    await write.value
    guard case let .unknown(submission, receipt?) = desk.review.page else {
        Issue.record("Expected a missing answer that can be resent: \(desk.review.page)"); return
    }
    #expect(desk.review.canResend && !desk.review.canLeaveUnconfirmed)
    let presented = desk.review.page
    let posts = await desk.ship.posts.count
    desk.review.leaveRoute()
    #expect(desk.review.resendMissingGrade(from: presented, visit: desk.visit) == nil)
    #expect(desk.review.page == .unknown(submission, receipt))
    desk.review.leave(visit: desk.visit)
    #expect(desk.review.page == .unknown(submission, receipt), "the pending answer stays")
    #expect(await desk.ship.posts.count == posts)
    #expect(await desk.ship.revlog.isEmpty)
}

/// A grade admitted before Back keeps its one form and its result.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerGradeAdmittedBeforeBackStillCompletes() async throws {
    let desk = try await ReviewDesk(twoCards: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.holdNext(.epoch)
    let write = try #require(desk.grade(.good))
    await desk.ship.waitUntilHeld(.epoch)
    desk.review.leaveRoute()
    await desk.ship.release(.epoch)
    await write.value
    desk.review.leave(visit: desk.visit)
    #expect(await desk.ship.posts.count == 1)
    #expect(await desk.ship.revlog.map(\.card) == [desk.first])
    #expect(desk.review.done == 1)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerEveryGradeRequiresASettledRevealOfThePresentedFace() async throws {
    let desk = try await ReviewDesk(twoCards: true)
    defer { desk.running.cancel() }
    desk.review.enter(desk.store, visit: desk.visit)
    try await desk.waitForFace(desk.first)
    let front = desk.review.page
    desk.flip()
    for grade in SeerGrade.allCases { #expect(desk.grade(grade) == nil) }
    desk.clock.now += .milliseconds(399)
    #expect(desk.grade(.hard) == nil)
    #expect(await desk.ship.posts.isEmpty)
    desk.clock.now += .milliseconds(1)
    #expect(desk.review.grade(.hard, from: front, visit: desk.visit) == nil)
    let back = desk.review.page
    let write = try #require(desk.grade(.hard))
    await write.value
    try await desk.waitForFace(desk.next)
    desk.flip()
    #expect(desk.grade(.good) == nil, "Each repair or new face needs its own deliberate reveal")
    desk.clock.settle()
    #expect(desk.review.grade(.good, from: back, visit: desk.visit) == nil)
    #expect(await desk.ship.revlog.map(\.grade) == [.hard])
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerLateDisappearanceAndCallbacksCannotActOnANewerVisit() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let visit = UUID()
    await desk.ship.holdNext(.queue)
    desk.review.enter(desk.store, visit: visit)
    await desk.ship.waitUntilHeld(.queue)
    desk.review.leave(visit: desk.visit)
    await desk.ship.release(.queue)
    try await desk.waitForFace(desk.first)
    let front = desk.review.page
    desk.review.flip(from: front, visit: desk.visit)
    #expect(desk.review.page == front)
    desk.review.flip(from: front, visit: visit)
    desk.clock.settle()
    #expect(desk.grade(.easy) == nil, "A popped screen cannot grade the new visit's face")
    let write = try #require(desk.review.grade(.again, from: desk.review.page, visit: visit))
    await write.value
    #expect(await desk.ship.revlog.map(\.grade) == [.again])
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true]) @MainActor
func seerTallySurvivesPopBeforeOrAfterConfirmation(_ popDuringWrite: Bool) async throws {
    let desk = try await ReviewDesk(twoCards: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.holdNext(.receipt)
    let write = try #require(desk.grade(.hard))
    await desk.ship.waitUntilHeld(.receipt)
    if popDuringWrite { desk.review.leave(visit: desk.visit) }
    await desk.ship.release(.receipt)
    await write.value
    if !popDuringWrite {
        try await desk.waitForFace(desk.next)
        desk.review.leave(visit: desk.visit)
    }
    desk.review.enter(desk.store, visit: UUID())
    try await desk.waitForFace(desk.next)
    #expect(desk.review.tally == "1 down · 1 to go")
    #expect(desk.review.progress == 0.5)
    #expect(await desk.ship.posts.count == 1)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerHarmlessFactKeepsTheRevealedFaceAndSuspendsGradingUntilOrdered() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let before = desk.review.page
    let renders = await desk.ship.stamps
    let fullReads = await desk.ship.reads.filter { $0 == "/seer/stacks.json" }.count
    let changed = try seerReplacing(await desk.ship.stacks, ["pubs", "practice", "items", "new-card", "content", "back"], with: .string("Edited another answer"))
    let stack = try SeerCursor(changed).field("pubs").field("practice").value
    await desk.ship.replaceStacks(changed)
    await desk.ship.holdNext(.queue)
    await desk.ship.emitPrimary(.object(["update-stack": .object(["~zod": .object(["practice": stack])])]))
    await desk.ship.waitUntilHeld(.queue)
    #expect(desk.review.page == before)
    #expect(!desk.review.canGrade)
    #expect(desk.grade(.good) == nil)
    await desk.ship.release(.queue)
    try await seerUntil { desk.review.canGrade }
    #expect(desk.review.page == before)
    #expect(await desk.ship.stamps == renders)
    #expect(desk.store.library.value?.item(desk.next)?.content.back == "Edited another answer")
    let write = try #require(desk.grade(.hard))
    await write.value
    try await seerUntil { desk.review.page == .empty }
    #expect(await desk.ship.reads.filter { $0 == "/seer/stacks.json" }.count == fullReads + 1, "only the grade's own check")
    #expect(await desk.ship.posts.count == 1)
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true]) @MainActor
func seerPreparationJoinsPendingOrderAndOnlyDispatchesAfterSuccess(_ fail: Bool) async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.holdNext(.epoch)
    let write = try #require(desk.grade(.good))
    await desk.ship.waitUntilHeld(.epoch)
    await desk.ship.holdNext(.queue)
    await desk.ship.emitPrimary()
    await desk.ship.waitUntilHeld(.queue)
    await desk.ship.release(.epoch)
    if fail { await desk.ship.failNext(.queue) }
    #expect(await desk.ship.posts.isEmpty)
    await desk.ship.release(.queue)
    await write.value
    #expect(await desk.ship.revlog.map(\.grade) == (fail ? [] : [.good]))
    #expect(desk.review.done == (fail ? 0 : 1))
    if fail { try await desk.waitForFace(desk.first) }
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerPreparationCannotReuseAProofAfterTheFaceChangesAwayAndBack() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.holdNext(.epoch)
    let write = try #require(desk.grade(.easy))
    await desk.ship.waitUntilHeld(.epoch)
    let old = await desk.ship.stacks
    let changed = try seerReplacing(old, ["pubs", "practice", "items", "reviewed", "content", "back"], with: .string("Different answer"))
    await desk.ship.replaceStacks(changed)
    #expect(await desk.store.refreshLibrary())
    await desk.ship.replaceStacks(old)
    #expect(await desk.store.refreshLibrary())
    await desk.ship.release(.epoch)
    await write.value
    try await desk.waitForFace(desk.first)
    #expect(await desk.ship.posts.isEmpty)
    #expect(desk.review.done == 0)
    #expect(desk.grade(.easy) == nil)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerDanglingRenderShowsMissingWithoutHandingOffToWeb() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    let dangling = SeerReviewDocument.render(remaining: 1, card: nil, our: "~zod", epoch: await desk.ship.epoch, stacks: 1, followed: 0)
    await desk.ship.nextRender(status: 200, html: dangling)
    desk.review.enter(desk.store, visit: desk.visit)
    try await seerUntil { desk.review.page == .missing }
    #expect(desk.grade(.good) == nil)
    #expect(await desk.ship.posts.isEmpty)
    desk.review.refresh()
    try await desk.waitForFace(desk.first)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerReceiptLimitReleasesTheUnappliedGradeWithoutCountingOrReplay() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.fillReceiptBudget()
    let write = try #require(desk.grade(.good))
    await write.value
    guard case let .receiptLimit(receipt) = desk.review.page else { Issue.record("Expected definitive not saved"); return }
    #expect(receipt.outcome == SeerReceipt.problem("receipt-limit"))
    #expect(!desk.review.hasPendingIntent)
    #expect(desk.review.done == 0)
    #expect(desk.resend() == nil)
    desk.checkResult()
    #expect(await desk.ship.posts.count == 1)
    #expect(await desk.ship.revlog.isEmpty)
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true]) @MainActor
func seerChangedFaceMissCanBeLeftWithoutCountingOrPosting(_ onlyTextChanged: Bool) async throws {
    let desk = try await ReviewDesk(twoCards: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.drop(.htmlWithoutReceipt)
    let write = try #require(desk.grade(.easy))
    await write.value
    #expect(!desk.review.canLeaveUnconfirmed)
    if onlyTextChanged {
        // No fact reaches the app: the card under the same key has other text on the ship.
        let back = ["pubs", "practice", "items", "reviewed", "content", "back"]
        await desk.ship.replaceStacks(try seerReplacing(await desk.ship.stacks, back, with: .string("Edited elsewhere")))
        let attempt = try #require(desk.resend())
        await attempt.value
    } else {
        await desk.ship.setQueue([desk.next, desk.first])
        await desk.ship.emitPrimary()
    }
    try await seerUntil { desk.review.canLeaveUnconfirmed }
    desk.leaveUnconfirmed()
    try await desk.waitForFace(onlyTextChanged ? desk.first : desk.next)
    #expect(desk.review.message?.contains("may still be recorded") == true)
    #expect(!desk.review.hasPendingIntent)
    #expect(desk.review.done == 0)
    #expect(await desk.ship.posts.count == 1)
    #expect(await desk.ship.revlog.isEmpty)
}

@MainActor
private final class RetryDelay {
    var delays: [Duration] = []
    private var waiting: CheckedContinuation<Void, Never>?

    func pause(_ duration: Duration) async {
        delays.append(duration)
        await withCheckedContinuation { waiting = $0 }
    }

    func advance() {
        waiting?.resume()
        waiting = nil
    }
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true]) @MainActor
func seerTransientLookupsBackOffAndNeverPostAgain(_ stayUnavailable: Bool) async throws {
    let timer = RetryDelay()
    let desk = try await ReviewDesk(pause: { await timer.pause($0) })
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.failNext(.receipt)
    let write = try #require(desk.grade(.easy))
    for step in 1...(stayUnavailable ? 3 : 1) {
        try await seerUntil { timer.delays.count == step }
        #expect(await desk.ship.reads.filter { $0 == "/apps/seer/operation-result" }.count == step)
        if stayUnavailable { await desk.ship.failNext(.receipt, with: .http(status: 503, body: "")) }
        timer.advance()
    }
    await write.value
    if stayUnavailable {
        #expect(timer.delays == [.milliseconds(250), .milliseconds(500), .seconds(1)])
        guard case .unknown(_, nil) = desk.review.page else { Issue.record("Bounded lookup recovery must return control"); return }
        #expect(desk.review.done == 0)
        desk.checkResult()
        try await seerUntil { desk.review.done == 1 }
    } else {
        #expect(desk.review.done == 1)
        #expect(timer.delays == [.milliseconds(250)])
    }
    #expect(await desk.ship.posts.count == 1)
    #expect(await desk.ship.revlog.map(\.grade) == [.easy])
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerLeavingDuringLookupBackoffCancelsEvenAcrossRapidReentry() async throws {
    let timer = RetryDelay()
    let desk = try await ReviewDesk(pause: { await timer.pause($0) })
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.failNext(.receipt)
    let write = try #require(desk.grade(.hard))
    try await seerUntil { timer.delays.count == 1 }
    desk.review.leave(visit: desk.visit)
    let later = UUID()
    desk.review.enter(desk.store, visit: later)
    timer.advance()
    await write.value
    guard case .unknown(_, nil) = desk.review.page else { Issue.record("Expected the original intent"); return }
    #expect(await desk.ship.reads.filter { $0 == "/apps/seer/operation-result" }.count == 1)
    #expect(desk.review.done == 0)
    desk.checkResult(visit: later)
    try await seerUntil { desk.review.done == 1 }
    #expect(await desk.ship.posts.count == 1)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerMissFoundDuringBackoffNeverAutomaticallyReplaysThePost() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.drop(.beforeShip)
    await desk.ship.failNext(.receipt)
    let write = try #require(desk.grade(.again))
    await write.value
    guard case let .unknown(submission, receipt?) = desk.review.page else { Issue.record("Expected matched miss"); return }
    #expect(submission.envelope.canReplay(after: receipt))
    #expect(await desk.ship.reads.filter { $0 == "/apps/seer/operation-result" }.count == 2)
    #expect(await desk.ship.posts.count == 1)
    #expect(await desk.ship.revlog.isEmpty)
    #expect(desk.review.done == 0)
}

/// Facts that take the proved card out of review and put it back, or rename its stack and rename it
/// back, can coalesce into one ordered read whose snapshot equals the original. The client saw the
/// change, so the old render cannot authorize the held grade.
@Test(.timeLimit(.minutes(1)), arguments: [false, true]) @MainActor
func seerCoalescedFactsCannotRestoreAnInvalidatedProof(_ rename: Bool) async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let renders = await desk.ship.stamps
    let original = try SeerCursor(await desk.ship.stacks).field("pubs").field("practice").value
    let away: JSONValue
    let back: JSONValue
    if rename {
        let renamed = try seerReplacing(original, ["info", "title"], with: .string("Renamed"))
        away = .object(["update-stack": .object(["~zod": .object(["practice": renamed])])])
        back = .object(["update-stack": .object(["~zod": .object(["practice": original])])])
    } else {
        away = .object(["update-review": SeerTestShip.encode([])])
        back = .object(["update-review": SeerTestShip.encode([desk.first])])
    }
    await desk.ship.holdNext(.epoch)
    let write = try #require(desk.grade(.good))
    await desk.ship.waitUntilHeld(.epoch)
    await desk.ship.holdNext(.queue)
    await desk.ship.emitPrimary(away)
    await desk.ship.waitUntilHeld(.queue)
    let handled = desk.review.snapshotRevision
    await desk.ship.emitPrimary(back)
    // The store consumes the second fact while the first fact's ordered read is held.
    try await seerUntil { desk.review.snapshotRevision == handled + 1 }
    await desk.ship.release(.queue)
    #expect(await desk.store.awaitCurrentSnapshot())
    #expect(desk.store.library.value?.queue == [desk.first])
    #expect(desk.store.library.value?.own[try StackName("practice")]?.title == "Practice")
    await desk.ship.release(.epoch)
    await write.value
    #expect(await desk.ship.posts.isEmpty)
    #expect(await desk.ship.revlog.isEmpty)
    #expect(desk.review.done == 0)
    try await desk.waitForFace(desk.first)
    #expect(await desk.ship.stamps > renders, "the card needs a new render")
    #expect(desk.grade(.good) == nil, "and a new reveal")
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerRevealedCardThatLeftAndReturnedToReviewNeedsANewRender() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let renders = await desk.ship.stamps
    await desk.ship.holdNext(.queue)
    await desk.ship.emitPrimary(.object(["update-review": SeerTestShip.encode([])]))
    await desk.ship.waitUntilHeld(.queue)
    let handled = desk.review.snapshotRevision
    await desk.ship.emitPrimary(.object(["update-review": SeerTestShip.encode([desk.first])]))
    try await seerUntil { desk.review.snapshotRevision == handled + 1 }
    await desk.ship.release(.queue)
    try await desk.waitForFace(desk.first)
    #expect(await desk.ship.stamps == renders + 1)
    #expect(desk.grade(.good) == nil)
    desk.flip()
    desk.clock.settle()
    try await seerUntil { desk.review.canGrade }
    let write = try #require(desk.grade(.good))
    await write.value
    #expect(await desk.ship.revlog.map(\.grade) == [.good])
}

/// After the primary watch ends, a change to the shown card can go unseen. Grading stops until a
/// reconnect and a new render, even though the cached snapshot still matches the render.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerLostPrimaryWatchStopsGradingUntilReconnectAndANewRender() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let presented = desk.review.page
    await desk.ship.finishFeed("/seer-primary")
    try await seerUntil { desk.store.primaryFeed == .stopped }
    #expect(desk.review.page == .unavailable(SeerReviewSession.stopped))
    #expect(desk.review.grade(.good, from: presented, visit: desk.visit) == nil)
    // Answered on another device while the watch was down: no fact reaches this client.
    await desk.ship.replaceStacks(try seerReplacing(await desk.ship.stacks, ["pubs", "practice", "items", "reviewed", "learn", "box"], with: .string("5")))
    let renders = await desk.ship.stamps
    desk.review.refresh()
    #expect(desk.store.primaryFeed == .connecting)
    let store = desk.store
    let restarted = Task { await store.run() }
    defer { restarted.cancel() }
    try await seerUntil { desk.store.primaryFeed == .watched && desk.face()?.item.learn.box == 5 }
    try await desk.waitForFace(desk.first)
    #expect(await desk.ship.stamps > renders)
    #expect(await desk.ship.posts.isEmpty)
    desk.flip()
    desk.clock.settle()
    try await seerUntil { desk.review.canGrade }
    let write = try #require(desk.grade(.hard))
    await write.value
    #expect(await desk.ship.posts.count == 1)
}

/// Facts sent while a kicked watch is replaced are missing: the replacement's read needs a new
/// render before the card grades again, even when nothing changed.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerPrimaryGapNeedsANewRenderEvenWhenTheSnapshotStillMatches() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let presented = desk.review.page
    let renders = await desk.ship.stamps
    await desk.ship.holdNext(.primaryWatch)
    await desk.ship.finishFeed("/seer-primary", with: .kick(id: 2))
    await desk.ship.waitUntilHeld(.primaryWatch)
    #expect(desk.store.primaryFeed == .connecting)
    #expect(desk.review.grade(.good, from: presented, visit: desk.visit) == nil)
    await desk.ship.release(.primaryWatch)
    try await seerUntil { desk.store.primaryFeed == .watched }
    try await desk.waitForFace(desk.first)
    #expect(await desk.ship.stamps > renders)
    #expect(desk.review.grade(.good, from: presented, visit: desk.visit) == nil)
    #expect(await desk.ship.posts.isEmpty)
}

/// The session can replace a reaped channel and rebind the watch without a kick. Facts sent in
/// between are lost, so the rebind's acknowledgement needs a full read and a new render.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerReboundPrimaryWatchNeedsAFullReadAndANewRender() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let presented = desk.review.page
    let renders = await desk.ship.stamps
    let fullReads = await desk.ship.stacksRequestCount
    // Answered on another device while the channel was replaced: its facts never arrive.
    await desk.ship.replaceStacks(try seerReplacing(await desk.ship.stacks, ["pubs", "practice", "items", "reviewed", "learn", "box"], with: .string("5")))
    await desk.ship.rebindPrimary()
    try await seerUntil { desk.face()?.item.learn.box == 5 }
    try await desk.waitForFace(desk.first)
    #expect(await desk.ship.stacksRequestCount == fullReads + 1)
    #expect(await desk.ship.stamps > renders)
    #expect(desk.review.grade(.good, from: presented, visit: desk.visit) == nil)
    #expect(await desk.ship.posts.isEmpty)
}

/// A followed card changes on its owner's ship without any local fact (A:5354–5364): its face is
/// read fresh when presented and again before an answer is sent.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerFollowedCardIsReadFreshWhenPresentedAndBeforeSending() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    let followed = try seerCard("~nec", "remote", "reviewed")
    let path = ["subs", "nec", "remote", "items", "reviewed"]
    let item = try SeerCursor(await desk.ship.stacks).field("subs").field("nec").field("remote").field("items").field("reviewed").value
    func answer(_ back: String) async throws {
        let edited = try seerReplacing(item, ["content", "back"], with: .string(back))
        await desk.ship.replaceStacks(try seerReplacing(await desk.ship.stacks, path, with: edited))
    }
    try await answer("Cached answer")
    #expect(await desk.store.refreshLibrary())
    #expect(desk.store.library.value?.item(followed)?.content.back == "Cached answer")
    try await answer("Edited before review")
    await desk.ship.setQueue([followed])
    desk.review.enter(desk.store, visit: desk.visit)
    try await desk.waitForFace(followed)
    #expect(desk.face()?.item.content.back == "Edited before review")
    desk.flip()
    desk.clock.settle()
    try await seerUntil { desk.review.canGrade }
    await desk.ship.holdNext(.epoch)
    let write = try #require(desk.grade(.good))
    await desk.ship.waitUntilHeld(.epoch)
    try await answer("Edited while grading")
    await desk.ship.release(.epoch)
    await write.value
    #expect(await desk.ship.posts.isEmpty)
    #expect(desk.review.message == "The card changed. No answer was sent.")
    try await desk.waitForFace(followed)
    #expect(desk.face()?.item.content.back == "Edited while grading")
}

/// A recovery button from a page the learner left acts on nothing, even when the same pending
/// receipt is shown again; the store keeps that receipt for the current visit.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerRecoveryActionsFromAnEarlierVisitDoNothing() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.drop(.beforeShip, .beforeShip)
    let write = try #require(desk.grade(.hard))
    await write.value
    guard case .unknown(_, _?) = desk.review.page else { Issue.record("Expected a resendable miss"); return }
    let shown = desk.review.page
    let posts = await desk.ship.posts.count
    let lookups = await desk.ship.reads.filter { $0 == "/apps/seer/operation-result" }.count
    desk.review.leave(visit: desk.visit)
    let later = UUID()
    desk.review.enter(desk.store, visit: later)
    #expect(desk.review.page == shown)
    #expect(desk.review.resendMissingGrade(from: shown, visit: desk.visit) == nil)
    desk.review.checkResult(from: shown, visit: desk.visit)
    desk.review.leaveUnconfirmed(from: shown, visit: desk.visit)
    #expect(desk.review.page == shown)
    #expect(await desk.ship.posts.count == posts)
    #expect(await desk.ship.reads.filter { $0 == "/apps/seer/operation-result" }.count == lookups)
    let resend = try #require(desk.review.resendMissingGrade(from: shown, visit: later))
    await resend.value
    #expect(await desk.ship.revlog.map(\.grade) == [.hard])
}

/// Leaving a changed miss when no card follows keeps its status, uncounted and unsent.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerLeavingAnUnconfirmedLastCardKeepsItsStatusOnTheEmptyPage() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.drop(.htmlWithoutReceipt)
    let write = try #require(desk.grade(.easy))
    await write.value
    await desk.ship.setQueue([])
    await desk.ship.emitPrimary()
    try await seerUntil { desk.review.canLeaveUnconfirmed }
    desk.leaveUnconfirmed()
    try await seerUntil { desk.review.page == .empty }
    #expect(desk.review.message == "The original answer may still be recorded. It was not counted here.")
    #expect(desk.review.done == 0)
    #expect(desk.resend() == nil)
    #expect(await desk.ship.posts.count == 1)
    #expect(await desk.ship.revlog.isEmpty)
}

@MainActor
private final class SettleGate {
    private var waiting: CheckedContinuation<Void, Never>?
    var pending: Bool { waiting != nil }

    func pause(_ duration: Duration) async { await withCheckedContinuation { waiting = $0 } }

    func open() {
        waiting?.resume()
        waiting = nil
    }
}

/// Every grade control reads `canGrade`. It turns true only once a grade is accepted, and the
/// first grade after that is accepted exactly once.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerGradeControlsAdvertiseOnlyAnAcceptedGrade() async throws {
    let gate = SettleGate()
    let desk = try await ReviewDesk(twoCards: true, settle: { await gate.pause($0) })
    defer { desk.running.cancel() }
    desk.review.enter(desk.store, visit: desk.visit)
    try await desk.waitForFace(desk.first)
    desk.flip()
    try await seerUntil { gate.pending }
    #expect(!desk.review.canGrade)
    #expect(desk.grade(.good) == nil)
    desk.clock.settle()
    gate.open()
    try await seerUntil { desk.review.canGrade }
    let write = try #require(desk.grade(.good))
    #expect(desk.grade(.good) == nil)
    await write.value
    try await desk.waitForFace(desk.next)
    #expect(await desk.ship.revlog.map(\.grade) == [.good])
}

/// Check result only reads the receipt: the page says so, and nothing is sent.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerCheckingAResultSendsNothingAndSaysSo() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.drop(.htmlWithoutReceipt)
    let write = try #require(desk.grade(.good))
    await write.value
    guard case let .unknown(submission, _) = desk.review.page else { Issue.record("Expected an unconfirmed answer"); return }
    await desk.ship.holdNext(.receipt)
    desk.checkResult()
    #expect(desk.review.page == .checking(submission))
    await desk.ship.waitUntilHeld(.receipt)
    #expect(await desk.ship.posts.count == 1)
    await desk.ship.release(.receipt)
    try await seerUntil {
        if case .unknown = desk.review.page { return true }
        return false
    }
    #expect(await desk.ship.posts.count == 1)
}

/// A reorder's fact carries the review set, not the order (A:142–159, 867–872). An ordered reply that a later
/// fact superseded is never published, but a reply showing another card at the head is evidence against the
/// render: even when the next reply restores the order, the card needs a new render and reveal.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerSupersededReplyShowingAnotherHeadNeedsANewRender() async throws {
    let desk = try await ReviewDesk(twoCards: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let renders = await desk.ship.stamps
    await desk.ship.holdNext(.epoch)
    let write = try #require(desk.grade(.good))
    await desk.ship.waitUntilHeld(.epoch)
    await desk.ship.setQueue([desk.next, desk.first])
    await desk.ship.holdNext(.queue)
    await desk.ship.emitPrimary(.object(["update-review": SeerTestShip.encode([desk.next, desk.first])]))
    // The held read has already captured the reordered queue.
    await desk.ship.waitUntilHeld(.queue)
    await desk.ship.setQueue([desk.first, desk.next])
    let handled = desk.review.snapshotRevision
    await desk.ship.emitPrimary(.object(["update-review": SeerTestShip.encode([desk.first, desk.next])]))
    try await seerUntil { desk.review.snapshotRevision == handled + 1 }
    await desk.ship.release(.queue)
    #expect(await desk.store.awaitCurrentSnapshot())
    #expect(desk.store.library.value?.queue == [desk.first, desk.next])
    await desk.ship.release(.epoch)
    await write.value
    #expect(await desk.ship.posts.isEmpty)
    #expect(desk.review.message == "The card changed. No answer was sent.")
    try await desk.waitForFace(desk.first)
    #expect(await desk.ship.stamps > renders, "the card needs a new render")
    #expect(desk.grade(.good) == nil, "and a new reveal")
}

/// A failed first snapshot ends the run and cancels its primary consumer. Nothing watches the feed, so it is
/// not reported as watched, and pull to refresh restarts both feeds rather than only reading the library.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerFailedFirstSnapshotLeavesNoWatchAndPullToRefreshRestartsBothFeeds() async throws {
    let first = try seerCard("~zod", "practice", "reviewed")
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    await ship.setQueue([first])
    await ship.failNext(.library)
    let store = SeerStore(client: SeerClient(access: ship, our: first.owner), review: SeerReviewSession(),
                          openWeb: { Issue.record("unexpected web handoff") })
    await store.run()
    #expect(store.library.value == nil)
    #expect(store.primaryFeed == .stopped)
    #expect(await ship.activeWatches.isEmpty)
    let retries = store.retryID
    await store.reload()
    #expect(store.retryID == retries + 1, "pull to refresh restarts the feeds")
    // SwiftUI starts `run` again for the new retry ID.
    let restarted = Task { await store.run() }
    defer { restarted.cancel() }
    try await seerUntil { store.primaryFeed == .watched && store.library.value != nil }
    #expect(await ship.activeWatches.values.contains("/seer-primary"))
}

/// Only the current run's consumer reports that nothing watches the feed: an old run that ends late does not
/// stop its replacement.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerOldRunEndingLateDoesNotStopTheReplacementWatch() async throws {
    let desk = try await ReviewDesk()
    try await seerUntil { desk.store.primaryFeed == .watched }
    desk.store.retry()
    let store = desk.store
    let replacement = Task { await store.run() }
    defer { replacement.cancel() }
    try await seerUntil { desk.store.primaryFeed == .watched }
    desk.running.cancel()
    await desk.running.value
    #expect(desk.store.primaryFeed == .watched)
}

/// The session reports the retirement of the primary watch's channel before it signs in again and
/// resubscribes. Answers pause until the replacement is acknowledged and the whole library is read again,
/// and the card needs a new render and reveal: facts sent in that gap are lost.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerChannelLossPausesAnswersUntilTheReplacementIsAcknowledgedAndReconciled() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let presented = desk.review.page
    let renders = await desk.ship.stamps
    let fullReads = await desk.ship.stacksRequestCount
    await desk.ship.holdNext(.epoch)
    let write = try #require(desk.grade(.good))
    await desk.ship.waitUntilHeld(.epoch)
    await desk.ship.interruptPrimary()
    try await seerUntil { desk.store.primaryFeed == .connecting }
    // Answered on another device before the replacement is acknowledged: its fact is lost with the channel.
    await desk.ship.replaceStacks(try seerReplacing(await desk.ship.stacks, ["pubs", "practice", "items", "reviewed", "learn", "box"], with: .string("5")))
    await desk.ship.release(.epoch)
    await write.value
    #expect(await desk.ship.posts.isEmpty)
    #expect(desk.review.message == "Live updates were interrupted. No answer was sent.")
    #expect(desk.review.grade(.good, from: presented, visit: desk.visit) == nil)
    await desk.ship.rebindPrimary()
    try await seerUntil { desk.store.primaryFeed == .watched && desk.face()?.item.learn.box == 5 }
    try await desk.waitForFace(desk.first)
    #expect(await desk.ship.stacksRequestCount > fullReads)
    #expect(await desk.ship.stamps > renders)
    #expect(desk.grade(.good) == nil, "a new reveal is needed")
    #expect(await desk.ship.posts.isEmpty)
}

/// A resend is a send: like the first one it needs the live primary watch, so without one the page offers no
/// resend but a reconnect. Checking the result needs no watch and really looks the receipt up. The original
/// envelope stays on the page throughout, and a watch lost while a resend checks its miss still sends nothing.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerResendNeedsALiveWatchButCheckingTheResultDoesNot() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.drop(.htmlWithoutReceipt)
    let write = try #require(desk.grade(.good))
    await write.value
    guard case let .unknown(submission, receipt?) = desk.review.page, submission.envelope.canReplay(after: receipt) else {
        Issue.record("Expected a missing result that can be resent")
        return
    }
    #expect(desk.review.canResend)
    await desk.ship.finishFeed("/seer-primary")
    try await seerUntil { desk.store.primaryFeed == .stopped }
    #expect(!desk.review.canResend)
    #expect(desk.resend() == nil)
    #expect(await desk.ship.posts.count == 1, "only the original form")
    #expect(desk.review.page == .unknown(submission, receipt))
    let lookups = await desk.ship.reads.filter { $0 == "/apps/seer/operation-result" }.count
    await desk.ship.holdNext(.receipt)
    desk.checkResult()
    await desk.ship.waitUntilHeld(.receipt)
    #expect(desk.review.page == .checking(submission))
    await desk.ship.release(.receipt)
    try await seerUntil {
        if case .unknown = desk.review.page { return true }
        return false
    }
    #expect(await desk.ship.reads.filter { $0 == "/apps/seer/operation-result" }.count == lookups + 1)
    guard case let .unknown(kept, _) = desk.review.page else {
        Issue.record("Expected the unconfirmed answer")
        return
    }
    #expect(kept == submission)
    let retries = desk.store.retryID
    desk.review.reconnect(from: desk.review.page, visit: desk.visit)
    #expect(desk.store.retryID == retries + 1)
    guard case let .unknown(stillKept, _) = desk.review.page else {
        Issue.record("Expected the unconfirmed answer")
        return
    }
    #expect(stillKept == submission)
    // SwiftUI starts `run` again for the new retry ID. The watch is live, so the resend is offered.
    let restarted = Task { await desk.store.run() }
    defer { restarted.cancel() }
    try await seerUntil { desk.store.primaryFeed == .watched && desk.review.canResend }
    await desk.ship.holdNext(.receipt)
    let attempt = try #require(desk.resend())
    await desk.ship.waitUntilHeld(.receipt)
    await desk.ship.finishFeed("/seer-primary")
    try await seerUntil { desk.store.primaryFeed == .stopped }
    await desk.ship.release(.receipt)
    await attempt.value
    #expect(await desk.ship.posts.count == 1, "only the original form")
    #expect(desk.review.message == "Live updates were interrupted, so the answer was not sent again.")
    guard case let .unknown(last, _) = desk.review.page else {
        Issue.record("Expected the unconfirmed answer")
        return
    }
    #expect(last == submission)
}

/// The ship orders the queue when it is read: when an RWKV prediction expires, SM-2 order applies with no
/// fact (S:871–886, A:5492–5513). A grade reads the order again before sending, even with a live watch.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerOrderChangedWithoutAFactBeforeAGradeSendsNothing() async throws {
    let desk = try await ReviewDesk(twoCards: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let renders = await desk.ship.stamps
    await desk.ship.setQueue([desk.next, desk.first])
    let write = try #require(desk.grade(.good))
    await write.value
    #expect(await desk.ship.posts.isEmpty)
    #expect(desk.review.message == "The card changed. No answer was sent.")
    try await desk.waitForFace(desk.next)
    #expect(await desk.ship.stamps > renders)
}

/// Equal card values are not the same presentation. A followed answer is logged without popping its head
/// (A:2851–2892), so the same face returns: a grade kept from the earlier back acts on nothing, and a
/// deliberate grade on the new back still sends.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerGradeFromAnEarlierPresentationOfAnEqualFaceSendsNothing() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    let followed = try seerCard("~nec", "remote", "reviewed")
    await desk.ship.setQueue([followed])
    desk.review.enter(desk.store, visit: desk.visit)
    try await desk.waitForFace(followed)
    desk.flip()
    desk.clock.settle()
    try await seerUntil { desk.review.canGrade }
    let earlier = desk.review.page
    let write = try #require(desk.grade(.good))
    await write.value
    #expect(await desk.ship.posts.count == 1)
    try await desk.waitForFace(followed)
    desk.flip()
    desk.clock.settle()
    try await seerUntil { desk.review.canGrade }
    guard case let .card(face, true, _) = desk.review.page, case let .card(old, true, _) = earlier else {
        Issue.record("Expected both backs")
        return
    }
    #expect(face == old)
    #expect(desk.review.grade(.easy, from: earlier, visit: desk.visit) == nil)
    #expect(await desk.ship.posts.count == 1)
    let again = try #require(desk.grade(.hard))
    await again.value
    #expect(await desk.ship.posts.count == 2)
}

/// After an unsent answer the back reopens only under the proof the grade was admitted with: after a watch
/// interruption and rebind, even an unchanged card needs a new reveal.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerInvalidatedProofDoesNotReopenTheBackAfterAnUnsentAnswer() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.holdNext(.epoch)
    let write = try #require(desk.grade(.good))
    await desk.ship.waitUntilHeld(.epoch)
    await desk.ship.interruptPrimary()
    try await seerUntil { desk.store.primaryFeed == .connecting }
    await desk.ship.rebindPrimary()
    try await seerUntil { desk.store.primaryFeed == .watched }
    await desk.ship.failNext(.epoch)
    await desk.ship.release(.epoch)
    await write.value
    #expect(desk.review.message?.hasPrefix("Answer not sent.") == true)
    try await desk.waitForFace(desk.first)
    #expect(desk.grade(.good) == nil)
    #expect(await desk.ship.posts.isEmpty)
}

/// A replay needs the card's current text, not only its key: the ship can import an edit to a followed card with
/// no local fact (A:5354–5364). The replay's check reads the whole library after the receipt lookup.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerReplayNeedsTheCardsCurrentText() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    let followed = try seerCard("~nec", "remote", "reviewed")
    await desk.ship.setQueue([followed])
    desk.review.enter(desk.store, visit: desk.visit)
    try await desk.waitForFace(followed)
    desk.flip()
    desk.clock.settle()
    try await seerUntil { desk.review.canGrade }
    // The first form never reaches the ship, so a replay would be its first application.
    await desk.ship.drop(.beforeShip)
    // Edit the card while the receipt lookup that precedes the replay's check is held.
    await desk.ship.holdNext(.receipt)
    let write = try #require(desk.grade(.good))
    await desk.ship.waitUntilHeld(.receipt)
    #expect(await desk.ship.posts.count == 1)
    let back = ["subs", "nec", "remote", "items", "reviewed", "content", "back"]
    await desk.ship.replaceStacks(try seerReplacing(await desk.ship.stacks, back, with: .string("Edited before the check")))
    await desk.ship.release(.receipt)
    await write.value
    #expect(await desk.ship.posts.count == 1, "only the original form")
    guard case .unknown = desk.review.page else {
        Issue.record("Expected an unconfirmed answer")
        return
    }
    #expect(desk.review.message == "The card changed. Check the original result.")
    #expect(desk.review.canLeaveUnconfirmed)
}

/// A form the transport refused before any request existed was not sent: nothing is pending, nothing is
/// looked up, and the back stays open under the unchanged proof.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerFormRefusedBeforeDispatchIsNotSentAndLeavesNoPendingAnswer() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let lookups = await desk.ship.reads.filter { $0 == "/apps/seer/operation-result" }.count
    await desk.ship.drop(.notAdmitted)
    let write = try #require(desk.grade(.good))
    await write.value
    #expect(await desk.ship.posts.isEmpty)
    #expect(await desk.ship.reads.filter { $0 == "/apps/seer/operation-result" }.count == lookups)
    #expect(!desk.review.hasPendingIntent)
    #expect(desk.review.message == "Answer not sent.")
    try await desk.waitForFace(desk.first, revealed: true)
}

/// While the event stream is down or reconnecting, a fact can be lost or late: the library still holds the card
/// the learner revealed while the ship already shows other text, another origin or another box. A grade is sent
/// only when the whole library, read after the epoch, shows the revealed face; that read stamps nothing. The next
/// render presents the ship's card, so the learner sees, and reveals, it.
@Test(.timeLimit(.minutes(1)), arguments: ["answer", "box", "origin"]) @MainActor
func seerGradeNeedsTheShipsCurrentCopyOfTheRevealedCard(_ change: String) async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let renders = await desk.ship.stamps
    let path = switch change {
    case "answer": ["pubs", "practice", "items", "reviewed", "content", "back"]
    case "box": ["pubs", "practice", "items", "reviewed", "learn", "box"]
    default: ["pubs", "practice", "info", "title"]
    }
    let value = change == "box" ? "7" : "Edited elsewhere"
    // No fact reaches the app: the edit's update is lost or held with the stream.
    await desk.ship.replaceStacks(try seerReplacing(await desk.ship.stacks, path, with: .string(value)))
    let write = try #require(desk.grade(.good))
    await write.value
    #expect(await desk.ship.posts.isEmpty)
    #expect(desk.review.message == "The card changed. No answer was sent.")
    try await desk.waitForFace(desk.first)
    #expect(await desk.ship.stamps == renders + 1, "only the new presentation: the check renders nothing")
    let face = try #require(desk.face())
    switch change {
    case "answer": #expect(face.item.content.back == value)
    case "box": #expect(face.item.learn.box == 7)
    default: #expect(face.stackTitle == value)
    }
    #expect(desk.grade(.good) == nil, "the changed card needs a new reveal")
    desk.flip()
    desk.clock.settle()
    try await seerUntil { desk.review.canGrade }
    let again = try #require(desk.grade(.hard))
    await again.value
    #expect(await desk.ship.posts.count == 1)
    #expect(await desk.ship.revlog.map(\.grade) == [.hard])
}

/// A failed first snapshot ends the primary consumer in the turn that cancels it, not after its cleanup: a pull
/// to refresh while that consumer's unsubscribe is still held restarts both feeds instead of reading a library
/// nothing watches, and the old consumer ending later does not stop the replacement.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerPullToRefreshDuringAHeldUnsubscribeRestartsBothFeeds() async throws {
    let first = try seerCard("~zod", "practice", "reviewed")
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    await ship.setQueue([first])
    await ship.failNext(.library)
    await ship.holdNext(.primaryUnwatch)
    let store = SeerStore(client: SeerClient(access: ship, our: first.owner), review: SeerReviewSession(),
                          openWeb: { Issue.record("unexpected web handoff") })
    let run = Task { await store.run() }
    await ship.waitUntilHeld(.primaryUnwatch)
    #expect(store.library.value == nil)
    #expect(store.primaryFeed == .stopped)
    let retries = store.retryID
    let fullReads = await ship.stacksRequestCount
    await store.reload()
    #expect(store.retryID == retries + 1, "pull to refresh restarts the feeds")
    #expect(await ship.stacksRequestCount == fullReads, "and reads no library that nothing watches")
    await ship.release(.primaryUnwatch)
    await run.value
    #expect(store.primaryFeed == .connecting, "the old consumer's late end does not stop the new run")
    // SwiftUI starts `run` again for the new retry ID.
    let restarted = Task { await store.run() }
    defer { restarted.cancel() }
    try await seerUntil { store.primaryFeed == .watched && store.library.value != nil }
}

/// A failed ordered read is lost evidence even when a newer read is already due and publishes: the render no
/// longer proves the face. (The newer read here is a second fact's, so its request is due before the failure.)
@Test(.timeLimit(.minutes(1))) @MainActor
func seerFailedOrderedReadWithANewerReadDueNeedsANewRender() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let renders = await desk.ship.stamps
    await desk.ship.holdNext(.queue)
    await desk.ship.emitPrimary()
    await desk.ship.waitUntilHeld(.queue)
    let handled = desk.review.snapshotRevision
    await desk.ship.emitPrimary()
    try await seerUntil { desk.review.snapshotRevision == handled + 1 }
    await desk.ship.failNext(.queue)
    await desk.ship.release(.queue)
    #expect(await desk.store.awaitCurrentSnapshot())
    try await desk.waitForFace(desk.first)
    #expect(await desk.ship.stamps > renders, "the card needs a new render")
    #expect(desk.grade(.good) == nil, "and a new reveal")
    #expect(await desk.ship.posts.isEmpty)
}

/// A refused grade reopens its back only while nothing has shown the head changed. An ordered reply that shows
/// another card at the head, superseded before it could publish, withdraws the reopen even though no render
/// proved a face at that moment and the next reply restores the order.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerRefusedBackDoesNotReopenAfterASupersededReplyShowedAnotherHead() async throws {
    let desk = try await ReviewDesk(twoCards: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.refuse("answer", status: "conflict", reason: "card-changed")
    await desk.ship.holdNext(.receipt)
    let write = try #require(desk.grade(.good))
    await desk.ship.waitUntilHeld(.receipt)
    // Two same-membership reorders while the answer is saving; the first reply shows the other card.
    await desk.ship.setQueue([desk.next, desk.first])
    await desk.ship.holdNext(.queue)
    await desk.ship.emitPrimary(.object(["update-review": SeerTestShip.encode([desk.next, desk.first])]))
    await desk.ship.waitUntilHeld(.queue)
    await desk.ship.setQueue([desk.first, desk.next])
    let handled = desk.review.snapshotRevision
    await desk.ship.emitPrimary(.object(["update-review": SeerTestShip.encode([desk.first, desk.next])]))
    try await seerUntil { desk.review.snapshotRevision == handled + 1 }
    // The refusal comes back first: its render, which could reopen the back, waits for the order.
    await desk.ship.release(.receipt)
    try await seerUntil { desk.review.page == .loading && desk.review.message != nil }
    await desk.ship.release(.queue)
    await write.value
    try await desk.waitForFace(desk.first)
    #expect(desk.grade(.good) == nil, "the card needs a new reveal")
    #expect(await desk.ship.posts.count == 1)
}

/// Each showing of the back is its own presentation: a grade control kept from a back that was hidden and shown
/// again acts on nothing, and the back shown now still grades.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerGradeKeptFromAHiddenBackSendsNothingAfterItIsShownAgain() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let earlier = desk.review.page
    desk.flip()
    try await desk.waitForFace(desk.first)
    desk.flip()
    try await desk.waitForFace(desk.first, revealed: true)
    desk.clock.settle()
    try await seerUntil { desk.review.canGrade }
    #expect(desk.review.grade(.easy, from: earlier, visit: desk.visit) == nil)
    #expect(await desk.ship.posts.isEmpty)
    let write = try #require(desk.grade(.hard))
    await write.value
    #expect(await desk.ship.revlog.map(\.grade) == [.hard])
}

/// While predictions are fresh the order is `rwkv-queue` over every item of our stacks (A:142–159, 5492–5496,
/// 5558–5564), so a card graded earlier, no longer a review item, can lead. When the predictions expire the order
/// is SM-2's again without any fact (A:5498–5513): a grade from that card's back sends nothing, because the
/// admission reads the order again, and the SM-2 head is presented.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerGradeOfAPredictedCardOutsideTheReviewItemsSendsNothingOnceThePredictionExpires() async throws {
    let desk = try await ReviewDesk(twoCards: true)
    defer { desk.running.cancel() }
    let scored = try seerCard("~zod", "practice", "scored")
    var stacks = await desk.ship.stacks
    var item = try SeerCursor(stacks).field("pubs").field("practice").field("items").field("reviewed").value
    for (path, text) in [(["name"], "scored"), (["content", "note-id"], "scored"), (["content", "title"], "Scored card"),
                         (["content", "snippet"], "Scored front"), (["content", "front"], "Scored front"),
                         (["content", "back"], "Scored back")] {
        item = try seerReplacing(item, path, with: .string(text))
    }
    stacks = try seerReplacing(stacks, ["pubs", "practice", "items", "scored"], with: item)
    #expect(try SeerCursor(stacks).field("pubs").field("practice").field("review-items").optional("scored") == nil)
    await desk.ship.replaceStacks(stacks)
    let practice = try SeerCursor(stacks).field("pubs").field("practice").value
    await desk.ship.emitPrimary(.object(["update-stack": .object(["~zod": .object(["practice": practice])])]))
    try await seerUntil { desk.store.library.value?.item(scored) != nil }
    // Every current review snapshot is in the SM-2 order, including the followed card due through our fork.
    let followed = try seerCard("~nec", "remote", "reviewed")
    await desk.ship.setQueue([desk.first, desk.next, followed])
    await desk.ship.predict([scored, desk.first, desk.next])
    desk.review.enter(desk.store, visit: desk.visit)
    try await desk.waitForFace(scored)
    desk.flip()
    try await desk.waitForFace(scored, revealed: true)
    #expect(desk.face()?.item.content.back == "Scored back")
    desk.clock.settle()
    try await seerUntil { desk.review.canGrade }
    let renders = await desk.ship.stamps
    let facts = await desk.ship.primaryFacts.count
    await desk.ship.expirePredictions()
    #expect(await desk.ship.queue == [desk.first, desk.next, followed])
    let write = try #require(desk.grade(.good))
    await write.value
    #expect(await desk.ship.posts.isEmpty)
    #expect(await desk.ship.revlog.isEmpty)
    #expect(desk.review.message == "The card changed. No answer was sent.")
    try await desk.waitForFace(desk.first)
    #expect(await desk.ship.stamps > renders)
    #expect(await desk.ship.primaryFacts.count == facts, "the expiry pushes no fact")
}

/// The fake serves only orders the desk can: an SM-2 key names a review item of ours by its author, a predicted key
/// an item of ours by its author, and neither order repeats a key (A:142–159, 5558–5564, 5602–5608).
@Test(.timeLimit(.minutes(1)))
func seerTestShipRefusesOrdersTheDeskCannotServe() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let reviewed = try seerCard("~zod", "practice", "reviewed")
    // Due only through our fork's review snapshot, still authored by ~nec.
    let followed = try seerCard("~nec", "remote", "reviewed")
    // Our fork's own item, authored by us: not a review item under this key, but a prediction can rank it.
    let fork = try seerCard("~zod", "remote", "reviewed")
    await ship.setQueue([reviewed, followed])
    await ship.predict([fork, reviewed])
    #expect(await ship.queue == [fork, reviewed])
    let absent = try seerCard("~nec", "remote", "absent")
    let otherAuthor = try seerCard("~nec", "practice", "reviewed")
    let unfollowed = try seerCard("~bud", "remote", "reviewed")
    for impossible in [[reviewed, reviewed], [followed, fork, followed], [absent], [otherAuthor], [unfollowed], [fork]] {
        await withKnownIssue { await ship.setQueue(impossible) }
        #expect(await ship.sm2 == [reviewed, followed], "a refused order keeps the last valid one")
    }
    await withKnownIssue { await ship.predict([fork, fork]) }
    #expect(await ship.predicted == [fork, reviewed])
    // A ranking that suppresses every due card serves none; the SM-2 order is untouched until it expires.
    await ship.predict([])
    #expect(await ship.queue.isEmpty)
    #expect(await ship.sm2 == [reviewed, followed])
    await ship.expirePredictions()
    #expect(await ship.queue == [reviewed, followed])
}

/// Same embedded name, different filing key: grading the local row does not clear the publisher's slot at `alias`.
@Test(.timeLimit(.minutes(1)))
func seerTestShipOwnedGradeKeepsAnotherAuthorsReviewEntry() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let followed = try seerCard("~nec", "remote", "reviewed")
    let fork = try seerCard("~zod", "remote", "reviewed")
    let root = await ship.stacks
    let slot = try SeerCursor(root).field("pubs").field("remote").field("review-items").field("reviewed").value
    await ship.replaceStacks(try seerReplacing(root, ["pubs", "remote", "review-items"], with: .object(["alias": slot])))
    await ship.setQueue([followed])
    let client = SeerClient(access: ship, our: fork.owner)
    let envelope = try await client.prepare(.answer(fork, .good))
    let watch = try await ship.watchPrimary()
    guard case .confirmed = await client.perform(envelope, whileLive: watch) else { Issue.record("Missing grade confirmation"); return }
    #expect(await ship.revlog.map(\.card) == [fork])
    #expect(await ship.queue == [followed])
    // Still a review item authored by ~nec: an SM-2 order can hold it.
    await ship.setQueue([followed])
    #expect(await ship.sm2 == [followed])
}

/// A score can put the local card first without giving it a review slot. An empty slot is safe;
/// neither a different author nor a different embedded name under the local ID may be cleared by its grade.
@Test(.timeLimit(.minutes(1)), arguments: ["free", "publisher", "other item"]) @MainActor
func seerScoredPlainGradeProtectsTheSlotUnderItsName(_ occupant: String) async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    let fork = CardKey(owner: desk.first.owner, stack: try StackName("remote"), item: desk.first.item)
    let publisher = try #require(desk.store.library.value?.own[fork.stack]?.slots[fork.item])
    let root = await desk.ship.stacks
    let pubs = try SeerCursor(root).field("pubs")
    let slot: JSONValue? = switch occupant {
    case "free": nil
    case "publisher": try pubs.field("remote").field("review-items").field("reviewed").value
    default: try pubs.field("practice").field("items").field("new-card").value
    }
    let other = occupant == "publisher" ? publisher : CardKey(owner: fork.owner, stack: fork.stack, item: desk.next.item)
    let due = slot == nil ? [] : [other]
    await desk.ship.logAnswerElsewhere(fork)
    let history = await desk.ship.revlog
    await desk.ship.replaceStacks(try seerReplacing(root, ["pubs", "remote", "review-items", "reviewed"], with: slot))
    await desk.ship.setQueue(due)
    await desk.ship.predict([fork])
    #expect(await desk.store.refreshLibrary())
    desk.review.enter(desk.store, visit: desk.visit)
    try await desk.waitForFace(fork)
    desk.flip()
    desk.clock.settle()
    #expect(desk.review.canGrade == (slot == nil))
    await desk.grade(.good)?.value
    #expect(await desk.ship.posts.map(\.route) == (slot == nil ? ["answer"] : []))
    #expect(desk.review.done == (slot == nil ? 1 : 0))
    #expect(await desk.ship.sm2 == due)
    let after = try SeerCursor(await desk.ship.stacks).field("pubs").field("remote").field("review-items")
    #expect(try after.optional("reviewed")?.value == slot)
    if slot != nil { #expect(await desk.ship.revlog == history) }
}

/// The slot changes without a fact. The last full read, not the revealed face, decides whether a send can
/// clear it. In both replay cases the original POST did not apply; a replay would be the first application.
@Test(.timeLimit(.minutes(1)), arguments: ["admission", "automatic replay", "manual replay"]) @MainActor
func seerPlainGradeRechecksTheScoredCardsSlotBeforeEachSend(_ send: String) async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    let fork = CardKey(owner: desk.first.owner, stack: try StackName("remote"), item: desk.first.item)
    let publisher = try #require(desk.store.library.value?.own[fork.stack]?.slots[fork.item])
    let root = await desk.ship.stacks
    let slot = try SeerCursor(root).field("pubs").field("remote").field("review-items").field("reviewed").value
    await desk.ship.replaceStacks(try seerReplacing(root, ["pubs", "remote", "review-items", "reviewed"], with: nil))
    await desk.ship.setQueue([])
    await desk.ship.logAnswerElsewhere(fork)
    let history = await desk.ship.revlog
    await desk.ship.predict([fork])
    #expect(await desk.store.refreshLibrary())
    try await reveal(fork, in: desk)

    let held: SeerTestShip.Endpoint = send == "admission" ? .epoch : .receipt
    let writing: Task<Void, Never>
    if send == "manual replay" {
        await desk.ship.drop(.htmlWithoutReceipt)
        let original = try #require(desk.grade(.good))
        await original.value
        await desk.ship.holdNext(held)
        writing = try #require(desk.resend())
    } else {
        if send == "automatic replay" { await desk.ship.drop(.beforeShip) }
        await desk.ship.holdNext(held)
        writing = try #require(desk.grade(.good))
    }
    await desk.ship.waitUntilHeld(held)
    await desk.ship.replaceStacks(root)
    await desk.ship.setQueue([publisher])
    await desk.ship.release(held)
    await writing.value
    #expect(await desk.ship.posts.map(\.route) == (send == "admission" ? [] : ["answer"]))
    #expect(await desk.ship.revlog == history)
    #expect(await desk.ship.sm2 == [publisher])
    let after = try SeerCursor(await desk.ship.stacks).field("pubs").field("remote").field("review-items")
    #expect(try after.optional("reviewed")?.value == slot)
    #expect(desk.review.done == 0)
    if send != "admission" { #expect(desk.review.canLeaveUnconfirmed) }
}

/// `alias` contributes the scored key `reviewed`; looking up that key reads a row named `new-card`.
/// Writing the graded row under its embedded name would replace `new-card`.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerScoredMisfiledPlainHeadCannotOverwriteItsDestination() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    let root = await desk.ship.stacks
    let practice = try SeerCursor(root).field("pubs").field("practice")
    let rows = try practice.field("items")
    let reviewed = try rows.field("reviewed").value
    let destination = try rows.field("new-card").value
    let misfiled = try seerReplacing(reviewed, ["name"], with: .string("new-card"))
    var deck = try seerReplacing(practice.value, ["items"], with: .object(["alias": reviewed, "reviewed": misfiled, "new-card": destination]))
    deck = try seerReplacing(deck, ["review-items"], with: .object([:]))
    await desk.ship.replaceStacks(try seerReplacing(root, ["pubs", "practice"], with: deck))
    await desk.ship.setQueue([])
    await desk.ship.logAnswerElsewhere(desk.first)
    let history = await desk.ship.revlog
    await desk.ship.predict([desk.first])
    #expect(await desk.store.refreshLibrary())
    desk.review.enter(desk.store, visit: desk.visit)
    try await desk.waitForFace(desk.first)
    desk.flip()
    desk.clock.settle()
    #expect(!desk.review.canGrade)
    await desk.grade(.good)?.value
    #expect(await desk.ship.posts.isEmpty)
    #expect(await desk.ship.revlog == history)
    let after = try SeerCursor(await desk.ship.stacks).field("pubs").field("practice").field("items")
    #expect(try after.field("new-card").value == destination)
}

/// A second stack of ours, `field-notes`, holding copies of `practice`'s cards, none of them due.
@MainActor private func addFieldNotes(to desk: ReviewDesk) async throws -> StackName {
    let notes = try StackName("field-notes")
    let root = await desk.ship.stacks
    var other = try SeerCursor(root).field("pubs").field("practice").value
    other = try seerReplacing(other, ["info", "filename"], with: .string(notes.rawValue))
    other = try seerReplacing(other, ["review-items"], with: .object([:]))
    await desk.ship.replaceStacks(try seerReplacing(root, ["pubs", notes.rawValue], with: other))
    #expect(await desk.store.refreshLibrary())
    return notes
}

/// Reveals `card`, the head, and waits until it can be graded.
@MainActor private func reveal(_ card: CardKey, in desk: ReviewDesk) async throws {
    desk.review.enter(desk.store, visit: desk.visit)
    try await desk.waitForFace(card)
    desk.flip()
    try await desk.waitForFace(card, revealed: true)
    desk.clock.settle()
    try await seerUntil { desk.review.canGrade }
}

/// A raise whose delivery is unknown can still reach the ship and put another card first, and a ship that does not check
/// answers grades the card a plain answer names whatever the head is then. So grading waits for the raise until its
/// receipt says what happened: while it is unconfirmed, after Stop waiting, and while a check finds nothing. Here the
/// raise is delayed past the answer that would otherwise have been sent, and lands first.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerUnconfirmedRaiseHoldsPlainGradesUntilItsReceiptIsFound() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    // `new-card` is the only due card; `reviewed`, which the desk lists first once it is due, is not.
    let root = await desk.ship.stacks
    await desk.ship.replaceStacks(try seerReplacing(root, ["pubs", "practice", "review-items", "reviewed"], with: nil))
    await desk.ship.setQueue([desk.next])
    #expect(await desk.store.refreshLibrary())
    try await reveal(desk.next, in: desk)
    let back = desk.review.page

    await desk.ship.drop(.delayed)
    await desk.ship.deliverDelayedPost(beforeNext: "answer")
    let row = try #require(desk.store.library.value?.item(desk.first))
    let raise = try #require(desk.store.submit(.raiseItem(stack: desk.first.stack, item: desk.first.item),
                                               chosen: desk.store.choice(of: desk.first.stack, row: row)))
    #expect(await raise.value == .unknown)
    #expect(desk.review.libraryHold == .unconfirmed)
    let attempt = desk.grade(.good)
    await attempt?.value
    #expect(attempt == nil)
    #expect(await desk.ship.revlog.isEmpty)

    desk.store.stopWaitingForMutation()
    try await seerUntil { desk.store.acceptsLibraryWrites }
    #expect(desk.review.libraryHold == .unconfirmed)
    #expect(!desk.review.canGrade)
    let miss = try #require(desk.store.checkMutation())
    #expect(await miss.value == .unknown)
    #expect(desk.review.libraryHold == .unconfirmed)
    #expect(desk.grade(.good) == nil)

    await desk.ship.deliverDelayedPost()
    let found = try #require(desk.store.checkMutation())
    guard case .confirmed = await found.value else { Issue.record("The raise's receipt did not settle it"); return }
    #expect(desk.review.libraryHold == nil)
    #expect(desk.store.library.value?.queue == [desk.first, desk.next])
    try #require(desk.review.page == back)
    let grade = try #require(desk.grade(.good))
    await grade.value
    #expect(await desk.ship.revlog.map(\.card) == [desk.next])
    try await desk.waitForFace(desk.first)
    #expect(await desk.ship.posts.map(\.route) == ["raise-item", "answer"])
}

/// With fresh predictions the head is the card they rank first. A delete anywhere in the library that takes an answered
/// card out makes them stale, and the ship serves SM-2's head instead (desk `31c3f8f`, `app/seer.hoon:5563–5567,
/// 5611–5664`; `tests/seer.hoon:1117–1154`). A plain answer grades the card it names whatever the head is when it
/// arrives, so grading waits while a delete in any stack is sent. Here the delete reaches the ship just before the
/// answer that would otherwise have been sent.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerDeleteInAnotherStackHoldsPlainGradesWhileItIsSent() async throws {
    let desk = try await ReviewDesk(twoCards: true)
    defer { desk.running.cancel() }
    let notes = try await addFieldNotes(to: desk)
    let answered = CardKey(owner: desk.first.owner, stack: notes, item: desk.first.item)
    await desk.ship.logAnswerElsewhere(answered)
    await desk.ship.predict([desk.next, desk.first])
    #expect(await desk.store.refreshLibrary())
    #expect(desk.store.library.value?.queue == [desk.next, desk.first])
    try await reveal(desk.next, in: desk)

    await desk.ship.drop(.delayed)
    await desk.ship.deliverDelayedPost(beforeNext: "answer")
    await desk.ship.holdNext(.receipt)
    let row = try #require(desk.store.library.value?.item(answered))
    let deleting = try #require(desk.store.submit(.deleteItem(stack: notes, item: answered.item), chosen: desk.store.choice(of: notes, row: row)))
    await desk.ship.waitUntilHeld(.receipt)
    #expect(desk.review.libraryHold == .sending)
    let attempt = desk.grade(.good)
    await attempt?.value
    #expect(attempt == nil)
    #expect(await desk.ship.revlog.map(\.card) == [answered])
    await desk.ship.release(.receipt)
    #expect(await deleting.value == .unknown)

    await desk.ship.deliverDelayedPost()
    #expect(await desk.ship.queue == [desk.first, desk.next])
    let check = try #require(desk.store.checkMutation())
    guard case .confirmed = await check.value else { Issue.record("The delete's receipt did not settle it"); return }
    try await desk.waitForFace(desk.first)
    desk.flip()
    try await desk.waitForFace(desk.first, revealed: true)
    desk.clock.settle()
    try await seerUntil { desk.review.canGrade }
    let grade = try #require(desk.grade(.good))
    await grade.value
    #expect(await desk.ship.revlog.map(\.card) == [answered, desk.first])
    #expect(await desk.ship.posts.map(\.route) == ["delete-item", "answer"])
}

/// Copying a followed stack, or deleting another stack, holds a plain grade while it is sent, as a card delete does.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerCopyAndStackDeleteElsewhereHoldPlainGradesWhileSent() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    let notes = try await addFieldNotes(to: desk)
    try await desk.openAndReveal()
    let actions: [SeerAction] = [.deleteStack(notes), .copyStack(StackKey(owner: try #require(Ship("~nec")), name: try StackName("remote")))]
    for action in actions {
        #expect(desk.review.canGrade)
        await desk.ship.holdNext(.epoch)
        let sending = try #require(desk.store.submit(action))
        await desk.ship.waitUntilHeld(.epoch)
        #expect(desk.review.libraryHold == .sending, "\(action.route) can move the head of another stack")
        #expect(desk.grade(.easy) == nil, "Admitted a grade during \(action.route)")
        await desk.ship.failNext(.epoch)
        await desk.ship.release(.epoch)
        guard case .notSent = await sending.value else { Issue.record("\(action.route) was sent"); return }
    }
    #expect(desk.review.canGrade)
    #expect(await desk.ship.posts.isEmpty)
}

/// On a ship that checks answers the same delete holds nothing: the answer cites the head's revision, and the ship
/// refuses it in the event that would record it once the head has moved (desk `31c3f8f`, `app/seer.hoon:1762–1776`).
@Test(.timeLimit(.minutes(1))) @MainActor
func seerCheckedGradeOvertakenByADeleteThatMovesTheHeadIsRefusedByTheShip() async throws {
    let desk = try await ReviewDesk(twoCards: true, checksAnswers: true)
    defer { desk.running.cancel() }
    let notes = try await addFieldNotes(to: desk)
    let answered = CardKey(owner: desk.first.owner, stack: notes, item: desk.first.item)
    await desk.ship.logAnswerElsewhere(answered)
    await desk.ship.predict([desk.next, desk.first])
    #expect(await desk.store.refreshLibrary())
    try await reveal(desk.next, in: desk)

    await desk.ship.drop(.delayed)
    await desk.ship.deliverDelayedPost(beforeNext: "conditional-answer")
    await desk.ship.holdNext(.receipt)
    let row = try #require(desk.store.library.value?.item(answered))
    let deleting = try #require(desk.store.submit(.deleteItem(stack: notes, item: answered.item), chosen: desk.store.choice(of: notes, row: row)))
    await desk.ship.waitUntilHeld(.receipt)
    #expect(desk.review.libraryHold == nil)
    let grade = try #require(desk.grade(.good))
    await grade.value
    #expect(await desk.ship.revlog.map(\.card) == [answered])
    let answer = try #require(await desk.ship.posts.last)
    #expect(answer.route == "conditional-answer")
    #expect(await desk.ship.storedReceipt(try #require(answer.form["operation-id"])) == ["conflict", "review-head-moved", "none"])
    #expect(desk.review.message == SeerReviewSession.cardChanged)
    try await desk.waitForFace(desk.first)
    await desk.ship.release(.receipt)
    guard case .confirmed = await deleting.value else { Issue.record("The delivered delete was not confirmed"); return }
    #expect(await desk.ship.posts.map(\.route) == ["delete-item", "conditional-answer"])
}

/// A ship that grades plain writes a graded row back under the name the row holds, not the key it is filed under (desk
/// `47720e2`, `app/seer.hoon:812–843,2840–2892`). In `s1`, `a`'s row holds the name `b` and `c`'s holds `a`. Review next
/// on `c` and on `a` left `a` and `b` due, `b` first, and no card is filed under `b`, so Review stops there. A card
/// added under `b` would let Review grade it, then `a`, whose grade the ship would write over the new card. So Add sends
/// nothing for `b`, Review still grades nothing, and nothing is written under `b`. An unrelated ID is added.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerAddSendsNothingUnderTheNameAnotherCardsGradeIsWrittenUnder() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    let root = await desk.ship.stacks
    let practice = try SeerCursor(root).field("pubs").field("practice")
    let template = try practice.field("items").field("new-card").value
    func row(_ name: String, front: String) throws -> JSONValue {
        try seerReplacing(try seerReplacing(template, ["name"], with: .string(name)), ["content", "front"], with: .string(front))
    }
    let filedA = try row("b", front: "front a"), filedC = try row("a", front: "front c")
    var deck = try seerReplacing(practice.value, ["items"], with: .object(["a": filedA, "c": filedC]))
    // Each raised row took the review slot under the name it holds (`+add-review-item`).
    deck = try seerReplacing(deck, ["review-items"], with: .object(["a": filedC, "b": filedA]))
    deck = try seerReplacing(deck, ["info", "filename"], with: .string("s1"))
    await desk.ship.replaceStacks(try seerReplacing(root, ["pubs", "s1"], with: deck))
    let a = try seerCard("~zod", "s1", "a"), b = try seerCard("~zod", "s1", "b")
    await desk.ship.setQueue([b, a])
    #expect(await desk.store.refreshLibrary())
    let s1 = try StackName("s1")
    let add = try #require(desk.store.submit(.newItem(stack: s1, id: b.item, title: "Mine", front: "My front", back: "My back"),
                                             chosen: desk.store.choice(of: s1)))
    #expect(await add.value == .notSent("Not sent. Card a’s row holds the name b. Grading card a on this ship would overwrite this card."))
    #expect(await desk.ship.posts.isEmpty)
    // The learner reviews. Review stops at the missing `b`; had Add been sent, it would grade the new `b`, then `a`.
    desk.review.enter(desk.store, visit: desk.visit)
    try await seerUntil { desk.face() != nil || desk.review.page == .missing }
    if desk.face() != nil {
        for card in [b, a] {
            try await reveal(card, in: desk)
            let grading = try #require(desk.grade(.good))
            await grading.value
        }
    }
    #expect(desk.review.page == .missing)
    #expect(await desk.ship.revlog.isEmpty)
    let stacks = await desk.ship.stacks
    let filed = try? SeerCursor(stacks).field("pubs").field("s1").field("items").field("b").field("content").field("front").string()
    #expect((filed.map(SeerBody.text) ?? "My front") == "My front", "a grade of card a was written over the card added under b")
    let fresh = try ItemName("fresh")
    let free = try #require(desk.store.submit(.newItem(stack: s1, id: fresh, title: "Fresh", front: "Front", back: "Back"),
                                              chosen: desk.store.choice(of: s1)))
    guard case .confirmed(_, true) = await free.value else { Issue.record("A free ID was not added"); return }
    #expect(await desk.ship.posts.map { $0.form["name"] } == ["fresh"])
    #expect(desk.store.library.value?.own[s1]?.item(named: fresh) != nil)
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true], ["graded first", "graded last", "rejected"]) @MainActor
func seerPredictionBatchAfterAGradeChangesThePresentationOnlyWhenAccepted(_ checked: Bool, _ result: String) async throws {
    try await verifyPredictionAfterGrade(result, checksAnswers: checked, revealed: false)
    try await verifyPredictionAfterGrade(result, checksAnswers: checked, revealed: true)
}

@MainActor private func verifyPredictionAfterGrade(_ result: String, checksAnswers: Bool, revealed: Bool) async throws {
    let desk = try await ReviewDesk(twoCards: true, checksAnswers: checksAnswers)
    defer { desk.running.cancel() }
    let notes = try await addFieldNotes(to: desk)
    let graded = CardKey(owner: desk.first.owner, stack: notes, item: desk.first.item)
    await desk.ship.predict([graded, desk.first, desk.next])
    try await reveal(graded, in: desk)
    let write = try #require(desk.grade(.good))
    await write.value
    try await desk.waitForFace(desk.first)
    try #require(desk.store.library.value?.queue == [desk.first, desk.next])
    if revealed {
        desk.flip()
        desk.clock.settle()
        try #require(desk.review.canGrade)
    }
    let presented = desk.review.page
    let ranking = result == "graded last" ? [desk.next, desk.first, graded] : [graded, desk.next, desk.first]
    await desk.ship.rankAcceptedBatches(ranking)
    if result == "rejected" {
        await desk.ship.refuse("rwkv-predictions", status: "conflict", reason: "stale-predictions")
    }
    let sending = try #require(desk.store.submitPredictions(try await batch(on: desk.ship), from: desk.visit))
    await sending.value
    #expect(await desk.ship.posts.last?.route == "rwkv-predictions")
    #expect(desk.review.done == 1)
    if result == "rejected" {
        #expect(desk.store.library.value?.queue == [desk.first, desk.next])
        #expect(desk.review.page == presented)
    } else {
        try #require(desk.store.library.value?.queue == ranking)
        guard desk.review.page != presented else {
            Issue.record("The accepted ranking left the old \(revealed ? "answer" : "question") on screen")
            return
        }
        try await desk.waitForFace(ranking[0])
        #expect(desk.review.grade(.good, from: presented, visit: desk.visit) == nil)
    }
    #expect(await desk.ship.revlog.map(\.card) == [graded])
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true], [false, true]) @MainActor
func seerNewlyDueCardPreservingQueueOrderKeepsThePresentation(_ checked: Bool, _ revealed: Bool) async throws {
    let desk = try await ReviewDesk(twoCards: true, checksAnswers: checked)
    defer { desk.running.cancel() }
    let due = try seerCard("~nec", "remote", "reviewed")
    desk.review.enter(desk.store, visit: desk.visit)
    try await desk.waitForFace(desk.first)
    if revealed { desk.flip() }
    let presented = desk.review.page
    await desk.ship.setQueue([due, desk.first, desk.next])
    await desk.ship.emitPrimary()
    try await seerUntil { desk.review.remaining == 3 }
    #expect(desk.store.library.value?.queue == [due, desk.first, desk.next])
    #expect(desk.review.page == presented)
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true]) @MainActor
func seerPredictionReorderWithANewKeyNeverGradesTheDisplacedCardByKey(_ checked: Bool) async throws {
    let desk = try await ReviewDesk(twoCards: true, checksAnswers: checked)
    defer { desk.running.cancel() }
    let notes = try await addFieldNotes(to: desk)
    let scored = CardKey(owner: desk.first.owner, stack: notes, item: desk.first.item)
    try await desk.openAndReveal()
    await desk.ship.predict([scored, desk.next, desk.first])
    let write = try #require(desk.grade(.good))
    await write.value
    let posts = await desk.ship.posts
    #expect(posts.map(\.route) == (checked ? ["conditional-answer"] : []))
    if checked {
        let operation = try #require(posts.first?.form["operation-id"])
        #expect(await desk.ship.storedReceipt(operation) == ["conflict", "review-head-moved", "none"])
        #expect(desk.review.message == SeerReviewSession.cardChanged)
    }
    #expect(await desk.ship.revlog.isEmpty)
    #expect(desk.review.done == 0)
    try await desk.waitForFace(scored)
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true], ["primary", "queue", "library", "overlap"]) @MainActor
func seerNewlyDueCardWaitsForThePresentedQuestionAndAnswer(_ checked: Bool, _ arrival: String) async throws {
    try await verifyArrival(arrival, checksAnswers: checked, revealed: false)
    try await verifyArrival(arrival, checksAnswers: checked, revealed: true)
}

@MainActor private func verifyArrival(_ arrival: String, checksAnswers: Bool, revealed: Bool) async throws {
    let desk = try await ReviewDesk(checksAnswers: checksAnswers)
    defer { desk.running.cancel() }
    desk.review.enter(desk.store, visit: desk.visit)
    try await desk.waitForFace(desk.first)
    if revealed { desk.flip() }
    let presented = desk.review.page
    let stamps = await desk.ship.stamps
    let shown = try #require(await desk.ship.shownAt[desk.first])
    await desk.ship.setQueue([desk.next, desk.first])
    switch arrival {
    case "queue": #expect(await desk.store.refreshQueue())
    case "library": #expect(await desk.store.refreshLibrary())
    case "overlap":
        await desk.ship.holdNext(.library)
        let refresh = Task { await desk.store.refreshLibrary() }
        await desk.ship.waitUntilHeld(.library)
        let before = desk.review.snapshotRevision
        await desk.ship.emitPrimary()
        try await seerUntil { desk.review.snapshotRevision > before }
        await desk.ship.release(.library)
        #expect(await refresh.value)
    default:
        await desk.ship.emitPrimary()
        try await seerUntil { desk.review.remaining == 2 }
    }
    #expect(desk.store.library.value?.queue == [desk.next, desk.first])
    try #require(desk.review.page == presented)
    #expect(desk.review.remaining == 2)
    #expect(desk.review.done == 0)
    if !revealed { desk.flip() }
    desk.clock.settle()
    let answer = desk.review.page
    #expect(await desk.store.refreshLibrary())
    #expect(desk.review.page == answer)
    #expect(await desk.ship.stamps == stamps)
    let write = try #require(desk.grade(.good))
    await write.value
    #expect(await desk.ship.revlog.map(\.card) == [desk.first])
    #expect(await desk.ship.revlog.first?.servedHead == desk.next)
    #expect(await desk.ship.revlog.first?.shownAt == shown)
    #expect(desk.review.done == 1)
    try await desk.waitForFace(desk.next)
    #expect(desk.review.remaining == 1)
    #expect(desk.review.grade(.good, from: answer, visit: desk.visit) == nil)
    #expect(await desk.ship.posts.map(\.route) == ["answer"])
    #expect(await desk.ship.posts.first?.form["head-revision"] == nil)
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true]) @MainActor
func seerNewlyDueCardInACappedPredictionQueueKeepsTheRevealedCard(_ checked: Bool) async throws {
    let desk = try await ReviewDesk(twoCards: true, checksAnswers: checked)
    defer { desk.running.cancel() }
    let notes = try await addFieldNotes(to: desk)
    let arrival = CardKey(owner: desk.first.owner, stack: notes, item: desk.first.item)
    try await desk.openAndReveal()
    let back = desk.review.page
    await desk.ship.predict([arrival, desk.first])
    #expect(await desk.store.refreshLibrary())
    try #require(desk.review.page == back)
    #expect(desk.review.remaining == 2)
    let write = try #require(desk.grade(.good))
    await write.value
    #expect(await desk.ship.revlog.map(\.card) == [desk.first])
    try await desk.waitForFace(arrival)
    #expect(desk.review.tally == "1 down · 1 to go")
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true]) @MainActor
func seerNewlyDueCardDuringGradePreparationDoesNotStealTheGrade(_ checked: Bool) async throws {
    let desk = try await ReviewDesk(checksAnswers: checked)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.holdNext(.epoch)
    let write = try #require(desk.grade(.hard))
    await desk.ship.waitUntilHeld(.epoch)
    await desk.ship.setQueue([desk.next, desk.first])
    await desk.ship.emitPrimary()
    try await seerUntil { desk.review.remaining == 2 }
    #expect(desk.review.page == .preparing)
    #expect(desk.review.done == 0)
    await desk.ship.release(.epoch)
    await write.value
    #expect(await desk.ship.revlog.map(\.card) == [desk.first])
    #expect(await desk.ship.revlog.map(\.grade) == [.hard])
    #expect(desk.review.done == 1)
    try await desk.waitForFace(desk.next)
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true]) @MainActor
func seerNewArrivalDoesNotProtectAnEditedAnswer(_ checked: Bool) async throws {
    let desk = try await ReviewDesk(checksAnswers: checked)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let back = desk.review.page
    await desk.ship.setQueue([desk.next, desk.first])
    #expect(await desk.store.refreshQueue())
    try #require(desk.review.page == back)
    let path = ["pubs", "practice", "items", "reviewed", "content", "back"]
    let changed = try seerReplacing(await desk.ship.stacks, path, with: .string("Changed answer"))
    await desk.ship.replaceStacks(changed)
    #expect(await desk.store.refreshLibrary())
    try await desk.waitForFace(desk.next)
    #expect(desk.review.grade(.easy, from: back, visit: desk.visit) == nil)
    #expect(await desk.ship.posts.isEmpty)
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true]) @MainActor
func seerArrivalOvertakingACheckedGradeNeedsARefusalAndAnUnchangedCard(_ edited: Bool) async throws {
    let desk = try await ReviewDesk(checksAnswers: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.setQueue([desk.next, desk.first])
    await desk.ship.holdNext(.receipt)
    let write = try #require(desk.grade(.good))
    await desk.ship.waitUntilHeld(.receipt)
    let saving = desk.review.page
    await desk.ship.emitPrimary()
    try await seerUntil { desk.review.remaining == 2 }
    #expect(desk.review.page == saving)
    #expect(desk.review.done == 0)
    #expect(await desk.ship.posts.map(\.route) == ["conditional-answer"])
    if edited {
        let path = ["pubs", "practice", "items", "reviewed", "content", "back"]
        await desk.ship.replaceStacks(try seerReplacing(await desk.ship.stacks, path, with: .string("Different answer")))
    }
    await desk.ship.release(.receipt)
    await write.value
    let posts = await desk.ship.posts
    let refused = try #require(posts.first?.form["operation-id"])
    #expect(await desk.ship.storedReceipt(refused) == ["conflict", "review-head-moved", "none"])
    try await desk.waitForFace(desk.next)
    if edited {
        #expect(posts.count == 1)
        #expect(await desk.ship.revlog.isEmpty)
        #expect(desk.review.done == 0)
    } else {
        #expect(posts.map(\.route) == ["conditional-answer", "answer"])
        #expect(posts.last?.form["operation-id"] != refused)
        #expect(await desk.ship.revlog.map(\.card) == [desk.first])
        #expect(desk.review.tally == "1 down · 1 to go")
    }
}

@Test(.timeLimit(.minutes(1)), arguments: ["edited", "removed", "slot taken", "head again"]) @MainActor
func seerPinnedGradeUsesAFreshLibraryBeforeChoosingItsRoute(_ change: String) async throws {
    let desk = try await ReviewDesk(checksAnswers: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let revision = try #require(await desk.ship.headRevision)
    await desk.ship.setQueue([desk.next, desk.first])
    #expect(await desk.store.refreshQueue())
    switch change {
    case "edited":
        let path = ["pubs", "practice", "items", "reviewed", "content", "back"]
        await desk.ship.replaceStacks(try seerReplacing(await desk.ship.stacks, path, with: .string("Edited elsewhere")))
    case "removed":
        await desk.ship.setQueue([desk.next])
    case "slot taken":
        let path = ["pubs", "practice", "review-items", "reviewed", "content", "author"]
        await desk.ship.replaceStacks(try seerReplacing(await desk.ship.stacks, path, with: .string("~nec")))
        await desk.ship.setQueue([desk.next, try seerCard("~nec", "practice", "reviewed")])
        await desk.ship.predict([desk.next, desk.first])
    default:
        await desk.ship.setQueue([desk.first, desk.next])
    }
    let write = try #require(desk.grade(.hard))
    await write.value
    if change == "head again" {
        #expect(await desk.ship.posts.map(\.route) == ["conditional-answer"])
        #expect(await desk.ship.posts.first?.form["head-revision"] == revision)
        #expect(await desk.ship.revlog.map(\.card) == [desk.first])
        #expect(desk.review.done == 1)
    } else {
        #expect(await desk.ship.posts.isEmpty)
        #expect(await desk.ship.revlog.isEmpty)
        #expect(desk.review.done == 0)
    }
    try await desk.waitForFace(desk.next)
}

@Test(.timeLimit(.minutes(1)), arguments: ["unchanged", "edited", "downgraded"]) @MainActor
func seerPinnedGradeRechecksTheCardAfterAMissingReceipt(_ change: String) async throws {
    let desk = try await ReviewDesk(checksAnswers: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.setQueue([desk.next, desk.first])
    #expect(await desk.store.refreshQueue())
    await desk.ship.drop(.beforeShip)
    await desk.ship.holdNext(.receipt)
    let write = try #require(desk.grade(.easy))
    await desk.ship.waitUntilHeld(.receipt)
    let saving = desk.review.page
    #expect(await desk.store.refreshLibrary())
    #expect(desk.review.page == saving)
    #expect(desk.review.done == 0)
    if change == "edited" {
        let path = ["pubs", "practice", "items", "reviewed", "content", "front"]
        await desk.ship.replaceStacks(try seerReplacing(await desk.ship.stacks, path, with: .string("Changed question")))
    } else if change == "downgraded" {
        await desk.ship.downgrade()
    }
    await desk.ship.release(.receipt)
    await write.value
    let original = try #require(await desk.ship.posts.first)
    #expect(original.route == "answer")
    #expect(!desk.review.shipGainedCheck)
    if change == "unchanged" {
        #expect(await desk.ship.posts == [original, original])
        #expect(await desk.ship.revlog.map(\.card) == [desk.first])
        try await desk.waitForFace(desk.next)
        #expect(desk.review.tally == "1 down · 1 to go")
    } else {
        #expect(await desk.ship.posts == [original])
        #expect(await desk.ship.revlog.isEmpty)
        #expect(desk.review.done == 0)
        #expect(desk.review.canLeaveUnconfirmed)
        #expect(desk.resend() == nil)
    }
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true]) @MainActor
func seerUnsentPinnedGradeRestoresTheAnswerForRetry(_ checked: Bool) async throws {
    let desk = try await ReviewDesk(checksAnswers: checked)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.setQueue([desk.next, desk.first])
    #expect(await desk.store.refreshQueue())
    await desk.ship.drop(.notAdmitted)
    let write = try #require(desk.grade(.easy))
    await write.value
    try await desk.waitForFace(desk.first, revealed: true)
    #expect(desk.review.tally == "2 to go")
    #expect(await desk.ship.posts.isEmpty)
    let retry = try #require(desk.grade(.good))
    await retry.value
    #expect(await desk.ship.revlog.map(\.card) == [desk.first])
    try await desk.waitForFace(desk.next)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerDueCardKeepsTheCheckedPresentationAndItsOriginalRevision() async throws {
    let desk = try await ReviewDesk(checksAnswers: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let back = desk.review.page
    let revision = try #require(await desk.ship.headRevision)
    await desk.ship.setQueue([desk.first, desk.next])
    await desk.ship.emitPrimary()
    try await seerUntil { desk.review.remaining == 2 }
    try #require(desk.review.page == back)
    let write = try #require(desk.grade(.easy))
    await write.value
    try await desk.waitForFace(desk.next)
    #expect(await desk.ship.posts.map(\.route) == ["conditional-answer"])
    #expect(await desk.ship.posts.first?.form["head-revision"] == revision)
    #expect(await desk.ship.revlog.map(\.card) == [desk.first])
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerTimerFactsDuringTheFinalLibraryReadPreserveTheGrade() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.holdNext(.library)
    let write = try #require(desk.grade(.hard))
    await desk.ship.waitUntilHeld(.library)
    let before = desk.review.snapshotRevision
    await desk.ship.setQueue([desk.next, desk.first])
    let stack = try SeerCursor(await desk.ship.stacks).field("pubs").field("practice").value
    await desk.ship.emitPrimary(.object(["update-stack": .object(["~zod": .object(["practice": stack])])]))
    await desk.ship.emitPrimary()
    try await seerUntil { desk.review.snapshotRevision == before + 2 }
    #expect(await desk.ship.posts.isEmpty)
    await desk.ship.release(.library)
    await write.value
    #expect(await desk.ship.revlog.map(\.card) == [desk.first])
    #expect(await desk.ship.revlog.map(\.grade) == [.hard])
    try await desk.waitForFace(desk.next)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerCardRemovedAndRestoredDuringTheFinalLibraryReadCancelsTheGrade() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.holdNext(.library)
    let write = try #require(desk.grade(.hard))
    await desk.ship.waitUntilHeld(.library)
    let before = desk.review.snapshotRevision
    await desk.ship.emitPrimary(.object(["update-review": SeerTestShip.encode([])]))
    await desk.ship.emitPrimary()
    try await seerUntil { desk.review.snapshotRevision == before + 2 }
    await desk.ship.release(.library)
    await write.value
    try await desk.waitForFace(desk.first)
    #expect(await desk.ship.posts.isEmpty)
    #expect(desk.review.done == 0)
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true]) @MainActor
func seerNewArrivalKeepsTheAssistantOnThePresentedCardUntilLeavingReview(_ checked: Bool) async throws {
    let desk = try await ReviewDesk(checksAnswers: checked)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let back = desk.review.page
    let row = try #require(desk.review.assistantRow)
    let sheet = try #require(SeerAssistantVisit(chosen: row, review: back, visit: desk.visit))
    try #require(desk.review.coverForAssistant(from: back, visit: desk.visit))
    await desk.ship.setQueue([desk.next, desk.first])
    await desk.ship.emitPrimary()
    try await seerUntil { desk.review.remaining == 2 }
    #expect(sheet.isCurrent(in: desk.store))
    #expect(!desk.review.canGrade)
    desk.review.uncoverAssistant(visit: desk.visit)
    #expect(desk.review.page == back)
    #expect(desk.review.canGrade)
    desk.review.leave(visit: desk.visit)
    desk.review.enter(desk.store, visit: UUID())
    try await desk.waitForFace(desk.next)
    #expect(desk.review.remaining == 2)
    #expect(desk.review.done == 0)
    #expect(await desk.ship.posts.isEmpty)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerCheckedShipRemovingThePresentedCardInvalidatesTheOldGrade() async throws {
    let desk = try await ReviewDesk(checksAnswers: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let back = desk.review.page
    await desk.ship.setQueue([desk.next])
    #expect(await desk.store.refreshQueue())
    #expect(desk.review.page != back)
    try await desk.waitForFace(desk.next)
    #expect(desk.review.grade(.good, from: back, visit: desk.visit) == nil)
    #expect(await desk.ship.posts.isEmpty)
}
