import Foundation
import Testing
@testable import Aero
@testable import AeroKit

private func client(_ ship: SeerTestShip) throws -> SeerClient {
    SeerClient(access: ship, our: try #require(Ship("~zod")))
}

private func practiceShip() throws -> SeerTestShip {
    try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
}

private func localCard() throws -> CardKey { try seerCard("~zod", "practice", "new-card") }

/// Answering a followed card that is not due is the direct `%answered-item` command (A:2840–2892): the
/// desk logs it and pokes a later `%new-item` copy; only that copy changes our fork (A:2758–2777). `create-item`
/// rebuilds the copy (`desk/lib/seer-effects.hoon:13–35`): our front matter in place of the publisher's, stamped
/// with the copy's own time, its own note ID and snippet, no comments; the body text stays the publisher's.
@Test(.timeLimit(.minutes(1)))
func seerRemoteGradePostsOneFormAndOnlyTheLaterCopyChangesTheLocalStack() async throws {
    var stacks = try seerFixture("stacks-synthetic.json")
    var item = try SeerCursor(stacks).field("subs").field("nec").field("remote").field("items").field("reviewed").value
    let published = ":-  :~\n  [%author '~nec']\n    ==\n;>\nRemote answer"
    item = try seerReplacing(item, ["name"], with: .string("remote-card"))
    item = try seerReplacing(item, ["content", "note-id"], with: .string("remote-card"))
    item = try seerReplacing(item, ["content", "title"], with: .string("Remote card"))
    item = try seerReplacing(item, ["content", "back"], with: .string(published))
    item = try seerReplacing(item, ["content", "read"], with: .bool(false))
    item = try seerReplacing(item, ["content", "num-comments"], with: .int(1))
    item = try seerReplacing(item, ["content", "comments"], with: .array([.object(["~2026.11.20..10.00.00": .object([
        "author": .string("~bud"), "date-created": .int(1_795_168_800_000), "content": .string("Nice"), "pending": .bool(false),
    ])])]))
    stacks = try seerReplacing(stacks, ["subs", "nec", "remote", "items", "remote-card"], with: item)
    let ship = try SeerTestShip(stacks: stacks)
    let seer = try client(ship)
    let watch = try await ship.watchPrimary()
    let card = try seerCard("~nec", "remote", "remote-card")
    let copy = try seerCard("~zod", "remote", "remote-card")
    let before = try await seer.library()
    #expect(before.item(card)?.content.back == published)
    #expect(before.item(copy) == nil)
    #expect(!before.queue.contains(card))
    #expect(try await seer.renderedHead().key == (try seerCard("~zod", "practice", "reviewed")))
    let envelope = try await seer.prepare(.answer(card, .hard))
    let id = envelope.operation.rawValue
    #expect(!id.isEmpty && id.utf8.count <= 128 && id.allSatisfy(\.isASCII))
    #expect(id.hasPrefix("aero-") && UUID(uuidString: String(id.dropFirst(5))) != nil)
    guard case let .confirmed(receipt) = await seer.perform(envelope, whileLive: watch) else { Issue.record("Missing grade confirmation"); return }
    #expect(receipt.outcome == "Your recall rating was saved.")
    #expect(receipt.title == "Record review answer")
    #expect(try await seer.library().item(copy) == nil)
    try await ship.deliverCopies()
    #expect(await ship.refusedCopies.isEmpty)
    let after = try await seer.library()
    let copied = try #require(after.item(copy))
    let now = "~2026.11.23..21.00.03"
    let matter = ":-  :~\n  [%author '~zod']\n  [%last-modified '\(now)']\n  [%title 'Remote card']\n  [%date-created '\(now)']\n    ==\n;>\n"
    #expect(copied.content.front == matter + "Remote front")
    #expect(copied.content.back == matter + "Remote answer")
    #expect(SeerBody.text(copied.content.back) == "Remote answer")
    #expect(copied.content.title == "Remote card")
    #expect(copied.content.author == Ship("~zod"))
    #expect(copied.content.created == Date(timeIntervalSince1970: 1_795_467_603))
    #expect(copied.lastReview == nil)
    let content = try SeerCursor(await ship.stacks).field("pubs").field("remote").field("items").field("remote-card").field("content")
    #expect(try content.field("note-id").string() == "remote-card")
    #expect(try content.field("snippet").string() == "Remote front")
    #expect(try content.field("num-comments").integer() == 0)
    #expect(try content.field("comments").array().isEmpty)
    #expect(try content.field("read").bool())
    #expect(after.stack(copy.stackKey)?.title == "Remote")
    #expect(after.item(try seerCard("~zod", "remote", "reviewed"))?.content.back == "Forked back")
    #expect(after.item(try localCard())?.content.back == "New back")
    let posts = await ship.posts
    #expect(posts.map(\.route) == ["answer"])
    #expect(posts.map(\.form) == [[
        "owner": "~nec", "stack": "remote", "item": "remote-card", "answer": "hard",
        "operation-id": id, "idempotency-epoch": "~2026.11.23..21.00.00",
    ]])
    #expect(await ship.revlog == [.init(card: card, servedHead: before.queue.first, grade: .hard, shownAt: 2, answeredAt: 2)])
}

