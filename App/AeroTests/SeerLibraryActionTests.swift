import Foundation
import Testing
@testable import Aero
@testable import AeroKit

@Test func seerLibraryFormsMatchWebPostAndApplyCommand() throws {
    let stack = try StackName("practice")
    let card = try ItemName("what-is-nock")
    let nec = try #require(Ship("~nec"))
    let epoch = try #require(SeerEpoch("~2026.11.23"))
    // A = desk/app/seer.hoon at srrs 47720e2. Form fields: A:1112–1144,1184–1191,1542–1588.
    // Each success fixture names the tracked entities that changed, not a client effect.
    // desk/lib/seer.hoon:612–630,1071–1098,1125–1151 tracks content and queue membership.
    let cases: [(SeerAction, String, [String: String], [[String]])] = [
        (.newStack(id: stack, title: "Practice"), "new-stack", ["name": "practice", "title": "Practice"], [["stack"]]),
        (.deleteStack(stack), "delete-stack", ["stack": "practice"], [["stack"]]),
        (.newItem(stack: stack, id: card, title: "What is Nock?", front: "\n;> &+é", back: "Back"), "new-item",
         ["stack": "practice", "name": "what-is-nock", "title": "What is Nock?", "front": "\n;> &+é", "back": "Back"], [["stack", "card"]]),
        // Deleting an absent card, or queueing one already queued, still emits moves (A:756–775,801–810).
        (.deleteItem(stack: stack, item: card), "delete-item", ["stack": "practice", "item": "what-is-nock"], [["card", "stack"], []]),
        (.raiseItem(stack: stack, item: card), "raise-item", ["stack": "practice", "item": "what-is-nock"], [["card", "stack"], []]),
        (.reviewStack(stack), "review-stack", ["stack": "practice"], [["card", "stack"], []]),
        // Import emits a watch; copying a new vs identical stack changes different keys (A:2920–2923,2826–2839).
        (.follow(ship: nec, stack: stack), "import", ["ship": "~nec", "stack": "practice"], [[]]),
        (.copyStack(StackKey(owner: nec, name: stack)), "copy-stack", ["owner": "~nec", "stack": "practice"], [["stack"], []]),
    ]
    let receiptActions = cases.map { $0.1 } + ["answered-item"]
    for (action, tag, fields, changedKeys) in cases {
        let intent = try SeerEnvelope(action: action, epoch: epoch)
        let id = intent.operation.rawValue
        let identity = ["operation-id": id, "idempotency-epoch": epoch.rawValue]
        #expect(intent.postRoute.target == "/apps/seer/actions/" + tag)
        #expect(SeerTestShip.decode(intent.body) == fields.merging(identity) { _, value in value })
        func receipt(_ action: String, _ reason: String, _ effect: String, status: String = "ok",
                     epochText: String? = nil, operation: String? = nil) throws -> SeerReceipt {
            // receipt-metadata (desk/lib/seer-effects.hoon:609–617); semantic action from A:2569–2575.
            try SeerReceipt(.object([
                "idempotency_epoch": .string(epochText ?? epoch.rawValue), "operation_id": .string(operation ?? id),
                "action": .string(action), "status": .string(status), "reason": .string(reason), "effect": .string(effect),
            ]))
        }
        // A:2625–2629: any changed card/stack yields committed; moves alone yield none.
        let effects = Set(changedKeys.map { $0.contains("card") || $0.contains("stack") ? "committed" : "none" })
        for effect in ["none", "committed", "staged", "unknown"] {
            let ok = try receipt(tag, "ok", effect)
            #expect(ok.result(for: intent) == (effects.contains(effect) ? .confirmed(ok) : .unknown(nil)))
            for other in receiptActions where other != tag {
                #expect(try receipt(other, "ok", effect).result(for: intent) == .unknown(nil))
            }
            #expect(try receipt(tag, "ok", effect, epochText: "~2026.11.24").result(for: intent) == .unknown(nil))
            #expect(try receipt(tag, "ok", effect, operation: "other").result(for: intent) == .unknown(nil))
            #expect(try receipt(tag, "no-change", effect).result(for: intent) == .unknown(nil))
        }
        // A:2608–2617: no changed key, move or domain state yields this refusal, not ok/no-change.
        let blocked = try receipt(tag, "action-not-applicable", "none", status: "blocked")
        #expect(blocked.result(for: intent) == .refused(blocked))
        let miss = try receipt("unknown", "receipt-not-found", "unknown", status: "outcome-unknown")
        #expect(!intent.canReplay(after: miss))
    }
}

@Test func seerSlugsAreTermsTheShipAccepts() throws {
    for (title, expected) in [("Urbit basics", "urbit-basics"), ("What is Nock?", "what-is-nock"), ("  Hoon -- runes!  ", "hoon-runes"),
                              ("Café crème", "cafe-creme"), ("2024 goals", "stack-2024-goals"), ("か", "stack"), ("", "stack")] {
        let slug = SeerSlug.make(from: title, fallback: "stack")
        #expect(try StackName(slug).rawValue == expected)
    }
    #expect(SeerSlug.make(from: String(repeating: "long words ", count: 20), fallback: "card").count <= 49)
}

