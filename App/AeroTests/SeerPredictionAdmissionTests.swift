import Foundation
import Testing
@testable import Aero
@testable import AeroKit

@Test(.timeLimit(.minutes(1)), arguments: ["tile-first", "unknown-first"]) @MainActor
func seerDeferredHandoffKeepsTheOriginalPredictionReceipt(_ order: String) async throws {
    var webOpens = 0
    let desk = try await ReviewDesk(twoCards: true, openWeb: { webOpens += 1 })
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let publisher = try #require(desk.store.library.value?.followed.keys.first)
    await desk.ship.nextReceipt(.wrongOperation)
    let follow = try #require(desk.store.submit(.follow(ship: publisher.owner, stack: publisher.name)))
    #expect(await follow.value == .unknown)
    #expect(desk.review.canGrade)

    await desk.ship.logAnswerElsewhere(desk.next)
    await desk.ship.rankAcceptedBatches([desk.next, desk.first])
    let proposal = try await batch(on: desk.ship)
    let lookup = ["idempotency-epoch": proposal.epoch.rawValue, "operation-id": proposal.operation.rawValue]
    await desk.ship.drop(.delayed)
    await desk.ship.deliverDelayedPost(beforeNext: "answer")
    if order == "tile-first" { await desk.ship.holdNext(.receipt) }
    let sending = try #require(desk.store.submitPredictions(proposal, from: desk.visit))
    if order == "tile-first" { await desk.ship.waitUntilHeld(.receipt) } else { await sending.value }
    await desk.ship.emitTile(.object(["review": .string("seven")]))
    try await seerUntil { !desk.store.libraryWritesInScope }
    if order == "tile-first" { await desk.ship.release(.receipt); await sending.value }
    #expect(webOpens == 0)

    let before = await desk.ship.receiptQueries.count
    let miss = desk.store.checkPredictions()
    await miss?.value
    #expect(await Array(desk.ship.receiptQueries.dropFirst(before)) == [lookup], "Check result must read the original receipt even during handoff")
    let unsafeGrade = desk.grade(.good)
    await unsafeGrade?.value
    #expect(unsafeGrade == nil)
    #expect(await desk.ship.posts.map(\.route) == ["import", "rwkv-predictions"], "A receipt miss is not permission to grade")
    guard unsafeGrade == nil else { return } // The delayed packet landed ahead of this answer.

    if order == "unknown-first" {
        // Even when Follow no longer holds the handoff, the web must not take over an unresolved batch.
        let check = try #require(desk.store.checkMutation())
        _ = await check.value
        #expect(!desk.store.mutationPending && webOpens == 0)
    }
    await desk.ship.deliverDelayedPost()
    let previous = await desk.ship.receiptQueries.count
    let found = try #require(desk.store.checkPredictions())
    await found.value
    #expect(await Array(desk.ship.receiptQueries.dropFirst(previous)) == [lookup])
    #expect(desk.store.predictions == .idle)
    #expect(await desk.ship.posts.map(\.route) == ["import", "rwkv-predictions"])
    if order == "tile-first" {
        try await desk.waitForFace(desk.next)
        desk.flip()
        desk.clock.settle()
        let grade = try #require(desk.grade(.good))
        await grade.value
        #expect(await desk.ship.revlog.last?.card == desk.next)
        #expect(await desk.ship.posts.map(\.route) == ["import", "rwkv-predictions", "answer"])
        let check = try #require(desk.store.checkMutation())
        _ = await check.value
    }
    #expect(webOpens == 1)
}