/// The queue holds a followed key only through our fork's review snapshot, still authored by that ship
/// (A:852–865, 2826–2839, 5602–5608); the review renders the followed item (W:6647–6652), not our copy. The
/// desk logs the answer but updates neither learn nor the queue (A:2851–2892), and the later copy is refused
/// because our fork already has the id (A:2758–2762).
@Test(.timeLimit(.minutes(1)))
func seerFollowedGradeKeepsTheOrderedHeadAndAnExistingLocalIdRefusesTheCopy() async throws {
    let ship = try practiceShip()
    let seer = try client(ship)
    let watch = try await ship.watchPrimary()
    let card = try seerCard("~nec", "remote", "reviewed")
    let local = try seerCard("~zod", "remote", "reviewed")
    await ship.setQueue([card])
    #expect(try await seer.library().item(card)?.content.back == "Remote back")
    #expect(try await seer.library().item(local)?.content.back == "Forked back")
    #expect(try await seer.renderedHead().key == card)
    let envelope = try await seer.prepare(.answer(card, .good))
    let facts = await ship.primaryFacts.count
    guard case .confirmed = await seer.perform(envelope, whileLive: watch) else { Issue.record("Missing grade confirmation"); return }
    #expect(await ship.primaryFacts.count == facts, "the receipt is not a queue change")
    #expect(try await seer.queue() == [card])
    #expect(try await seer.renderedHead().key == card)
    try await ship.deliverCopies()
    #expect(await ship.refusedCopies == [local])
    #expect(await ship.primaryFacts.count == facts)
    #expect(try await seer.library().item(local)?.content.back == "Forked back")
    #expect(await ship.revlog.map(\.card) == [card])
    #expect(await ship.posts.count == 1)
}

/// With no stack of ours by that name, `%new-item` makes one from the followed stack's info, owned by us and
/// holding only the copy (A:2764–2777, 699–710). The copy is not a review item: the queue does not change.
@Test(.timeLimit(.minutes(1)))
func seerCopyWithNoStackOfOursCreatesTheStackWithoutQueueingTheCopy() async throws {
    let ship = try SeerTestShip(stacks: seerReplacing(seerFixture("stacks-synthetic.json"), ["pubs", "remote"], with: nil))
    let seer = try client(ship)
    let watch = try await ship.watchPrimary()
    let card = try seerCard("~nec", "remote", "reviewed")
    let copy = try seerCard("~zod", "remote", "reviewed")
    #expect(try await seer.library().stack(copy.stackKey) == nil)
    let envelope = try await seer.prepare(.answer(card, .good))
    guard case .confirmed = await seer.perform(envelope, whileLive: watch) else { Issue.record("Missing grade confirmation"); return }
    let queue = try await seer.queue()
    let facts = await ship.primaryFacts.count
    try await ship.deliverCopies()
    #expect(await ship.refusedCopies.isEmpty)
    #expect(await ship.primaryFacts.dropFirst(facts).map { (try? SeerCursor($0).object())?.keys.sorted() } == [["add-stack"]])
    let after = try await seer.library()
    let stack = try #require(after.stack(copy.stackKey))
    guard case let .built(info) = stack.header else { Issue.record("The created stack has no info"); return }
    #expect(info.owner == Ship("~zod"))
    #expect(info.title == "Remote")
    #expect(stack.cards.map(\.name) == [copy.item])
    #expect(stack.queued.isEmpty)
    #expect(after.item(copy)?.content.author == Ship("~zod"))
    #expect(SeerBody.text(after.item(copy)?.content.back ?? "") == "Remote back")
    #expect(after.queue == queue)
    #expect(try await seer.queue() == queue)
}

