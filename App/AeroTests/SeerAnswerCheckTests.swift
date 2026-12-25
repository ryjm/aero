import Foundation
import Testing
@testable import Aero
@testable import AeroKit

// The desk that checks answers (9aa0d9d): `/seer/stacks.json` returns `head-revision` with the head, and an answer
// that cites it goes to `conditional-answer`, which grades it only while its card is the head at that revision, in the
// event that would record it. Otherwise it stores an `answered-item` / `conflict` receipt that changed nothing, and
// answers 409. An older desk has no such key and no such route: it answers that route 404 and records nothing.

@Test(.timeLimit(.minutes(1)))
func seerLibraryReadsTheHeadRevisionAsTheShipsAnswerCheck() throws {
    let zod = try #require(Ship("~zod"))
    let fixture = try seerFixture("stacks-synthetic.json")
    #expect(try SeerLibrary(fixture, our: zod).headRevision == .read(SeerReviewRevision("0v3.f8kd4.ab17r.6vlt2.0pc5b.mu1qe")))
    #expect(try SeerLibrary(seerFixture("stacks-master.json"), our: zod).headRevision == .unsupported, "an older desk's capture")
    func library(_ revision: JSONValue?, due: Bool = true) throws -> SeerLibrary {
        var source = try seerReplacing(fixture, ["head-revision"], with: revision)
        if !due { source = try seerReplacing(source, ["review"], with: .array([])) }
        return try SeerLibrary(source, our: zod)
    }
    #expect(try library(nil).headRevision == .unsupported, "an older ship has no such key")
    #expect(try library(.string("0v1.k2a")).headRevision == .read(SeerReviewRevision("0v1.k2a")))
    #expect(try library(.null, due: false).headRevision == .read(nil), "null, not absent: nothing is due on a ship that checks")
    #expect(throws: SeerDecodeError.self, "a due card without its revision") { try library(.null) }
    #expect(throws: SeerDecodeError.self, "a revision with nothing due") { try library(.string("0v1.k2a"), due: false) }
    #expect(throws: SeerDecodeError.self, "an empty revision never matches") { try library(.string("")) }
    #expect(throws: SeerDecodeError.self) { try library(.int(1)) }
    var read = try library(.string("0v1.k2a"))
    #expect(read.replacingQueue(read.queue).headRevision == .unknown, "a queue read carries no revision")
    try read.apply(SeerPrimaryFact(.object(["update-review": SeerTestShip.encode(read.queue)])))
    #expect(read.headRevision == .unknown, "nor does a fact")
    var older = try library(nil)
    #expect(older.replacingQueue(older.queue).headRevision == .unsupported)
    try older.apply(SeerPrimaryFact(.object(["update-review": SeerTestShip.encode(older.queue)])))
    #expect(older.headRevision == .unsupported)
}

/// The answer that cites a revision goes to the route that checks it, the web form's route; one without goes to the
/// plain route an older desk has. The route is fixed in the envelope with the bytes.
@Test(.timeLimit(.minutes(1)))
func seerAnswerFormCitesItsRevisionWhereTheWebFormDoes() throws {
    let card = try seerCard("~zod", "practice", "reviewed")
    let revision = try #require(SeerReviewRevision("0v1.k2a"))
    let cited = SeerAction.answer(card, .good, headRevision: revision).fields.encoded()
    #expect(String(decoding: cited, as: UTF8.self) == "owner=~zod&stack=practice&item=reviewed&head-revision=0v1.k2a&answer=good")
    let plain = SeerAction.answer(card, .good).fields.encoded()
    #expect(String(decoding: plain, as: UTF8.self) == "owner=~zod&stack=practice&item=reviewed&answer=good")
    #expect(SeerReviewRevision("") == nil, "an empty revision is a present one that never matches, so none is ever sent")
    let epoch = try #require(SeerEpoch("~2026.11.23..21.00.00"))
    #expect(try SeerEnvelope(action: .answer(card, .good, headRevision: revision), epoch: epoch).postRoute.segments
            == ["apps", "seer", "actions", "conditional-answer"])
    #expect(try SeerEnvelope(action: .answer(card, .good), epoch: epoch).postRoute.segments == ["apps", "seer", "actions", "answer"])
}

@Test(.timeLimit(.minutes(1)))
func seerCardChangedConflictIsItsOwnRefusal() throws {
    let card = try seerCard("~zod", "practice", "reviewed")
    let epoch = try #require(SeerEpoch("~2026.11.23..21.00.00"))
    let envelope = try SeerEnvelope(action: .answer(card, .good, headRevision: SeerReviewRevision("0v1.k2a")), epoch: epoch)
    func receipt(_ status: String, _ reason: String, _ effect: String, operation: String? = nil) -> SeerReceipt {
        SeerReceipt(epoch: epoch.rawValue, operation: operation ?? envelope.operation.rawValue, action: "answered-item",
                    status: status, reason: reason, effect: effect)
    }
    for reason in ["review-head-moved", "review-card-changed"] {
        let refusal = receipt("conflict", reason, "none")
        #expect(refusal.result(for: envelope) == .cardChanged(refusal))
        #expect(receipt("conflict", reason, "unknown").result(for: envelope) == .unknown(nil), "an uncertain effect is no refusal")
        #expect(receipt("conflict", reason, "none", operation: "another").result(for: envelope) == .unknown(nil))
    }
    #expect(receipt("conflict", "operation-digest-conflict", "none").result(for: envelope) == .unknown(nil),
            "another submission's digest says nothing about this one")
    let other = receipt("conflict", "stack-id-in-use", "none")
    #expect(other.result(for: envelope) == .refused(other))
    // A head whose row names another card, or whose review slot holds another card, is current: shown again, it is
    // refused again (desk 44815e8). It is its own outcome, the ship's refusal in its words, with the card not gradable
    // at that revision.
    let misfiled = receipt("conflict", "review-card-misfiled", "none")
    #expect(misfiled.result(for: envelope) == .cardNotGradable(misfiled))
    #expect(misfiled.outcome == "This card is no longer available or is stored under the name of another card, so this answer was not recorded.")
    let taken = receipt("conflict", "review-slot-taken", "none")
    #expect(taken.result(for: envelope) == .cardNotGradable(taken))
    #expect(taken.outcome == "Another card of the same name is due for review, so this answer was not recorded. Recording it would have taken that card out of the review queue.")
    #expect(receipt("conflict", "review-slot-taken", "unknown").result(for: envelope) == .unknown(nil), "an uncertain effect is no refusal")
    #expect(receipt("conflict", "review-slot-taken", "none", operation: "another").result(for: envelope) == .unknown(nil))
}