@MainActor private func libraryStore(_ ship: SeerTestShip, openWeb: @escaping @MainActor () async -> Void = {}) throws -> SeerStore {
    SeerStore(client: SeerClient(access: ship, our: try #require(Ship("~zod"))), openWeb: openWeb)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerLibraryIntentAdmitsOneTapAndDuplicateIDRemainsAShipRefusal() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let store = try libraryStore(ship)
    let id = try StackName("fresh")
    let action = SeerAction.newStack(id: id, title: "Fresh")
    #expect(await store.refreshLibrary())
    store.mutationFormPresented = true
    await ship.holdNext(.postResponse)
    let task = try #require(store.submit(action))
    #expect(store.mutationPending)
    #expect(store.submit(action) == nil)
    await ship.waitUntilHeld(.postResponse)
    #expect(store.submit(.deleteStack(id)) == nil)
    #expect(store.checkMutation() == nil)
    #expect(store.library.value?.own[id] == nil)
    await ship.release(.postResponse)
    guard case let .confirmed(receipt, true) = await task.value else { Issue.record("Missing creation receipt or full snapshot"); return }
    #expect(store.library.value?.own[id]?.title == "Fresh")
    #expect(store.mutationMessage == receipt.outcome)
    #expect(!store.mutationPending)
    #expect(await ship.posts.count == 1)
    #expect(store.pendingMutationAnnouncement == nil)
    store.mutationFormPresented = false
    #expect(store.pendingMutationAnnouncement == receipt.outcome)
    store.didPresentMutationOutcome()
    #expect(store.pendingMutationAnnouncement == nil)
    store.mutationFormPresented = true
    let reads = await ship.stacksRequestCount
    let duplicate = try #require(store.submit(action))
    #expect(await duplicate.value == .refused(SeerReceipt.problem("stack-id-in-use")))
    #expect(await ship.stacksRequestCount == reads)
    // The form focuses the refusal. Closing it must not repeat the message.
    store.didPresentMutationOutcome()
    store.mutationFormPresented = false
    #expect(store.pendingMutationAnnouncement == nil)
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true], [false, true]) @MainActor
func seerLostDeleteChecksOnlyItsOriginalReceiptAndNeverDeletesAReplacement(_ retired: Bool, _ lostResponse: Bool) async throws {
    let root = try seerFixture("stacks-synthetic.json")
    let ship = try SeerTestShip(stacks: root)
    let store = try libraryStore(ship)
    let id = try StackName("practice")
    #expect(await store.refreshLibrary())
    if lostResponse { await ship.drop(.afterApply) }
    await ship.holdNext(.receipt)
    let task = try #require(store.submit(.deleteStack(id)))
    await ship.waitUntilHeld(.receipt)
    let afterDelete = try await store.client.library()
    #expect(afterDelete.own[id] == nil)
    await ship.replaceStacks(try seerReplacing(root, ["pubs", "practice", "info", "title"], with: .string("Replacement")))
    if retired { await ship.retire(to: "~2026.11.24") }
    else { await ship.failNext(.receipt, with: .unauthorized) }
    await ship.release(.receipt)
    #expect(await task.value == .unknown)
    #expect(store.mutationPending && store.mutationUnknown)
    #expect(store.mutationMessage?.contains(retired ? "history" : "sign-in") == true)
    #expect(store.submit(.deleteStack(id)) == nil)
    await ship.holdNext(.receipt)
    let check = try #require(store.checkMutation())
    #expect(store.checkMutation() == nil)
    await ship.waitUntilHeld(.receipt)
    await ship.release(.receipt)
    let checked = await check.value
    if retired {
        #expect(checked == .unknown)
        #expect(store.mutationUnknown)
        store.stopWaitingForMutation()
        #expect(!store.mutationUnknown)
        #expect(store.checkMutation() == nil)
        #expect(await store.awaitCurrentSnapshot())
        #expect(store.acceptsLibraryWrites)
        #expect(store.mutationMessage?.contains("cannot tell whether") == true)
        #expect(store.library.value?.own[id]?.title == "Replacement")
    } else {
        guard case .confirmed(_, true) = checked else { Issue.record("The original receipt was retained"); return }
        #expect(store.library.value?.own[id]?.title == "Replacement")
        #expect(!store.mutationPending)
    }
    let onShip = try await store.client.library()
    #expect(onShip.own[id]?.title == "Replacement")
    let posts = await ship.posts
    #expect(posts.map(\.route) == ["delete-stack"])
    let form = try #require(posts.first?.form)
    let identity = ["operation-id": try #require(form["operation-id"]), "idempotency-epoch": "~2026.11.23..21.00.00"]
    #expect(await ship.receiptQueries == [identity, identity])
    #expect(await ship.reads.filter { $0 == "/~/scry/seer/agent-context.json" }.count == 1)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerConfirmedWriteAndFailedSnapshotRecoverWithAReadOnly() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let store = try libraryStore(ship)
    let name = try StackName("created")
    #expect(await store.refreshLibrary())
    await ship.failNext(.library)
    let submit = try #require(store.submit(.newStack(id: name, title: "New library")))
    guard case .confirmed(_, false) = await submit.value else { Issue.record("The POST succeeded, the GET failed"); return }
    #expect(store.library.value?.own[name] == nil)
    #expect(store.readProblem != nil)
    #expect(!store.mutationPending)
    #expect(store.checkMutation() == nil)
    #expect(await store.refreshLibrary())
    #expect(store.library.value?.own[name]?.title == "New library")
    #expect(store.readProblem == nil)
    #expect(await ship.posts.count == 1)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerPostWriteReadSupersedesAnOlderSnapshotBeforeItCanPublish() async throws {
    let root = try seerFixture("stacks-synthetic.json")
    let ship = try SeerTestShip(stacks: root)
    let store = try libraryStore(ship)
    let old = try StackName("practice"), fresh = try StackName("fresh")
    #expect(await store.refreshLibrary())
    await ship.replaceStacks(try seerReplacing(root, ["pubs", "practice", "info", "title"], with: .string("Superseded")))
    await ship.holdNext(.library)
    let firstRead = Task { await store.refreshLibrary() }
    await ship.waitUntilHeld(.library)
    await ship.replaceStacks(root)
    let submit = try #require(store.submit(.newStack(id: fresh, title: "Fresh")))
    try await seerUntil { store.mutationMessage?.contains("Reloading") == true }
    await ship.holdNext(.library)
    await ship.release(.library)
    await ship.waitUntilHeld(.library)
    #expect(store.library.value?.own[old]?.title == "Practice")
    await ship.release(.library)
    #expect(await firstRead.value)
    guard case .confirmed(_, true) = await submit.value else { Issue.record("Post-write snapshot missing"); return }
    #expect(store.library.value?.own[fresh]?.title == "Fresh")
    #expect(store.library.value?.own[old]?.title == "Practice")
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerDeleteReconcilesTileFromQueueUntilTheNextTileFact() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let card = try seerCard("~zod", "practice", "reviewed")
    await ship.setQueue([card])
    let store = try libraryStore(ship)
    let feeds = Task { await store.run() }
    defer { feeds.cancel() }
    try await seerUntil { store.due == 1 }
    let submit = try #require(store.submit(.deleteItem(stack: card.stack, item: card.item)))
    guard case .confirmed(_, true) = await submit.value else { Issue.record("The only due card was not removed"); return }
    #expect(store.due == 0)
    #expect(store.library.value?.due(in: card.stackKey) == 0)
    #expect(store.review.remaining == 0)
    #expect(try await ship.primaryFacts.map { try SeerCursor($0).object().keys.sorted() } == [["delete-item"], ["update-stack"]])
    await ship.emitTile(3)
    try await seerUntil { store.due == 3 }
}

/// A confirmed form that changed no card or stack is still confirmed. The notice says what the ship did, and reports the
/// queue as the library read back after the form has it, not as the form asked, nor as the receipt's effect suggests.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerConfirmedLibraryChangeSaysWhatTheShipDidEvenWhenNothingChanged() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let store = try libraryStore(ship)
    #expect(await store.refreshLibrary())
    let practice = try StackName("practice")
    let reviewed = try ItemName("reviewed"), newCard = try ItemName("new-card")
    func chosen(_ id: ItemName) throws -> SeerChoice {
        store.choice(of: practice, row: try #require(store.library.value?.own[practice]?.item(named: id)))
    }
    func effect(_ task: Task<SeerMutationOutcome, Never>?) async throws -> String? {
        let task = try #require(task)
        guard case let .confirmed(receipt, true) = await task.value else { return nil }
        return receipt.effect
    }
    // `new-card`'s review slot already holds its row. The library read back has it queued, which says nothing of before.
    #expect(try await effect(store.submit(.raiseItem(stack: practice, item: newCard), chosen: chosen(newCard))) == "none")
    #expect(store.mutationMessage == "The card is in your review queue.")
    // Fresh predictions that rank only `new-card` keep a raised `reviewed` out of the queue the ship serves.
    await ship.predict([try seerCard("~zod", "practice", "new-card")])
    #expect(try await effect(store.submit(.raiseItem(stack: practice, item: reviewed), chosen: chosen(reviewed))) == "committed")
    #expect(store.library.value?.queue == [try seerCard("~zod", "practice", "new-card")])
    #expect(store.mutationMessage == "Seer ran the request, but the card isn’t in your review queue now.")
    // Another device deletes the card while this delete's own read is out: the ship deletes nothing.
    let choice = try chosen(newCard)
    await ship.holdNext(.library)
    let delete = store.submit(.deleteItem(stack: practice, item: newCard), chosen: choice)
    await ship.waitUntilHeld(.library)
    let current = await ship.stacks
    let elsewhere = try seerReplacing(current, ["pubs", "practice", "items", "new-card"], with: nil)
    await ship.replaceStacks(try seerReplacing(elsewhere, ["pubs", "practice", "review-items", "new-card"], with: nil))
    await ship.release(.library)
    #expect(try await effect(delete) == "none")
    #expect(store.mutationMessage == "Nothing changed. That card was already gone.")
    #expect(await ship.posts.map(\.route) == ["raise-item", "raise-item", "delete-item"])
}

/// Copy goes only while ~nec's publication is still the one the learner confirmed and our stack under its name is still
/// absent, as the library read again after preparation has them. A publication seen gone since, then published again
/// under the name, made at another time with another card, is another: nothing is sent or copied, and confirming the
/// publication now shown copies it.
@Test(.timeLimit(.minutes(1)), arguments: ["collision", "queued", "gone", "gone-and-back", "failed-read"]) @MainActor
func seerCopyRechecksBothKeysAfterPreparation(_ change: String) async throws {
    // Without our fork of ~nec's `remote`, so the copy's destination is free when it is prepared.
    let root = try seerReplacing(seerFixture("stacks-synthetic.json"), ["pubs", "remote"], with: nil)
    let ship = try SeerTestShip(stacks: root)
    let store = try libraryStore(ship)
    let key = StackKey(owner: try #require(Ship("~nec")), name: try StackName("remote"))
    #expect(await store.refreshLibrary())
    await ship.holdNext(.epoch)
    let submit = try #require(store.submit(.copyStack(key), chosen: store.choice(of: key)))
    await ship.waitUntilHeld(.epoch)
    let practice = try SeerCursor(root).field("pubs").field("practice")
    let gone = try seerReplacing(root, ["subs", "nec", "remote"], with: nil)
    let changed: JSONValue
    switch change {
    case "collision": changed = try seerReplacing(root, ["pubs", "remote"], with: practice.value)
    case "queued": changed = try seerReplacing(root, ["subs", "nec", "remote", "review-items"], with: practice.field("review-items").value)
    case "failed-read":
        changed = root
        await ship.failNext(.library)
    case "gone-and-back":
        // The library is read with the subscription gone. Then a follow on another device brings ~nec's stack of that
        // name made again, at another time and with another card. Neither publication has a card due.
        await ship.replaceStacks(gone)
        #expect(await store.refreshLibrary())
        #expect(store.library.value?.followed[key] == nil)
        let published = try SeerCursor(root).field("subs").field("nec").field("remote")
        var card = try seerReplacing(try published.field("items").field("reviewed").value, ["name"], with: .string("remade"))
        card = try seerReplacing(card, ["content", "title"], with: .string("Remade card"))
        var remade = try seerReplacing(published.value, ["info", "date-created"], with: .int(1_800_000_000_000))
        remade = try seerReplacing(remade, ["items"], with: .object(["remade": card]))
        changed = try seerReplacing(root, ["subs", "nec", "remote"], with: remade)
    default: changed = gone
    }
    await ship.replaceStacks(changed)
    await ship.release(.epoch)
    let outcome = await submit.value
    #expect(await ship.posts.isEmpty)
    #expect(await ship.stacksRequestCount == (change == "gone-and-back" ? 3 : 2))
    #expect(await ship.stacks == changed)
    guard case let .notSent(message) = outcome else { Issue.record("Ineligible copy reached dispatch"); return }
    switch change {
    case "collision": #expect(message.contains("~zod/remote"))
    case "queued":
        for fact in ["~nec/remote", "~zod/remote", "queued", "stay due"] {
            #expect(message.localizedCaseInsensitiveContains(fact))
        }
    case "gone-and-back": #expect(message == "Copy not sent. This stack was deleted and made again since you chose it.")
    default: break
    }
    guard change == "gone-and-back" else { return }
    let again = try #require(store.submit(.copyStack(key), chosen: store.choice(of: key)))
    guard case .confirmed(_, true) = await again.value else { Issue.record("The publication shown was not copied"); return }
    #expect(await ship.posts.map(\.route) == ["copy-stack"])
    #expect(store.library.value?.own[key.name]?.cards.map(\.content.title) == ["Remade card"])
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerStoredHashCannotBeSubmittedToTermOnlyForms() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let store = try libraryStore(ship)
    let stack = try StackName("practice")
    let id = try ItemName(stored: "0v5-q3les-klmn1-ljt4k")
    let actions: [SeerAction] = [.raiseItem(stack: stack, item: id), .deleteItem(stack: stack, item: id),
                                 .newItem(stack: stack, id: id, title: "A", front: "B", back: "C")]
    for action in actions {
        let task = try #require(store.submit(action))
        guard case .notSent = await task.value else { Issue.record("A stored hash reached a term-only form"); return }
    }
    let answer = SeerAction.answer(CardKey(owner: store.our, stack: stack, item: id), .good)
    await #expect(throws: SeerFormError.self) { try await store.client.prepare(answer) }
    #expect(store.submit(answer) == nil)
    #expect(await ship.posts.isEmpty)
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true]) @MainActor
func seerTeardownStopsPreparationAndDiscardsAnAlreadyAppliedLibraryWrite(_ dispatched: Bool) async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    var handoffs = 0
    let store = try libraryStore(ship) { handoffs += 1 }
    let id = try StackName("fresh")
    #expect(await store.refreshLibrary())
    let endpoint: SeerTestShip.Endpoint = dispatched ? .postResponse : .epoch
    await ship.holdNext(endpoint)
    let task = try #require(store.submit(.newStack(id: id, title: "Fresh")))
    await ship.waitUntilHeld(endpoint)
    // Another required read became incompatible. Handoff must wait for the intent.
    await ship.failNext(.library, with: .invalidJSON("invalid snapshot"))
    #expect(await store.refreshLibrary() == false)
    #expect(handoffs == 0)
    store.endScope()
    await ship.release(endpoint)
    let outcome = await task.value
    if dispatched {
        #expect(outcome == .unknown)
        #expect(await ship.posts.count == 1)
    } else {
        guard case .notSent = outcome else { Issue.record("No form was dispatched"); return }
        #expect(await ship.posts.isEmpty)
    }
    #expect(handoffs == 0)
    #expect(store.library.value?.own[id] == nil)
    #expect(store.mutationMessage == nil)
    #expect(store.checkMutation() == nil)
    #expect(store.submit(.deleteStack(id)) == nil)
    #expect(await ship.receiptQueries.isEmpty)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerBrokenReceiptDoesNotHandoffAnUnknownWriteOrReleaseItForResubmission() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    var handoffs = 0
    let store = try libraryStore(ship) { handoffs += 1 }
    let action = SeerAction.newStack(id: try StackName("fresh"), title: "Fresh")
    #expect(await store.refreshLibrary())
    await ship.nextReceipt(.malformed)
    let task = try #require(store.submit(action))
    #expect(await task.value == .unknown)
    #expect(store.mutationMessage?.contains("cannot be read") == true)
    #expect(handoffs == 0)
    await ship.failNext(.library, with: .invalidJSON("invalid snapshot"))
    #expect(await store.refreshLibrary() == false)
    #expect(handoffs == 0)
    #expect(store.submit(action) == nil)
    let check = try #require(store.checkMutation())
    guard case .confirmed(_, true) = await check.value else { Issue.record("Checking lost the original result"); return }
    #expect(handoffs == 1)
    #expect(await ship.posts.count == 1)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerLibraryReceiptMissNeverReplaysEvenTheSameEnvelope() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let store = try libraryStore(ship)
    let action = SeerAction.deleteStack(try StackName("practice"))
    #expect(await store.refreshLibrary())
    await ship.drop(.beforeShip)
    let submit = try #require(store.submit(action))
    #expect(await submit.value == .unknown)
    let check = try #require(store.checkMutation())
    #expect(await check.value == .unknown)
    #expect(store.submit(action) == nil)
    #expect(await ship.posts.map(\.route) == ["delete-stack"])
    #expect(await ship.receiptQueries.count == 2)
    // An older full read is in flight when waiting stops. Only the subsequent full read can release admission.
    await ship.holdNext(.library)
    let older = Task { await store.refreshLibrary() }
    await ship.waitUntilHeld(.library)
    await ship.holdNext(.library)
    store.stopWaitingForMutation()
    #expect(!store.mutationPending)
    #expect(store.checkMutation() == nil)
    await ship.release(.library)
    await ship.waitUntilHeld(.library)
    #expect(store.submit(action) == nil)
    await ship.failNext(.library)
    await ship.release(.library)
    #expect(await older.value == false)
    #expect(store.library.value != nil)
    #expect(store.readProblem != nil)
    #expect(store.submit(action) == nil)
    #expect(await store.refreshLibrary())
    #expect(store.acceptsLibraryWrites)
    #expect(store.mutationMessage?.contains("cannot tell whether") == true)
    #expect(await ship.posts.map(\.route) == ["delete-stack"])
    #expect(await ship.receiptQueries.count == 2)
    let fresh = try #require(store.submit(.newStack(id: try StackName("another"), title: "Another")))
    guard case .confirmed(_, true) = await fresh.value else { Issue.record("Fresh intent remained locked"); return }
    #expect(await ship.posts.map(\.route) == ["delete-stack", "new-stack"])
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true]) @MainActor
func seerCompletedLibraryPostAndExactMissReleaseWithoutReplay(_ failedFirstLookup: Bool) async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let store = try libraryStore(ship)
    let action = SeerAction.deleteStack(try StackName("practice"))
    await ship.drop(.htmlWithoutReceipt)
    if failedFirstLookup { await ship.failNext(.receipt) }
    let sending = try #require(store.submit(action))
    var outcome = await sending.value
    if failedFirstLookup {
        #expect(outcome == .unknown && store.mutationUnknown)
        let checking = try #require(store.checkMutation())
        outcome = await checking.value
    }
    guard case let .refused(message) = outcome else { Issue.record("Completed POST and exact miss did not resolve"); return }
    #expect(message.contains("Not applied"))
    #expect(!store.mutationPending && !store.mutationNeedsSettings)
    #expect(store.checkMutation() == nil)
    #expect(store.acceptsLibraryWrites)
    #expect(await ship.posts.map(\.route) == ["delete-stack"])
    let queries = await ship.receiptQueries
    #expect(queries.count == (failedFirstLookup ? 2 : 1))
    #expect(queries.first == queries.last)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerBadGatewayAndExactMissKeepTheLibraryWriteUnconfirmed() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let store = try libraryStore(ship)
    let action = SeerAction.deleteStack(try StackName("practice"))
    await ship.drop(.badGateway)

    let sending = try #require(store.submit(action))
    #expect(await sending.value == .unknown)
    #expect(store.mutationUnknown)
    let checking = try #require(store.checkMutation())
    #expect(await checking.value == .unknown)
    #expect(store.mutationUnknown)
    #expect(store.submit(action) == nil)

    let posts = await ship.posts
    #expect(posts.map(\.route) == ["delete-stack"])
    let form = try #require(posts.first?.form)
    let identity = ["operation-id": try #require(form["operation-id"]),
                    "idempotency-epoch": try #require(form["idempotency-epoch"])]
    #expect(await ship.receiptQueries == [identity, identity])
}