@Test(.timeLimit(.minutes(1)))
func seerLostPostResponseUsesLookupWithoutRedispatch() async throws {
    let ship = try practiceShip()
    let seer = try client(ship)
    let watch = try await ship.watchPrimary()
    let card = try localCard()
    await ship.setQueue([card])
    #expect(try await seer.renderedHead().key == card)
    await ship.drop(.afterApply)
    let envelope = try await seer.prepare(.answer(card, .good))
    guard case .confirmed = await seer.perform(envelope, whileLive: watch) else { Issue.record("Missing retained grade"); return }
    #expect(await ship.posts.count == 1)
    #expect(await ship.revlog == [.init(card: card, servedHead: card, grade: .good, shownAt: 1, answeredAt: 2)])
}

@Test(.timeLimit(.minutes(1)), arguments: [SeerTestShip.Drop.htmlWithoutReceipt, .unauthorized])
func seerNoReceiptAfterHTMLOrAuthDoesNotAutomaticallyReplay(_ drop: SeerTestShip.Drop) async throws {
    let ship = try practiceShip()
    let seer = try client(ship)
    let watch = try await ship.watchPrimary()
    let envelope = try await seer.prepare(.answer(try localCard(), .good))
    await ship.drop(drop)
    let result = await seer.perform(envelope, whileLive: watch)
    guard case let .unknown(receipt?) = result else { Issue.record("Missing receipt must stay unknown"); return }
    #expect(receipt.reason == "receipt-not-found")
    #expect(!receipt.isExpired)
    #expect(await seer.lookup(envelope) == result)
    #expect(await ship.posts.count == 1)
    #expect(await ship.revlog.isEmpty)
}

@Test(.timeLimit(.minutes(1)))
func seerDelayedOriginalAndReplayThatCrossInFlightProduceOneReview() async throws {
    let ship = try practiceShip()
    let seer = try client(ship)
    let watch = try await ship.watchPrimary()
    let card = try localCard()
    await ship.setQueue([card])
    #expect(try await seer.renderedHead().key == card)
    let envelope = try await seer.prepare(.answer(card, .again))
    await ship.drop(.delayed, .beforeShip)
    guard case let .unknown(miss?) = await seer.perform(envelope, whileLive: watch) else { Issue.record("Expected matched miss"); return }
    let result = await seer.retryMissing(envelope, after: miss, whileLive: watch) {
        // The packet arrives after the last lookup, before the replay reaches the ship.
        await ship.deliverDelayedPost()
        return true
    }
    guard case .confirmed = result else { Issue.record("Expected retained original receipt"); return }
    #expect(await ship.posts == Array(repeating: .init(route: "answer", body: envelope.body), count: 3))
    #expect(await ship.revlog == [.init(card: card, servedHead: card, grade: .again, shownAt: 1, answeredAt: 2)])
}

@Test(.timeLimit(.minutes(1)))
func seerTransportLossBeforeDeliveryReplaysTheSameBytesAfterOneMatchedMiss() async throws {
    let ship = try practiceShip()
    let seer = try client(ship)
    let watch = try await ship.watchPrimary()
    let card = try localCard()
    await ship.setQueue([card])
    #expect(try await seer.renderedHead().key == card)
    let envelope = try await seer.prepare(.answer(card, .hard))
    await ship.drop(.beforeShip)
    await ship.holdNext(.receipt)
    let attempt = Task { await seer.perform(envelope, whileLive: watch) }
    await ship.waitUntilHeld(.receipt)
    #expect(await ship.posts.count == 1)
    #expect(await ship.revlog.isEmpty)
    await ship.release(.receipt)
    guard case .confirmed = await attempt.value else { Issue.record("Expected replayed grade"); return }
    #expect(await ship.posts == Array(repeating: .init(route: "answer", body: envelope.body), count: 2))
    #expect(await ship.revlog == [.init(card: card, servedHead: card, grade: .hard, shownAt: 1, answeredAt: 2)])
    #expect(await ship.reads.filter { $0 == "/~/scry/seer/agent-context.json" }.count == 1)
}