/// A ship that checks answers takes the grade with the revision its `/seer/stacks.json` returned with the presented
/// face, and the client sends it without proving the card itself: no library read between the epoch read and the
/// receipt lookup. An older ship gets no such field (it would ignore it) and keeps the client's proof: one full read.
@Test(.timeLimit(.minutes(1)), arguments: [false, true]) @MainActor
func seerAnswerCitesThePresentedRevisionOnlyWhereTheShipChecksIt(_ checksAnswers: Bool) async throws {
    let desk = try await ReviewDesk(checksAnswers: checksAnswers)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let presented = await desk.ship.headRevision
    let before = await desk.ship.reads.count
    let write = try #require(desk.grade(.good))
    await write.value
    let reads = Array(await desk.ship.reads.dropFirst(before))
    let epoch = try #require(reads.firstIndex(of: "/~/scry/seer/agent-context.json"))
    let lookup = try #require(reads.firstIndex(of: "/apps/seer/operation-result"))
    #expect(reads[epoch..<lookup].filter { $0 == "/seer/stacks.json" }.count == (checksAnswers ? 0 : 1))
    let posts = await desk.ship.posts
    #expect(posts.count == 1)
    #expect(posts.first?.route == (checksAnswers ? "conditional-answer" : "answer"))
    #expect(posts.first?.form["head-revision"] == (checksAnswers ? presented : nil))
    #expect(await desk.ship.revlog.map(\.card) == [desk.first])
    #expect(desk.review.done == 1)
}

/// The ship orders the queue when it is read: when an RWKV prediction expires, SM-2 order applies with no fact
/// (S:871–886, A:5492–5513). A ship that checks answers refuses the grade for a card that is no longer its head:
/// nothing is recorded, the review says the card changed and shows the current one, front first, and the refused
/// operation is never sent again.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerShipRefusesAGradeForACardNoLongerAtItsHead() async throws {
    let desk = try await ReviewDesk(twoCards: true, checksAnswers: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.setQueue([desk.next, desk.first])
    let write = try #require(desk.grade(.good))
    await write.value
    let refused = try #require(await desk.ship.posts.first)
    let operation = try #require(refused.form["operation-id"])
    #expect(await desk.ship.storedReceipt(operation) == ["conflict", "review-head-moved", "none"])
    #expect(desk.review.message == SeerReviewSession.cardChanged)
    try await desk.waitForFace(desk.next)
    #expect(await desk.ship.revlog.isEmpty)
    #expect(desk.review.done == 0)
    #expect(!desk.review.hasPendingIntent)
    #expect(desk.grade(.good) == nil, "the current card needs its own reveal")
    #expect(await desk.ship.posts.count == 1, "the refused operation is never sent again")
}

