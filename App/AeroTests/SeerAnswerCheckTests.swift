import Foundation
import Testing
@testable import Aero
@testable import AeroKit

// The desk that checks answers (c89679c): `/seer/stacks.json` returns `head-revision` with the head, an answer form
// may cite it, and the ship grades that form only while its card is the head at that revision, in the event that
// would record it. Otherwise it stores an `answered-item` / `conflict` receipt that changed nothing, and answers 409.

@Test(.timeLimit(.minutes(1)))
func seerLibraryReadsTheHeadRevisionAsTheShipsAnswerCheck() throws {
    let zod = try #require(Ship("~zod"))
    let fixture = try seerFixture("stacks-synthetic.json")
    #expect(try SeerLibrary(fixture, our: zod).headRevision == .read(SeerReviewRevision("0v3.f8kd4.ab17r.6vlt2.0pc5b.mu1qe")))
    #expect(try SeerLibrary(seerFixture("stacks-master.json"), our: try #require(Ship("~master-littel-wolfur"))).headRevision == .unsupported)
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
    try read.apply(.object(["update-review": SeerTestShip.encode(read.queue)]))
    #expect(read.headRevision == .unknown, "nor does a fact")
    var older = try library(nil)
    #expect(older.replacingQueue(older.queue).headRevision == .unsupported)
    try older.apply(.object(["update-review": SeerTestShip.encode(older.queue)]))
    #expect(older.headRevision == .unsupported)
}

@Test(.timeLimit(.minutes(1)))
func seerAnswerFormCitesItsRevisionWhereTheWebFormDoes() throws {
    let card = try seerCard("~zod", "practice", "reviewed")
    let revision = try #require(SeerReviewRevision("0v1.k2a"))
    let cited = SeerAction.answer(card, .good, headRevision: revision).fields.encoded()
    #expect(String(decoding: cited, as: UTF8.self) == "owner=~zod&stack=practice&item=reviewed&head-revision=0v1.k2a&answer=good")
    let plain = SeerAction.answer(card, .good).fields.encoded()
    #expect(String(decoding: plain, as: UTF8.self) == "owner=~zod&stack=practice&item=reviewed&answer=good")
    #expect(SeerReviewRevision("") == nil, "an empty revision is a present one that never matches, so none is ever sent")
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

/// The test ship's `head-revision` moves as the desk's does (desk c89679c, `+review-revision`): with the head card's
/// content or learning, the title of the stack it is read from, and every answer logged anywhere. Reordering other
/// cards and rendering leave it alone. The older desk serves no such key.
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
    for (path, value) in [
        (["pubs", "practice", "items", "reviewed", "content", "back"], "Edited"),
        (["pubs", "practice", "items", "reviewed", "learn", "box"], "7"),
        (["pubs", "practice", "info", "title"], "Renamed"),
    ] {
        await ship.replaceStacks(try seerReplacing(stacks, path, with: .string(value)))
        #expect(await ship.headRevision != start, "\(path.last ?? "")")
    }
    await ship.replaceStacks(stacks)
    #expect(await ship.headRevision == start)
    await ship.logAnswerElsewhere(try seerCard("~nec", "remote", "reviewed"))
    #expect(await ship.headRevision != start)
    let older = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    #expect(try SeerCursor(await older.fetchJSON(path: ShipPath("/seer/stacks.json"))).object()["head-revision"] == nil)
}