@Test(.timeLimit(.minutes(1)))
func seerDoubleDropCanBeRetriedExplicitlyButNeverRekeyed() async throws {
    let ship = try practiceShip()
    let seer = try client(ship)
    let watch = try await ship.watchPrimary()
    let card = try localCard()
    await ship.setQueue([card])
    #expect(try await seer.renderedHead().key == card)
    let envelope = try await seer.prepare(.answer(card, .easy))
    await ship.drop(.beforeShip, .beforeShip)
    guard case let .unknown(miss?) = await seer.perform(envelope, whileLive: watch) else { Issue.record("Missing retained miss"); return }
    #expect(envelope.canReplay(after: miss))
    #expect(await seer.lookup(envelope) == .unknown(miss), "Checking never writes")

    let unrelated = try await seer.prepare(.answer(card, .again))
    #expect(!unrelated.canReplay(after: miss))
    guard case .unknown = await seer.retryMissing(unrelated, after: miss, whileLive: watch) else { Issue.record("Not this envelope"); return }
    let staleFace = await seer.retryMissing(envelope, after: miss, whileLive: watch) { false }
    #expect(staleFace == .unknown(miss))
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return await seer.retryMissing(envelope, after: miss, whileLive: watch)
    }
    #expect(await cancelled.value == .unknown(nil))
    #expect(await ship.posts.count == 2)
    #expect(await ship.revlog.isEmpty)
    guard case .confirmed = await seer.retryMissing(envelope, after: miss, whileLive: watch) else { Issue.record("Manual retry failed"); return }
    #expect(await ship.posts == Array(repeating: .init(route: "answer", body: envelope.body), count: 3))
    #expect(await ship.revlog == [.init(card: card, servedHead: card, grade: .easy, shownAt: 1, answeredAt: 2)])
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true])
func seerLateApplyAndRetirementAreRecheckedBeforeManualReplay(_ retire: Bool) async throws {
    let ship = try practiceShip()
    let seer = try client(ship)
    let watch = try await ship.watchPrimary()
    let card = try localCard()
    await ship.setQueue([card])
    #expect(try await seer.renderedHead().key == card)
    let envelope = try await seer.prepare(.answer(card, .good))
    await ship.drop(.delayed, .beforeShip)
    guard case let .unknown(miss?) = await seer.perform(envelope, whileLive: watch) else { Issue.record("Expected matched miss"); return }
    await ship.holdNext(.receipt)
    let retry = Task { await seer.retryMissing(envelope, after: miss, whileLive: watch) }
    await ship.waitUntilHeld(.receipt)
    await ship.deliverDelayedPost()
    if retire { await ship.retire(to: "~2026.11.24..08.00.00") }
    await ship.release(.receipt)
    switch (retire, await retry.value) {
    case (false, .confirmed): break
    case let (true, .unknown(expiry?)):
        #expect(expiry.isExpired)
        #expect(!envelope.canReplay(after: expiry))
    default: Issue.record("Replay ignored a changed receipt")
    }
    #expect(await ship.posts == Array(repeating: .init(route: "answer", body: envelope.body), count: 2))
    #expect(await ship.revlog == [.init(card: card, servedHead: card, grade: .good, shownAt: 1, answeredAt: 2)])
}

@Test(.timeLimit(.minutes(1)), arguments: [
    SeerTestShip.ReceiptFault.malformed, .missingField, .wrongOperation, .wrongEpoch, .wrongAction,
    .fields(["reason": "future-miss"]), .fields(["status": "future-status"]), .fields(["effect": "none"]),
    .fields(["status": "replay-expired", "reason": "operation-epoch-expired"]),
    .fields(["status": "budget-exhausted", "reason": "receipt-limit", "effect": "unknown"]),
])
func seerTransportLossDoesNotReplayWithoutAnExactReceiptMiss(_ fault: SeerTestShip.ReceiptFault) async throws {
    let ship = try practiceShip()
    let seer = try client(ship)
    let watch = try await ship.watchPrimary()
    let envelope = try await seer.prepare(.answer(try localCard(), .good))
    await ship.drop(.beforeShip)
    await ship.nextReceipt(fault)
    guard case let .unknown(receipt) = await seer.perform(envelope, whileLive: watch) else { Issue.record("Expected unconfirmed grade"); return }
    #expect(!envelope.canReplay(after: receipt))
    #expect(await ship.posts.count == 1)
    #expect(await ship.revlog.isEmpty)
}

@Test(.timeLimit(.minutes(1)))
func seerMissingRouteIsNotARefusalWithoutAnActionReceipt() async throws {
    let ship = try practiceShip()
    let seer = try client(ship)
    let watch = try await ship.watchPrimary()
    let envelope = try await seer.prepare(.answer(try localCard(), .good))
    await ship.remove(route: "answer")
    guard case let .unknown(receipt?) = await seer.perform(envelope, whileLive: watch) else { Issue.record("Expected unknown"); return }
    #expect(receipt.reason == "receipt-not-found")
    #expect(await ship.posts.count == 1)
    #expect(await ship.revlog.isEmpty)
}

