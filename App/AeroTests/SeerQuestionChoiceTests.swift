import AeroKit
import Foundation
import Testing
@testable import Aero

@MainActor private func expectNotSent(_ task: Task<SeerMutationOutcome, Never>?) async throws {
    let task = try #require(task)
    if case .notSent = await task.value {} else { Issue.record("An obsolete choice authorized a form") }
}

@MainActor private func history(_ action: (SeerQuestion) -> SeerAssistantAction, in rig: QuestionRig) async throws -> SeerQuestionChoice {
    let request = try await rig.choice(), questions = try await rig.store.client.questions(about: rig.card)
    let q = try #require(questions.first { $0.id == "q-one" })
    let form = action(q)
    let inputs: SeerQuestionInputs? = if case .retryQuestion = form { request.inputs } else { nil }
    return SeerQuestionChoice(chosen: request.chosen, revision: request.revision, subject: request.subject, action: form, inputs: inputs)
}

@Test @MainActor func seerPaidRequestRechecksModelAccountAndEligibleSources() async throws {
    for field: QuestionReads.Change in [.model, .account, .source, .grant, .policy] {
        let rig = try await QuestionRig(card: seerCard("~zod", "practice", "reviewed"))
        let original = try await rig.choice()
        await rig.ship.holdNext(.epoch)
        let task = try #require(rig.submit(original))
        await rig.ship.waitUntilHeld(.epoch)
        await rig.reads.change(field)
        await rig.ship.release(.epoch)
        try await expectNotSent(task)
        #expect(await rig.ship.posts.isEmpty)
        #expect(await rig.ship.receiptQueries.isEmpty)
        let fresh = try await rig.choice()
        let next = try #require(rig.submit(fresh))
        _ = await next.value
        #expect(await rig.ship.posts.map(\.route) == ["ask-card"])
        #expect(await rig.ship.posts.first?.form["context-ctx-one"] == (field == .grant ? nil : "1"))
    }

    let followed = try await QuestionRig(card: seerCard("~nec", "remote", "reviewed"))
    await followed.reads.setContextOwner(followed.card.owner)
    let wrong = try await followed.choice()
    try await expectNotSent(followed.submit(wrong))
    #expect(await followed.ship.posts.isEmpty, "The card's publisher is not the operator of a local context reference")
    #expect(await followed.ship.receiptQueries.isEmpty)
}

@Test @MainActor func seerDraftCannotFollowReplacedInputsOrRepeatAfterRecovery() async throws {
    let rig = try await QuestionRig(card: seerCard("~zod", "practice", "reviewed"))
    let first = try await rig.choice(), draft = SeerQuestionDraft()
    let message = "Why & when?"
    draft.write(message, for: first.inputs)
    await rig.reads.change(.model)
    let replacement = try await rig.choice()
    draft.observe(replacement.inputs)
    let retargeted = draft.submit(replacement, from: draft.generation, in: rig.store, while: { true })
    _ = await retargeted?.value
    #expect(retargeted == nil)
    draft.observe(first.inputs)
    let restored = draft.submit(first, from: draft.generation, in: rig.store, while: { true })
    _ = await restored?.value
    #expect(restored == nil)
    #expect(await rig.ship.posts.isEmpty)

    draft.write("", for: nil)
    draft.write(message, for: replacement.inputs)
    let generation = draft.generation
    await rig.ship.nextReceipt(.wrongOperation)
    let admitted = draft.submit(replacement, from: generation, in: rig.store, while: { true })
    let task = try #require(admitted)
    let result = await task.value
    #expect(result == .unknown)
    draft.finished(result, generation: generation)
    let check = try #require(rig.store.checkMutation())
    if case .confirmed = await check.value {} else { Issue.record("The original receipt did not confirm the request") }
    let refreshed = try await rig.choice()
    let again = draft.submit(refreshed, from: generation, in: rig.store, while: { true })
    _ = await again?.value
    #expect(again == nil)
    #expect(await rig.ship.posts.map(\.route) == ["ask-card"])
}

