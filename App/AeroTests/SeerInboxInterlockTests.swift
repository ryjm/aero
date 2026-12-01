import AeroKit
import Foundation
import Testing
@testable import Aero

/// A displayed, single queue-card plan. Its receipt alone may move the head, even after native Seer is reopened.
@MainActor private struct QueueApproval {
    let plan: SeerPlanPreview
    let epoch: SeerEpoch
    let action = SeerAction.inbox(.applyChange("queue-change", digest: "0xcafe"))

    init(_ card: CardKey, in desk: ReviewDesk) async throws {
        try await self.init(card, store: desk.store, ship: desk.ship)
    }

    init(_ card: CardKey, store: SeerStore, ship: SeerTestShip) async throws {
        let library = try await store.client.library()
        let stack = try #require(library.own[card.stack]), row = try #require(stack.item(named: card.item))
        let name = JSONValue.string(card.stack.rawValue), id = JSONValue.string(card.item.rawValue), owner = JSONValue.string(card.owner.name)
        let face = JSONValue.object(["title": .string(row.content.title), "front": .string(row.content.front), "back": .string(row.content.back)])
        let projection = JSONValue.object([
            "schema_version": .int(3), "status": .string("ok"), "validation_status": .string("ok"), "reason": .string("ok"),
            "digest": .string("0xcafe"), "detail_ref": .string("0xcafe"), "complete": .bool(true), "automatic_grades": .int(0),
            "affected_count": .int(2), "diff_count": .int(1), "omitted_affected": .int(0), "omitted_diffs": .int(0),
            "learning_state": .string("preserved-for-surviving-cards"),
            "affected": .array([.object(["kind": .string("stack"), "owner": owner, "id": name, "scope": .string("root")]),
                                .object(["kind": .string("card"), "owner": owner, "scope": name, "id": id])]),
            "diffs": .array([.object(["operation": .string("queue-card"), "stack_id": name, "card_id": id, "before": face, "after": face,
                                     "review_effect": .string(stack.slots[card.item] == nil ? "queued" : "unchanged"),
                                     "learning_state": .string("preserved")])])
        ])
        plan = try SeerPlanPreview(projection, owner: card.owner)
        epoch = try await store.client.currentEpoch()
        await ship.offerQueueChange("queue-change", digest: plan.digest, card: card)
    }

    func submit(to store: SeerStore) -> Task<SeerMutationOutcome, Never>? {
        let choice = SeerInboxChoice(epoch: epoch, revision: store.contentRevision, plan: plan) { candidate, _ in candidate == action }
        return store.submitInbox(action, for: choice, while: { true })
    }
}

@MainActor private func unqueueFirst(_ desk: ReviewDesk) async throws -> QueueApproval {
    let root = await desk.ship.stacks
    await desk.ship.setQueue([desk.next])
    await desk.ship.replaceStacks(try seerReplacing(root, ["pubs", desk.first.stack.rawValue, "review-items", desk.first.item.rawValue], with: nil))
    try #require(await desk.store.refreshLibrary())
    return try await QueueApproval(desk.first, in: desk)
}

@MainActor private func reveal(_ card: CardKey, in desk: ReviewDesk) async throws {
    desk.review.enter(desk.store, visit: desk.visit)
    try await desk.waitForFace(card)
    desk.flip()
    try await desk.waitForFace(card, revealed: true)
    desk.clock.settle()
}