@Test(.timeLimit(.minutes(1)))
func seerCancelledBeforeDispatchIsNotSentAndCancellationAfterApplyStartsNoLookup() async throws {
    let ship = try practiceShip()
    let seer = try client(ship)
    let watch = try await ship.watchPrimary()
    let card = try localCard()
    await ship.setQueue([card])
    #expect(try await seer.renderedHead().key == card)
    let envelope = try await seer.prepare(.answer(card, .hard))
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        return await seer.perform(envelope, whileLive: watch)
    }
    #expect(await cancelled.value == .notSent)
    #expect(await ship.posts.isEmpty)

    await ship.holdNext(.postResponse)
    let dispatch = Task { await seer.perform(envelope, whileLive: watch) }
    await ship.waitUntilHeld(.postResponse)
    dispatch.cancel()
    await ship.release(.postResponse)
    #expect(await dispatch.value == .unknown(nil))
    #expect(await ship.reads.filter { $0 == "/apps/seer/operation-result" }.isEmpty)
    guard case .confirmed = await seer.lookup(envelope) else { Issue.record("Expected retained receipt"); return }
    #expect(await ship.posts.count == 1)
    #expect(await ship.revlog == [.init(card: card, servedHead: card, grade: .hard, shownAt: 1, answeredAt: 2)])
}

@Test(.timeLimit(.minutes(1)))
func seerRetirementAfterApplyNeverMovesTheGradeToTheNewEpoch() async throws {
    let ship = try practiceShip()
    let seer = try client(ship)
    let watch = try await ship.watchPrimary()
    let card = try localCard()
    await ship.setQueue([card])
    #expect(try await seer.renderedHead().key == card)
    let envelope = try await seer.prepare(.answer(card, .easy))
    await ship.holdNext(.receipt)
    let dispatch = Task { await seer.perform(envelope, whileLive: watch) }
    await ship.waitUntilHeld(.receipt)
    await ship.retire(to: "~2026.11.24..08.00.00")
    await ship.release(.receipt)
    let result = await dispatch.value
    guard case let .unknown(receipt?) = result else { Issue.record("Expected matched expiry"); return }
    #expect(receipt.isExpired)
    #expect(receipt.epoch == envelope.epoch.rawValue)
    #expect(receipt.operation == envelope.operation.rawValue)
    #expect(await seer.lookup(envelope) == result)
    #expect(await ship.posts.map { $0.form["idempotency-epoch"] } == ["~2026.11.23..21.00.00"])
    #expect(await ship.revlog == [.init(card: card, servedHead: card, grade: .easy, shownAt: 1, answeredAt: 2)])
    #expect(await ship.reads.filter { $0 == "/~/scry/seer/agent-context.json" }.count == 1)
}

@Test(.timeLimit(.minutes(1)))
func seerRefusedActionReturnsTheShipsReasonInItsWords() async throws {
    let ship = try practiceShip()
    await ship.refuse("answer", status: "unauthorized", reason: "operator-entrypoint-required")
    let seer = try client(ship)
    let watch = try await ship.watchPrimary()
    let envelope = try await seer.prepare(.answer(try localCard(), .again))
    guard case let .refused(receipt) = await seer.perform(envelope, whileLive: watch) else { Issue.record("Expected refusal"); return }
    #expect(receipt.outcome == "This request does not have the required permission. Use Seer for manual actions.")
    #expect(receipt.state == "Permission needed")
    #expect(await ship.revlog.isEmpty)
    #expect(await ship.posts.count == 1)
}