@Test @MainActor func seerQuestionFormsUseTheDisplayedWorkAndNeverRenderReview() async throws {
    for command in ["retry-card-question", "delete-card-question", "cancel-work"] {
        let rig = try await QuestionRig(card: seerCard("~nec", "remote", "reviewed"))
        if command == "cancel-work" { await rig.reads.setQuestion(status: "working") }
        func action(_ q: SeerQuestion) -> SeerAssistantAction {
            switch command {
            case "retry-card-question": .retryQuestion(q)
            case "delete-card-question": .deleteQuestion(q)
            default: .cancelQuestion(q, operator: rig.store.our)
            }
        }
        for field: QuestionReads.Change in [.attempt, .question, .target] {
            let old = try await history(action, in: rig)
            await rig.ship.holdNext(.epoch)
            let task = try #require(rig.submit(old))
            await rig.ship.waitUntilHeld(.epoch)
            await rig.reads.change(field)
            await rig.ship.release(.epoch)
            try await expectNotSent(task)
            #expect(await rig.ship.posts.isEmpty)
            #expect(await rig.ship.receiptQueries.isEmpty)
        }
        await rig.reads.change(.target)
        let fresh = try await history(action, in: rig)
        await rig.ship.drop(.htmlWithoutReceipt)
        let next = try #require(rig.submit(fresh))
        _ = await next.value
        let post = try #require(await rig.ship.posts.first)
        #expect(await rig.ship.posts.count == 1)
        #expect(post.route == command)
        let op = try #require(post.form["operation-id"])
        var expected = ["owner": rig.card.owner.name, "stack": rig.card.stack.rawValue, "return": "stack", "operation-id": op,
                        "idempotency-epoch": await rig.ship.epoch]
        if command == "cancel-work" {
            expected.merge(["work-kind": "question", "work-owner": rig.store.our.name, "work-scope": "root", "work-id": "q-one"]) { _, new in new }
        } else { expected["question-id"] = "q-one" }
        #expect(post.form == expected)
    }
}

@Test @MainActor func seerDirectAndRetriedEditCannotReplaceAnotherReviewSlot() async throws {
    // Our fork's row is ours. Its review slot still names the followed card.
    for checked in [false, true] {
        let rig = try await QuestionRig(card: seerCard("~zod", "remote", "reviewed"), checksAnswers: checked)
        await rig.reads.setQuestion(status: "failed", mode: "edit")
        let direct = try await rig.choice(mode: "edit")
        try await expectNotSent(rig.submit(direct))
        let retry = try await history(SeerAssistantAction.retryQuestion, in: rig)
        try await expectNotSent(rig.submit(retry))
        #expect(await rig.ship.posts.isEmpty)
        #expect(await rig.ship.receiptQueries.isEmpty)
        let readOnlyAsk = try await rig.choice()
        let ask = try #require(rig.submit(readOnlyAsk))
        _ = await ask.value
        #expect(await rig.ship.posts.map { $0.form["mode"] } == ["ask"])
    }
}

@Test @MainActor func seerOldAssistantCannotUseRestoredOrMisfiledFollowedCard() async throws {
    let rig = try await QuestionRig(card: seerCard("~nec", "remote", "reviewed"))
    let original = try await rig.choice(), root = await rig.ship.stacks
    let path = ["subs", rig.card.owner.bare, rig.card.stack.rawValue, "items", rig.card.item.rawValue]
    let gone = try seerReplacing(root, path, with: nil)
    await rig.ship.replaceStacks(gone)
    #expect(await rig.store.refreshLibrary())
    await rig.ship.replaceStacks(root)
    #expect(await rig.store.refreshLibrary())
    try await expectNotSent(rig.submit(original))
    #expect(await rig.ship.posts.isEmpty)
    let wrong = try seerReplacing(root, path + ["name"], with: .string("other"))
    await rig.ship.replaceStacks(wrong)
    #expect(await rig.store.refreshLibrary())
    let misfiled = try await rig.choice()
    try await expectNotSent(rig.submit(misfiled))
    #expect(await rig.ship.posts.isEmpty)
    await rig.ship.replaceStacks(root)
    #expect(await rig.store.refreshLibrary())
    let current = try await rig.choice()
    let ask = try #require(rig.submit(current))
    _ = await ask.value
    #expect(await rig.ship.posts.map(\.route) == ["ask-card"])
}

