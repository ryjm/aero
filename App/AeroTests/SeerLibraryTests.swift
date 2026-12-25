import AeroKit
import Foundation
import Testing
@testable import Aero

private let zod = Ship("~zod")!

@Test func seerFollowAddressRequiresOneValidPublisherAndStack() throws {
    let key = try #require(StackKey(followAddress: "  ~nec/night-sky\n"))
    #expect(key.owner.name == "~nec")
    #expect(key.name.rawValue == "night-sky")
    #expect(StackKey(followAddress: "~NEC/night-sky") == key)
    for input in ["", "~nec", "nec/night-sky", "~invalid/night-sky", "~nec/", "~nec//night-sky",
                  "~nec/night-sky/", "~nec/night-sky/card", "~nec/Night-sky", "~nec/0sky", "~nec/night sky"] {
        #expect(StackKey(followAddress: input) == nil)
    }
}

@Test func seerMasterLibraryResolvesQueueCardsAndTitles() throws {
    let master = try #require(Ship("~master-littel-wolfur"))
    let library = try SeerLibrary(seerFixture("stacks-master.json"), our: master)
    #expect(library.own.count == 2)
    #expect(library.followed.isEmpty)
    #expect(library.own.values.map { $0.cards.count }.sorted() == [3, 3])
    #expect(library.own.values.map { $0.queued.count }.sorted() == [3, 3])
    #expect(library.queue.map(\.item.rawValue) == ["catalog", "canary", "config", "command-shape", "affected-limit", "authority"])
    let canary = try #require(library.queue.first { $0.item.rawValue == "canary" })
    #expect(canary.owner == master)
    #expect(canary.stack == (try StackName("seer-arch-bridge")))
    let item = try #require(library.item(canary))
    #expect(item.content.title == "Alignment canary")
    #expect(SeerNote(item.content.front).body == "What does check-ship-alignment.mjs verify?")
    #expect(item.learn.box == 0)
    #expect(item.lastReview == nil)
    #expect(library.stack(canary.stackKey)?.title == "Seer architecture 8: The bridge process (bridge/seer-ai-bridge.mjs)")
    #expect(library.due(in: canary.stackKey) == 3)
}