@Test(.timeLimit(.minutes(1)), arguments: ["operation_id", "idempotency_epoch", "action", "status", "reason", "effect"]) @MainActor
func seerCompletedLibraryPostRequiresAnExactSyntheticMiss(_ field: String) async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let store = try libraryStore(ship)
    let action = SeerAction.deleteStack(try StackName("practice"))
    await ship.drop(.htmlWithoutReceipt)
    await ship.nextReceipt(.fields([field: "different"]))
    let sending = try #require(store.submit(action))
    #expect(await sending.value == .unknown)
    #expect(store.submit(action) == nil)
    let checking = try #require(store.checkMutation())
    guard case .refused = await checking.value else { Issue.record("Lost the completed POST after a mismatched lookup"); return }
    #expect(!store.mutationPending)
    #expect(await ship.posts.map(\.route) == ["delete-stack"])
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerLibraryReceiptLimitAndEpochFailuresAreNotLostAcknowledgements() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let store = try libraryStore(ship)
    let action = SeerAction.newStack(id: try StackName("fresh"), title: "Fresh")
    await ship.failNext(.epoch, with: .unauthorized)
    let prepare = try #require(store.submit(action))
    guard case let .notSent(reason) = await prepare.value else { Issue.record("Epoch read cannot send a form"); return }
    #expect(reason.contains("sign-in"))
    #expect(await ship.posts.isEmpty)
    await ship.fillReceiptBudget()
    let limit = try #require(store.submit(action))
    guard case let .refused(full) = await limit.value else { Issue.record("Full budget did not apply the form"); return }
    #expect(full.contains("Not applied") && full.contains("history is full"))
    #expect(store.checkMutation() == nil)
    #expect(!store.mutationPending)
    #expect(store.mutationNeedsSettings)
    #expect(await ship.stacksRequestCount == 0)
}

