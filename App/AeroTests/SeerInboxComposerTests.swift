import AeroKit
import Foundation
import Testing
@testable import Aero

private actor ComposerPages: ShipAccess {
    let ship: SeerTestShip
    private var pages: [ShipPath: JSONValue] = [:]

    init(_ ship: SeerTestShip) { self.ship = ship }

    func serve(_ query: SeerReadQuery, collection: String, row: JSONValue) throws {
        let path = try ShipPath("/~/scry/seer" + query.path.wire + ".json")
        pages[path] = .object(["status": .string("ok"), "complete": .bool(true), collection: .array([row])])
    }

    func fetchJSON(path: ShipPath) async throws -> JSONValue {
        if let page = pages[path] { return page }
        return try await ship.fetchJSON(path: path)
    }
    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse { try await ship.request(request, route: route) }
    func scry(app: Term, path: ShipPath) async throws -> JSONValue { try await ship.scry(app: app, path: path) }
    func subscribe(app: Term, path: ShipPath, ship owner: Ship?) async throws -> Subscription { try await ship.subscribe(app: app, path: path, ship: owner) }
    func unsubscribe(_ subscription: Subscription) async throws { try await ship.unsubscribe(subscription) }
}

@MainActor private struct ComposerRig {
    let ship: SeerTestShip
    let pages: ComposerPages
    let store: SeerStore
    let model: JSONValue

    init() async throws {
        let library = try seerFixture("stacks-synthetic.json")
        let owner = try SeerCursor(library).field("pubs").field("practice").field("info").field("owner").ship()
        ship = try SeerTestShip(stacks: library)
        pages = ComposerPages(ship)
        store = SeerStore(client: SeerClient(access: pages, our: owner), openWeb: {})
        model = .object(["ref": Self.ref("model", owner: owner), "model_id": .string("one"), "provider": .string("codex"),
                         "role": .string("smol"), "label": .string("First"), "selector": .string("profile-a")])
        try await pages.serve(.init(kind: .model), collection: "models", row: model)
        try #require(await store.refreshLibrary())
    }

    func origin() async throws -> SeerInboxOrigin {
        try await SeerInboxOrigin(epoch: store.client.currentEpoch(), revision: store.contentRevision)
    }

    static func ref(_ kind: String, owner: Ship) -> JSONValue {
        .object(["kind": .string(kind), "id": .string("one"), "scope": .string("root"), "present": .bool(true),
                 "owner": .string(owner.name), "incarnation": .int(1), "content_revision": .int(1), "review_revision": .int(1)])
    }

    func historyRow(change: Bool, name: String) async throws -> SeerInboxHistoryRow {
        if change {
            let row: JSONValue = .object(["ref": Self.ref("change", owner: store.our), "change_id": .string("one"),
                "target": .string("library"), "prompt": .string(name), "status": .string("rejected"), "operations": .array([]),
                "updated_at": .string("~2026.11.23..21.15.00")])
            try await pages.serve(.init(kind: .change, id: "one", detail: true), collection: "changes", row: row)
            return .change(try SeerChange(SeerCursor(row)))
        } else {
            let row: JSONValue = .object(["ref": Self.ref("capture", owner: store.our), "capture_id": .string("one"),
                "title": .string(name), "status": .string("complete"), "approved_count": .int(2), "rejected_count": .int(1),
                "proposal_count": .int(0), "created_at": .string("~2026.11.23..21.15.00")])
            try await pages.serve(.init(kind: .capture, id: "one", detail: true), collection: "captures", row: row)
            return .capture(try SeerCapture(SeerCursor(row)))
        }
    }
}

@MainActor private final class ComposerVisit {
    var id: UUID? = UUID()
    var row: SeerInboxHistoryRow?
    var prompt = "Review these cards"

    func shows(_ chosen: SeerInboxHistoryRow) -> Bool {
        switch row {
        case let .capture(capture): chosen.shown(in: [capture], changes: [])
        case let .change(change): chosen.shown(in: [], changes: [change])
        case nil: false
        }
    }
}