struct SeerInboxInterlockTests {
    @Test(arguments: [false, true]) @MainActor func reopenedReviewChecksOnlyTheForwardedApproval(_ checked: Bool) async throws {
        let first = try await ReviewDesk(checksAnswers: checked)
        defer { first.running.cancel() }
        let approval = try await unqueueFirst(first)
        try await reveal(first.next, in: first)
        await first.ship.drop(.delayed)
        let unknown = try #require(approval.submit(to: first.store))
        #expect(await unknown.value == .unknown)
        let original = try #require(await first.ship.posts.first)
        var lookups = [try receiptQuery(for: original)]
        first.store.stopWaitingForMutation()
        first.store.endScope()
        first.running.cancel()
        await first.running.value
        let second = try await ReviewDesk(reopening: first)
        defer { second.running.cancel() }
        try await reveal(second.next, in: second)
        await second.ship.deliverDelayedPost(beforeNext: checked ? "conditional-answer" : "answer")
        let lateGrade = second.grade(.good)
        await lateGrade?.value
        #expect(await second.ship.revlog.isEmpty)
        if checked {
            // Only a plain grade waits for the forwarded approval. A checked one cites the head it was shown; the late
            // approval moved that head first, so the ship refuses the grade and records nothing.
            let answer = try #require(await second.ship.posts.last)
            #expect(lateGrade != nil)
            #expect(await second.ship.posts == [original, answer])
            #expect(answer.route == "conditional-answer")
            #expect(await second.ship.storedReceipt(try #require(answer.form["operation-id"])) == ["conflict", "review-head-moved", "none"])
            #expect(second.review.message == SeerReviewSession.cardChanged)
            lookups.append(try receiptQuery(for: answer))
        } else {
            #expect(lateGrade == nil)
            #expect(await second.ship.posts == [original])
            guard lateGrade == nil else { return }
            let miss = try #require(second.store.checkMutation())
            #expect(await miss.value == .unknown)
            await second.ship.deliverDelayedPost()
        }
        let known = try #require(second.store.checkMutation())
        guard case let .confirmed(receipt, true) = await known.value else { Issue.record("The approval receipt should reload the library"); return }
        #expect(receipt.plan == approval.plan.digest)
        #expect(await second.ship.receiptQueries.allSatisfy { lookups.contains($0) })
        try await second.waitForFace(second.first)
        #expect(!second.review.canGrade)
        second.flip(); second.clock.settle()
        let fresh = try #require(second.grade(.hard))
        await fresh.value
        #expect(await second.ship.revlog.map(\.servedHead) == [second.first])
    }

    @Test @MainActor func approvalHoldsCheckedGradesOnlyWhileItIsSent() async throws {
        let first = try await ReviewDesk(checksAnswers: true)
        defer { first.running.cancel() }
        let approval = try await unqueueFirst(first)
        let card = first.next
        try await reveal(card, in: first)
        #expect(first.store.canPredict(from: first.visit))
        await first.ship.drop(.delayed)
        await first.ship.holdNext(.receipt)
        let sending = try #require(approval.submit(to: first.store))
        await first.ship.waitUntilHeld(.receipt)
        #expect(first.store.mutationGradeHold(of: card, checked: true) == .sending)
        #expect(first.store.mutationGradeHold(of: card, checked: false) == .sending)
        #expect(!first.store.canPredict(from: first.visit))
        await first.ship.release(.receipt)
        #expect(await sending.value == .unknown)
        // Unsettled, the approval holds plain grades and predictions. A checked grade goes; the ship checks its head.
        #expect(first.store.mutationGradeHold(of: card, checked: true) == nil)
        #expect(first.store.mutationGradeHold(of: card, checked: false) == .unconfirmed)
        #expect(!first.store.canPredict(from: first.visit))
        first.store.stopWaitingForMutation()
        first.store.endScope()
        first.running.cancel()
        await first.running.value
        let second = try await ReviewDesk(reopening: first)
        defer { second.running.cancel() }
        try await reveal(card, in: second)
        #expect(second.store.mutationGradeHold(of: card, checked: true) == nil)
        #expect(second.review.canGrade)
        #expect(second.store.mutationGradeHold(of: card, checked: false) == .unconfirmed)
        #expect(!second.store.canPredict(from: second.visit))
        await second.ship.deliverDelayedPost()
        let check = try #require(second.store.checkMutation())
        guard case .confirmed = await check.value else { Issue.record("Expected the original approval receipt"); return }
        #expect(second.store.mutationGradeHold(of: card, checked: false) == nil)
        #expect(second.store.canPredict(from: second.visit))
    }

