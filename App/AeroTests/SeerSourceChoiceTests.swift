import AeroKit
import Foundation
import Testing
@testable import Aero

private actor SourceReads: ShipAccess {
    let ship: SeerTestShip
    let path: String
    private var parentPage: (path: String, value: JSONValue)?
    private var rows: [JSONValue]
    private let inventoryPaths: [String: String]
    private var nextPreparationEpoch: String?

    init(ship: SeerTestShip, row: JSONValue) throws {
        self.ship = ship
        rows = [row]
        path = try "/~/scry/seer" + SeerReadQuery(kind: .context, id: "source", detail: true).path.wire + ".json"
        var inventory: [String: String] = [:]
        for (kind, collection) in [(SeerReadQuery.Kind.capture, "captures"), (.change, "changes"), (.context, "contexts")] {
            inventory[try "/~/scry/seer" + SeerReadQuery(kind: kind).path.wire + ".json"] = collection
        }
        inventoryPaths = inventory
    }

    func serveParent(_ kind: SeerReadQuery.Kind, collection: String, row: JSONValue, epoch: String) throws {
        let path = try "/~/scry/seer" + SeerReadQuery(kind: kind, id: "draft", detail: true).path.wire + ".json"
        parentPage = (path, .object(["status": .string("ok"), "idempotency_epoch": .string(epoch),
                                     "complete": .bool(true), collection: .array([row])]))
    }

    func replace(with row: JSONValue) { rows = [row] }
    func prepareOnce(in epoch: String) { nextPreparationEpoch = epoch }
    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse {
        try await ship.request(request, route: route)
    }
    func fetchJSON(path: ShipPath) async throws -> JSONValue {
        if let parentPage, path.wire == parentPage.path { return parentPage.value }
        if path.wire == "/~/scry/seer/agent-context.json", let epoch = nextPreparationEpoch {
            nextPreparationEpoch = nil
            return .object(["idempotency_epoch": .string(epoch)])
        }
        if let kind = inventoryPaths[path.wire] {
            return .object(["status": .string("ok"), "complete": .bool(true), kind: .array(kind == "contexts" ? rows : [])])
        }
        if path.wire == self.path { return .object(["status": .string("ok"), "complete": .bool(true), "contexts": .array(rows)]) }
        return try await ship.fetchJSON(path: path)
    }
    func scry(app: Term, path: ShipPath) async throws -> JSONValue { try await ship.scry(app: app, path: path) }
    func subscribe(app: Term, path: ShipPath, ship owner: Ship?) async throws -> Subscription {
        try await ship.subscribe(app: app, path: path, ship: owner)
    }
    func unsubscribe(_ subscription: Subscription) async throws { try await ship.unsubscribe(subscription) }
}

@MainActor private struct SourceRig {
    let stacks: JSONValue
    let json: JSONValue
    let store: SeerStore
    let reads: SourceReads
    let ship: SeerTestShip
    let key: StackKey

    init() async throws {
        let stacks = try seerFixture("stacks-synthetic.json")
        self.stacks = stacks
        let owner = try SeerCursor(stacks).field("pubs").field("practice").field("info").field("owner").ship()
        key = try StackKey(owner: owner, name: StackName("practice"))
        let stamp = JSONValue.string("~2026.11.23..21.00.00..0001.0001.0001")
        json = .object([
            "context_id": .string("source"), "scope": .object(["kind": .string("stack"), "owner": .string(owner.name),
                "stack_id": .string("practice"), "card_id": .null]), "label": .string("Original"), "kind": .string("clay"),
            "active": .bool(true), "status": .string("failed"), "acquisition_status": .string("failed"),
            "snapshot_ref": .null, "locator": .string("/base/notes/txt"), "error": .string("not-found"),
            "allowed_providers": .array([.string("claude")]), "generation": .int(7), "policy_revision": .int(2),
            "attempt": .int(1), "created_at": stamp, "updated_at": stamp,
            "ref": .object(["kind": .string("context"), "scope": .string("root"), "id": .string("source"), "owner": .string(owner.name),
                "incarnation": .int(1), "content_revision": .int(9), "review_revision": .int(1), "present": .bool(true)])
        ])
        ship = try SeerTestShip(stacks: stacks)
        reads = try SourceReads(ship: ship, row: json)
        store = SeerStore(client: SeerClient(access: reads, our: owner), openWeb: {})
        try #require(await store.refreshLibrary())
    }