struct SeerInboxComposerTests {
    @Test @MainActor func historyRequiresTheNamedRowAtConfirmationAndAfterPreparation() async throws {
        for change in [false, true] {
            let rig = try await ComposerRig(), visit = ComposerVisit()
            let original = try await rig.historyRow(change: change, name: "Read bearings")
            visit.row = try await rig.historyRow(change: change, name: "Read contours")
            // The desk has the first row, but the list no longer shows it. Neither can stand in for the other.
            _ = try await rig.historyRow(change: change, name: "Read bearings")
            let action = SeerAction.inbox(change ? .deleteChange("one") : .deleteCapture("one"))
            let origin = try await rig.origin()
            let stale = rig.store.submitInbox(action, for: original.choice(from: origin), while: { visit.shows(original) })
            _ = await stale?.value
            #expect(stale == nil)
            #expect(await rig.ship.posts.isEmpty)
            #expect(await rig.ship.receiptQueries.isEmpty)

            visit.row = original
            let live = try await rig.origin()
            await rig.ship.holdNext(.epoch)
            let holding = rig.store.submitInbox(action, for: original.choice(from: live), while: { visit.shows(original) })
            let held = try #require(holding)
            await rig.ship.waitUntilHeld(.epoch)
            let replacement = try await rig.historyRow(change: change, name: "Read contours")
            await rig.ship.release(.epoch)
            if case .notSent = await held.value {} else { Issue.record("Deleted a row under its predecessor’s name") }
            #expect(await rig.ship.posts.isEmpty)
            #expect(await rig.ship.receiptQueries.isEmpty)

            visit.row = replacement
            let fresh = try await rig.origin()
            await rig.ship.drop(.htmlWithoutReceipt)
            let submitting = rig.store.submitInbox(action, for: replacement.choice(from: fresh), while: { visit.shows(replacement) })
            let sent = try #require(submitting)
            _ = await sent.value
            let post = try #require(await rig.ship.posts.first)
            #expect(post.route == (change ? "delete-change" : "delete-capture"))
            #expect(post.form[change ? "change-id" : "capture"] == "one")
            #expect(await rig.ship.receiptQueries.map { $0["operation-id"] } == [post.form["operation-id"]])
        }
    }

    @Test @MainActor func changeCreationRechecksTheShownRegistrationAfterPreparation() async throws {
        let rig = try await ComposerRig(), origin = try await rig.origin()
        let first = try #require(try await rig.store.client.models().first)
        let action = SeerAction.inbox(.requestChange(prompt: "Review these cards", target: "library", model: first.id))
        let form = origin.form(.change, model: first, consent: .init()) { action }
        await rig.ship.holdNext(.epoch)
        let holding = form.submit(action, in: rig.store, while: { true })
        let held = try #require(holding)
        await rig.ship.waitUntilHeld(.epoch)
        let replacement = try seerReplacing(rig.model, ["ref", "incarnation"], with: .int(2))
        try await rig.pages.serve(.init(kind: .model), collection: "models", row: replacement)
        await rig.ship.release(.epoch)
        if case .notSent = await held.value {} else { Issue.record("Created a change using a replacement registration") }
        #expect(await rig.ship.posts.isEmpty)
        #expect(await rig.ship.receiptQueries.isEmpty)

        let next = try #require(try await rig.store.client.models().first)
        #expect(first.optionLabel == next.optionLabel && first.id == next.id)
        let fresh = try await rig.origin().form(.change, model: next, consent: .init()) { action }
        await rig.ship.drop(.htmlWithoutReceipt)
        let submitting = fresh.submit(action, in: rig.store, while: { true })
        let sent = try #require(submitting)
        _ = await sent.value
        let post = try #require(await rig.ship.posts.first)
        #expect(post.route == "request-change" && post.form["model"] == "one" && post.form["prompt"] == "Review these cards")
        #expect(await rig.ship.receiptQueries.map { $0["operation-id"] } == [post.form["operation-id"]])
    }

    @Test @MainActor func aCatalogReloadCannotChooseAnotherRecipientForAnExistingPrompt() async throws {
        let rig = try await ComposerRig(), origin = try await rig.origin()
        let rows = try await rig.store.client.models(), action = SeerAction.inbox(.requestChange(prompt: "Keep this prompt", target: "desk", model: "one"))
        var selection = SeerInboxModelSelection()
        selection.read(rows, hasPrompt: false)
        let registered = try seerReplacing(rig.model, ["selector"], with: .string("profile-b"))
        try await rig.pages.serve(.init(kind: .model), collection: "models", row: registered)
        let current = try await rig.store.client.models()
        selection.read(current, hasPrompt: true)
        selection.choose(current.first, hasPrompt: true)
        func submit() -> Task<SeerMutationOutcome, Never>? {
            guard let chosen = selection.selected else { return nil }
            return origin.form(.change, model: chosen, consent: .init()) { action }.submit(action, in: rig.store, while: { true })
        }
        let rebound = submit()
        _ = await rebound?.value
        #expect(rebound == nil)
        selection.read(rows, hasPrompt: true)
        #expect(selection.selected == nil)
        #expect(await rig.ship.posts.isEmpty)
        #expect(await rig.ship.receiptQueries.isEmpty)
        selection.choose(current.first, hasPrompt: false)
        await rig.ship.drop(.htmlWithoutReceipt)
        let fresh = try #require(submit())
        _ = await fresh.value
        #expect(await rig.ship.posts.map { $0.form["prompt"] } == ["Keep this prompt"])
    }