/// An expired sign-in answering the one delivery is reported in place of a resend; it does not show that the form
/// failed to apply, so only the original receipt can settle it, and nothing is sent again.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerLibraryPostAnsweredForbiddenChecksItsReceiptAndIsNeverResent() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let store = try libraryStore(ship)
    let action = SeerAction.newStack(id: try StackName("fresh"), title: "Fresh")
    await ship.drop(.forbiddenResponse)
    let post = try #require(store.submit(action))
    #expect(await post.value == .unknown)
    #expect(store.mutationUnknown)
    #expect(store.submit(action) == nil)
    let checking = try #require(store.checkMutation())
    #expect(await checking.value == .unknown)
    #expect(store.mutationUnknown)
    let posts = await ship.posts
    #expect(posts.map(\.route) == ["new-stack"])
    let form = try #require(posts.first?.form)
    let identity = ["operation-id": try #require(form["operation-id"]),
                    "idempotency-epoch": try #require(form["idempotency-epoch"])]
    #expect(await ship.receiptQueries == [identity, identity])
}

/// A form the transport refused before any request existed for it is unsent, a library form as much as a grade:
/// there is no receipt to look up, and the next intent is free to go.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerLibraryFormRefusedBeforeDispatchIsNotSentAndNotLookedUp() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let store = try libraryStore(ship)
    let action = SeerAction.newStack(id: try StackName("fresh"), title: "Fresh")
    await ship.drop(.notAdmitted)
    let refused = try #require(store.submit(action))
    guard case .notSent = await refused.value else { Issue.record("A form refused before dispatch was not reported unsent"); return }
    #expect(!store.mutationUnknown && !store.mutationPending)
    #expect(await ship.posts.isEmpty)
    #expect(await ship.receiptQueries.isEmpty)
    let fresh = try #require(store.submit(action))
    guard case .confirmed = await fresh.value else { Issue.record("The next intent was not sent"); return }
    #expect(await ship.posts.map(\.route) == ["new-stack"])
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true]) @MainActor
func seerLibraryCancellationBeforeAndAfterDispatchHaveDifferentRecovery(_ dispatched: Bool) async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let store = try libraryStore(ship)
    let endpoint: SeerTestShip.Endpoint = dispatched ? .postResponse : .epoch
    await ship.holdNext(endpoint)
    let submit = try #require(store.submit(.deleteStack(try StackName("practice"))))
    await ship.waitUntilHeld(endpoint)
    submit.cancel()
    await ship.release(endpoint)
    let outcome = await submit.value
    if dispatched {
        #expect(outcome == .unknown)
        #expect(store.mutationMessage?.contains("cancelled") == true)
        let check = try #require(store.checkMutation())
        guard case .confirmed(_, true) = await check.value else { Issue.record("Cancellation did not undo the applied form"); return }
        #expect(await ship.posts.count == 1)
    } else {
        guard case .notSent = outcome else { Issue.record("No form was sent"); return }
        #expect(store.checkMutation() == nil)
        #expect(await ship.posts.isEmpty)
    }
}