    func choice(source: SeerSource?, chosen: SeerChoice? = nil) async throws -> SeerSourceChoice {
        let shown = chosen ?? store.choice(of: key)
        let subject = try await store.client.assistantSubject(for: shown)
        return SeerSourceChoice(chosen: shown, revision: store.contentRevision, subject: subject, source: source)
    }

    func submit(_ action: SeerAssistantAction, for choice: SeerSourceChoice) -> Task<SeerMutationOutcome, Never>? {
        store.submit(action, for: .source(choice), while: { true })
    }
}

private enum SourceChange: CaseIterable, Sendable {
    case incarnation, contentRevision, generation, attempt, permissions, policy, updated, metadata, publisherNamespace

    func replace(_ json: JSONValue, in library: SeerLibrary) throws -> JSONValue {
        switch self {
        case .incarnation: try seerReplacing(json, ["ref", "incarnation"], with: .int(2))
        case .contentRevision: try seerReplacing(json, ["ref", "content_revision"], with: .int(10))
        case .generation: try seerReplacing(json, ["generation"], with: .int(8))
        case .attempt: try seerReplacing(json, ["attempt"], with: .int(2))
        case .permissions: try seerReplacing(json, ["allowed_providers"], with: .array([.string("codex")]))
        case .policy: try seerReplacing(json, ["policy_revision"], with: .int(3))
        case .updated: try seerReplacing(json, ["updated_at"], with: .string("~2026.11.23..21.00.00..0001.0001.0002"))
        case .metadata:
            try ["locator", "error", "allowed_providers"].reduce(json) { try seerReplacing($0, [$1], with: nil) }
        case .publisherNamespace:
            try seerReplacing(json, ["ref", "owner"], with: .string(#require(library.followed.keys.first?.owner.name)))
        }
    }

    func action(_ row: SeerSource) -> SeerAssistantAction {
        switch self {
        case .incarnation, .metadata, .publisherNamespace: .removeSource(row)
        case .generation, .updated: .renameSource(row, label: "New name")
        case .attempt: .retrySource(row)
        case .permissions, .policy: .shareSource(row, providers: [])
        case .contentRevision: .refreshSource(row)
        }
    }
}

struct SeerSourceChoiceTests {
    @Test(arguments: SourceChange.allCases) @MainActor private func changedSourceGetsNoForm(_ change: SourceChange) async throws {
        let rig = try await SourceRig(), store = rig.store
        let original = try SeerSource(SeerCursor(rig.json)), old = try await rig.choice(source: original)
        let replacement = try change.replace(rig.json, in: #require(store.settledLibrary))
        await rig.ship.holdNext(.epoch)
        let command = try #require(rig.submit(change.action(original), for: old))
        await rig.ship.waitUntilHeld(.epoch)
        await rig.reads.replace(with: replacement)
        await rig.ship.release(.epoch)
        if case .notSent = await command.value {} else { Issue.record("The old source authorized a form") }
        #expect(await rig.ship.posts.isEmpty)
        #expect(await rig.ship.receiptQueries.isEmpty)

        let new = try SeerSource(SeerCursor(replacement))
        if change == .updated { #expect(original.updated == new.updated) }
        let cannotAuthorize = change == .metadata || change == .publisherNamespace
        if cannotAuthorize {
            // Neither metadata nor a context ID from another operator's namespace can authorize a removal.
            let unbound = try await rig.choice(source: new)
            if let submission = rig.submit(change.action(new), for: unbound) {
                if case .notSent = await submission.value {} else { Issue.record("An unbound source authorized a removal") }
            }
            #expect(await rig.ship.posts.isEmpty)
            await rig.reads.replace(with: rig.json)
        }
        let current = cannotAuthorize ? original : new
        await rig.ship.drop(.htmlWithoutReceipt)
        let choice = try await rig.choice(source: current)
        let fresh = try #require(rig.submit(change.action(current), for: choice))
        _ = await fresh.value
        #expect(await rig.ship.posts.map(\.route) == [change.action(current).route])
        #expect(await rig.ship.posts.first?.form["context-id"] == "source")
    }

    @Test @MainActor func staleStackSourcesButtonCannotOpenOnItsReplacement() async throws {
        let rig = try await SourceRig(), store = rig.store
        let shown = store.choice(of: rig.key)
        let renewed = try seerReplacing(rig.stacks, ["pubs", "practice", "info", "date-created"], with: .int(1_800_000_000_000))
        await rig.ship.replaceStacks(renewed)
        try #require(await store.refreshLibrary())
        #expect(SeerStackSourceVisit(shown: shown, in: store) == nil)
        let next = try #require(SeerStackSourceVisit(shown: store.choice(of: rig.key), in: store))
        let target = try await rig.choice(source: nil, chosen: next.chosen)
        let command = try #require(rig.submit(.addSource(target.scope, .note("Chosen again"), label: ""), for: target))
        if case .confirmed = await command.value {} else { Issue.record("A new stack visit could not add a source") }
        #expect(await rig.ship.posts.map { $0.form["content"] } == ["Chosen again"])
    }

    @Test @MainActor func localFileNeverMovesFromItsChosenCardToTheStack() async throws {
        let rig = try await SourceRig(), store = rig.store
        let item = try #require(store.library.value?.stack(rig.key)?.item(named: try ItemName("new-card")))
        let card = try await rig.choice(source: nil, chosen: store.choice(of: rig.key, row: item))
        let stack = try await rig.choice(source: nil)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("Hand-picked + &\n".utf8).write(to: url)
        let file = try SeerSourceFile(reading: url)
        let content = SeerAssistantAction.NewSource.localFile(name: file.name, text: file.text)
        if let wrong = rig.submit(.addSource(stack.scope, content, label: ""), for: card) {
            if case .notSent = await wrong.value {} else { Issue.record("The stack received a card import") }
        }
        #expect(await rig.ship.posts.isEmpty)
        let fresh = try await rig.choice(source: nil, chosen: card.chosen)
        let command = try #require(rig.submit(.addSource(fresh.scope, content, label: ""), for: fresh))
        if case .confirmed = await command.value {} else { Issue.record("The chosen card did not receive its file") }
        #expect(await Array(rig.ship.savedTexts.values) == ["Hand-picked + &\n"])
        let posts = await rig.ship.posts
        #expect(posts.count == 1 && posts.first?.route == "add-context-source")
        #expect(posts.first?.form["kind"] == "file" && posts.first?.form["card"] == "new-card")
        #expect(posts.first?.form["content"] == "Hand-picked + &\n" && posts.first?.form["locator"] == url.lastPathComponent)
    }

    @Test @MainActor func equalLibraryCannotRedirectAFileToRecreatedStack() async throws {
        let rig = try await SourceRig(), target = try await rig.choice(source: nil)
        let imported = SeerAssistantAction.addSource(target.scope, .localFile(name: "source.txt", text: "Private file"), label: "")
        await rig.ship.holdNext(.epoch)
        let submission = try #require(rig.submit(imported, for: target))
        await rig.ship.waitUntilHeld(.epoch)
        await rig.ship.replaceAssistantStack(rig.key)
        await rig.ship.release(.epoch)
        if case .notSent = await submission.value {} else { Issue.record("The replacement stack received the file") }
        #expect(await rig.ship.posts.isEmpty)
        #expect(await rig.ship.savedTexts.isEmpty)
        #expect(rig.store.choice(of: rig.key) == target.chosen)
        let reopened = try await rig.choice(source: nil)
        let fresh = try #require(rig.submit(imported, for: reopened))
        if case .confirmed = await fresh.value {} else { Issue.record("The new stack could not receive an explicitly chosen file") }
        #expect(await rig.ship.posts.map { $0.form["content"] } == ["Private file"])
    }

    @Test @MainActor func stableSourceSubjectCannotSendInAnotherPreparedEpoch() async throws {
        let rig = try await SourceRig(), target = try await rig.choice(source: nil)
        let add = SeerAssistantAction.addSource(target.scope, .localFile(name: "source.txt", text: "In this history"), label: "")
        await rig.reads.prepareOnce(in: "~2027.1.2")
        let submission = try #require(rig.submit(add, for: target))
        if case .notSent = await submission.value {} else { Issue.record("A different envelope epoch authorized an import") }
        #expect(await rig.ship.posts.isEmpty)
        #expect(await rig.ship.receiptQueries.isEmpty)
        let current = try await rig.choice(source: nil)
        #expect(current.subject == target.subject)
        let fresh = try #require(rig.submit(add, for: current))
        if case .confirmed = await fresh.value {} else { Issue.record("The original epoch could not accept a new import") }
        #expect(await rig.ship.posts.map { $0.form["content"] } == ["In this history"])
    }

    @Test @MainActor func archiveMetadataDoesNotDependOnAssistantOnlyFields() async throws {
        let rig = try await SourceRig(), library = try #require(rig.store.settledLibrary)
        let orphan = try seerReplacing(rig.json, ["scope"], with: .object(["kind": .string("capture"), "id": .string("removed")]))
        let summary = try ["allowed_providers", "locator", "error"].reduce(orphan) { try seerReplacing($0, [$1], with: nil) }
        await rig.reads.replace(with: summary)
        let shown = try await SeerSourceInventory.read(rig.store.client).unused(in: library)
        #expect(shown.map(\.id) == ["source"])
        let changed = try seerReplacing(summary, ["acquisition_status"], with: .object(["phase": .string("ready")]))
        await rig.reads.replace(with: try seerReplacing(changed, ["policy_revision"], with: .string("new format")))
        let current = try await SeerSourceInventory.read(rig.store.client).unused(in: library)
        #expect(current == shown)
    }

    @Test(arguments: [false, true]) @MainActor func discardedOrEditedSourceDraftCannotFinishSending(_ edited: Bool) async throws {
        let rig = try await SourceRig(), store = rig.store
        let target = try await rig.choice(source: nil)
        store.mutationFormPresented = true
        var draft = SeerAssistantAction.addSource(target.scope, .localFile(name: "notes.txt", text: "Original"), label: "File")
        let form = SeerSourceForm(choice: .assistant(target), shows: { draft == $0 })
        await rig.ship.holdNext(.epoch)
        let pending = form.submit(draft, in: store, while: { store.mutationFormPresented })
        let command = try #require(pending)
        await rig.ship.waitUntilHeld(.epoch)
        if edited {
            draft = .addSource(target.scope, .note("Replacement"), label: "Note")
        } else {
            store.mutationFormPresented = false
        }
        await rig.ship.release(.epoch)
        if case .notSent = await command.value {} else { Issue.record("The previous sheet sent its file") }
        #expect(await rig.ship.posts.isEmpty)
        #expect(await rig.ship.receiptQueries.isEmpty)
    }

    @Test @MainActor func checkingAnEarlierSourceDoesNotCompleteANewDraft() async throws {
        for ownsDraft in [false, true] {
            let rig = try await SourceRig(), store = rig.store
            let target = try await rig.choice(source: nil), action = SeerAssistantAction.addSource(target.scope, .note("Earlier"), label: "")
            await rig.ship.drop(.delayed)
            let sent = try #require(rig.submit(action, for: target))
            #expect(await sent.value == .unknown)
            let operation = try #require(store.unknownAssistantOperation)
            await rig.ship.deliverDelayedPost()
            await rig.ship.holdNext(.receipt)
            let result = SeerSourceForm.checkResult(for: ownsDraft ? operation : nil, in: store)
            await rig.ship.waitUntilHeld(.receipt)
            await rig.ship.release(.receipt)
            if ownsDraft {
                let task = try #require(result)
                if case .confirmed = await task.value {} else { Issue.record("The waiting draft did not get its receipt") }
            } else {
                #expect(result == nil, "An earlier request's confirmation would close the new draft")
            }
            #expect(await Array(rig.ship.savedTexts.values) == ["Earlier"])
            #expect(await rig.ship.posts.count == 1)
            #expect(await rig.ship.receiptQueries.map { $0["operation-id"] } == [operation.rawValue, operation.rawValue])
        }
    }
}

private enum InboxSourceParent: String, CaseIterable, Sendable {
    case capture, change

    var scope: SeerSource.Scope { self == .capture ? .capture("draft") : .change("draft") }

    @MainActor func choice(in rig: SourceRig, sources: [SeerSource]) async throws -> SeerInboxChoice {
        let owner = rig.store.our.name, epoch = try await rig.store.client.currentEpoch()
        let ref: JSONValue = .object(["kind": .string(rawValue), "owner": .string(owner), "scope": .string("root"),
                                      "id": .string("draft"), "present": .bool(true), "incarnation": .int(1),
                                      "content_revision": .int(2), "review_revision": .int(1)])
        let row: JSONValue
        switch self {
        case .capture:
            row = .object(["ref": ref, "capture_id": .string("draft"), "title": .string("Practice"), "status": .string("open"),
                           "approved_count": .int(0), "rejected_count": .int(0), "proposal_count": .int(0)])
            try await rig.reads.serveParent(.capture, collection: "captures", row: row, epoch: epoch.rawValue)
            return .captureSources(try SeerCapture(SeerCursor(row)), sources: sources, epoch: epoch, revision: rig.store.contentRevision)
        case .change:
            row = .object(["ref": ref, "change_id": .string("draft"), "target": .string("library"), "status": .string("draft"),
                           "prompt": .string("Edit"), "operations": .array([])])
            try await rig.reads.serveParent(.change, collection: "changes", row: row, epoch: epoch.rawValue)
            return .changeSources(try SeerChange(SeerCursor(row)), sources: sources, epoch: epoch, revision: rig.store.contentRevision)
        }
    }

    @MainActor func source(in rig: SourceRig) async throws -> (JSONValue, SeerSource) {
        let json = try seerReplacing(rig.json, ["scope"], with: .object(["kind": .string(rawValue), "id": .string("draft")]))
        await rig.reads.replace(with: json)
        return try (json, SeerSource(SeerCursor(json)))
    }
}

struct SeerInboxSourceChoiceTests {
    @Test(arguments: InboxSourceParent.allCases) @MainActor private func sharingUsesOnlyTheDisplayedDraftAndPermissions(_ kind: InboxSourceParent) async throws {
        let rig = try await SourceRig(), (json, source) = try await kind.source(in: rig)
        let parent = try await kind.choice(in: rig, sources: [source])
        let choice = SeerPresentedSourceChoice.inbox(parent, SeerInboxSourceSlot(scope: kind.scope, source: source))
        let sharing = SeerAssistantAction.shareSource(source, providers: [.codex])
        await rig.reads.replace(with: try seerReplacing(json, ["allowed_providers"], with: .array([])))
        if let stale = choice.submit(sharing, in: rig.store, while: { true }) {
            if case .notSent = await stale.value {} else { Issue.record("Changed permissions authorized a form") }
        }
        #expect(await rig.ship.posts.isEmpty)
        #expect(await rig.ship.receiptQueries.isEmpty)
        await rig.reads.replace(with: json)
        if let stale = choice.submit(sharing, in: rig.store, while: { true }) {
            if case .notSent = await stale.value {} else { Issue.record("The invalidated source sheet sent a form") }
        }
        #expect(await rig.ship.posts.isEmpty)
        let reopened = try await kind.choice(in: rig, sources: [source])
        let fresh = SeerPresentedSourceChoice.inbox(reopened, SeerInboxSourceSlot(scope: kind.scope, source: source))
        await rig.ship.drop(.delayed)
        let submission = fresh.submit(sharing, in: rig.store, while: { true })
        let sent = try #require(submission)
        #expect(await sent.value == .unknown)
        let posts = await rig.ship.posts
        #expect(posts.map(\.route) == ["set-context-egress"])
        let form = try #require(posts.first?.form)
        #expect(rig.store.unknownInboxOperation?.rawValue == form["operation-id"])
        #expect(rig.store.unknownAssistantOperation == nil)
        #expect(form["scope-kind"] == kind.rawValue && form["scope-id"] == "draft" && form["return"] == "inbox")
        #expect(form["context-id"] == "source" && form["codex"] == "1" && form["claude"] == nil)
        #expect(form["stack"] == nil && form["card"] == nil)
    }

    @Test(arguments: InboxSourceParent.allCases) @MainActor private func draftCannotAddAtAnotherScopeOrImportUndisplayedFile(_ kind: InboxSourceParent) async throws {
        let rig = try await SourceRig()
        let other = kind == .capture ? InboxSourceParent.change.scope : InboxSourceParent.capture.scope
        let note = SeerAssistantAction.NewSource.note("Edited + reviewed")
        for (scope, source) in [(other, note), (kind.scope, .localFile(name: "notes.txt", text: "Not offered here"))] {
            let parent = try await kind.choice(in: rig, sources: [])
            let choice = SeerPresentedSourceChoice.inbox(parent, SeerInboxSourceSlot(scope: scope, source: nil))
            if let wrong = choice.submit(.addSource(scope, source, label: ""), in: rig.store, while: { true }) {
                if case .notSent = await wrong.value {} else { Issue.record("A draft sent an undisplayed source form") }
            }
        }
        #expect(await rig.ship.posts.isEmpty)
        #expect(await rig.ship.receiptQueries.isEmpty)
        let parent = try await kind.choice(in: rig, sources: [])
        let choice = SeerPresentedSourceChoice.inbox(parent, SeerInboxSourceSlot(scope: kind.scope, source: nil))
        let submission = choice.submit(.addSource(kind.scope, note, label: "Lesson"), in: rig.store, while: { true })
        let sent = try #require(submission)
        _ = await sent.value
        let posts = await rig.ship.posts
        #expect(posts.map(\.route) == ["add-context-source"])
        let form = try #require(posts.first?.form)
        #expect(form["scope-kind"] == kind.rawValue && form["scope-id"] == "draft" && form["return"] == "inbox")
        #expect(form["kind"] == "note" && form["label"] == "Lesson" && form["content"] == "Edited + reviewed")
    }
}