@Test(.timeLimit(.minutes(1)), arguments: [
    SeerTestShip.ReceiptFault.malformed, .missingField, .wrongOperation, .wrongEpoch, .wrongAction,
    .fields(["status": "unauthorized", "reason": "wrong-owner", "effect": "none", "action": "new-stack"]),
    .fields(["status": "future-status", "effect": "none"]),
    .fields(["effect": "future-effect"]), .fields(["effect": "staged"]),
    .fields(["status": "blocked", "reason": "wrong-owner", "effect": "committed"]),
    .fields(["status": "conflict", "reason": "operation-digest-conflict", "effect": "none"]),
    .fields(["status": "replay-expired", "reason": "operation-epoch-expired", "effect": "unknown"]),
    .fields(["action": "unknown", "status": "replay-expired", "reason": "operation-epoch-expired", "effect": "unknown", "operation_id": "other"]),
])
func seerBrokenOrUnmatchedReceiptRecoversByLookupOnly(_ fault: SeerTestShip.ReceiptFault) async throws {
    let ship = try practiceShip()
    let seer = try client(ship)
    let watch = try await ship.watchPrimary()
    let card = try localCard()
    await ship.setQueue([card])
    #expect(try await seer.renderedHead().key == card)
    await ship.nextReceipt(fault)
    let envelope = try await seer.prepare(.answer(card, .again))
    #expect(await seer.perform(envelope, whileLive: watch) == .unknown(nil))
    guard case .confirmed = await seer.lookup(envelope) else { Issue.record("Expected retained receipt"); return }
    #expect(await ship.posts.count == 1)
    #expect(await ship.revlog == [.init(card: card, servedHead: card, grade: .again, shownAt: 1, answeredAt: 2)])
}

@Test(.timeLimit(.minutes(1)))
func seerReceiptAuthFailureIsUnknownUntilReadAgain() async throws {
    let ship = try practiceShip()
    let seer = try client(ship)
    let watch = try await ship.watchPrimary()
    let card = try localCard()
    let served = await ship.queue.first
    await ship.drop(.afterApply)
    await ship.failNext(.receipt, with: .unauthorized)
    let envelope = try await seer.prepare(.answer(card, .hard))
    #expect(await seer.perform(envelope, whileLive: watch) == .unknown(nil))
    guard case .confirmed = await seer.lookup(envelope) else { Issue.record("Expected retained receipt"); return }
    #expect(await ship.posts.count == 1)
    #expect(await ship.revlog == [.init(card: card, servedHead: served, grade: .hard, shownAt: 1, answeredAt: 1)])
}

@Test(.timeLimit(.minutes(1)))
func seerPreparationFailureAndCancellationNeverDispatch() async throws {
    let ship = try practiceShip()
    let seer = try client(ship)
    let action = SeerAction.answer(try localCard(), .good)
    await ship.failNext(.epoch, with: .unauthorized)
    await #expect(throws: AeroError.unauthorized) { try await seer.prepare(action) }
    await ship.holdNext(.epoch)
    let preparing = Task { try await seer.prepare(action) }
    await ship.waitUntilHeld(.epoch)
    preparing.cancel()
    await ship.release(.epoch)
    await #expect(throws: CancellationError.self) { try await preparing.value }
    #expect(await ship.posts.isEmpty)
    #expect(await ship.revlog.isEmpty)
}

@Test(.timeLimit(.minutes(1)))
func seerRenderChecksStatusAndUsesTheShipsCurrentHeadAndFirstStamp() async throws {
    let ship = try practiceShip()
    let seer = try client(ship)
    let watch = try await ship.watchPrimary()
    let a = try localCard()
    let b = try seerCard("~zod", "practice", "reviewed")
    await ship.setQueue([a, b])
    #expect(try await seer.queue().first == a)
    await ship.nextRender(status: 500, html: "<section data-review data-remaining='0'></section>")
    await #expect(throws: AeroError.http(status: 500, body: "")) { try await seer.renderedHead() }
    #expect(await ship.shownAt.isEmpty)
    await ship.holdNext(.render)
    let page = Task { try await seer.renderedHead() }
    await ship.waitUntilHeld(.render)
    await ship.setQueue([b, a])
    await ship.release(.render)
    #expect(try await page.value.key == b)
    #expect(try await seer.renderedHead().key == b)
    #expect(await ship.shownAt == [b: 1])
    let envelope = try await seer.prepare(.answer(b, .good))
    guard case .confirmed = await seer.perform(envelope, whileLive: watch) else { Issue.record("Expected retained receipt"); return }
    #expect(await ship.revlog == [.init(card: b, servedHead: b, grade: .good, shownAt: 1, answeredAt: 3)])
    #expect(await ship.shownAt == [a: 4], "The POST rendered another head, not a promise about the next queue GET")
    await ship.setQueue([])
    #expect(try await seer.renderedHead() == .empty)
}