/// A delete goes only for the card the learner chose. One deleted and made again under its ID before Confirm, or while
/// the form's epoch is read, is another card, and so is none at all: nothing is sent, and the learner is told why.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerDeleteSendsNothingOnceTheChosenCardIsReplacedOrGone() async throws {
    let root = try seerFixture("stacks-synthetic.json")
    let ship = try SeerTestShip(stacks: root)
    let store = try libraryStore(ship)
    let practice = try StackName("practice"), id = try ItemName("new-card")
    let delete = SeerAction.deleteItem(stack: practice, item: id)
    #expect(await store.refreshLibrary())
    let chosen = try #require(store.library.value?.own[practice]?.item(named: id))
    let choice = store.choice(of: practice, row: chosen)
    #expect(SeerLibraryMutations.refusal(of: delete, shown: chosen, in: try #require(store.library.value)) == nil)
    func recreated(_ title: String, at created: Int64) throws -> JSONValue {
        let row = ["pubs", "practice", "items", "new-card", "content"]
        let renamed = try seerReplacing(root, row + ["title"], with: .string(title))
        return try seerReplacing(renamed, row + ["date-created"], with: .int(created))
    }
    // Deleted and made again on another device; the app has read it before Confirm.
    await ship.replaceStacks(try recreated("Made again", at: 1_800_000_000_000))
    #expect(await store.refreshLibrary())
    let library = try #require(store.library.value)
    #expect(SeerLibraryMutations.refusal(of: delete, shown: chosen, in: library) == "This card changed since you chose it.")
    let confirmed = try #require(store.submit(delete, chosen: choice))
    #expect(await confirmed.value == .notSent("Not sent. This card changed since you chose it."))
    // Chosen as it is now, then made again while the form's epoch is read.
    let current = try #require(library.own[practice]?.item(named: id))
    await ship.holdNext(.epoch)
    let racing = try #require(store.submit(delete, chosen: store.choice(of: practice, row: current)))
    await ship.waitUntilHeld(.epoch)
    await ship.replaceStacks(try recreated("Made again twice", at: 1_800_000_000_001))
    await ship.release(.epoch)
    #expect(await racing.value == .notSent("Not sent. This card changed since you chose it."))
    // Deleted, with nothing made in its place.
    await ship.replaceStacks(try seerReplacing(root, ["pubs", "practice", "items", "new-card"], with: nil))
    #expect(await store.refreshLibrary())
    let gone = try #require(store.submit(delete, chosen: store.choice(of: practice, row: current)))
    #expect(await gone.value == .notSent("Not sent. This card is no longer in your library."))
    #expect(await ship.posts.isEmpty)
}

