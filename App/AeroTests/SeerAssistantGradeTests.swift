import Foundation
import Testing
@testable import Aero
@testable import AeroKit

@MainActor private struct EditReview {
    let rig: QuestionRig
    let store: SeerStore
    let clock: GestureClock
    let visit = UUID()
    let running: Task<Void, Never>
    var review: SeerReviewSession { store.review }

    init(_ rig: QuestionRig) async throws {
        self.rig = rig
        let clock = GestureClock()
        self.clock = clock
        let review = SeerReviewSession(now: { clock.now }, pause: { _ in }, settle: { _ in })
        let store = SeerStore(client: rig.store.client, review: review, history: rig.store.history, openWeb: {})
        self.store = store
        running = Task { await store.run() }
        try await seerUntil { store.primaryAuthority != nil && store.settledLibrary != nil }
        review.enter(store, visit: visit)
        try await seerUntil { if case let .card(face, false, _) = review.page { face.key == rig.card } else { false } }
        review.flip(from: review.page, visit: visit)
        clock.settle()
    }

    func edit() async throws -> Task<SeerMutationOutcome, Never>? {
        let form = try await rig.choice(mode: "edit")
        let shown = try #require(store.library.value?.item(rig.card))
        let choice = SeerQuestionChoice(chosen: store.choice(of: rig.card.stackKey, row: shown), revision: store.contentRevision,
                                        subject: form.subject, action: form.action, inputs: form.inputs)
        return store.submit(form.action, for: .question(choice), while: { true })
    }

    func close() async {
        store.endScope()
        running.cancel()
        await running.value
    }
}

private func fixtureHead() throws -> CardKey {
    try #require(CardKey.queue(SeerCursor(seerFixture("stacks-synthetic.json")).field("review")).first)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerAPlainGradeWaitsForTheProviderNotJustTheEditReceipt() async throws {
    let card = try fixtureHead(), rig = try await QuestionRig(card: card)
    let first = try await EditReview(rig)
    defer { first.running.cancel() }
    #expect(first.review.canGrade)
    await rig.ship.holdNext(.receipt)
    await rig.ship.nextReceipt(.wrongAction)
    let sending = try #require(try await first.edit())
    await rig.ship.waitUntilHeld(.receipt)
    #expect(!first.review.canGrade)
    #expect(first.review.grade(.easy, from: first.review.page, visit: first.visit) == nil)
    await rig.ship.release(.receipt)
    #expect(await sending.value == .unknown)
    first.store.stopWaitingForMutation()
    try await seerUntil { first.store.acceptsLibraryWrites }
    #expect(first.review.libraryHold == .assistantEdit)
    await first.close()
    let next = try await EditReview(rig)
    defer { next.running.cancel() }
    #expect(next.review.libraryHold == .assistantEdit)
    let receipt = try #require(next.store.checkAssistantRequest())
    guard case let .confirmed(found, _) = await receipt.value else { Issue.record("The edit receipt should be present"); return }
    #expect(found.action == "ask-card")
    let checks = await rig.ship.receiptQueries
    #expect(checks.count == 2 && checks.first == checks.last)
    await next.store.checkAssistantEdit(of: card)
    let premature = next.review.grade(.hard, from: next.review.page, visit: next.visit)
    await premature?.value
    #expect(premature == nil)
    #expect(await rig.ship.revlog.isEmpty)
    #expect(await rig.ship.posts.map(\.route) == ["ask-card"])
    try await rig.ship.finishProviderEdit(of: card, front: "The provider's revised front")
    await next.store.checkAssistantEdit(of: card)
    try await seerUntil {
        if case let .card(face, false, _) = next.review.page { face.item.content.front == "The provider's revised front" } else { false }
    }
    next.review.flip(from: next.review.page, visit: next.visit)
    next.clock.settle()
    let saved = try #require(next.review.grade(.good, from: next.review.page, visit: next.visit))
    await saved.value
    #expect(await rig.ship.revlog.map(\.grade) == [.good])
    #expect(await rig.ship.posts.map(\.route) == ["ask-card", "answer"])
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerAnOwnerEditWaitsForAPlainAnswerForwardedBeforeReopen() async throws {
    let card = try fixtureHead(), rig = try await QuestionRig(card: card)
    let first = try await EditReview(rig)
    defer { first.running.cancel() }
    await rig.ship.drop(.delayed, .beforeShip)
    let grade = try #require(first.review.grade(.good, from: first.review.page, visit: first.visit))
    await grade.value
    guard case .unknown = first.review.page else { Issue.record("Expected the forwarded plain answer"); return }
    let original = await rig.ship.posts
    #expect(!original.isEmpty && original.allSatisfy { $0 == original[0] && $0.route == "answer" })
    await first.close()
    let next = try await EditReview(rig)
    defer { next.running.cancel() }
    let before = await rig.ship.receiptQueries.count
    let blocked = try #require(try await next.edit())
    guard case .notSent = await blocked.value else { Issue.record("An edit went to a card whose answer could still land"); return }
    let last = await rig.ship.receiptQueries
    #expect(last.count == before + 1 && last.last?["operation-id"] == original[0].form["operation-id"])
    #expect(await rig.ship.posts == original)
    await rig.ship.deliverDelayedPost()
    #expect(await rig.ship.revlog.map(\.card) == [card])
    _ = await next.store.refreshLibrary()
    let fresh = try #require(try await next.edit())
    guard case .confirmed = await fresh.value else { Issue.record("The previous answer settled but still held the new edit"); return }
    #expect(await rig.ship.posts.map(\.route) == original.map(\.route) + ["ask-card"])
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerCheckedAnswerStillCitesItsRevisionBesideAProviderEdit() async throws {
    let card = try fixtureHead(), rig = try await QuestionRig(card: card, checksAnswers: true)
    let desk = try await EditReview(rig)
    defer { desk.running.cancel() }
    let edit = try #require(try await desk.edit())
    guard case .confirmed = await edit.value else { Issue.record("Missing edit receipt"); return }
    let revision = try #require(await rig.ship.headRevision)
    await rig.ship.holdNext(.epoch)
    let grade = try #require(desk.review.grade(.hard, from: desk.review.page, visit: desk.visit))
    await rig.ship.waitUntilHeld(.epoch)
    try await rig.ship.finishProviderEdit(of: card, front: "A different front")
    await rig.ship.release(.epoch)
    await grade.value
    #expect(await rig.ship.posts.map(\.route) == ["ask-card", "conditional-answer"])
    #expect(await rig.ship.posts.last?.form["head-revision"] == revision)
    #expect(await rig.ship.revlog.isEmpty)
    #expect(desk.review.done == 0)
}