@Test(.timeLimit(.minutes(1)))
func seerReadsCardAndEmptyDocumentsWithTheDeskShell() async throws {
    let ship = try practiceShip()
    let seer = try client(ship)
    let card = SeerReviewDocument.Card(owner: "~nec", stack: "shared", item: "remote", title: "Review <&> \"quoted\"",
                                       origin: "Shared · ~nec", front: "What is <foo>?", back: "It's an element.", box: "4")
    let epoch = await ship.epoch
    let expected = try seerCard("~nec", "shared", "remote")
    await ship.nextRender(status: 200, html: SeerReviewDocument.render(remaining: 1, card: card, our: "~zod", epoch: epoch, stacks: 1, followed: 1))
    #expect(try await seer.renderedHead() == .card(expected, SeerRenderedText(title: "Review <&> \"quoted\"", origin: "Shared · ~nec",
                                                                             box: "box 4", front: "What is <foo>?",
                                                                             back: "It's an element.")))
    await ship.nextRender(status: 200, html: SeerReviewDocument.render(remaining: 0, card: nil, our: "~zod", epoch: epoch, stacks: 1, followed: 1))
    #expect(try await seer.renderedHead() == .empty)
    await ship.nextRender(status: 200, html: SeerReviewDocument.render(remaining: 1, card: nil, our: "~zod", epoch: epoch, stacks: 1, followed: 1))
    #expect(try await seer.renderedHead() == .missing)
}

@Test(.timeLimit(.minutes(1)))
func seerRenderedIdentityIsAnArticleNotPageTextOrAnAttributeSubstring() throws {
    let decoy = "<article data-review-card data-key-item='review|~nec|remote|decoy'></article>"
    let prompt = "<div class=\"review-prompt\">Q &amp; A</div>"
    let answer = "<details class=\"flip\"><summary>Show</summary><div class=\"review-answer\">It&#39;s &lt;b&gt;</div></details>"
    func top(_ origin: String = "<span class=\"review-stack\">Practice &amp; co</span>", box: String = "<span class=\"pill\">box 1.000</span>") -> String {
        "<header class=\"review-top\"><div class=\"review-origin\"><strong class=\"review-title\">T</strong>\(origin)</div>\(box)</header>"
    }
    let actual = "<article aria-label=\"\u{301}Title > \(decoy)\" data-key-item='review|~zod|practice|new-card' data-review-card=''>\(top())\(prompt)\(answer)</article>"
    let html = """
        <!DOCTYPE html><html><head><title>\(decoy)</title><style>/* \(decoy) */</style>
        <script>const template = "\(decoy)";</script></head><body><!-- \(decoy) -->
        <section data-review="" data-remaining="1"><div>\(actual)</div></section></body></html>
        """
    let expected = try localCard()
    #expect(try SeerRenderedHead.read(Data(html.utf8)) == .card(expected, SeerRenderedText(title: "\u{301}Title > \(decoy)", origin: "Practice & co",
                                                                                         box: "box 1.000", front: "Q & A", back: "It's <b>")))
    func article(_ inner: String, label: String = " aria-label='T'") -> String {
        "<article data-review-card=''\(label) data-key-item='review|~zod|practice|new-card'>\(inner)</article>"
    }
    for fragment in [
        "<title>\(decoy)</title>", "<!-- \(decoy) -->", "<script>\(decoy)</script>",
        "<div aria-label=\"\(decoy)\"></div>", "<textarea>\(decoy)</textarea>",
        "<article data-key-item='review|~nec|remote|decoy'></article>", actual + actual,
        "<article data-review-card data-key-item='review|~nec|remote|decoy' data-key-item='review|~zod|practice|new-card'></article>",
        "<div class='empty'>Unknown format</div>",
        "<div><div class='empty'>This review points to a card that is no longer available.</div></div>",
        "<div class='empty'>This review points to a card that is no longer available.</div>" + actual,
        // The card's text must be read, once each, as Sail writes it; otherwise the page proves no face.
        article(top() + prompt), article(top() + answer), article(top() + prompt + prompt + answer), article(top() + prompt + answer, label: ""),
        article(top() + "<div class=\"review-prompt\">Q <b>bold</b></div>" + answer),
        article(top() + "<div class=\"review-prompt\">Q&nbsp;A</div>" + answer),
        // So must its origin and box: missing, repeated or holding markup, the page proves no face.
        article(top("") + prompt + answer), article(top(box: "") + prompt + answer),
        article(top() + top() + prompt + answer), article(top(box: "<span class=\"pill\">box <b>1</b></span>") + prompt + answer),
        article(top("<span class=\"review-stack\">Practice &middot; ~nec</span>") + prompt + answer),
    ] {
        let page = "<section data-review data-remaining='1'>\(fragment)</section>"
        #expect(throws: SeerDecodeError.self) { try SeerRenderedHead.read(Data(page.utf8)) }
    }
    #expect(try SeerRenderedHead.read(Data("<section data-review data-remaining='1'>\(article(top() + prompt + answer))</section>".utf8))
        == .card(expected, SeerRenderedText(title: "T", origin: "Practice & co", box: "box 1.000", front: "Q & A", back: "It's <b>")))
    #expect(SeerRenderedHead.decimal(0) == "0" && SeerRenderedHead.decimal(999) == "999"
        && SeerRenderedHead.decimal(1_000) == "1.000" && SeerRenderedHead.decimal(12_345_678) == "12.345.678")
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