/// The desk queues a row under the name the row holds, not the key it is filed under: raising `c`, whose row is `a`'s,
/// queues `a` (desk `31c3f8f`, `tests/seer.hoon:3146–3167,3182–3186`). Review next and Start review send nothing for a
/// row that stands for another card, and are not redirected to that card. A row filed under its own name queues.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerReviewNextAndStartReviewSendNothingForARowFiledUnderAnotherCard() async throws {
    let root = try seerFixture("stacks-synthetic.json")
    let practice = try SeerCursor(root).field("pubs").field("practice")
    let template = try practice.field("items").field("new-card").value
    func row(_ name: String, front: String) throws -> JSONValue {
        try seerReplacing(try seerReplacing(template, ["name"], with: .string(name)), ["content", "front"], with: .string(front))
    }
    var deck = try seerReplacing(practice.value, ["items"], with: .object([
        "a": try row("b", front: "front a"), "b": try row("b", front: "front b"), "c": try row("a", front: "front c"),
    ]))
    deck = try seerReplacing(deck, ["review-items"], with: .object([:]))
    deck = try seerReplacing(deck, ["info", "filename"], with: .string("s1"))
    let ship = try SeerTestShip(stacks: try seerReplacing(root, ["pubs", "s1"], with: deck))
    let store = try libraryStore(ship)
    #expect(await store.refreshLibrary())
    let s1 = try StackName("s1")
    let stack = try #require(store.library.value?.own[s1])
    let c = try #require(stack.item(named: try ItemName("c")))
    #expect(c.rowName == (try ItemName("a")))
    #expect(stack.queueKey(of: c) == (try seerCard("~zod", "s1", "a")))
    let raise = try #require(store.submit(.raiseItem(stack: s1, item: c.name), chosen: store.choice(of: s1, row: c)))
    #expect(await raise.value == .notSent("Not sent. Review next would queue ~zod/s1/a, not this card."))
    let review = try #require(store.submit(.reviewStack(s1)))
    #expect(await review.value == .notSent("Not sent. Adding this stack would queue ~zod/s1/b for card a."))
    #expect(await ship.posts.isEmpty)
    let b = try #require(stack.item(named: try ItemName("b")))
    let own = try #require(store.submit(.raiseItem(stack: s1, item: b.name), chosen: store.choice(of: s1, row: b)))
    guard case .confirmed(_, true) = await own.value else { Issue.record("A row filed under its own name was not queued"); return }
    #expect(await ship.posts.map(\.route) == ["raise-item"])
    #expect(await ship.posts.first?.form["item"] == "b")
    #expect(store.library.value?.queue.contains(try seerCard("~zod", "s1", "b")) == true)
}

/// A copy of a followed stack keeps the publisher's review slot under the key of our copy of its card (desk `31c3f8f`,
/// `tests/seer.hoon:2776–2789,3205–3221`). Deleting or queueing our card, or Start review, would take the publisher's
/// card out of the learner's review queue, so nothing is sent.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerCardCommandsSendNothingWhereTheyWouldTakeAPublishersCardOutOfTheQueue() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let store = try libraryStore(ship)
    #expect(await store.refreshLibrary())
    let remote = try StackName("remote"), id = try ItemName("reviewed")
    let theirs = try seerCard("~nec", "remote", "reviewed")
    let fork = try #require(store.library.value?.own[remote])
    let ours = try #require(fork.item(named: id))
    #expect(fork.queueKey(of: ours) == CardKey(owner: store.our, stack: remote, item: id))
    #expect(fork.slots == [id: theirs])
    let slot = "~nec/remote/reviewed is due under this card’s ID. Queueing or deleting this card would take it out of your review queue."
    for action in [SeerAction.deleteItem(stack: remote, item: id), .raiseItem(stack: remote, item: id)] {
        let task = try #require(store.submit(action, chosen: store.choice(of: remote, row: ours)))
        #expect(await task.value == .notSent("Not sent. " + slot), "\(action.route)")
    }
    let review = try #require(store.submit(.reviewStack(remote)))
    #expect(await review.value == .notSent("Not sent. ~nec/remote/reviewed is due in this stack. Adding this stack would remove it from your review queue."))
    #expect(await ship.posts.isEmpty)
    #expect(try await store.client.library().own[remote]?.slots[id] == theirs)
}

/// Delete card stands for the card the learner chose, in the lifetime they chose it in. Once the card is seen gone, an
/// equal row back under its ID, as another copy of the same publication brings, is another card to the desk, which
/// deletes whatever is filed there. The confirmation stays disabled and nothing is sent, whether the card goes and
/// comes back before Confirm or while the form's epoch is read.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerDeleteSendsNothingForACardSeenGoneSinceItWasChosenEvenOnceAnEqualRowIsBack() async throws {
    let root = try seerFixture("stacks-synthetic.json")
    let ship = try SeerTestShip(stacks: root)
    let store = try libraryStore(ship)
    let feeds = Task { await store.run() }
    defer { feeds.cancel() }
    try await seerUntil { store.library.value != nil }
    let practice = try StackName("practice"), id = try ItemName("new-card")
    let delete = SeerAction.deleteItem(stack: practice, item: id)
    let row = try #require(store.library.value?.own[practice]?.item(named: id))
    let stored = try SeerCursor(root).field("pubs").field("practice").field("items").field("new-card").value
    let without = try seerReplacing(try seerReplacing(root, ["pubs", "practice", "items", "new-card"], with: nil),
                                    ["pubs", "practice", "review-items", "new-card"], with: nil)
    // The card goes, as a delete publishes it, and the same row comes back, as a copy of the publication brings it.
    func goneAndBack() async throws {
        await ship.replaceStacks(without)
        await ship.emitPrimary(.object(["delete-item": .object(["who": .string("~zod"), "stack": .string("practice"), "item": .string("new-card")])]))
        try await seerUntil { store.library.value?.own[practice]?.item(named: id) == nil }
        await ship.replaceStacks(root)
        await ship.emitPrimary(.object(["add-item": .object(["~zod": .object(["practice": stored])])]))
        try await seerUntil { store.library.value?.own[practice]?.item(named: id) == row }
    }
    let chosen = store.choice(of: practice, row: row)
    #expect(store.refusal(of: delete, chosen: chosen, in: try #require(store.library.value)) == nil)
    try await goneAndBack()
    let library = try #require(store.library.value)
    #expect(library.own[practice]?.item(named: id) == row, "the row back is equal to the one chosen")
    #expect(store.refusal(of: delete, chosen: chosen, in: library) == "This card changed since you chose it.")
    let confirmed = try #require(store.submit(delete, chosen: chosen))
    #expect(await confirmed.value == .notSent("Not sent. This card changed since you chose it."))
    // Chosen again, then gone and back while the form's epoch is read.
    await ship.holdNext(.epoch)
    let racing = try #require(store.submit(delete, chosen: store.choice(of: practice, row: row)))
    await ship.waitUntilHeld(.epoch)
    try await goneAndBack()
    await ship.release(.epoch)
    #expect(await racing.value == .notSent("Not sent. This card changed since you chose it."))
    #expect(await ship.posts.isEmpty)
    #expect(await ship.stacks == root)
}