@Test @MainActor func seerUnseenIncarnationAndRetiredEpochCannotTakeTheDisplayedQuestion() async throws {
    for retire in [false, true] {
        let rig = try await QuestionRig(card: seerCard("~zod", "practice", "reviewed"))
        let original = try await rig.choice()
        var pin = SeerAssistantSubjectPin.unread
        let pinned = pin.accept(original.subject)
        try #require(pinned)
        // The envelope still binds the old epoch: retirement occurs during the subsequent model read,
        // before the separate versioned subject read. An envelope-only epoch comparison is insufficient.
        if retire { await rig.reads.retireOnNextModelRead(to: "~2026.12.1") }
        else { await rig.ship.holdNext(.epoch) }
        let task = try #require(rig.submit(original))
        if !retire {
            await rig.ship.waitUntilHeld(.epoch)
            await rig.ship.replaceAssistantSubject(of: rig.card)
            await rig.ship.release(.epoch)
        }
        try await expectNotSent(task)
        #expect(await rig.ship.posts.isEmpty)
        #expect(await rig.ship.receiptQueries.isEmpty)
        let next = try await rig.choice()
        #expect(original.chosen == next.chosen, "No observed library snapshot changed the selected row")
        let followedReplacement = pin.accept(next.subject)
        let rebound = pin.accept(original.subject)
        #expect(!followedReplacement)
        #expect(!rebound, "A sheet cannot be rebound, even if the subject comes back")
        var reopened = SeerAssistantSubjectPin.unread
        let freshSubject = reopened.accept(next.subject)
        try #require(freshSubject)
        let fresh = try #require(rig.submit(next))
        _ = await fresh.value
        #expect(await rig.ship.posts.map(\.route) == ["ask-card"])
    }
}

@Test @MainActor func seerCoveredReviewCannotAuthorizeAnOldPageOrStampANewHead() async throws {
    for checked in [false, true] {
        let desk = try await ReviewDesk(twoCards: true, checksAnswers: checked)
        defer { desk.running.cancel() }
        try await desk.openAndReveal()
        let page = desk.review.page
        desk.flip()
        try await desk.waitForFace(desk.first)
        desk.flip()
        try await desk.waitForFace(desk.first, revealed: true)
        #expect(!desk.review.coverForAssistant(from: page, visit: desk.visit), "The old control opened the sheet on a later, equal back")
        let presented = desk.review.page
        #expect(!desk.review.coverForAssistant(from: presented, visit: UUID()))
        try #require(desk.review.coverForAssistant(from: presented, visit: desk.visit))
        let stamps = await desk.ship.stamps
        await desk.ship.setQueue([desk.next, desk.first])
        #expect(await desk.store.refreshLibrary())
        #expect(desk.review.page == presented, "A covered Review must not start rendering the replacement head")
        #expect(!desk.review.showsAssistantCard(from: presented, visit: desk.visit))
        #expect(!desk.review.canGrade)
        desk.review.uncoverAssistant(visit: desk.visit)
        try await desk.waitForFace(desk.next)

        // The row and even the ordered head can be identical when preparation finishes. Neither
        // restores a render proof withdrawn in between. The real sheet predicate must stop the form.
        let rig = try await QuestionRig(card: desk.first, checksAnswers: checked)
        let run = Task { await rig.store.run() }
        defer { run.cancel() }
        try await seerUntil { rig.store.primaryAuthority != nil }
        let visit = UUID(), review = rig.store.review
        review.enter(rig.store, visit: visit)
        try await seerUntil { if case .card = review.page { return true }; return false }
        let origin = review.page, row = try #require(review.assistantRow)
        let sheet = try #require(SeerAssistantVisit(chosen: row, review: origin, visit: visit))
        try #require(review.coverForAssistant(from: origin, visit: visit))
        let ask = try await rig.choice()
        await rig.ship.holdNext(.epoch)
        let submission = rig.store.submit(ask.action, for: .question(ask), while: { sheet.isCurrent(in: rig.store) })
        let sending = try #require(submission)
        await rig.ship.waitUntilHeld(.epoch)
        await rig.ship.setQueue([desk.next])
        #expect(await rig.store.refreshLibrary())
        await rig.ship.setQueue([desk.first])
        #expect(await rig.store.refreshLibrary())
        await rig.ship.release(.epoch)
        try await expectNotSent(sending)
        #expect(await rig.ship.posts.isEmpty)
        #expect(await rig.ship.receiptQueries.isEmpty)
        review.uncoverAssistant(visit: visit)
        #expect(await desk.ship.stamps == stamps + 1, "Only the now visible head may be stamped")
    }
}