@Test(.timeLimit(.minutes(1)), arguments: ["confirmed", "back"]) @MainActor
func seerPredictionRechecksTheInputAndVisitAfterAnAnswerLookup(_ event: String) async throws {
    let desk = try await ReviewDesk(twoCards: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.logAnswerElsewhere(desk.next)
    await desk.ship.drop(.delayed)
    await desk.ship.holdNext(.receipt)
    let grade = try #require(desk.grade(.good))
    await desk.ship.waitUntilHeld(.receipt)
    await desk.ship.setQueue([desk.next, desk.first])
    await desk.ship.release(.receipt)
    await grade.value
    try #require(desk.review.canLeaveUnconfirmed)
    desk.leaveUnconfirmed()
    try await desk.waitForFace(desk.next)
    desk.review.leaveRoute()
    await desk.ship.setQueue([desk.first, desk.next])
    let visit = UUID()
    desk.review.enter(desk.store, visit: visit)
    try await desk.waitForFace(desk.first)
    let proposal = try await batch(on: desk.ship)
    await desk.ship.holdNext(.receipt)
    let run = try #require(desk.store.submitPredictions(proposal, from: visit))
    await desk.ship.waitUntilHeld(.receipt)
    if event == "back" {
        desk.review.leaveRoute()
        await desk.ship.refuse("answer", status: "invalid", reason: "action-trapped")
    }
    await desk.ship.deliverDelayedPost()
    await desk.ship.release(.receipt)
    await run.value
    #expect(await desk.ship.posts.map(\.route) == ["answer"], "The batch must not go with the old input or from a retired visit")
    #expect(await desk.ship.revlog.map(\.card) == (event == "back" ? [desk.next] : [desk.next, desk.first]))
    let liveVisit = desk.review.visit ?? UUID()
    desk.review.enter(desk.store, visit: liveVisit)
    let fresh = try #require(desk.store.submitPredictions(try await batch(on: desk.ship), from: liveVisit))
    await fresh.value
    #expect(await desk.ship.posts.map(\.route) == ["answer", "rwkv-predictions"])
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerBackAfterPredictionDispatchKeepsReceiptRecovery() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.logAnswerElsewhere(desk.first)
    let proposal = try await batch(on: desk.ship)
    await desk.ship.drop(.delayed)
    await desk.ship.holdNext(.receipt)
    let send = try #require(desk.store.submitPredictions(proposal, from: desk.visit))
    await desk.ship.waitUntilHeld(.receipt)
    desk.review.leaveRoute()
    await desk.ship.deliverDelayedPost()
    await desk.ship.release(.receipt)
    await send.value
    #expect(desk.store.predictions == .idle)
    #expect(await desk.ship.posts.map(\.body) == [proposal.body])
    #expect(await desk.ship.receiptQueries == [["idempotency-epoch": proposal.epoch.rawValue, "operation-id": proposal.operation.rawValue]])
}

@Test(.timeLimit(.minutes(1)), arguments: ["pending", "left", "back"]) @MainActor
func seerPredictionChecksAdmissionAfterTheFinalConfigRead(_ state: String) async throws {
    let desk = try await ReviewDesk(twoCards: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.logAnswerElsewhere(desk.next)
    let proposal = try await batch(on: desk.ship)
    await desk.ship.holdNext(.rwkvConfig)
    let run = try #require(desk.store.submitPredictions(proposal, from: desk.visit))
    await desk.ship.waitUntilHeld(.rwkvConfig)
    var answer: Task<Void, Never>?
    if state == "back" {
        desk.review.leaveRoute()
    } else {
        await desk.ship.drop(.delayed)
        await desk.ship.holdNext(.receipt)
        let grade = try #require(desk.grade(.good))
        answer = grade
        await desk.ship.waitUntilHeld(.receipt)
        if state == "left" {
            await desk.ship.setQueue([desk.next, desk.first])
            await desk.ship.release(.receipt)
            await grade.value
            try #require(desk.review.canLeaveUnconfirmed)
            desk.leaveUnconfirmed()
            try await desk.waitForFace(desk.next)
        }
    }
    await desk.ship.release(.rwkvConfig)
    await run.value
    #expect(await desk.ship.posts.map(\.route) == (state == "back" ? [] : ["answer"]))
    if state == "pending" {
        await desk.ship.deliverDelayedPost()
        await desk.ship.release(.receipt)
        await answer?.value
    }
}

@Test @MainActor func seerOnlyDispatchedPredictionPairsAreRemembered() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.logAnswerElsewhere(desk.first)
    let proposal = try await batch(on: desk.ship)
    await desk.ship.drop(.notAdmitted)
    let unsent = try #require(desk.store.submitPredictions(proposal, from: desk.visit))
    await unsent.value
    #expect(await desk.ship.posts.isEmpty)
    await desk.ship.refuse("rwkv-predictions", status: "conflict", reason: "stale-predictions")
    let refused = try #require(desk.store.submitPredictions(proposal, from: desk.visit))
    await refused.value
    desk.review.leaveRoute()
    let visit = UUID()
    desk.review.enter(desk.store, visit: visit)
    let duplicate = desk.store.submitPredictions(proposal, from: visit)
    await duplicate?.value
    #expect(await desk.ship.posts.map(\.body) == [proposal.body])
    await desk.ship.retire(to: "~2026.11.24")
    let renewed = try await batch(on: desk.ship)
    #expect(renewed.operation == proposal.operation && renewed.epoch != proposal.epoch)
    let send = try #require(desk.store.submitPredictions(renewed, from: visit))
    await send.value
    #expect(await desk.ship.posts.map(\.body) == [proposal.body, renewed.body])
}