/// Delete stack, Start review and a card's draft each stand for the stack the learner chose them on. While the form's
/// epoch is read, another device deletes that stack and makes another under its name, with another title and another
/// card: nothing is sent, and the new stack keeps its card. An edit within the stack, to its title, ends nothing.
@Test(.timeLimit(.minutes(1)), arguments: ["delete-stack", "review-stack", "new-item"]) @MainActor
func seerStackCommandsSendNothingToAStackMadeAgainUnderTheirName(_ route: String) async throws {
    let root = try seerFixture("stacks-synthetic.json")
    let ship = try SeerTestShip(stacks: root)
    await ship.setQueue([])
    let store = try libraryStore(ship)
    let feeds = Task { await store.run() }
    defer { feeds.cancel() }
    try await seerUntil { store.library.value != nil }
    let practice = try StackName("practice")
    let chosen = store.choice(of: practice)
    let retitled = try seerReplacing(root, ["pubs", "practice", "info", "title"], with: .string("Practice, renamed"))
    await ship.replaceStacks(retitled)
    let edited = try SeerCursor(retitled).field("pubs").field("practice").value
    await ship.emitPrimary(.object(["update-stack": .object(["~zod": .object(["practice": edited])])]))
    try await seerUntil { store.library.value?.own[practice]?.title == "Practice, renamed" }
    let action: SeerAction = switch route {
    case "delete-stack": .deleteStack(practice)
    case "review-stack": .reviewStack(practice)
    default: .newItem(stack: practice, id: try ItemName("fresh"), title: "Fresh", front: "Front", back: "Back")
    }
    #expect(store.refusal(of: action, chosen: chosen, in: try #require(store.library.value)) == nil, "an edit within the stack ends nothing")
    let template = try SeerCursor(root).field("pubs").field("practice")
    let card = try seerReplacing(try template.field("items").field("new-card").value, ["name"], with: .string("other"))
    var other = try seerReplacing(template.value, ["info", "title"], with: .string("Other words"))
    other = try seerReplacing(other, ["items"], with: .object(["other": try seerReplacing(card, ["content", "title"], with: .string("Other card"))]))
    other = try seerReplacing(other, ["review-items"], with: .object([:]))
    let replaced = try seerReplacing(root, ["pubs", "practice"], with: other)
    await ship.holdNext(.epoch)
    let task = try #require(store.submit(action, chosen: chosen))
    await ship.waitUntilHeld(.epoch)
    await ship.replaceStacks(try seerReplacing(root, ["pubs", "practice"], with: nil))
    await ship.emitPrimary(.object(["delete-stack": .object(["who": .string("~zod"), "stack": .string("practice")])]))
    try await seerUntil { store.library.value?.own[practice] == nil }
    await ship.replaceStacks(replaced)
    await ship.emitPrimary(.object(["add-stack": .object(["~zod": .object(["practice": other])])]))
    try await seerUntil { store.library.value?.own[practice]?.title == "Other words" }
    await ship.release(.epoch)
    #expect(await task.value == .notSent("Not sent. This stack was deleted and made again since you chose it."))
    #expect(await ship.posts.isEmpty)
    #expect(await ship.stacks == replaced)
}

/// A stack page's commands stand for the stack and cards it shows: they take the lifetimes of the library the store last
/// published, which the page shows, not those of facts the store has heard since (`SeerStore.choice`). While the ordered
/// read that would show them is held, another device deletes the stack on the page and makes another under its name,
/// with another title and card, or deletes a card on the page and an equal one comes back under its ID. The page still
/// shows the old stack and card: Delete stack, Start review, Add or Delete card taken there sends nothing, and the new
/// stack, or the card back, is untouched. Once the page shows them, the same command goes.
@Test(.timeLimit(.minutes(1)), arguments: ["delete-stack", "review-stack", "new-item", "delete-item"]) @MainActor
func seerCommandsOnAPageStillShowingAStackOrCardMadeAgainSendNothing(_ route: String) async throws {
    let root = try seerFixture("stacks-synthetic.json")
    let ship = try SeerTestShip(stacks: root)
    await ship.setQueue([])
    let store = try libraryStore(ship)
    let feeds = Task { await store.run() }
    defer { feeds.cancel() }
    try await seerUntil { store.library.value != nil }
    let practice = try StackName("practice"), id = try ItemName("new-card"), fresh = try ItemName("fresh")
    let shown = try #require(store.library.value?.own[practice])
    let template = try SeerCursor(root).field("pubs").field("practice")
    let facts: [JSONValue]
    let after: JSONValue
    if route == "delete-item" {
        // The card goes, as a delete publishes it, and an equal row comes back, as a copy of the publication brings it.
        facts = [.object(["delete-item": .object(["who": .string("~zod"), "stack": .string("practice"), "item": .string("new-card")])]),
                 .object(["add-item": .object(["~zod": .object(["practice": try template.field("items").field("new-card").value])])])]
        after = root
    } else {
        let card = try seerReplacing(try template.field("items").field("new-card").value, ["name"], with: .string("other"))
        var other = try seerReplacing(template.value, ["info", "title"], with: .string("Other words"))
        other = try seerReplacing(other, ["items"], with: .object(["other": try seerReplacing(card, ["content", "title"], with: .string("Other card"))]))
        other = try seerReplacing(other, ["review-items"], with: .object([:]))
        facts = [.object(["delete-stack": .object(["who": .string("~zod"), "stack": .string("practice")])]),
                 .object(["add-stack": .object(["~zod": .object(["practice": other])])])]
        after = try seerReplacing(root, ["pubs", "practice"], with: other)
    }
    let action: SeerAction = switch route {
    case "delete-stack": .deleteStack(practice)
    case "review-stack": .reviewStack(practice)
    case "new-item": .newItem(stack: practice, id: fresh, title: "Fresh", front: "Front", back: "Back")
    default: .deleteItem(stack: practice, item: id)
    }
    let row = route == "delete-item" ? shown.item(named: id) : nil
    // The store hears both facts while the ordered read the first one asked for is held.
    await ship.holdNext(.queue)
    await ship.replaceStacks(after)
    await ship.emitPrimary(facts[0])
    await ship.waitUntilHeld(.queue)
    let handled = store.review.snapshotRevision
    await ship.emitPrimary(facts[1])
    try await seerUntil { store.review.snapshotRevision == handled + 1 }
    #expect(store.library.value?.own[practice] == shown, "the page still shows the old stack")
    let old = try #require(store.submit(action, chosen: store.choice(of: practice, row: row)))
    await ship.release(.queue)
    let reason = route == "delete-item" ? "This card changed since you chose it." : "This stack was deleted and made again since you chose it."
    #expect(await old.value == .notSent("Not sent. " + reason))
    #expect(await ship.posts.isEmpty)
    #expect(await ship.stacks == after)
    // The page shows the new stack, or the card back, now: its command goes.
    let shownNow = try #require(store.submit(action, chosen: store.choice(of: practice, row: row)))
    guard case .confirmed(_, true) = await shownNow.value else { Issue.record("The command on the stack shown now was not confirmed"); return }
    #expect(await ship.posts.map(\.route) == [route])
    let library = try #require(store.library.value)
    switch route {
    case "delete-stack": #expect(library.own[practice] == nil)
    case "review-stack": #expect(library.queue == [try seerCard("~zod", "practice", "other")])
    case "new-item": #expect(library.own[practice]?.cards.map(\.name) == [fresh, try ItemName("other")])
    default: #expect(library.own[practice]?.item(named: id) == nil)
    }
}