/// While the event stream is down or reconnecting, a fact can be lost or late: the ship can already show other text,
/// another box or another stack title. A ship that checks answers refuses a grade citing the revision the learner
/// saw: nothing is recorded, and the review shows the card as the ship has it now, to reveal and grade again.
@Test(.timeLimit(.minutes(1)), arguments: ["answer", "box", "origin"]) @MainActor
func seerShipRefusesAGradeForACardThatChangedAfterItWasShown(_ change: String) async throws {
    let desk = try await ReviewDesk(checksAnswers: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let path = switch change {
    case "answer": ["pubs", "practice", "items", "reviewed", "content", "back"]
    case "box": ["pubs", "practice", "items", "reviewed", "learn", "box"]
    default: ["pubs", "practice", "info", "title"]
    }
    let value = change == "box" ? "7" : "Edited elsewhere"
    // No fact reaches the app.
    await desk.ship.replaceStacks(try seerReplacing(await desk.ship.stacks, path, with: .string(value)))
    let write = try #require(desk.grade(.good))
    await write.value
    let refused = try #require(await desk.ship.posts.first)
    let operation = try #require(refused.form["operation-id"])
    #expect(await desk.ship.storedReceipt(operation) == ["conflict", "review-card-changed", "none"])
    #expect(await desk.ship.revlog.isEmpty)
    #expect(desk.review.message == SeerReviewSession.cardChanged)
    try await desk.waitForFace(desk.first)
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
    let posts = await desk.ship.posts
    #expect(posts.count == 2)
    #expect(posts.last?.form["head-revision"] != refused.form["head-revision"])
    #expect(await desk.ship.revlog.map(\.grade) == [.hard])
    #expect(desk.review.done == 1)
}

/// Every answer recorded anywhere moves the revisions: one revision admits one answer. A grade citing a revision that
/// another device's answer made stale is refused although the card looks the same, and the review shows it again
/// front first: its back was revealed under the stale revision.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerCardChangedByAnotherAnswerIsShownAgainFrontFirst() async throws {
    let desk = try await ReviewDesk(checksAnswers: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let elsewhere = try seerCard("~nec", "remote", "reviewed")
    await desk.ship.logAnswerElsewhere(elsewhere)
    let write = try #require(desk.grade(.good))
    await write.value
    let refused = try #require(await desk.ship.posts.first)
    let operation = try #require(refused.form["operation-id"])
    #expect(await desk.ship.storedReceipt(operation) == ["conflict", "review-card-changed", "none"])
    #expect(desk.review.message == SeerReviewSession.cardChanged)
    try await desk.waitForFace(desk.first)
    #expect(desk.grade(.good) == nil, "the back is not reopened")
    desk.flip()
    desk.clock.settle()
    try await seerUntil { desk.review.canGrade }
    let again = try #require(desk.grade(.good))
    await again.value
    #expect(await desk.ship.posts.count == 2)
    #expect(await desk.ship.revlog.map(\.card) == [elsewhere, desk.first])
    #expect(desk.review.done == 1)
}

/// A fact that changes the card on screen withdraws its revision with the face. The card is read again, with its
/// revision, from one `/seer/stacks.json` response and presented front first; the grade cites that revision and the
/// ship accepts it. The face the fact and the queue read assembled has no revision for its new text.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerFactChangingTheShownCardPresentsItAgainWithItsOwnRevision() async throws {
    let desk = try await ReviewDesk(checksAnswers: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let shown = await desk.ship.headRevision
    let path = ["pubs", "practice", "items", "reviewed", "content", "back"]
    await desk.ship.replaceStacks(try seerReplacing(await desk.ship.stacks, path, with: .string("Edited with a fact")))
    let stack = try SeerCursor(await desk.ship.stacks).field("pubs").field("practice").value
    await desk.ship.emitPrimary(.object(["update-stack": .object(["~zod": .object(["practice": stack])])]))
    try await seerUntil { desk.face()?.item.content.back == "Edited with a fact" }
    try await desk.waitForFace(desk.first)
    #expect(desk.grade(.good) == nil, "the changed card needs a new reveal")
    let current = await desk.ship.headRevision
    #expect(current != shown)
    desk.flip()
    desk.clock.settle()
    try await seerUntil { desk.review.canGrade }
    let write = try #require(desk.grade(.good))
    await write.value
    let posts = await desk.ship.posts
    #expect(posts.count == 1)
    #expect(posts.first?.form["head-revision"] == current)
    #expect(await desk.ship.revlog.map(\.card) == [desk.first])
    #expect(desk.review.done == 1)
}

/// The ship checks the head when the answer arrives, so a revealed card stays gradable while a harmless fact's order
/// is read. An older ship's grade waits for that read (`seerHarmlessFactKeepsTheRevealedFaceAndSuspendsGradingUntilOrdered`).
@Test(.timeLimit(.minutes(1))) @MainActor
func seerCheckingShipGradesWhileAHarmlessFactIsReconciled() async throws {
    let desk = try await ReviewDesk(checksAnswers: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.holdNext(.queue)
    let handled = desk.review.snapshotRevision
    await desk.ship.emitPrimary()
    try await seerUntil { desk.review.snapshotRevision == handled + 1 }
    await desk.ship.waitUntilHeld(.queue)
    #expect(desk.review.canGrade)
    let write = try #require(desk.grade(.good))
    // The grade neither reads nor waits for the held order.
    try await seerUntil { desk.review.done == 1 }
    #expect(await desk.ship.posts.count == 1)
    #expect(await desk.ship.revlog.map(\.card) == [desk.first])
    await desk.ship.release(.queue)
    await write.value
}

/// A reorder's fact carries the review set, not the order. A reply that a later fact superseded is no reason to hold
/// back a grade admitted before it on a ship that checks answers: the ship judges the head when the form arrives.
/// Back at the head at the same revision, the card is graded; still behind the other, it is refused and nothing is
/// recorded.
@Test(.timeLimit(.minutes(1)), arguments: [true, false]) @MainActor
func seerSupersededReplyShowingAnotherHeadLeavesTheGradeToTheShip(_ restored: Bool) async throws {
    let desk = try await ReviewDesk(twoCards: true, checksAnswers: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.holdNext(.epoch)
    let write = try #require(desk.grade(.good))
    await desk.ship.waitUntilHeld(.epoch)
    await desk.ship.setQueue([desk.next, desk.first])
    await desk.ship.holdNext(.queue)
    await desk.ship.emitPrimary(.object(["update-review": SeerTestShip.encode([desk.next, desk.first])]))
    // The held read has already captured the reordered queue.
    await desk.ship.waitUntilHeld(.queue)
    if restored {
        await desk.ship.setQueue([desk.first, desk.next])
        let handled = desk.review.snapshotRevision
        await desk.ship.emitPrimary(.object(["update-review": SeerTestShip.encode([desk.first, desk.next])]))
        try await seerUntil { desk.review.snapshotRevision == handled + 1 }
    }
    await desk.ship.release(.queue)
    #expect(await desk.store.awaitCurrentSnapshot())
    await desk.ship.release(.epoch)
    await write.value
    #expect(await desk.ship.posts.count == 1)
    if restored {
        #expect(await desk.ship.revlog.map(\.card) == [desk.first])
        #expect(desk.review.done == 1)
    } else {
        #expect(await desk.ship.revlog.isEmpty)
        #expect(desk.review.message == SeerReviewSession.cardChanged)
        try await desk.waitForFace(desk.next)
        #expect(desk.review.done == 0)
    }
}

/// The face and its revision both come from `/seer/stacks.json`, so the review page is read only for the stamp its
/// render leaves (`stamp-shown`, A:1727–1745): which card it shows, or whether the app can read it, proves nothing.
/// An older ship's face still needs a render that shows it (`seerRejectsAReorderBetweenQueueAndRender`).
@Test(.timeLimit(.minutes(1))) @MainActor
func seerCheckingShipRendersTheReviewPageOnlyForItsStamp() async throws {
    let desk = try await ReviewDesk(checksAnswers: true)
    defer { desk.running.cancel() }
    let renders = await desk.ship.reads.filter { $0 == "/apps/seer/review" }.count
    await desk.ship.nextRender(status: 200, html: "<p>A review page this app cannot read.</p>")
    try await desk.openAndReveal()
    #expect(await desk.ship.reads.filter { $0 == "/apps/seer/review" }.count == renders + 1)
    let write = try #require(desk.grade(.good))
    await write.value
    #expect(await desk.ship.revlog.map(\.card) == [desk.first])
    #expect(desk.review.done == 1)
}

/// The test ship's `head-revision` moves as the desk's does (desk 9aa0d9d, `+review-revision`): with the idempotency
/// epoch, which a reinstall or an activity-history clear renews; anything in the head card's row, shown or not; the
/// title of the stack it is read from; and every answer logged anywhere. Reordering other cards and rendering leave it
/// alone. The older desk, and a ship gone back to it, serves no such key.
@Test(.timeLimit(.minutes(1)))
func seerTestShipHeadRevisionMovesAsTheDesksDoes() async throws {
    let first = try seerCard("~zod", "practice", "reviewed")
    let next = try seerCard("~zod", "practice", "new-card")
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"), checksAnswers: true)
    await ship.setQueue([first, next])
    let start = try #require(await ship.headRevision)
    let served = try SeerCursor(await ship.fetchJSON(path: ShipPath("/seer/stacks.json"))).field("head-revision").string()
    #expect(served == start)
    await ship.setQueue([first])
    _ = try await ship.request(.get, path: ShipPath("/apps/seer/review"))
    #expect(await ship.headRevision == start)
    let stacks = await ship.stacks
    let row = ["pubs", "practice", "items", "reviewed"]
    for (path, value) in [
        (row + ["content", "back"], JSONValue.string("Edited")),
        (row + ["learn", "box"], .string("7")),
        (["pubs", "practice", "info", "title"], .string("Renamed")),
        // The review page shows none of these.
        (row + ["last-review"], .int(1_700_000_000_124)),
        (row + ["content", "comments"], .array([.string("A comment")])),
        (row + ["name"], .string("new-card")),
    ] {
        await ship.replaceStacks(try seerReplacing(stacks, path, with: value))
        #expect(await ship.headRevision != start, "\(path.suffix(2))")
    }
    await ship.replaceStacks(stacks)
    #expect(await ship.headRevision == start)
    await ship.retire(to: "~2026.11.24..08.00.00")
    let renewed = try #require(await ship.headRevision)
    #expect(renewed != start, "a new epoch, as after a reinstall or an activity-history clear")
    await ship.logAnswerElsewhere(try seerCard("~nec", "remote", "reviewed"))
    #expect(await ship.headRevision != renewed)
    await ship.downgrade()
    #expect(try SeerCursor(await ship.fetchJSON(path: ShipPath("/seer/stacks.json"))).object()["head-revision"] == nil)
    let older = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    #expect(try SeerCursor(await older.fetchJSON(path: ShipPath("/seer/stacks.json"))).object()["head-revision"] == nil)
}

/// A desk without the route that checks answers answers it 404 and records nothing for that delivery. That proves
/// nothing about another delivery of the same envelope, so the outcome stays unknown on the lookup's miss. Every send,
/// first, automatic replay after a lost response, or manual retry, is the same bytes to the same route: never the plain
/// route, which would grade the card whatever it is now.
@Test(.timeLimit(.minutes(1)))
func seerAnswerToADeskWithoutTheCheckingRouteStaysUnknownAndIsSentNowhereElse() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let seer = SeerClient(access: ship, our: try #require(Ship("~zod")))
    let watch = try await ship.watchPrimary()
    let card = try seerCard("~zod", "practice", "reviewed")
    await ship.setQueue([card])
    let envelope = try await seer.prepare(.answer(card, .good, headRevision: SeerReviewRevision("0v1.k2a")))
    guard case let .checkLost(.unknown(miss?)) = await seer.perform(envelope, whileLive: watch) else { Issue.record("Expected the lost check"); return }
    #expect(miss.isLookupMiss)
    #expect(envelope.canReplay(after: miss), "the miss is this operation's, and its outcome is unknown")
    #expect(await seer.lookup(envelope) == .unknown(miss), "the lookup alone knows nothing of the 404")
    #expect(await seer.retryMissing(envelope, after: miss, whileLive: watch) == .checkLost(.unknown(miss)))
    await ship.drop(.beforeShip)
    #expect(await seer.perform(envelope, whileLive: watch) == .checkLost(.unknown(miss)))
    #expect(await ship.posts == Array(repeating: .init(route: "conditional-answer", body: envelope.body), count: 4))
    #expect(await ship.revlog.isEmpty)
    #expect(await ship.receiptCount == 0)
}

/// A 404 says only that one delivery reached a desk without the route. A first delivery that reached the desk while it
/// had the route can still have been graded, and its receipt kept through the downgrade: the receipt decides.
@Test(.timeLimit(.minutes(1)))
func seerReceiptDecidesWhenTheCheckingRouteAnswers404() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"), checksAnswers: true)
    let seer = SeerClient(access: ship, our: try #require(Ship("~zod")))
    let watch = try await ship.watchPrimary()
    let card = try seerCard("~zod", "practice", "reviewed")
    await ship.setQueue([card])
    let presented = try #require(await ship.headRevision.flatMap(SeerReviewRevision.init))
    let envelope = try await seer.prepare(.answer(card, .good, headRevision: presented))
    await ship.drop(.delayed)
    let result = await seer.perform(envelope, whileLive: watch) {
        // The first packet arrives after the miss and before the replay, which finds the desk gone back.
        await ship.deliverDelayedPost()
        await ship.downgrade()
        return true
    }
    guard case .confirmed = result else { Issue.record("Expected the kept receipt, got \(result)"); return }
    #expect(await ship.posts == Array(repeating: .init(route: "conditional-answer", body: envelope.body), count: 2))
    #expect(await ship.revlog.map(\.card) == [card])
}

/// A checked answer whose response was lost is replayed after a matched miss as the same bytes to the same route.
@Test(.timeLimit(.minutes(1)))
func seerReplayOfACheckedAnswerResendsItsBytesToItsRoute() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"), checksAnswers: true)
    let seer = SeerClient(access: ship, our: try #require(Ship("~zod")))
    let watch = try await ship.watchPrimary()
    let card = try seerCard("~zod", "practice", "reviewed")
    await ship.setQueue([card])
    let presented = try #require(await ship.headRevision.flatMap(SeerReviewRevision.init))
    let envelope = try await seer.prepare(.answer(card, .hard, headRevision: presented))
    await ship.drop(.beforeShip)
    guard case .confirmed = await seer.perform(envelope, whileLive: watch) else { Issue.record("Expected the replayed grade"); return }
    #expect(await ship.posts == Array(repeating: .init(route: "conditional-answer", body: envelope.body), count: 2))
    #expect(await ship.revlog.map(\.grade) == [.hard])
}

/// The ship goes back to a desk without the check between the card and its grade. The grade's route answers 404 and
/// records nothing, and no receipt is found: the answer stays unconfirmed under its operation, is sent nowhere else
/// and never again in other bytes, and nothing is counted. The page says why and offers to leave it, not to resend it.
/// After leaving it, the card's next read has no revision, so the card is proved and graded as an older desk's.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerDowngradeBetweenPresentationAndSendKeepsTheAnswerUnconfirmed() async throws {
    let desk = try await ReviewDesk(checksAnswers: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let presented = await desk.ship.headRevision
    await desk.ship.downgrade()
    let write = try #require(desk.grade(.good))
    await write.value
    let sent = try #require(await desk.ship.posts.first)
    #expect(await desk.ship.posts == [sent])
    #expect(sent.route == "conditional-answer")
    #expect(sent.form["head-revision"] == presented)
    guard case let .unknown(submission, miss?) = desk.review.page else { Issue.record("Expected an unconfirmed answer"); return }
    #expect(miss.isLookupMiss)
    #expect(submission.envelope.body == sent.body)
    #expect(desk.review.shipLostCheck)
    #expect(desk.review.canLeaveUnconfirmed)
    #expect(desk.resend() == nil, "the route the ship lacks is not offered again")
    #expect(desk.review.done == 0)
    #expect(await desk.ship.revlog.isEmpty)
    desk.checkResult()
    try await seerUntil { if case .unknown = desk.review.page { return true } else { return false } }
    #expect(desk.review.canLeaveUnconfirmed, "checking again keeps the lost check")
    #expect(await desk.ship.posts == [sent])
    desk.leaveUnconfirmed()
    try await desk.waitForFace(desk.first)
    #expect(desk.review.message == "The original answer may still be recorded. It was not counted here.")
    #expect(await desk.ship.posts == [sent])
    desk.flip()
    desk.clock.settle()
    try await seerUntil { desk.review.canGrade }
    let again = try #require(desk.grade(.good))
    await again.value
    let posts = await desk.ship.posts
    #expect(posts.count == 2)
    #expect(posts.last?.route == "answer")
    #expect(posts.last?.form["head-revision"] == nil)
    #expect(posts.last?.form["operation-id"] != sent.form["operation-id"])
    #expect(await desk.ship.revlog.map(\.card) == [desk.first])
    #expect(desk.review.done == 1)
}

/// An activity-history clear (or a reinstall) after the card was shown renews the epoch the revision covers. The grade
/// goes in the new epoch, citing the revision the learner saw, and the ship refuses it as a changed card: nothing is
/// recorded, and the card is shown again as the ship has it now.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerNewEpochAfterPresentationIsRefusedAsACardChange() async throws {
    let desk = try await ReviewDesk(checksAnswers: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let presented = await desk.ship.headRevision
    await desk.ship.retire(to: "~2026.11.24..08.00.00")
    let write = try #require(desk.grade(.good))
    await write.value
    let refused = try #require(await desk.ship.posts.first)
    #expect(refused.form["idempotency-epoch"] == "~2026.11.24..08.00.00")
    #expect(refused.form["head-revision"] == presented)
    let operation = try #require(refused.form["operation-id"])
    #expect(await desk.ship.storedReceipt(operation) == ["conflict", "review-card-changed", "none"])
    #expect(await desk.ship.revlog.isEmpty)
    #expect(desk.review.message == SeerReviewSession.cardChanged)
    try await desk.waitForFace(desk.first)
    #expect(desk.review.done == 0)
    #expect(await desk.ship.posts.count == 1)
}

/// A head whose row names another card is refused on every grade (desk 9aa0d9d, `review-card-misfiled`): grading it
/// would write the other card. The review keeps the card in view with the ship's reason, front first, and does not
/// offer it for grading again at that revision; nothing is recorded or counted. Once the row is repaired, the card's
/// next read has a new revision and grades.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerMisfiledHeadIsNotGradableAndSaysWhyInTheShipsWords() async throws {
    let desk = try await ReviewDesk(checksAnswers: true)
    defer { desk.running.cancel() }
    let stacks = await desk.ship.stacks
    let path = ["pubs", "practice", "items", "reviewed", "name"]
    await desk.ship.replaceStacks(try seerReplacing(stacks, path, with: .string("new-card")))
    try await desk.openAndReveal()
    let write = try #require(desk.grade(.good))
    await write.value
    let refused = try #require(await desk.ship.posts.first)
    let operation = try #require(refused.form["operation-id"])
    #expect(await desk.ship.storedReceipt(operation) == ["conflict", "review-card-misfiled", "none"])
    #expect(desk.review.message == SeerReceipt.problem("review-card-misfiled"))
    #expect(desk.review.message != SeerOutcomeText.problemDefault)
    try await desk.waitForFace(desk.first)
    desk.flip()
    desk.clock.settle()
    try await desk.waitForFace(desk.first, revealed: true)
    #expect(!desk.review.canGrade, "the same revision is refused the same way")
    #expect(desk.grade(.good) == nil)
    #expect(await desk.ship.posts.count == 1)
    #expect(await desk.ship.revlog.isEmpty)
    #expect(desk.review.done == 0)
    await desk.ship.replaceStacks(stacks)
    desk.review.refresh()
    try await desk.waitForFace(desk.first)
    desk.flip()
    desk.clock.settle()
    try await seerUntil { desk.review.canGrade }
    let again = try #require(desk.grade(.good))
    await again.value
    #expect(await desk.ship.posts.count == 2)
    #expect(await desk.ship.revlog.map(\.card) == [desk.first])
    #expect(desk.review.done == 1)
}

/// Grading one of our cards also clears the review slot under its name (desk 44815e8, `review-slot-taken`). When a
/// copy of a followed stack has put another ship's card of the same name in that slot, the ship refuses the grade:
/// recording it would take that card out of the queue. Like a misfiled row, the refusal holds at the card's revision,
/// which does not cover the slot. The review keeps the card in view with the ship's reason, front first, and does not
/// offer it for grading again at that revision; nothing is recorded or counted, and the other card stays due. An edit
/// puts the card back in its slot and changes its row, so its next read has a new revision and grades.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerTakenReviewSlotIsNotGradableAndSaysWhyInTheShipsWords() async throws {
    let desk = try await ReviewDesk(checksAnswers: true)
    defer { desk.running.cancel() }
    let stacks = await desk.ship.stacks
    let theirs = try seerCard("~nec", "practice", "reviewed")
    let slot = ["pubs", "practice", "review-items", "reviewed", "content", "author"]
    await desk.ship.replaceStacks(try seerReplacing(stacks, slot, with: .string("~nec")))
    await desk.ship.predict([desk.first])
    await desk.ship.setQueue([theirs])
    try await desk.openAndReveal()
    let presented = await desk.ship.headRevision
    let write = try #require(desk.grade(.good))
    await write.value
    let refused = try #require(await desk.ship.posts.first)
    #expect(refused.route == "conditional-answer")
    #expect(refused.form["head-revision"] == presented)
    let operation = try #require(refused.form["operation-id"])
    #expect(await desk.ship.storedReceipt(operation) == ["conflict", "review-slot-taken", "none"])
    #expect(desk.review.message == SeerReceipt.problem("review-slot-taken"))
    #expect(desk.review.message != SeerOutcomeText.problemDefault)
    try await desk.waitForFace(desk.first)
    #expect(await desk.ship.headRevision == presented, "the slot is not in the revision")
    desk.flip()
    desk.clock.settle()
    try await desk.waitForFace(desk.first, revealed: true)
    #expect(!desk.review.canGrade, "the same revision is refused the same way")
    #expect(desk.grade(.good) == nil)
    #expect(await desk.ship.posts.count == 1)
    #expect(await desk.ship.revlog.isEmpty)
    #expect(await desk.ship.sm2 == [theirs], "the card in the slot is still due")
    #expect(desk.review.done == 0)
    let back = ["pubs", "practice", "items", "reviewed", "content", "back"]
    let edited = try seerReplacing(stacks, back, with: .string("An edited answer"))
    let row = try SeerCursor(edited).field("pubs").field("practice").field("items").field("reviewed").value
    await desk.ship.replaceStacks(try seerReplacing(edited, ["pubs", "practice", "review-items", "reviewed"], with: row))
    await desk.ship.setQueue([desk.first])
    desk.review.refresh()
    try await desk.waitForFace(desk.first)
    desk.flip()
    desk.clock.settle()
    try await seerUntil { desk.review.canGrade }
    let again = try #require(desk.grade(.good))
    await again.value
    #expect(await desk.ship.posts.count == 2)
    #expect(await desk.ship.revlog.map(\.card) == [desk.first])
    #expect(desk.review.done == 1)
}

/// The ship gains the check after an older desk's card was shown, before the grade's admission read. That read finds
/// `head-revision`, and the plain route of a ship that checks answers grades whatever card a form names, without the
/// check: no plain form is sent. The card is shown again as that read has it, with its revision, front first, and its
/// grade cites the revision.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerShipThatGainsTheCheckBeforeAPlainAnswerIsSentGetsNone() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.holdNext(.epoch)
    let write = try #require(desk.grade(.good))
    await desk.ship.waitUntilHeld(.epoch)
    await desk.ship.upgrade()
    await desk.ship.release(.epoch)
    await write.value
    #expect(await desk.ship.posts.isEmpty)
    #expect(await desk.ship.revlog.isEmpty)
    #expect(desk.review.message == SeerReviewSession.checkGainedBeforeSend)
    try await desk.waitForFace(desk.first)
    #expect(desk.grade(.good) == nil, "a new reveal is needed")
    let presented = await desk.ship.headRevision
    desk.flip()
    desk.clock.settle()
    try await seerUntil { desk.review.canGrade }
    let again = try #require(desk.grade(.good))
    await again.value
    let posts = await desk.ship.posts
    #expect(posts.map(\.route) == ["conditional-answer"])
    #expect(posts.first?.form["head-revision"] == presented)
    #expect(await desk.ship.revlog.map(\.card) == [desk.first])
    #expect(desk.review.done == 1)
}