@Test(arguments: [
    "~2026.09.05..07.33.07..3bea", "~2026.9.5", "~292277024401-.01.01",
    "~1-.2.29", "~2000.2.29", "~2024.2.29..23.59.59",
    "~2024.2.29..00.00.00..0000.0000.0000.0001", "~1900.2.28..00.00.01..abcd.0001",
])
func seerEpochPreservesCanonicalCalendarText(_ raw: String) {
    #expect(SeerEpoch(raw)?.rawValue == raw)
}

@Test(arguments: [
    "~bogus", "2026.11.24", "~", "~0.1.1", "~292277024402-.1.1", "~02026.1.1",
    "~2-.2.29", "~1900.2.29", "~2026.2.29", "~2026.4.31", "~2026.0.1", "~2026.13.1", "~2026.12.0",
    "~2026.12.01.", "~2026.1.1..24.00.00", "~2026.1.1..11.60.00", "~2026.1.1..12.00.60",
    "~2026.1.1..1.02.03", "~2026.1.1..00.00.00", "~2026.1.1..01.02.03..001",
    "~2026.1.1..01.02.03..123G", "~2026.1.1..01.02.03..FFFF", "~2026.1.1..01.02.03..0001.0000",
    "~2026.1.1..01.02.03..0001.0002.0003.0004.0005", "~2026.1.1..01.02.03..", "~٢٠٢٦.1.1",
])
func seerEpochRejectsInvalidOrNoncanonicalTime(_ raw: String) {
    #expect(SeerEpoch(raw) == nil)
}

@Test(.timeLimit(.minutes(1)))
func seerInvalidAgentEpochCannotDispatchAnAnswer() async throws {
    let ship = try practiceShip()
    await ship.retire(to: "~bogus")
    let seer = try client(ship)
    let card = try localCard()
    await #expect(throws: SeerDecodeError.self) { try await seer.prepare(.answer(card, .again)) }
    #expect(await ship.posts.isEmpty)
}

@Test(.timeLimit(.minutes(1)), arguments: ["operation_id", "idempotency_epoch", "action", "reason", "effect"])
func seerReceiptLimitRequiresExactMatchedSynthesis(_ corrupted: String) async throws {
    let ship = try practiceShip()
    let seer = try client(ship)
    let watch = try await ship.watchPrimary()
    let envelope = try await seer.prepare(.answer(try localCard(), .good))
    await ship.fillReceiptBudget()
    await ship.nextReceipt(.fields([corrupted: "unrecognized"]))
    #expect(await seer.perform(envelope, whileLive: watch) == .unknown(nil))
    guard case let .receiptLimit(limit) = await seer.lookup(envelope) else { Issue.record("Expected matched full budget"); return }
    #expect(!envelope.canReplay(after: limit))
    #expect(await ship.posts.count == 1)
    #expect(await ship.revlog.isEmpty)
}

/// Both fake ships stamp a copy's front matter as the desk prints `@da`: every field after the year in two digits. The
/// desk-written front matter in the master fixture stamps `~2026.09.11..22.56.04..e2e4` for an item created at that
/// instant (its `date-created` is 1789167364886 ms); a whole-second instant has no `..e2e4` part.
@Test func seerFakesPrintTheDesksDateWithTwoDigitFields() throws {
    let created = Date(timeIntervalSince1970: 1_789_167_364)
    #expect(SeerDa.text(created) == "~2026.09.11..22.56.04")
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Seer/stacks-master.json")
    let desk = try String(contentsOf: url, encoding: .utf8)
    #expect(desk.contains("[%last-modified '\(SeerDa.text(created))..e2e4']"))
    #expect(SeerDa.text(Date(timeIntervalSince1970: 1_767_571_200)) == "~2026.01.05")
}