    @Test @MainActor func approvalWaitsForThePlainAnswerFromThePreviousOpen() async throws {
        let first = try await ReviewDesk()
        defer { first.running.cancel() }
        let approval = try await unqueueFirst(first)
        try await reveal(first.next, in: first)
        await first.ship.drop(.delayed)
        await first.ship.holdNext(.receipt)
        let answer = try #require(first.grade(.good))
        await first.ship.waitUntilHeld(.receipt)
        first.store.endScope(); first.running.cancel(); await first.running.value
        let second = try await ReviewDesk(reopening: first)
        defer { second.running.cancel() }
        let premature = try #require(approval.submit(to: second.store))
        if case .notSent = await premature.value {} else { Issue.record("Approval passed a forwarded answer") }
        #expect(await second.ship.posts.map(\.route) == ["answer"])
        await second.ship.deliverDelayedPost()
        await second.ship.release(.receipt); await answer.value
        #expect(await second.ship.revlog.map(\.servedHead) == [second.next])
        let fresh = try #require(approval.submit(to: second.store))
        guard case .confirmed = await fresh.value else { Issue.record("The answered card no longer holds the plan"); return }
        #expect(await second.ship.posts.map(\.route) == ["answer", "apply-change"])
        #expect(await second.ship.queue.first == second.first)
    }

    @Test(arguments: [false, true]) @MainActor func predictionsAndApprovalsCheckWithoutCrossing(_ predictionFirst: Bool) async throws {
        let desk = try await ReviewDesk()
        defer { desk.running.cancel() }
        let approval = try await unqueueFirst(desk)
        await desk.ship.logAnswerElsewhere(desk.next)
        try await reveal(desk.next, in: desk)
        let batch = try await batch(on: desk.ship)
        await desk.ship.drop(.delayed)
        if predictionFirst {
            let sent = try #require(desk.store.submitPredictions(batch, from: desk.visit)); await sent.value
            #expect(desk.store.predictions == .unconfirmed)
            let stopped = try #require(approval.submit(to: desk.store))
            if case .notSent = await stopped.value {} else { Issue.record("Applied a change beside an unsettled prediction") }
            #expect(await desk.ship.posts.map(\.route) == ["rwkv-predictions"])
            await desk.ship.deliverDelayedPost(); await desk.store.checkPredictions()?.value
            let fresh = try #require(approval.submit(to: desk.store))
            guard case .confirmed = await fresh.value else { Issue.record("A settled prediction still holds the change"); return }
            #expect(await desk.ship.posts.map(\.route) == ["rwkv-predictions", "apply-change"])
        } else {
            let pending = try #require(approval.submit(to: desk.store))
            let early = desk.store.submitPredictions(batch, from: desk.visit)
            await early?.value
            #expect(early == nil)
            #expect(await pending.value == .unknown)
            desk.store.stopWaitingForMutation()
            try await seerUntil { desk.store.acceptsLibraryWrites }
            let late = desk.store.submitPredictions(batch, from: desk.visit)
            await late?.value
            #expect(late == nil)
            #expect(await desk.ship.posts.map(\.route) == ["apply-change"])
            await desk.ship.deliverDelayedPost()
            let check = try #require(desk.store.checkPreviousInboxRequest())
            guard case .confirmed = await check.value else { Issue.record("Expected the original plan receipt"); return }
            let valid = try #require(desk.store.submitPredictions(batch, from: desk.visit)); await valid.value
            #expect(await desk.ship.posts.map(\.route) == ["apply-change", "rwkv-predictions"])
        }
    }