    @Test @MainActor func changedDraftFieldsCannotAuthorizeTheDisplayedButton() async throws {
        for kind in [SeerInboxCreation.capture, .change] {
            let rig = try await ComposerRig(), visit = ComposerVisit(), origin = try await rig.origin()
            let model = try #require(try await rig.store.client.models().first)
            func action() -> SeerAction {
                switch kind {
                case .capture: .inbox(.beginCapture(title: visit.prompt, goal: "Read a chart", source: ""))
                case .change: .inbox(.requestChange(prompt: visit.prompt, target: "library", model: model.id))
                }
            }
            let shown = action(), form = origin.form(kind, model: model, consent: .init()) { action() }
            visit.prompt = "A different draft"
            let obsolete = form.submit(shown, in: rig.store, while: { true })
            _ = await obsolete?.value
            #expect(obsolete == nil)
            #expect(await rig.ship.posts.isEmpty)
            visit.prompt = "Review these cards"
            await rig.ship.holdNext(.epoch)
            let holding = form.submit(shown, in: rig.store, while: { true })
            let held = try #require(holding)
            await rig.ship.waitUntilHeld(.epoch)
            visit.prompt = "A different draft"
            await rig.ship.release(.epoch)
            if case .notSent = await held.value {} else { Issue.record("Sent fields the sheet no longer showed") }
            #expect(await rig.ship.posts.isEmpty)
            #expect(await rig.ship.receiptQueries.isEmpty)
        }
    }

    @Test @MainActor func creationDoesNotRepeatAfterRefusalOrAnOriginalReceiptCheck() async throws {
        for kind in [SeerInboxCreation.capture, .change] {
            for recovery in [false, true] {
                let rig = try await ComposerRig(), model = try #require(try await rig.store.client.models().first)
                let consent = SeerInboxCreationConsent()
                let action: SeerAction = switch kind {
                case .capture: .inbox(.beginCapture(title: "Map", goal: "Read charts", source: ""))
                case .change: .inbox(.requestChange(prompt: "Explain bearings", target: "desk", model: model.id))
                }
                let origin = try await rig.origin(), form = origin.form(kind, model: model, consent: consent) { action }
                await rig.ship.refuse(kind.rawValue, status: "invalid", reason: "action-trapped")
                if recovery { await rig.ship.nextReceipt(.wrongOperation) }
                let sending = form.submit(action, in: rig.store, while: { true })
                let task = try #require(sending)
                if recovery {
                    #expect(await task.value == .unknown)
                    let own = try #require(rig.store.unknownInboxOperation)
                    let checked = try #require(SeerInboxForm.checkResult(for: own, in: rig.store))
                    if case .refused = await checked.value {} else { Issue.record("The original refusal was lost") }
                } else if case .refused = await task.value {} else { Issue.record("The receipt did not refuse the creation") }
                let refreshed = try await rig.origin().form(kind, model: model, consent: consent) { action }
                let duplicate = refreshed.submit(action, in: rig.store, while: { true })
                _ = await duplicate?.value
                #expect(duplicate == nil)
                let posts = await rig.ship.posts, post = try #require(posts.first)
                #expect(posts.map(\.route) == [kind.rawValue])
                let lookups = await rig.ship.receiptQueries
                #expect(lookups.count == (recovery ? 2 : 1))
                #expect(lookups.allSatisfy { $0["operation-id"] == post.form["operation-id"] && $0["idempotency-epoch"] == post.form["idempotency-epoch"] })
                let fresh = try await rig.origin().form(kind, model: model, consent: .init()) { action }
                let restarting = fresh.submit(action, in: rig.store, while: { true })
                let restart = try #require(restarting)
                _ = await restart.value
                #expect(await rig.ship.posts.count == 2)
                #expect(await rig.ship.posts.last?.form["operation-id"] != post.form["operation-id"])
            }
        }
    }

