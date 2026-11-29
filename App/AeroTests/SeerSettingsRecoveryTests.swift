import Foundation
import Testing
@testable import Aero
@testable import AeroKit

@Test(.timeLimit(.minutes(1))) @MainActor
func seerUnconfirmedSettingsSlotChecksOnlyTheOriginalProviderRequest() async throws {
    for close in [false, true] {
        let first = try await ReviewDesk()
        defer { first.running.cancel() }
        let ship = first.ship
        let epoch = try await first.store.client.currentEpoch()
        func account(_ provider: SeerProvider) -> SeerSettingsChoice {
            .account(SeerProviderChoice(epoch: epoch, provider: provider, slot: nil, login: nil))
        }
        await ship.refuse("request-login", status: "blocked", reason: "action-not-applicable")
        await ship.drop(.delayed)
        let initial = try #require(first.store.submit(.requestLogin(.codex), for: account(.codex)))
        #expect(await initial.value == .unknown)
        let firstForm = try #require(await ship.posts.first?.form)
        let original = ["idempotency-epoch": epoch.rawValue, "operation-id": try #require(firstForm["operation-id"])]
        let live: ReviewDesk
        if close {
            first.store.endScope()
            first.running.cancel()
            await first.running.value
            live = try await ReviewDesk(reopening: first)
        } else {
            first.store.stopWaitingForMutation()
            try await seerUntil { first.store.acceptsLibraryWrites }
            live = first
        }
        defer { live.running.cancel() }
        try await live.openAndReveal()
        #expect(live.review.canGrade)
        let other = try #require(live.store.submit(.requestLogin(.claude), for: account(.claude)))
        guard case .refused = await other.value else { Issue.record("The other provider should reach its own refusal"); return }
        let before = await ship.receiptQueries.count
        // A different command for the same provider would also change its sign-in. This tap checks the first one instead.
        let blocked = try #require(live.store.submit(.importAccount(.codex, credentials: ""), for: account(.codex)))
        #expect(await blocked.value == .unknown)
        #expect(await Array(ship.receiptQueries.dropFirst(before)) == [original])
        #expect(await ship.posts.map { $0.form["provider"] } == ["codex", "claude"])
        #expect(live.review.canGrade)
        live.store.stopWaitingForMutation()
        try await seerUntil { live.store.acceptsLibraryWrites }
        await ship.deliverDelayedPost()
        let revision = live.store.contentRevision
        let recovered = try #require(live.store.submit(.requestLogin(.codex), for: account(.codex)))
        guard case .refused = await recovered.value else { Issue.record("Expected the original refusal"); return }
        #expect(live.store.contentRevision > revision)
        #expect(await ship.receiptQueries.last == original)
        #expect(await ship.posts.count == 2, "Finding a refusal must not send a replacement")
        let fresh = try #require(live.store.submit(.requestLogin(.codex), for: account(.codex)))
        _ = await fresh.value
        #expect(await ship.posts.map { $0.form["provider"] } == ["codex", "claude", "codex"])
        #expect(await ship.posts.last?.form["operation-id"] != original["operation-id"])
    }
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerFindingTheOriginalMaintenanceSuccessDoesNotSubmitAgain() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    let ship = desk.ship
    let epoch = try await desk.store.client.currentEpoch()
    await ship.drop(.delayed)
    let first = try #require(desk.store.submit(.collectRetained, for: .collection(epoch)))
    #expect(await first.value == .unknown)
    desk.store.stopWaitingForMutation()
    try await seerUntil { desk.store.acceptsLibraryWrites }
    await ship.deliverDelayedPost()
    let recovered = try #require(desk.store.submit(.collectRetained, for: .collection(epoch)))
    guard case let .confirmed(receipt, _) = await recovered.value else { Issue.record("Missing the original maintenance result"); return }
    #expect(receipt.operation == (await ship.posts.first?.form["operation-id"]))
    #expect(await ship.posts.map(\.route) == ["collect-retained"])
    let queries = await ship.receiptQueries
    #expect(queries.count == 2 && queries.first == queries.last)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerReopenedSettingsRechecksAfterTheOriginalPostFinishes() async throws {
    let first = try await ReviewDesk()
    defer { first.running.cancel() }
    let ship = first.ship
    let epoch = try await first.store.client.currentEpoch()
    let choice = SeerSettingsChoice.account(SeerProviderChoice(epoch: epoch, provider: .codex, slot: nil, login: nil))
    await ship.holdNext(.postResponse)
    await ship.drop(.htmlWithoutReceipt)
    let sending = try #require(first.store.submit(.importAccount(.codex, credentials: ""), for: choice))
    await ship.waitUntilHeld(.postResponse)
    first.store.endScope()
    first.running.cancel()
    await first.running.value
    let second = try await ReviewDesk(reopening: first)
    defer { second.running.cancel() }
    let early = try #require(second.store.submit(.requestLogin(.codex), for: choice))
    #expect(await early.value == .unknown, "A miss before the POST finishes proves nothing")
    await ship.release(.postResponse)
    _ = await sending.value
    let check = try #require(second.store.checkMutation())
    guard case let .refused(reason) = await check.value else { Issue.record("The fresh GET missed after the validation page completed"); return }
    #expect(reason.contains("credentials"))
    #expect(await ship.posts.map(\.route) == ["import-account"])
    let queries = await ship.receiptQueries
    #expect(queries.count == 2 && queries.first == queries.last)
}

@Test func seerRetainedSettingsLookupContainsNeitherPasteNorFormBody() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let epoch = try #require(SeerEpoch("~2026.11.23"))
    let sample = "unusable fixture text"
    for (action, expected) in [(SeerSettingsAction.importAccount(.codex, credentials: sample), SeerSettingsAction.importAccount(.codex, credentials: "")),
                               (.submitLoginCode(id: "exchange", code: sample), .submitLoginCode(id: "exchange", code: ""))] {
        let envelope = try SeerEnvelope(action: .settings(action), epoch: epoch)
        let retained = SeerSubmittedForm(envelope, slot: .provider(.codex))
        #expect(retained.action == .form(.settings(expected)))
        #expect(retained.epoch == epoch && retained.operation == envelope.operation)
        await ship.drop(.htmlWithoutReceipt)
        _ = try await ship.request(.postOnce(envelope.body, contentType: "application/x-www-form-urlencoded", whileLive: nil),
                                   route: envelope.postRoute)
        let recorded = try #require(await ship.posts.last)
        #expect(recorded.route == action.route)
        #expect(recorded.form["credentials"] == nil && recorded.form["code"] == nil)
        #expect(recorded.form["operation-id"] == envelope.operation.rawValue && recorded.form["idempotency-epoch"] == epoch.rawValue)
    }
}