/// An older desk's plain answer is lost on the way, and the ship gains the check before the answer is sent again. A read
/// finds `head-revision` while the answer is pending: the replay's own read (`replay`); that read and the read of the
/// watch the store heard interrupted and rebound while it was out, which leaves the replay unsent (`rebound`); that read
/// alone, the ship losing the check before the rebound watch's read (`superseded`); or a read the store took in before
/// the replay, the ship losing the check before the replay's own read (`earlier`). The plain form is not sent again, nor
/// rewritten into a checked one, even once the ship's reads show no check: its outcome stays unknown under its own
/// operation, the page offers to leave it, not to resend it, and Check result only looks it up. Once it is left, the card
/// is shown with its revision and its grade cites that.
@Test(.timeLimit(.minutes(1)), arguments: ["replay", "rebound", "superseded", "earlier"]) @MainActor
func seerShipThatGainsTheCheckBeforeAPlainReplayGetsNone(_ read: String) async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.drop(.beforeShip)
    await desk.ship.holdNext(.receipt)
    let write = try #require(desk.grade(.good))
    await desk.ship.waitUntilHeld(.receipt)
    await desk.ship.upgrade()
    switch read {
    case "rebound", "superseded":
        let admitted = try #require(desk.store.primaryAuthority)
        await desk.ship.holdNext(.library)
        await desk.ship.release(.receipt)
        await desk.ship.waitUntilHeld(.library)
        await desk.ship.interruptPrimary()
        try await seerUntil { desk.store.primaryFeed == .connecting }
        await desk.ship.rebindPrimary()
        try await seerUntil { desk.store.primaryFeed == .watched }
        if read == "superseded" { await desk.ship.downgrade() }
        await desk.ship.release(.library)
        await write.value
        let rebound = try #require(desk.store.primaryAuthority, "the rebound watch's own read was published")
        #expect(rebound != admitted)
        #expect(desk.store.library.value?.headRevision.checksAnswers == (read == "rebound"))
    case "earlier":
        #expect(await desk.store.refreshLibrary())
        await desk.ship.downgrade()
        await desk.ship.release(.receipt)
        await write.value
    default:
        await desk.ship.release(.receipt)
        await write.value
    }
    let lost = try #require(await desk.ship.posts.first)
    #expect(lost.route == "answer")
    #expect(await desk.ship.posts == [lost])
    guard case let .unknown(submission, miss?) = desk.review.page else {
        Issue.record("Expected an unconfirmed answer: \(desk.review.page)"); return
    }
    #expect(miss.isLookupMiss)
    #expect(submission.envelope.body == lost.body)
    #expect(desk.review.shipGainedCheck)
    #expect(desk.review.canLeaveUnconfirmed)
    #expect(desk.resend() == nil, "the plain form is not offered again")
    desk.checkResult()
    try await seerUntil { if case .unknown = desk.review.page { return true } else { return false } }
    #expect(desk.review.canLeaveUnconfirmed, "checking again keeps it")
    #expect(await desk.ship.posts == [lost])
    // Reads without the check change nothing for it: it was pending while the ship checked answers.
    await desk.ship.downgrade()
    #expect(await desk.store.refreshLibrary())
    #expect(desk.store.library.value?.headRevision == .unsupported)
    #expect(desk.review.canLeaveUnconfirmed)
    #expect(desk.resend() == nil)
    #expect(await desk.ship.posts == [lost])
    #expect(await desk.ship.revlog.isEmpty)
    #expect(desk.review.done == 0)
    // The ship gains the check again, so the card is shown with its revision once the answer is left.
    await desk.ship.upgrade()
    #expect(await desk.store.refreshLibrary())
    desk.leaveUnconfirmed()
    try await desk.waitForFace(desk.first)
    let presented = await desk.ship.headRevision
    desk.flip()
    desk.clock.settle()
    try await seerUntil { desk.review.canGrade }
    let again = try #require(desk.grade(.good))
    await again.value
    let posts = await desk.ship.posts
    #expect(posts.map(\.route) == ["answer", "conditional-answer"])
    #expect(posts.last?.form["head-revision"] == presented)
    #expect(await desk.ship.revlog.map(\.card) == [desk.first])
    #expect(desk.review.done == 1)
}