@Test func seerSyntheticLibraryKeepsBuildFailuresFollowedStacksAndCardOrder() throws {
    let library = try SeerLibrary(seerFixture("stacks-synthetic.json"), our: zod)
    let practice = try #require(library.own[try StackName("practice")])
    guard case let .built(info) = practice.header else {
        Issue.record("expected built header")
        return
    }
    #expect(info.owner == zod)
    #expect(info.title == "Practice")
    #expect(info.created == Date(timeIntervalSince1970: 1_700_000_000))
    #expect(practice.subscribers == [try #require(Ship("~bud"))])
    #expect(practice.cards.map(\.name.rawValue) == ["new-card", "reviewed"])
    #expect(practice.queued == [try ItemName("new-card"), try ItemName("reviewed")])
    let broken = try #require(library.own[try StackName("broken")])
    #expect(broken.header == .failed(["build failed", "missing source"]))
    #expect(broken.title == "broken")
    let remoteKey = StackKey(owner: try #require(Ship("~nec")), name: try StackName("remote"))
    #expect(library.followed[remoteKey]?.title == "Remote")
    #expect(library.stack(remoteKey)?.key == remoteKey)
    // Our fork of ~nec's `remote` is a separate stack: `items` is our copy, `review-items` keeps ~nec's snapshot.
    let fork = try #require(library.stack(StackKey(owner: zod, name: try StackName("remote"))))
    #expect(fork.key.owner == zod)
    #expect(fork.item(named: try ItemName("reviewed"))?.content.author == zod)
    #expect(fork.item(named: try ItemName("reviewed"))?.content.back == "Forked back")
    #expect(fork.queued == [try ItemName("reviewed")])
    #expect(library.followed[remoteKey]?.item(named: try ItemName("reviewed"))?.content.back == "Remote back")
    let reviewed = try #require(practice.item(named: try ItemName("reviewed")))
    #expect(reviewed.content.author == zod)
    #expect(reviewed.learn.ease == 2.36)
    #expect(reviewed.learn.intervalSeconds == 129600)
    #expect(reviewed.learn.box == 3)
    #expect(reviewed.lastReview == Date(timeIntervalSince1970: 1_700_000_000.123))
    #expect(library.ownStacks.map(\.title) == ["broken", "Practice", "Remote"])
}

@Test func stackReviewCountsOnlyMatchingKeysAndFallsBackForPredictions() throws {
    let library = try SeerLibrary(seerFixture("stacks-synthetic.json"), our: zod)
    let stack = try #require(library.own[try StackName("practice")])
    let first = try seerCard("~zod", "practice", "new-card")
    let second = try seerCard("~zod", "practice", "reviewed")
    let other = try seerCard("~nec", "practice", "reviewed")
    let all = SeerLibrary(our: zod, own: [stack.key.name: stack], queue: [first, second])
    #expect(all.reviewAdditions(in: stack) == 0)
    #expect(all.replacingQueue([first]).reviewAdditions(in: stack) == nil)
    #expect(all.replacingQueue([first, other]).reviewAdditions(in: stack) == nil)
    #expect(all.replacingQueue([first, first]).reviewAdditions(in: stack) == nil)
}

@Test func seerPrimaryDeltasUseSiggedOwnerAndPreserveOrderedQueue() throws {
    let root = try seerFixture("stacks-synthetic.json")
    var library = try SeerLibrary(root, our: zod)
    let order = library.queue
    let local = try seerCard("~zod", "practice", "reviewed")
    let remote = try seerCard("~nec", "practice", "reviewed")
    let deck = try SeerCursor(root).field("pubs").field("practice").value
    var added = try seerReplacing(deck, ["info", "owner"], with: .string("~nec"))
    added = try seerReplacing(added, ["info", "title"], with: .string("Followed"))
    func nested(_ tag: String, _ value: JSONValue) -> JSONValue {
        .object([tag: .object(["~nec": .object(["practice": value])])])
    }
    try library.apply(SeerPrimaryFact(nested("add-stack", added)))
    #expect(library.stack(remote.stackKey)?.title == "Followed")
    #expect(library.stack(local.stackKey)?.title == "Practice")
    let updated = try seerReplacing(added, ["items", "reviewed", "content", "back"], with: .string("Revised answer"))
    try library.apply(SeerPrimaryFact(nested("update-stack", updated)))
    #expect(library.item(remote)?.content.back == "Revised answer")
    #expect(library.stack(remote.stackKey)?.matchingCards("revised").map(\.name.rawValue) == ["reviewed"])
    #expect(library.stack(remote.stackKey)?.matchingCards("stored back").isEmpty == true)
    #expect(library.item(local)?.content.back == "Stored back")
    let item = try SeerCursor(added).field("items").field("new-card").value
    try library.apply(SeerPrimaryFact(nested("add-item", try seerReplacing(item, ["name"], with: .string("another")))))
    #expect(library.item(try seerCard("~nec", "practice", "another"))?.content.back == "New back")
    #expect(library.stack(remote.stackKey)?.matchingCards("  \n").map(\.name.rawValue) == ["another", "new-card", "reviewed"])
    try library.apply(SeerPrimaryFact(.object(["delete-item": .object(["who": .string("~nec"), "stack": .string("practice"), "item": .string("reviewed")])])))
    #expect(library.item(remote) == nil)
    #expect(library.stack(remote.stackKey)?.matchingCards("revised").isEmpty == true)
    #expect(library.stack(remote.stackKey)?.queued == [try ItemName("new-card")])
    #expect(library.item(local) != nil)
    try library.apply(SeerPrimaryFact(.object(["delete-stack": .object(["who": .string("~nec"), "stack": .string("practice")])])))
    #expect(library.stack(remote.stackKey) == nil)
    #expect(library.stack(local.stackKey) != nil)
    try library.apply(SeerPrimaryFact(.object(["update-review": .array([])])))
    #expect(library.queue == order)
}

@Test func seerAuraTextAcceptsTypedValues() throws {
    let cases: [(String, String, Double)] = [
        ("ease", ".2.36", 2.36), ("ease", ".0", 0),
        ("ease", ".-2.5", -2.5), ("ease", ".1e-3", 0.001),
        ("interval", "~s0", 0), ("interval", "~d1.h12", 129600),
        ("interval", "~m5.s30", 330), ("interval", "~d2.h3.m4.s5", 183845),
        ("interval", "~s0..8000", 0.5),
        ("interval", "~s1..8000.0000.0000.0000", 1.5),
        ("interval", "~s0..0001.8000", 3.0 / 131072.0),
        ("interval", "~s0..0000.0000.0000.8000", 32768.0 / 18446744073709551616.0),
        ("box", "0", 0), ("box", "3", 3), ("box", "1.024", 1024),
        ("box", "12.345.678", 12345678), ("box", "1024", 1024)
    ]
    for (field, text, expected) in cases {
        let source = try seerReplacing(seerFixture("stacks-synthetic.json"), ["pubs", "practice", "items", "reviewed", "learn", field], with: .string(text))
        let library = try SeerLibrary(source, our: zod)
        let item = try #require(library.own[try StackName("practice")]?.item(named: try ItemName("reviewed")))
        switch field {
        case "ease": #expect(item.learn.ease == expected)
        case "interval": #expect(item.learn.intervalSeconds == expected)
        default: #expect(item.learn.box == Int(expected))
        }
    }
}

@Test func seerAuraTextRejectsMalformedAndOverflowValues() throws {
    let cases: [(String, [String])] = [
        ("ease", ["2.36", "", ".", ".nan", ".inf", ".~", ".2.3.6", ".1e999", ". 2", ".2\n"]),
        ("interval", ["", "s0", "~", "~s-1", "~h1.d1", "~s1.s2", "~w1", "~s1junk", "~s1.", "~s0..8", "~s0..zzzz", "~s0..0000.0000.0000.0000.0000", "~s" + String(repeating: "9", count: 400)]),
        ("box", ["", "-1", "+1", "1.24", "1..024", ".123", "1.", "1,024", "1e3", " 3", "3\n", "999999999999999999999999999"])
    ]
    for (field, texts) in cases {
        for text in texts {
            let source = try seerReplacing(seerFixture("stacks-synthetic.json"), ["pubs", "practice", "items", "reviewed", "learn", field], with: .string(text))
            expectLibraryError(source, path: "pubs.practice.items.reviewed.learn.\(field)")
        }
    }
}

@Test func seerLibraryRequiredFieldsAndExactTypesReportPaths() throws {
    let fixture = try seerFixture("stacks-synthetic.json")
    let fields: [([String], JSONValue)] = [
        (["pubs"], .array([])), (["subs"], .array([])), (["review"], .object([:])),
        (["pubs", "practice", "info"], .null),
        (["pubs", "practice", "info", "owner"], .string("zod")),
        (["pubs", "practice", "info", "title"], .bool(false)),
        (["pubs", "practice", "items"], .array([])),
        (["pubs", "practice", "review-items"], .null),
        (["pubs", "practice", "items", "reviewed", "content"], .null),
        (["pubs", "practice", "items", "reviewed", "content", "author"], .string("~not-a-ship")),
        (["pubs", "practice", "items", "reviewed", "content", "title"], .null),
        (["pubs", "practice", "items", "reviewed", "content", "front"], .bool(true)),
        (["pubs", "practice", "items", "reviewed", "content", "back"], .array([])),
        (["pubs", "practice", "items", "reviewed", "learn"], .null),
        (["pubs", "practice", "items", "reviewed", "learn", "ease"], .double(2.36)),
        (["pubs", "practice", "items", "reviewed", "learn", "interval"], .int(0)),
        (["pubs", "practice", "items", "reviewed", "learn", "box"], .int(3)),
        // The name a row holds, and the card a review slot is read as, decide what a form changes.
        (["pubs", "practice", "items", "reviewed", "name"], .int(1)),
        (["pubs", "practice", "review-items", "reviewed", "name"], .bool(true)),
        (["pubs", "practice", "review-items", "reviewed", "content", "author"], .string("~not-a-ship")),
    ]
    for (path, wrongType) in fields {
        expectLibraryError(try seerReplacing(fixture, path, with: wrongType), path: path.joined(separator: "."))
        expectLibraryError(try seerReplacing(fixture, path, with: nil), path: path.joined(separator: "."), reason: "missing required key")
    }
    for bad in [JSONValue.string("1700000000123"), .bool(false)] {
        expectLibraryError(try seerReplacing(fixture, ["pubs", "practice", "items", "reviewed", "last-review"], with: bad), path: "pubs.practice.items.reviewed.last-review")
    }
    expectLibraryError(.array([]), path: "$")
    expectLibraryError(try seerReplacing(fixture, ["pubs", "broken", "info"], with: .array([.string("line"), .int(1)])), path: "pubs.broken.info[1]")
    expectLibraryError(try seerReplacing(fixture, ["subs", "~nec"], with: .object([:])), path: "subs.~nec")
    for field in ["who", "stack", "item"] {
        expectLibraryError(try seerReplacing(fixture, ["review", "0", field], with: nil), path: "review[0].\(field)", reason: "missing required key")
        expectLibraryError(try seerReplacing(fixture, ["review", "0", field], with: .int(1)), path: "review[0].\(field)")
    }
}

@Test func seerNamesRejectInvalidTerms() throws {
    for valid in ["a", "stack-2", "z9", "a--"] {
        #expect(try StackName(valid).rawValue == valid)
        #expect(try StackName(stored: valid).isFormAddressable)
        #expect(try ItemName(valid).rawValue == valid)
        #expect(try ItemName(stored: valid).isFormAddressable)
    }
    for invalid in ["", "2bad", "-abc", "Bad", "a_b", "a.b", "é", "a/b"] {
        #expect(throws: SeerDecodeError.self) { try StackName(invalid) }
        #expect(throws: SeerDecodeError.self) { try ItemName(invalid) }
    }
    for raw in ["2024-spanish", "0", "-atlas", "--", "-7-"] {
        let stack = try StackName(stored: raw)
        #expect(stack.rawValue == raw)
        #expect(!stack.isFormAddressable)
        #expect(throws: SeerDecodeError.self) { try StackName(raw) }
    }
    for unsafe in ["", "Bad", "1/2", "-..", "a_b", "é", "abc\n", "-\u{0}"] {
        #expect(throws: SeerDecodeError.self) { try StackName(stored: unsafe) }
    }
    let fixture = try seerFixture("stacks-synthetic.json")
    expectLibraryError(try seerReplacing(fixture, ["pubs", "Bad"], with: .object([:])), path: "pubs.Bad")
    for map in ["items", "review-items"] {
        expectLibraryError(try seerReplacing(fixture, ["pubs", "practice", map, "bad_id"], with: .object([:])), path: "pubs.practice.\(map).bad_id")
    }
    for field in ["stack", "item"] {
        expectLibraryError(try seerReplacing(fixture, ["review", "0", field], with: .string("Bad")), path: "review[0].\(field)")
    }
}

// The file importer names cards with a rendered hash. This is the ID stored in `test-rwkv-predictions-post`.
private let importedID = "0v5-q3les-klmn1-ljt4k"
private let importedStackID = "2024-spanish"

private func seerSnapshotWithFollowedImport(stackID: String = importedStackID, itemID: String = importedID) throws -> JSONValue {
    // The fixture's `head-revision` describes its own head, not the card queued here: this is an older ship's snapshot.
    var root = try seerReplacing(seerFixture("stacks-synthetic.json"), ["head-revision"], with: nil)
    var own = try SeerCursor(root).field("pubs").field("practice").value
    var followed = try SeerCursor(root).field("subs").field("nec").field("remote").value
    var item = try SeerCursor(own).field("items").field("reviewed").value
    item = try seerReplacing(item, ["name"], with: .string(itemID))
    for (key, text) in [("note-id", itemID), ("author", "~nec"), ("title", "Meridian"), ("front", "Hidden metadata;>\nCafé"),
                        ("back", "Private header;>\nSextant")] {
        item = try seerReplacing(item, ["content", key], with: .string(text))
    }
    for map in ["items", "review-items"] {
        followed = try seerReplacing(followed, [map], with: .object([itemID: item]))
    }
    // The desk queues a followed key only through our stack of the same name, whose review slot keeps the
    // publisher's snapshot, authored by the publisher (`sm2-reviews`, A:5602–5608).
    own = try seerReplacing(own, ["review-items", itemID], with: item)
    root = try seerReplacing(root, ["pubs", stackID], with: own)
    root = try seerReplacing(root, ["subs", "nec"], with: .object([stackID: followed]))
    return try seerReplacing(root, ["review"], with: .array([
        .object(["who": .string("~nec"), "stack": .string(stackID), "item": .string(itemID)])
    ]))
}

@Test func seerLateFollowedPublicationPreservesImportedKeysAndSearchableFaces() throws {
    let delivered = try seerSnapshotWithFollowedImport()
    let snapshot = try SeerLibrary(delivered, our: zod)
    let key = try #require(snapshot.queue.first)
    #expect(key.stack.rawValue == importedStackID)
    #expect(snapshot.own[key.stack]?.title == "Practice")
    #expect(snapshot.followed[key.stackKey]?.title == "Remote")
    #expect(key.item.rawValue == importedID)
    #expect(!key.item.isFormAddressable)
    #expect(throws: SeerDecodeError.self) { try ItemName(importedID) }

    var initial = try seerReplacing(delivered, ["subs"], with: .object([:]))
    initial = try seerReplacing(initial, ["review"], with: .array([]))
    var library = try SeerLibrary(initial, our: zod)
    #expect(library.followed.isEmpty)
    let root = SeerCursor(delivered)
    let publication = try root.field("subs").field("nec").field(importedStackID).value
    try library.apply(SeerPrimaryFact(.object(["add-stack": .object(["~nec": .object([importedStackID: publication])])])))
    let ordered = try root.field("review").value
    try library.apply(SeerPrimaryFact(.object(["update-review": ordered])))
    #expect(library.queue.isEmpty)
    library = library.replacingQueue(try CardKey.queue(ordered))
    #expect(library == snapshot)
    #expect(library.item(key)?.learn.box == 3)
    let followed = try #require(library.stack(key.stackKey))
    #expect(followed.queued == [key.item])
    for query in ["q3les", "MERIdian", "  CAFE\n", "sextant"] {
        #expect(followed.matchingCards(query).map(\.name.rawValue) == [importedID])
    }
    for query in ["metadata", "header", "absent"] { #expect(followed.matchingCards(query).isEmpty) }
    let local = try #require(library.own[try StackName("practice")])
    #expect(local.matchingCards("stored back").map(\.name.rawValue) == ["reviewed"])

    let item = try SeerCursor(publication).field("items").field(importedID).value
    let changed = try seerReplacing(item, ["content", "front"], with: .string("New bearing"))
    try library.apply(SeerPrimaryFact(.object(["add-item": .object(["~nec": .object([importedStackID: changed])])])))
    let updated = try #require(library.stack(key.stackKey))
    #expect(updated.matchingCards("").map(\.name.rawValue) == [importedID])
    #expect(updated.matchingCards("bearing").map(\.name.rawValue) == [importedID])
    #expect(updated.matchingCards("cafe").isEmpty)
    try library.apply(SeerPrimaryFact(.object(["delete-item": .object(["who": .string("~nec"), "stack": .string(importedStackID), "item": .string(importedID)])])))
    let deleted = try #require(library.stack(key.stackKey))
    #expect(deleted.matchingCards("bearing").isEmpty)
    #expect(deleted.queued.isEmpty)
    try library.apply(SeerPrimaryFact(.object(["update-stack": .object(["~nec": .object([importedStackID: publication])])])))
    #expect(library.item(key)?.content.title == "Meridian")
    try library.apply(SeerPrimaryFact(.object(["delete-stack": .object(["who": .string("~nec"), "stack": .string(importedStackID)])])))
    #expect(library.stack(key.stackKey) == nil)
    #expect(library.own[key.stack]?.title == "Practice")
}

@Test(.timeLimit(.minutes(1)), arguments: [("remote", importedID), (importedStackID, "reviewed"), ("-atlas", "reviewed")]) @MainActor
func seerImportedReviewHeadCanRevealButCannotGrade(_ stackID: String, _ itemID: String) async throws {
    let ship = try SeerTestShip(stacks: seerSnapshotWithFollowedImport(stackID: stackID, itemID: itemID))
    var now = ContinuousClock.now
    let review = SeerReviewSession(now: { now })
    let store = SeerStore(client: SeerClient(access: ship, our: zod), review: review) {
        Issue.record("An imported ID must not hand the module to the web.")
    }
    let running = Task { await store.run() }
    defer { running.cancel() }
    try await seerUntil { store.library.value != nil }
    let visit = UUID()
    review.enter(store, visit: visit)
    try await seerUntil {
        if case let .card(face, false, _) = review.page { return face.key.stack.rawValue == stackID && face.key.item.rawValue == itemID }
        return false
    }
    review.flip(from: review.page, visit: visit)
    guard case let .card(face, true, _) = review.page else {
        Issue.record("The imported card did not reveal its back.")
        return
    }
    #expect(SeerBody.text(face.item.content.back) == "Sextant")
    now += .seconds(1)
    #expect(!review.canGrade)
    #expect(review.grade(.good, from: review.page, visit: visit) == nil)
    #expect(await ship.posts.isEmpty)
}

@Test(arguments: [importedStackID, "-atlas"])
func seerImportedStackCannotReachAnyTermOnlyForm(_ raw: String) async throws {
    let ship = try SeerTestShip(stacks: seerSnapshotWithFollowedImport(stackID: raw, itemID: "card"))
    let client = SeerClient(access: ship, our: zod)
    let library = try await client.library()
    let card = try #require(library.queue.first)
    let stack = card.stack
    let actions: [SeerAction] = [
        .newStack(id: stack, title: "Spanish"), .deleteStack(stack), .reviewStack(stack),
        .newItem(stack: stack, id: card.item, title: "Card", front: "F", back: "B"),
        .deleteItem(stack: stack, item: card.item), .raiseItem(stack: stack, item: card.item),
        .follow(ship: card.owner, stack: stack), .copyStack(card.stackKey), .answer(card, .good),
    ]
    for action in actions {
        await #expect(throws: SeerFormError.self) {
            let envelope = try await client.prepare(action)
            _ = try await client.post(envelope)
        }
    }
    #expect(await ship.posts.isEmpty)
}

@Test func seerQueueEntriesWithoutCardsStillDecode() throws {
    let fixture = try seerFixture("stacks-synthetic.json")
    let library = try SeerLibrary(try seerReplacing(fixture, ["review", "0", "item"], with: .string("gone")), our: zod)
    let entry = try #require(library.queue.first)
    #expect(library.item(entry) == nil)
}

@Test func seerUnknownAndUnmodeledFieldsDoNotAffectTheLibrary() throws {
    let fixture = try seerFixture("stacks-synthetic.json")
    let expected = try SeerLibrary(fixture, our: zod)
    var source = fixture
    for path in [[], ["pubs", "practice"], ["pubs", "practice", "info"], ["pubs", "practice", "items", "reviewed"], ["pubs", "practice", "items", "reviewed", "content"], ["pubs", "practice", "items", "reviewed", "learn"], ["review", "0"]] {
        source = try seerReplacing(source, path + ["future"], with: .object(["nested": .null]))
    }
    for path in [["pubs", "practice", "contributors"], ["pubs", "practice", "items", "reviewed", "content", "comments"], ["pubs", "practice", "items", "reviewed", "content", "note-id"]] {
        source = try seerReplacing(source, path, with: nil)
    }
    #expect(try SeerLibrary(source, our: zod) == expected)
}

@Test func seerBodyTextFollowsTheWebRule() {
    #expect(SeerBody.text("plain") == "plain")
    #expect(SeerBody.text(":-  :~\n  [%title 'x']\n    ==\n;>\nBody") == "Body")
    #expect(SeerBody.text("An ordinary note\n;>\nKeep this") == "Keep this")
    #expect(SeerBody.text(";> x") == "x")
    #expect(SeerBody.text("a;>") == "")
    #expect(SeerBody.text("a;>b") == "")
    #expect(SeerBody.text("é;>\nü") == "ü")
}

private func expectLibraryError(_ json: JSONValue, path: String, reason: String? = nil) {
    do {
        _ = try SeerLibrary(json, our: zod)
        Issue.record("expected decode error at \(path)")
    } catch {
        #expect(error.path == path)
        if let reason { #expect(error.reason == reason) }
        #expect(!error.reason.isEmpty)
    }
}

func seerReplacing(_ value: JSONValue, _ path: [String], with replacement: JSONValue?) throws -> JSONValue {
    let first = try #require(path.first)
    let rest = Array(path.dropFirst())
    switch value {
    case var .object(fields):
        if rest.isEmpty {
            fields[first] = replacement
        } else {
            fields[first] = try seerReplacing(#require(fields[first]), rest, with: replacement)
        }
        return .object(fields)
    case var .array(values):
        let index = try #require(Int(first))
        try #require(values.indices.contains(index))
        if rest.isEmpty {
            values[index] = try #require(replacement)
        } else {
            values[index] = try seerReplacing(values[index], rest, with: replacement)
        }
        return .array(values)
    default:
        throw SeerDecodeError(path: path.joined(separator: "."), reason: "invalid test mutation")
    }
}