/// An older desk's Add looks for the card's ID only among the stack's rows, then files the new card in the review slot
/// under that ID too (desk `47720e2`, `app/seer.hoon:2758–2777,777–787,801–810`). In our copy of ~nec's stack, with no
/// card of ours under `reviewed`, ~nec's card is due under that ID: Add would take it out of the review queue, so
/// nothing is sent and the slot keeps ~nec's card. A free ID is added.
@Test(.timeLimit(.minutes(1))) @MainActor
func seerAddCardSendsNothingWhereItsIDHoldsAnotherAuthorsDueCard() async throws {
    let root = try seerReplacing(seerFixture("stacks-synthetic.json"), ["pubs", "remote", "items", "reviewed"], with: nil)
    let ship = try SeerTestShip(stacks: root)
    let theirs = try seerCard("~nec", "remote", "reviewed")
    await ship.setQueue([theirs])
    let store = try libraryStore(ship)
    #expect(await store.refreshLibrary())
    let remote = try StackName("remote"), id = try ItemName("reviewed")
    #expect(store.library.value?.own[remote]?.item(named: id) == nil, "no card of ours has the ID")
    #expect(store.library.value?.own[remote]?.slots == [id: theirs])
    let add = try #require(store.submit(.newItem(stack: remote, id: id, title: "Mine", front: "My front", back: "My back"),
                                        chosen: store.choice(of: remote)))
    #expect(await add.value == .notSent("Not sent. ~nec/remote/reviewed is due under this card’s ID. Adding this card would take it out of your review queue."))
    #expect(await ship.posts.isEmpty)
    #expect(try await store.client.library().own[remote]?.slots[id] == theirs)
    #expect(await ship.queue == [theirs])
    let fresh = try ItemName("fresh")
    let free = try #require(store.submit(.newItem(stack: remote, id: fresh, title: "Fresh", front: "Front", back: "Back"),
                                         chosen: store.choice(of: remote)))
    guard case .confirmed(_, true) = await free.value else { Issue.record("A free ID was not added"); return }
    #expect(await ship.posts.map { $0.form["name"] } == ["fresh"])
    #expect(store.library.value?.own[remote]?.item(named: fresh) != nil)
    #expect(store.library.value?.own[remote]?.slots[id] == theirs)
}

/// Start review makes the stack's review slots its rows, each under its own ID, and keeps no other slot (desk `31c3f8f`,
/// `app/seer.hoon:759–767`). A slot with no card under its ID, which a raised row filed under another card's ID leaves
/// once that row is deleted (`tests/seer.hoon:3146–3167`), would leave the queue while the receipt, which tracks rows,
/// says nothing changed (`lib/seer.hoon:655–674`): nothing is sent. When the slot appears only after the form's own read,
/// the desk drops it, and the notice gives the queue the library read back, not "Nothing changed".
@Test(.timeLimit(.minutes(1))) @MainActor
func seerStartReviewSendsNothingThatWouldDropADueCardWithoutARow() async throws {
    let root = try seerFixture("stacks-synthetic.json")
    let practice = try SeerCursor(root).field("pubs").field("practice")
    let template = try practice.field("items").field("new-card").value
    let keep = try seerReplacing(template, ["name"], with: .string("keep"))
    let spare = try seerReplacing(template, ["name"], with: .string("spare"))
    let deck = try seerReplacing(try seerReplacing(practice.value, ["items"], with: .object(["keep": keep])), ["info", "filename"], with: .string("s1"))
    let tidy = try seerReplacing(root, ["pubs", "s1"], with: try seerReplacing(deck, ["review-items"], with: .object(["keep": keep])))
    let orphaned = try seerReplacing(root, ["pubs", "s1"], with: try seerReplacing(deck, ["review-items"], with: .object(["keep": keep, "spare": spare])))
    let kept = try seerCard("~zod", "s1", "keep"), dropped = try seerCard("~zod", "s1", "spare")
    let ship = try SeerTestShip(stacks: orphaned)
    await ship.setQueue([kept, dropped])
    let store = try libraryStore(ship)
    #expect(await store.refreshLibrary())
    let s1 = try StackName("s1")
    #expect(store.library.value?.queue == [kept, dropped])
    let refused = try #require(store.submit(.reviewStack(s1)))
    #expect(await refused.value == .notSent("Not sent. ~zod/s1/spare is due, but this stack has no card spare. Adding this stack would remove it from your review queue."))
    #expect(await ship.posts.isEmpty)
    #expect(await ship.queue == [kept, dropped])
    await ship.replaceStacks(tidy)
    await ship.setQueue([kept])
    #expect(await store.refreshLibrary())
    await ship.holdNext(.library)
    let review = try #require(store.submit(.reviewStack(s1)))
    await ship.waitUntilHeld(.library)
    await ship.replaceStacks(orphaned)
    await ship.setQueue([kept, dropped])
    await ship.release(.library)
    guard case let .confirmed(receipt, true) = await review.value else { Issue.record("Start review was not confirmed"); return }
    #expect(receipt.effect == "none")
    #expect(await ship.queue == [kept])
    #expect(store.mutationMessage == "1 of 1 card in this stack is in your review queue.")
}