/// An older desk's plain answer is delayed on the way, and the ship gains the check before it is sent again, so the
/// learner may leave it unconfirmed, as before. It can still arrive, and the plain route grades the card it names
/// whatever the head is then. So no library change that can move the head is sent until a lookup settles the answer:
/// here Review next would put `reviewed` ahead of `new-card`, the card answered. Follow, which moves no card, still
/// goes. Once the delayed answer lands (`delivered`), or its epoch retires (`retired`), Review next goes.
@Test(.timeLimit(.minutes(1)), arguments: ["delivered", "retired"]) @MainActor
func seerPlainAnswerLeftUnconfirmedHoldsLibraryChangesThatMoveTheHeadUntilItSettles(_ settled: String) async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    // `new-card` is the only due card; `reviewed`, which the desk lists first once it is due, is not.
    let root = await desk.ship.stacks
    await desk.ship.replaceStacks(try seerReplacing(root, ["pubs", "practice", "review-items", "reviewed"], with: nil))
    await desk.ship.setQueue([desk.next])
    #expect(await desk.store.refreshLibrary())
    desk.review.enter(desk.store, visit: desk.visit)
    try await desk.waitForFace(desk.next)
    desk.flip()
    try await desk.waitForFace(desk.next, revealed: true)
    desk.clock.settle()
    try await seerUntil { desk.review.canGrade }
    await desk.ship.drop(.delayed)
    await desk.ship.holdNext(.receipt)
    let write = try #require(desk.grade(.good))
    await desk.ship.waitUntilHeld(.receipt)
    await desk.ship.upgrade()
    await desk.ship.release(.receipt)
    await write.value
    guard case let .unknown(_, miss?) = desk.review.page, miss.isLookupMiss else {
        Issue.record("Expected an unconfirmed answer: \(desk.review.page)"); return
    }
    #expect(desk.review.canLeaveUnconfirmed)
    desk.leaveUnconfirmed()
    try await desk.waitForFace(desk.next)
    #expect(desk.store.acceptsLibraryWrites)
    let row = try #require(desk.store.library.value?.item(desk.first))
    let raise = SeerAction.raiseItem(stack: desk.first.stack, item: desk.first.item)
    let held = try #require(desk.store.submit(raise, chosen: desk.store.choice(of: desk.first.stack, row: row)))
    #expect(await held.value == .notSent(SeerLibraryMutations.leftAnswerWait))
    let nec = try #require(Ship("~nec"))
    let follow = try #require(desk.store.submit(.follow(ship: nec, stack: try StackName("shared"))))
    guard case .confirmed = await follow.value else { Issue.record("Follow waited for the answer"); return }
    #expect(await desk.ship.posts.map(\.route) == ["answer", "import"])
    #expect(await desk.ship.queue == [desk.next])
    if settled == "delivered" {
        await desk.ship.deliverDelayedPost()
        #expect(await desk.ship.revlog.map(\.card) == [desk.next], "the answer graded its card while it was first")
    } else {
        await desk.ship.retire(to: "~2026.11.24")
    }
    let sent = try #require(desk.store.submit(raise, chosen: desk.store.choice(of: desk.first.stack, row: row)))
    guard case .confirmed = await sent.value else { Issue.record("Review next still waited once the answer was settled"); return }
    #expect(await desk.ship.posts.map(\.route) == ["answer", "import", "raise-item"])
    #expect(await desk.ship.queue.first == desk.first)
    if settled == "retired" {
        await desk.ship.deliverDelayedPost()
        #expect(await desk.ship.revlog.isEmpty, "the ship ignores a form of a retired epoch")
    }
}