    @Test @MainActor func checkingAnotherFormsReceiptCannotCreateOrRetireADraft() async throws {
        let first = try await ReviewDesk()
        defer { first.running.cancel() }
        let action = SeerAction.inbox(.beginCapture(title: "Compass", goal: "Bearings", source: "Field notes"))
        let epoch = try await first.store.client.currentEpoch()
        let shown = SeerInboxChoice(epoch: epoch, revision: first.store.contentRevision) { candidate, _ in candidate == action }
        await first.ship.drop(.notAdmitted)
        let notAdmitted = first.store.submitInbox(action, for: shown, while: { true })
        let unsent = try #require(notAdmitted)
        if case .notSent = await unsent.value {} else { Issue.record("A transport refusal is not a dispatch") }
        #expect(await first.ship.receiptQueries.isEmpty)
        await first.ship.drop(.delayed)
        let sending = first.store.submitInbox(action, for: shown, while: { true })
        let delayed = try #require(sending)
        #expect(await delayed.value == .unknown)
        first.store.stopWaitingForMutation(); first.store.endScope(); first.running.cancel(); await first.running.value
        let second = try await ReviewDesk(reopening: first)
        defer { second.running.cancel() }
        let original = try #require(await second.ship.posts.first)
        let queries = await second.ship.receiptQueries
        let clear = second.store.submit(.retireOperationEpoch, for: .history(epoch))
        _ = await clear?.value
        #expect(clear == nil)
        let new = second.store.submitInbox(action, for: shown, while: { true })
        _ = await new?.value
        #expect(new == nil)
        #expect(await second.ship.receiptQueries == queries)
        #expect(await second.ship.posts == [original])
        await second.ship.deliverDelayedPost()
        let recovery = try #require(second.store.checkPreviousInboxRequest())
        guard case let .confirmed(receipt, _) = await recovery.value else { Issue.record("Original draft was not recovered"); return }
        #expect(receipt.operation == original.form["operation-id"] && receipt.epoch == original.form["idempotency-epoch"])
        #expect(await second.ship.inboxDrafts.values.sorted() == ["Compass"])
        #expect(await second.ship.posts == [original])
    }

    @Test @MainActor func approvalWaitsForTheProviderAndThenRequiresTheEditedFace() async throws {
        let root = try seerFixture("stacks-synthetic.json")
        let card = try #require(CardKey.queue(SeerCursor(root).field("review")).first)
        let rig = try await QuestionRig(card: card)
        let approval = try await QueueApproval(card, store: rig.store, ship: rig.ship)
        let request = try await rig.choice(mode: "edit")
        let edit = try #require(rig.submit(request))
        guard case .confirmed = await edit.value else { Issue.record("Expected a provider edit to be admitted"); return }
        let early = try #require(approval.submit(to: rig.store))
        if case .notSent = await early.value {} else { Issue.record("The request receipt is not completion of the edit") }
        #expect(await rig.ship.posts.map(\.route) == ["ask-card"])
        try await rig.ship.finishProviderEdit(of: card, front: "Revised question")
        let obsolete = try #require(approval.submit(to: rig.store))
        if case .notSent = await obsolete.value {} else { Issue.record("A new face used the old plan") }
        #expect(await rig.ship.posts.map(\.route) == ["ask-card"])
        let revised = try await QueueApproval(card, store: rig.store, ship: rig.ship)
        let fresh = try #require(revised.submit(to: rig.store))
        guard case .confirmed = await fresh.value else { Issue.record("Expected the revised plan to apply"); return }
        #expect(await rig.ship.posts.map(\.route) == ["ask-card", "apply-change"])
    }

    @Test @MainActor func approvalNeverQueuesOverThePublishersSlotInACopy() async throws {
        let desk = try await ReviewDesk()
        defer { desk.running.cancel() }
        let copy = try #require(desk.store.library.value?.own[try StackName("remote")])
        let slot = try #require(copy.slots.first), publisher = slot.value
        let ourCard = CardKey(owner: desk.store.our, stack: copy.key.name, item: slot.key)
        #expect(ourCard != publisher)
        await desk.ship.setQueue([publisher])
        let approval = try await QueueApproval(ourCard, in: desk)
        let stopped = try #require(approval.submit(to: desk.store))
        if case .notSent = await stopped.value {} else { Issue.record("The approval replaced the publisher's review slot") }
        #expect(await desk.ship.posts.isEmpty)
        #expect(await desk.ship.receiptQueries.isEmpty)
        #expect(await desk.ship.queue == [publisher])
        await desk.ship.setQueue([])
        let slots = ["pubs", copy.key.name.rawValue, "review-items", slot.key.rawValue]
        await desk.ship.replaceStacks(try seerReplacing(await desk.ship.stacks, slots, with: nil))
        let safe = try await QueueApproval(ourCard, in: desk)
        let accepted = try #require(safe.submit(to: desk.store))
        guard case .confirmed = await accepted.value else { Issue.record("A free review slot should accept its own row"); return }
        #expect(await desk.ship.queue == [ourCard])
        #expect(await desk.ship.posts.map(\.route) == ["apply-change"])
    }
}
