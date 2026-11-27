import Foundation
import Testing
@testable import Aero
@testable import AeroKit

@MainActor private func clearHistory(_ desk: ReviewDesk, _ epoch: SeerEpoch) throws -> Task<SeerMutationOutcome, Never> {
    try #require(desk.store.submit(.retireOperationEpoch, for: .history(epoch)))
}

@MainActor private func stopWaiting(_ desk: ReviewDesk) async throws {
    desk.store.stopWaitingForMutation()
    try await seerUntil { desk.store.acceptsLibraryWrites }
}

@MainActor private func reopen(_ desk: ReviewDesk) async throws -> ReviewDesk {
    desk.store.endScope()
    desk.running.cancel()
    await desk.running.value
    return try await ReviewDesk(reopening: desk)
}

private func originalQuery(_ post: SeerTestShip.Post) throws -> [String: String] {
    ["operation-id": try #require(post.form["operation-id"]), "idempotency-epoch": try #require(post.form["idempotency-epoch"])]
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerRetirementCannotEraseASuspendedOrUnconfirmedPrediction() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    let ship = desk.ship
    let epoch = try await desk.store.client.currentEpoch()
    await ship.logAnswerElsewhere(desk.first)
    try await desk.openAndReveal()
    let proposal = try await batch(on: ship)
    await ship.holdNext(.rwkvConfig)
    let sending = try #require(desk.store.submitPredictions(proposal, from: desk.visit))
    await ship.waitUntilHeld(.rwkvConfig)
    let preparing = try await clearHistory(desk, epoch).value
    #expect(await ship.posts.isEmpty)
    #expect(await ship.epoch == epoch.rawValue)
    await ship.drop(.delayed)
    await ship.release(.rwkvConfig)
    await sending.value
    guard case .notSent = preparing else { Issue.record("History cleared during prediction admission"); return }
    #expect(desk.store.predictions == .unconfirmed)
    let original = try originalQuery(#require(await ship.posts.first))
    let pending = try await clearHistory(desk, epoch).value
    guard case .notSent = pending else { Issue.record("History cleared before the original batch was settled"); return }
    #expect(await ship.receiptQueries.last == original)
    #expect(await ship.posts.map(\.route) == ["rwkv-predictions"])
    await ship.deliverDelayedPost()
    await (try #require(desk.store.checkPredictions())).value
    #expect(desk.store.predictions == .idle)
    guard case .confirmed = try await clearHistory(desk, epoch).value else { Issue.record("A settled batch still blocked clearing history"); return }
    #expect(await ship.posts.map(\.route) == ["rwkv-predictions", "retire-operation-epoch"])
    #expect(await ship.epoch != epoch.rawValue)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerOutstandingRetirementHoldsGradesAndPredictionsAfterStopWaitingAndReopen() async throws {
    for checked in [false, true] {
        let first = try await ReviewDesk(checksAnswers: checked)
        defer { first.running.cancel() }
        let ship = first.ship
        let epoch = try await first.store.client.currentEpoch()
        await ship.logAnswerElsewhere(first.first)
        try await first.openAndReveal()
        let proposal = try await batch(on: ship)
        await ship.drop(.delayed)
        await ship.holdNext(.epoch)
        let retire = try clearHistory(first, epoch)
        await ship.waitUntilHeld(.epoch)
        let prediction = first.store.submitPredictions(proposal, from: first.visit)
        await prediction?.value
        let grade = first.grade(.easy)
        await grade?.value
        #expect(prediction == nil && grade == nil)
        #expect(await ship.posts.isEmpty)
        await ship.release(.epoch)
        guard case .unknown = await retire.value else { Issue.record("Expected a delayed retirement"); return }
        let original = try originalQuery(#require(await ship.posts.first))
        try await stopWaiting(first)
        #expect(!first.review.canGrade)
        let second = try await reopen(first)
        defer { second.running.cancel() }
        second.review.enter(second.store, visit: second.visit)
        try await second.waitForFace(second.first)
        second.flip()
        try await second.waitForFace(second.first, revealed: true)
        second.clock.settle()
        let lateGrade = second.grade(.hard)
        await lateGrade?.value
        let lateBatch = second.store.submitPredictions(proposal, from: second.visit)
        await lateBatch?.value
        #expect(lateGrade == nil && lateBatch == nil)
        #expect(try await second.store.client.currentEpoch() == epoch, "Settings reads still work")
        let miss = try #require(second.store.checkMutation())
        #expect(await miss.value == .unknown)
        #expect(await ship.posts.map(\.route) == ["retire-operation-epoch"])
        #expect(await ship.receiptQueries.last == original)
        await ship.deliverDelayedPost()
        let found = try #require(second.store.checkMutation())
        guard case let .confirmed(receipt, _) = await found.value else { Issue.record("The old epoch must keep its retirement acknowledgement"); return }
        #expect(receipt.operation == original["operation-id"] && receipt.epoch == epoch.rawValue)
        #expect(await ship.epoch != epoch.rawValue)
        if checked {
            try await second.waitForFace(second.first)
            second.flip()
        }
        second.clock.settle()
        try await seerUntil { second.review.canGrade }
        await (try #require(second.grade(.good))).value
        #expect(await ship.revlog.last?.grade == .good)
        #expect(await ship.posts.map(\.route) == ["retire-operation-epoch", checked ? "conditional-answer" : "answer"])
    }
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerRetirementChecksTheOriginalGradeAfterReopen() async throws {
    for checked in [false, true] {
        let first = try await ReviewDesk(checksAnswers: checked)
        defer { first.running.cancel() }
        let ship = first.ship
        let epoch = try await first.store.client.currentEpoch()
        try await first.openAndReveal()
        await ship.drop(.delayed)
        await ship.holdNext(.receipt)
        let answer = try #require(first.grade(.good))
        await ship.waitUntilHeld(.receipt)
        let original = try originalQuery(#require(await ship.posts.first))
        let second = try await reopen(first)
        defer { second.running.cancel() }
        let missing = try await clearHistory(second, epoch).value
        await ship.release(.receipt)
        await answer.value
        guard case .notSent = missing else { Issue.record("History cleared while an answer could still arrive"); return }
        #expect(await ship.epoch == epoch.rawValue)
        #expect(await ship.receiptQueries == [original, original])
        await ship.deliverDelayedPost()
        let found = try await clearHistory(second, epoch).value
        guard case .notSent = found else { Issue.record("Finding the grade must not also erase its result"); return }
        #expect(await ship.revlog.map(\.grade) == [.good])
        #expect(await ship.posts.count == 1)
        #expect(await ship.receiptQueries.last == original)
        guard case .confirmed = try await clearHistory(second, epoch).value else { Issue.record("The matched answer no longer holds retirement"); return }
        #expect(await ship.posts.map(\.route) == [checked ? "conditional-answer" : "answer", "retire-operation-epoch"])
    }
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerRetirementRecoversAnAbandonedLibraryFormInsteadOfClearingIt() async throws {
    let first = try await ReviewDesk()
    defer { first.running.cancel() }
    let ship = first.ship
    let epoch = try await first.store.client.currentEpoch()
    let name = try StackName("previous")
    await ship.drop(.delayed)
    let add = try #require(first.store.submit(.newStack(id: name, title: "Previous")))
    #expect(await add.value == .unknown)
    let original = try originalQuery(#require(await ship.posts.first))
    try await stopWaiting(first)
    let second = try await reopen(first)
    defer { second.running.cancel() }
    #expect(try await clearHistory(second, epoch).value == .unknown)
    #expect(await ship.receiptQueries == [original, original])
    #expect(await ship.posts.map(\.route) == ["new-stack"])
    await ship.deliverDelayedPost()
    let check = try #require(second.store.checkMutation())
    guard case let .confirmed(receipt, refreshed: true) = await check.value else { Issue.record("No readback of the late stack"); return }
    #expect(receipt.action == "new-stack" && receipt.operation == original["operation-id"])
    #expect(second.store.library.value?.own[name] != nil)
    guard case .confirmed = try await clearHistory(second, epoch).value else { Issue.record("Expected a newly confirmed retirement"); return }
    #expect(await ship.posts.map(\.route) == ["new-stack", "retire-operation-epoch"])
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerLibraryFormCannotConsumeARetirementReceipt() async throws {
    let first = try await ReviewDesk()
    defer { first.running.cancel() }
    let ship = first.ship, old = try await first.store.client.currentEpoch()
    await ship.drop(.delayed)
    #expect(try await clearHistory(first, old).value == .unknown)
    try await stopWaiting(first)
    let second = try await reopen(first)
    defer { second.running.cancel() }
    await ship.deliverDelayedPost()
    let action = SeerAction.newStack(id: try StackName("notes"), title: "Notes")
    #expect(second.store.libraryActionsDisabled)
    let attempted = second.store.submit(action)
    _ = await attempted?.value
    #expect(attempted == nil, "A library draft must not dismiss on the receipt for Clear history")
    #expect(await ship.posts.map(\.route) == ["retire-operation-epoch"])
    let check = try #require(second.store.checkMutation())
    guard case let .confirmed(retirement, _) = await check.value else { Issue.record("Missing retirement acknowledgement"); return }
    #expect(retirement.action == "retire-operation-epoch")
    let create = try #require(second.store.submit(action))
    guard case let .confirmed(receipt, refreshed: true) = await create.value else { Issue.record("Missing library readback"); return }
    #expect(receipt.action == "new-stack")
    #expect(await ship.posts.map(\.route) == ["retire-operation-epoch", "new-stack"])
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerFullReceiptBudgetCannotRefuseADelayedRetirement() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let ship = desk.ship
    let epoch = try await desk.store.client.currentEpoch()
    await ship.fillReceiptBudget()
    await ship.drop(.delayed)
    #expect(try await clearHistory(desk, epoch).value == .unknown)
    #expect(!desk.review.canGrade)
    let original = try originalQuery(#require(await ship.posts.first))
    await ship.deliverDelayedPost()
    let check = try #require(desk.store.checkMutation())
    guard case let .confirmed(receipt, _) = await check.value else { Issue.record("Clearing a full history did not retain its own acknowledgement"); return }
    #expect(receipt.epoch == epoch.rawValue && receipt.operation == original["operation-id"])
    #expect(await ship.receiptQueries == [original, original])
    #expect(await ship.epoch != epoch.rawValue)
    #expect(await ship.posts.map(\.route) == ["retire-operation-epoch"])
    await ship.fillReceiptBudget()
    await ship.drop(.htmlWithoutReceipt)
    let current = try await desk.store.client.currentEpoch()
    guard case .refused = try await clearHistory(desk, current).value else {
        Issue.record("A completed page and a missing receipt in the still-current full epoch did not clear history")
        return
    }
    #expect(await ship.epoch == current.rawValue)
    #expect(!desk.store.mutationPending && !desk.store.mutationNeedsSettings)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerClearingHistoryWithdrawsTheOldCheckedFace() async throws {
    for otherClear in [false, true] {
        let desk = try await ReviewDesk(checksAnswers: true)
        defer { desk.running.cancel() }
        try await desk.openAndReveal()
        let presented = desk.review.page
        let epoch = try await desk.store.client.currentEpoch()
        if otherClear {
            await desk.ship.drop(.delayed)
            #expect(try await clearHistory(desk, epoch).value == .unknown)
            await desk.ship.retire(to: "~2027.1.1")
            let check = try #require(desk.store.checkMutation())
            #expect(await check.value == .unknown, "Expiry is not confirmation of this retirement")
        } else {
            guard case .confirmed = try await clearHistory(desk, epoch).value else { Issue.record("The clear did not apply"); return }
        }
        let stale = desk.review.grade(.easy, from: presented, visit: desk.visit)
        await stale?.value
        #expect(stale == nil)
        #expect(await desk.ship.posts.map(\.route) == ["retire-operation-epoch"])
        try await desk.waitForFace(desk.first)
        desk.flip()
        desk.clock.settle()
        try await seerUntil { desk.review.canGrade }
        await (try #require(desk.grade(.hard))).value
        #expect(await desk.ship.revlog.map(\.grade) == [.hard])
    }
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerDeferredHandoffWaitsForAnAbandonedRetirementReceipt() async throws {
    var opened = 0
    let desk = try await ReviewDesk(openWeb: { opened += 1 })
    defer { desk.running.cancel() }
    let ship = desk.ship
    let epoch = try await desk.store.client.currentEpoch()
    await ship.drop(.delayed)
    #expect(try await clearHistory(desk, epoch).value == .unknown)
    let original = try originalQuery(#require(await ship.posts.first))
    await ship.emitTile(.object(["review": .string("not a count")]))
    try await seerUntil { !desk.store.libraryWritesInScope }
    await ship.holdNext(.library)
    desk.store.stopWaitingForMutation()
    await ship.waitUntilHeld(.library)
    #expect(opened == 0)
    let miss = desk.store.checkMutation()
    let outcome = await miss?.value
    await ship.release(.library)
    #expect(outcome == .unknown && opened == 0)
    await ship.deliverDelayedPost()
    let found = try #require(desk.store.checkMutation())
    guard case .confirmed = await found.value else { Issue.record("Lost the receipt during handoff"); return }
    #expect(opened == 1)
    #expect(await ship.receiptQueries == [original, original, original])
    #expect(await ship.posts.map(\.route) == ["retire-operation-epoch"])
}
