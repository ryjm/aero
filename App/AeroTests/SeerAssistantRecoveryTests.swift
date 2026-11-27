import Foundation
import Testing
@testable import Aero
@testable import AeroKit

@MainActor private struct FileDraft {
    let choice: SeerSourceChoice
    let action: SeerAssistantAction

    init(_ stack: StackKey, in store: SeerStore, text: String = "A line of local text.") async throws {
        let chosen = store.choice(of: stack)
        let subject = try await store.client.assistantSubject(for: chosen)
        choice = SeerSourceChoice(chosen: chosen, revision: store.contentRevision, subject: subject, source: nil)
        action = .addSource(choice.scope, .localFile(name: "notes.txt", text: text), label: "Notes")
    }

    func send(in store: SeerStore) -> Task<SeerMutationOutcome, Never>? {
        store.submit(action, for: .source(choice), while: { true })
    }
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerUnknownImportCannotBeSentAgainOrGiveAnotherDraftItsReceipt() async throws {
    let first = try await ReviewDesk()
    defer { first.running.cancel() }
    let ship = first.ship, text = "Import this text once."
    let draft = try await FileDraft(first.first.stackKey, in: first.store, text: text)
    await ship.drop(.delayed)
    let sending = try #require(draft.send(in: first.store))
    #expect(await sending.value == .unknown)
    let post = try #require(await ship.posts.first)
    #expect(post.form["content"] == text && post.form["kind"] == "file")
    let op = try #require(post.form["operation-id"]), epoch = try #require(post.form["idempotency-epoch"])
    #expect(await ship.savedTexts.isEmpty)
    first.store.stopWaitingForMutation()
    try await seerUntil { first.store.acceptsLibraryWrites }
    let duplicate = try await FileDraft(first.first.stackKey, in: first.store, text: text).send(in: first.store)
    _ = await duplicate?.value
    #expect(duplicate == nil)
    #expect(await ship.posts == [post])
    first.store.endScope()
    first.running.cancel()
    await first.running.value
    let second = try await ReviewDesk(reopening: first)
    defer { second.running.cancel() }
    let reopened = try await FileDraft(second.first.stackKey, in: second.store, text: text)
    let before = await ship.receiptQueries.count
    let duplicateAfterReopen = reopened.send(in: second.store)
    _ = await duplicateAfterReopen?.value
    #expect(duplicateAfterReopen == nil)
    let deletion = second.store.submit(.deleteStack(second.first.stack))
    _ = await deletion?.value
    #expect(deletion == nil)
    let clear = try #require(SeerEpoch(epoch))
    let retirement = second.store.submit(.retireOperationEpoch, for: .history(clear))
    _ = await retirement?.value
    #expect(retirement == nil)
    #expect(await ship.receiptQueries.count == before, "Send cannot consume a previous form's receipt")
    let check = try #require(second.store.checkAssistantRequest())
    #expect(await check.value == .unknown)
    await ship.deliverDelayedPost()
    let found = try #require(second.store.checkAssistantRequest())
    guard case let .confirmed(receipt, _) = await found.value else { Issue.record("Missing original import receipt"); return }
    #expect(receipt.operation == op && receipt.epoch == epoch && receipt.action == "add-context-source")
    #expect(await Array(ship.savedTexts.values) == [text])
    #expect(await ship.posts.map(\.route) == ["add-context-source"])
    #expect(await ship.receiptQueries.allSatisfy { $0 == ["operation-id": op, "idempotency-epoch": epoch] })
    #expect(reopened.send(in: second.store) == nil, "The control from before the check is no longer current")
    let nextDraft = try await FileDraft(second.first.stackKey, in: second.store, text: "A different note.")
    let fresh = try #require(nextDraft.send(in: second.store))
    guard case .confirmed = await fresh.value else { Issue.record("A new import should be available after recovery"); return }
    #expect(await Set(ship.savedTexts.values) == [text, "A different note."])
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerAssistantDistinguishesNonDispatchRefusalAndUncertainDelivery() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    let draft = try await FileDraft(desk.first.stackKey, in: desk.store)
    let ship = desk.ship
    await ship.drop(.notAdmitted)
    let stopped = try #require(draft.send(in: desk.store))
    guard case .notSent = await stopped.value else { Issue.record("Transport refused before dispatch"); return }
    #expect(await ship.posts.isEmpty && desk.store.history.forms.isEmpty)
    #expect(await ship.receiptQueries.isEmpty)
    await ship.refuse("add-context-source", status: "blocked", reason: "action-not-applicable")
    let refused = try #require(draft.send(in: desk.store))
    #expect(draft.send(in: desk.store) == nil)
    guard case .refused = await refused.value else { Issue.record("A matched refusal is not unknown"); return }
    let stale = draft.send(in: desk.store)
    _ = await stale?.value
    #expect(stale == nil, "The refused presentation cannot send again")
    #expect(await ship.posts.count == 1)
    let fresh = try await FileDraft(desk.first.stackKey, in: desk.store)
    await ship.drop(.forbiddenResponse)
    let sent = try #require(fresh.send(in: desk.store))
    #expect(await sent.value == .unknown)
    #expect(desk.store.unknownAssistantOperation?.rawValue == (await ship.posts.last?.form["operation-id"]))
    let again = try #require(desk.store.checkMutation())
    #expect(await again.value == .unknown)
    let queries = await ship.receiptQueries
    #expect(queries.count == 3 && queries[1] == queries[2] && queries[0] != queries[1])
    #expect(await ship.posts.count == 2)
    #expect(await ship.savedTexts.isEmpty)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerAssistantCannotSpendAnotherFormsReceiptAcrossOpens() async throws {
    for retiring in [false, true] {
        let first = try await ReviewDesk()
        defer { first.running.cancel() }
        let ship = first.ship, epoch = try await first.store.client.currentEpoch()
        let action: SeerSettingsAction = retiring ? .retireOperationEpoch : .collectRetained
        await ship.drop(.delayed)
        let settings = try #require(first.store.submit(action, for: retiring ? .history(epoch) : .collection(epoch)))
        #expect(await settings.value == .unknown)
        first.store.endScope()
        first.running.cancel()
        await first.running.value
        let second = try await ReviewDesk(reopening: first)
        defer { second.running.cancel() }
        let draft = try await FileDraft(second.first.stackKey, in: second.store)
        let firstQueries = await ship.receiptQueries
        await ship.deliverDelayedPost()
        let premature = draft.send(in: second.store)
        _ = await premature?.value
        #expect(premature == nil)
        #expect(await ship.posts.map(\.route) == [action.route])
        #expect(await ship.receiptQueries == firstQueries)
        let check = try #require(second.store.checkAssistantRequest())
        guard case let .confirmed(receipt, _) = await check.value else { Issue.record("The original Settings result was not found"); return }
        #expect(receipt.action == action.route)
        #expect(await ship.receiptQueries == firstQueries + firstQueries)
        #expect(await ship.savedTexts.isEmpty)
        let chosenAgain = try await FileDraft(second.first.stackKey, in: second.store)
        let now = try #require(chosenAgain.send(in: second.store))
        guard case .confirmed = await now.value else { Issue.record("Fresh choice was refused after Settings settled"); return }
        #expect(await ship.posts.map(\.route) == [action.route, "add-context-source"])
    }
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerAnAssistantLookupRetainsNeitherLocalTextNorThePaidPrompt() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    let rig = try await QuestionRig(card: desk.first)
    let paid = try await rig.choice(mode: "edit", question: "Private question for this provider.")
    let file = try await FileDraft(desk.first.stackKey, in: desk.store, text: "Local sample.")
    let epoch = try await desk.store.client.currentEpoch()
    for (action, card) in [(paid.action, Optional(desk.first)), (file.action, nil)] {
        let envelope = try SeerEnvelope(action: .assistant(action), epoch: epoch)
        let form = SeerSubmittedForm(envelope, slot: nil)
        let receiptOnly = form.action == .assistant(route: action.route, acceptsNoChange: false, edit: card)
        #expect(receiptOnly)
        #expect(form.operation == envelope.operation && form.epoch == epoch)
    }
}