    @Test @MainActor func creationThatNeverLeftCanBeSentAgainFromTheSameSheet() async throws {
        let rig = try await ComposerRig(), consent = SeerInboxCreationConsent()
        let action = SeerAction.inbox(.beginCapture(title: "Map", goal: "Read charts", source: ""))
        let form = try await rig.origin().form(.capture, model: nil, consent: consent) { action }
        await rig.ship.failNext(.epoch)
        let sending = form.submit(action, in: rig.store, while: { true })
        let unsent = try #require(sending)
        guard case .notSent = await unsent.value else {
            Issue.record("A form whose preparation failed was dispatched")
            return
        }
        #expect(await rig.ship.posts.isEmpty)
        #expect(!consent.consumed)
        let again = form.submit(action, in: rig.store, while: { true })
        let sent = try #require(again)
        _ = await sent.value
        #expect(await rig.ship.posts.map(\.route) == ["begin-capture"])
        #expect(consent.consumed)
    }

    @Test @MainActor func aLateCreationReceiptNavigatesOnlyItsOwnOpenSheet() async throws {
        for kind in [SeerInboxCreation.capture, .change] {
            let rig = try await ComposerRig(), visit = ComposerVisit(), original = try #require(visit.id)
            let model = try #require(try await rig.store.client.models().first)
            let action: SeerAction = switch kind {
            case .capture: .inbox(.beginCapture(title: "Map", goal: "Read charts", source: ""))
            case .change: .inbox(.requestChange(prompt: "Explain bearings", target: "library", model: model.id))
            }
            let form = try await rig.origin().form(kind, model: model, consent: .init()) { action }
            await rig.ship.holdNext(.receipt)
            let sending = form.submit(action, in: rig.store, while: { original == visit.id })
            let task = try #require(sending)
            await rig.ship.waitUntilHeld(.receipt)
            let post = try #require(await rig.ship.posts.first)
            visit.id = nil
            await rig.ship.nextReceipt(.fields(["action": kind.rawValue, "status": "ok", "reason": "ok", "effect": "none"]))
            await rig.ship.release(.receipt)
            guard case let .confirmed(receipt, _) = await task.value else { Issue.record("Valid receipt did not confirm the creation"); return }
            #expect(receipt.operation == post.form["operation-id"] && receipt.epoch == post.form["idempotency-epoch"])
            #expect(kind.route(for: receipt, from: original, presented: visit.id) == nil)
            visit.id = UUID()
            #expect(kind.route(for: receipt, from: original, presented: visit.id) == nil)
            #expect(kind.route(for: receipt, from: original, presented: original) == kind.route(for: receipt))
            #expect(kind.route(for: receipt) != nil)
            #expect(await rig.ship.receiptQueries.count == 1)
            #expect(await rig.ship.posts == [post])
        }
    }
}

extension SeerInboxComposerTests {
    @Test @MainActor func anUnversionedModelCannotReceiveAChangeDraft() async throws {
        let rig = try await ComposerRig()
        let unversioned = try seerReplacing(rig.model, ["ref"], with: nil)
        try await rig.pages.serve(.init(kind: .model), collection: "models", row: unversioned)
        let model = try #require(try await rig.store.client.models().first)
        let action = SeerAction.inbox(.requestChange(prompt: "Check bearings", target: "library", model: model.id))
        let form = try await rig.origin().form(.change, model: model, consent: .init()) { action }
        let sending = form.submit(action, in: rig.store, while: { true })
        let task = try #require(sending)
        if case .notSent = await task.value {} else { Issue.record("An unversioned assistant received the draft") }
        #expect(await rig.ship.posts.isEmpty)
        #expect(await rig.ship.receiptQueries.isEmpty)
    }

    @Test @MainActor func recoveryInAnotherComposerReturnsNoNavigationTask() async throws {
        let rig = try await ComposerRig()
        let action = SeerAction.inbox(.beginCapture(title: "Map", goal: "Read charts", source: ""))
        let form = try await rig.origin().form(.capture, consent: .init()) { action }
        await rig.ship.nextReceipt(.wrongOperation)
        let sending = form.submit(action, in: rig.store, while: { true })
        let task = try #require(sending)
        #expect(await task.value == .unknown)
        let original = try #require(await rig.ship.posts.first)
        let other = SeerOperationID()
        #expect(other != rig.store.unknownInboxOperation)
        await rig.ship.holdNext(.receipt)
        let foreign = SeerInboxForm.checkResult(for: other, in: rig.store)
        await rig.ship.waitUntilHeld(.receipt)
        await rig.ship.nextReceipt(.fields(["action": "begin-capture", "status": "ok", "reason": "ok", "effect": "none"]))
        await rig.ship.release(.receipt)
        _ = await foreign?.value
        #expect(foreign == nil)
        #expect(await rig.ship.posts == [original])
        #expect(await rig.ship.receiptQueries.map { $0["operation-id"] } ==
                [original.form["operation-id"], original.form["operation-id"]])
    }
}