/// A checked answer's response is lost, and while its lookup is out the store hears that the primary watch was
/// interrupted, or Try again withdraws it. The transport can already hold that watch live again; the store has not
/// heard so. The matched miss sends nothing again: a replay goes out only under the watch the store follows, as the
/// first send does. The answer stays pending, and nothing is graded.
@Test(.timeLimit(.minutes(1)), arguments: ["interrupted", "try again"]) @MainActor
func seerCheckedReplayGoesOutOnlyUnderTheWatchTheStoreFollows(_ loss: String) async throws {
    let desk = try await ReviewDesk(checksAnswers: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.drop(.beforeShip)
    await desk.ship.holdNext(.receipt)
    let write = try #require(desk.grade(.good))
    await desk.ship.waitUntilHeld(.receipt)
    if loss == "interrupted" {
        await desk.ship.interruptPrimary()
        try await seerUntil { desk.store.primaryFeed == .connecting }
        // The transport rebinds the watch on the same subscription; the store has not read the acknowledgement.
        await desk.ship.restorePrimaryUnheard()
    } else {
        desk.store.retry()
    }
    await desk.ship.release(.receipt)
    await write.value
    #expect(await desk.ship.posts.count == 1, "only the lost original")
    guard case let .unknown(_, miss?) = desk.review.page else {
        Issue.record("Expected the answer pending: \(desk.review.page)"); return
    }
    #expect(miss.isLookupMiss)
    #expect(desk.review.message == "Live updates were interrupted, so the answer was not sent again.")
    #expect(await desk.ship.revlog.isEmpty)
    #expect(desk.review.done == 0)
}

/// The store hears that the primary watch was rebound while the grade's epoch is read, and the full read that
/// reconciles the rebound watch is still out. The watch keeps its subscription and the card its head and revision, but
/// the grade was admitted under the watch as it was before: nothing is sent. The card is shown again from the rebound
/// watch's read, front first, and its grade then goes out once.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerWatchReboundWhileTheGradeIsPreparedSendsNothing() async throws {
    let desk = try await ReviewDesk(checksAnswers: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let presented = await desk.ship.headRevision
    await desk.ship.holdNext(.epoch)
    let write = try #require(desk.grade(.good))
    await desk.ship.waitUntilHeld(.epoch)
    await desk.ship.holdNext(.library)
    await desk.ship.rebindPrimary()
    await desk.ship.waitUntilHeld(.library)
    #expect(desk.store.primaryFeed == .watched)
    await desk.ship.release(.epoch)
    try await seerUntil { desk.review.page != .preparing }
    #expect(await desk.ship.posts.isEmpty)
    #expect(desk.review.message == "Live updates were interrupted. No answer was sent.")
    await desk.ship.release(.library)
    await write.value
    try await desk.waitForFace(desk.first)
    #expect(desk.grade(.good) == nil, "a new reveal is needed")
    desk.flip()
    desk.clock.settle()
    try await seerUntil { desk.review.canGrade }
    let again = try #require(desk.grade(.good))
    await again.value
    let posts = await desk.ship.posts
    #expect(posts.count == 1)
    #expect(posts.first?.form["head-revision"] == presented, "the head and its revision never changed")
    #expect(await desk.ship.revlog.map(\.card) == [desk.first])
    #expect(desk.review.done == 1)
}

/// A resend is a send, admitted under the primary watch only once the store has reconciled it: after a rebind, not
/// until the full read made under the rebound watch is published. Until then the page offers no resend.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerResendWaitsForTheReboundWatchsOwnRead() async throws {
    let desk = try await ReviewDesk(checksAnswers: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    // The first send and its automatic replay are both lost on the way.
    await desk.ship.drop(.beforeShip, .beforeShip)
    let write = try #require(desk.grade(.good))
    await write.value
    guard case .unknown(_, _?) = desk.review.page else { Issue.record("Expected a missing result: \(desk.review.page)"); return }
    #expect(desk.review.canResend)
    await desk.ship.holdNext(.library)
    await desk.ship.rebindPrimary()
    await desk.ship.waitUntilHeld(.library)
    #expect(desk.store.primaryFeed == .watched)
    #expect(!desk.review.canResend)
    #expect(desk.resend() == nil)
    await desk.ship.release(.library)
    try await seerUntil { desk.review.canResend }
    let resent = try #require(desk.resend())
    await resent.value
    #expect(await desk.ship.posts.count == 3)
    #expect(await desk.ship.revlog.map(\.card) == [desk.first])
    #expect(desk.review.done == 1)
}

/// An answer not recorded (its epoch read failed, the transport refused it unsent, or the ship refused it) reopens the
/// back only for the card at the revision it was shown with. Another device's answer moves the card's revision and
/// changes nothing the review shows: the card is shown again front first, and the learner reveals it again before a
/// grade, which cites the new revision. At the same revision the back reopens.
@Test(.timeLimit(.minutes(1)), arguments: ["prepare", "unsent", "refused"], [true, false]) @MainActor
func seerAnswerNotRecordedReopensTheBackOnlyAtItsRevision(_ path: String, _ moved: Bool) async throws {
    let desk = try await ReviewDesk(checksAnswers: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let presented = await desk.ship.headRevision
    if moved { await desk.ship.logAnswerElsewhere(try seerCard("~nec", "remote", "reviewed")) }
    switch path {
    case "prepare": await desk.ship.failNext(.epoch)
    case "unsent": await desk.ship.drop(.notAdmitted)
    default: await desk.ship.refuse("conditional-answer", status: "invalid", reason: "action-trapped")
    }
    let write = try #require(desk.grade(.good))
    await write.value
    #expect(await desk.ship.revlog.filter { $0.card == desk.first }.isEmpty)
    try await seerUntil { if case .card = desk.review.page { return true } else { return false } }
    guard case let .card(face, revealed, _) = desk.review.page else { return }
    #expect(face.key == desk.first)
    #expect(revealed == !moved, "the back reopens only at the revision it was shown with")
    let current = await desk.ship.headRevision
    #expect((current != presented) == moved)
    if moved {
        #expect(desk.grade(.good) == nil, "a new reveal is needed")
        desk.flip()
        desk.clock.settle()
    }
    try await seerUntil { desk.review.canGrade }
    let again = try #require(desk.grade(.good))
    await again.value
    #expect(await desk.ship.posts.last?.form["head-revision"] == current)
    if path != "refused" {
        #expect(await desk.ship.revlog.last?.card == desk.first)
        #expect(desk.review.done == 1)
    }
}

/// The ship goes back to a desk without the check after the card was shown, and the grade's route answers 404. The
/// lookup after it settles nothing: the receipt route is unavailable and the retried lookup misses, or its reply is
/// unreadable and Check result then misses. The 404 stays with the answer, which is never offered to be sent again;
/// the page offers to leave it. One send in all.
@Test(.timeLimit(.minutes(1)), arguments: ["unavailable", "unreadable"]) @MainActor
func seerLostCheckStaysWithTheAnswerThroughAnUnsettledLookup(_ lookup: String) async throws {
    let desk = try await ReviewDesk(checksAnswers: true)
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    await desk.ship.downgrade()
    if lookup == "unavailable" {
        await desk.ship.failNext(.receipt, with: .http(status: 503, body: ""))
    } else {
        await desk.ship.nextReceipt(.malformed)
    }
    let write = try #require(desk.grade(.good))
    await write.value
    let sent = try #require(await desk.ship.posts.first)
    #expect(sent.route == "conditional-answer")
    if lookup == "unreadable" {
        guard case .unknown(_, nil) = desk.review.page else { Issue.record("Expected no receipt yet: \(desk.review.page)"); return }
        #expect(desk.resend() == nil)
        desk.checkResult()
        try await seerUntil { if case .unknown(_, _?) = desk.review.page { return true } else { return false } }
    }
    guard case let .unknown(submission, miss?) = desk.review.page else {
        Issue.record("Expected an unconfirmed answer: \(desk.review.page)"); return
    }
    #expect(miss.isLookupMiss)
    #expect(submission.envelope.body == sent.body)
    #expect(desk.review.shipLostCheck)
    #expect(desk.review.canLeaveUnconfirmed)
    #expect(desk.resend() == nil, "the route the ship lacks is not offered again")
    #expect(await desk.ship.posts == [sent])
    #expect(await desk.ship.revlog.isEmpty)
    #expect(desk.review.done == 0)
}

/// A read published while the review page renders the head for its stamp (a reconnected tile's, say) puts another
/// card at the head. The card the render was started for is not presented: the current head is, from its own full
/// read, front first, and nothing is graded for the card it replaced.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerHeadPublishedWhileTheStampRendersIsPresentedInstead() async throws {
    let desk = try await ReviewDesk(twoCards: true, checksAnswers: true)
    defer { desk.running.cancel() }
    await desk.ship.holdNext(.render)
    desk.review.enter(desk.store, visit: desk.visit)
    await desk.ship.waitUntilHeld(.render)
    await desk.ship.setQueue([desk.next, desk.first])
    #expect(await desk.store.refreshQueue())
    await desk.ship.release(.render)
    try await seerUntil { if case .card = desk.review.page { return true } else { return false } }
    #expect(desk.face()?.key == desk.next, "the first card offered is the current head")
    #expect(desk.grade(.good) == nil)
    desk.flip()
    desk.clock.settle()
    try await seerUntil { desk.review.canGrade }
    let write = try #require(desk.grade(.good))
    await write.value
    let posts = await desk.ship.posts
    #expect(posts.count == 1)
    #expect(posts.first?.form["item"] == desk.next.item.rawValue)
    #expect(await desk.ship.revlog.map(\.card) == [desk.next])
}
