import AeroKit
import Foundation
import Testing
@testable import Aero

private actor InboxDetailPages: ShipAccess {
    let ship: SeerTestShip
    let profiles: QuestionReads
    let owner: Ship
    var captures: JSONValue, changes: JSONValue, proposals: JSONValue, preview: JSONValue, source: JSONValue
    private var retireOnChange: String?

    init(ship: SeerTestShip, profiles: QuestionReads, owner: Ship) {
        self.ship = ship
        self.profiles = profiles
        self.owner = owner
        func ref(_ kind: String, _ id: String, scope: String = "root") -> JSONValue {
            .object(["owner": .string(owner.name), "kind": .string(kind), "scope": .string(scope), "id": .string(id),
                     "present": .bool(true), "incarnation": .int(1), "content_revision": .int(1), "review_revision": .int(1)])
        }
        captures = .object(["capture_id": .string("draft"), "ref": ref("capture", "draft"), "title": .string("Study"), "goal": .string("Learn"),
                            "status": .string("open"), "approved_count": .int(0), "rejected_count": .int(0), "proposal_count": .int(1)])
        let face: [String: JSONValue] = ["title": .string("Study"), "front": .string("What?"), "back": .string("This.")]
        proposals = .object(JSONObject(face.merging(["ref": ref("proposal", "one", scope: "draft"), "proposal_id": .string("one"), "stack_id": .string("practice"),
                                                    "card_id": .string("suggested")]) { _, new in new }))
        let op = face.merging(["kind": .string("create-card"), "stack_id": .string("practice"), "card_id": .string("suggested"),
                               "original_title": .string(""), "original_front": .string(""), "original_back": .string("")]) { _, new in new }
        changes = .object(["change_id": .string("request"), "ref": ref("change", "request"), "target": .string("library"), "prompt": .string("Create a card"),
                           "status": .string("ready"), "plan_digest": .string("0x1"), "operations": .array([.object(JSONObject(op))]),
                           "model_id": .string("mini"), "model_role": .string("smol"), "model_selector": .string("mini"), "model": .string("mini"),
                           "provider": .string("codex"), "model_label": .string("Mini"), "work": .null])
        preview = .object(["schema_version": .int(3), "status": .string("ok"), "validation_status": .string("ok"), "reason": .string("ok"),
                           "digest": .string("0x1"), "detail_ref": .string("0x1"), "complete": .bool(true), "affected_count": .int(2), "diff_count": .int(1),
                           "omitted_affected": .int(0), "omitted_diffs": .int(0), "automatic_grades": .int(0), "learning_state": .string("preserved-for-surviving-cards"),
                           "affected": .array([ref("stack", "practice"), ref("card", "suggested", scope: "practice")]),
                           "diffs": .array([.object(["operation": .string("create-card"), "stack_id": .string("practice"), "card_id": .string("suggested"), "before": .null,
                                                    "after": .object(JSONObject(face)), "review_effect": .string("queued"), "learning_state": .string("preserved")])])])
        source = .object(["context_id": .string("source"), "ref": ref("context", "source"), "scope": .object(["kind": .string("change"), "id": .string("request")]),
                          "kind": .string("note"), "label": .string("Reading"), "locator": .string(""), "error": .string(""), "active": .bool(true), "status": .string("ready"),
                          "acquisition_status": .string("ready"), "allowed_providers": .array([.string("codex")]), "snapshot_ref": .string("0x1"),
                          "generation": .int(1), "policy_revision": .int(1), "attempt": .int(1), "created_at": .string("~2026.11.23"), "updated_at": .string("~2026.11.23")])
    }

    enum Entity { case capture, change, proposal, plan, attachment }
    func set(_ entity: Entity, _ field: [String], _ value: JSONValue) throws {
        switch entity {
        case .capture: captures = try seerReplacing(captures, field, with: value)
        case .change: changes = try seerReplacing(changes, field, with: value)
        case .proposal: proposals = try seerReplacing(proposals, field, with: value)
        case .plan: preview = try seerReplacing(preview, field, with: value)
        case .attachment: source = try seerReplacing(source, field, with: value)
        }
    }

    func retireDuringNextChangeRead() { retireOnChange = "~2026.12.1" }

    func fetchJSON(path: ShipPath) async throws -> JSONValue {
        func matches(_ query: SeerReadQuery) throws -> Bool { path.wire == (try "/~/scry/seer" + query.path.wire + ".json") }
        let rows: [JSONValue], key: String
        if try matches(.init(kind: .capture, id: "draft", detail: true)) { key = "captures"; rows = [captures] }
        else if try matches(.init(kind: .change, id: "request", detail: true)) {
            if let epoch = retireOnChange { retireOnChange = nil; await ship.retire(to: epoch) }
            key = "changes"; rows = [changes]
        } else if try matches(.init(kind: .proposal, stack: "draft", detail: true)) {
            key = "proposals"; rows = (try SeerCursor(captures).field("proposal_count").count()) == 0 ? [] : [proposals]
        } else if try matches(.init(kind: .context, detail: true, scope: .change("request"))) { key = "contexts"; rows = [source] }
        else if try matches(.init(kind: .context, detail: true, scope: .capture("draft"))) {
            key = "contexts"; rows = [try seerReplacing(source, ["scope"], with: .object(["kind": .string("capture"), "id": .string("draft")]))]
        } else { return try await profiles.fetchJSON(path: path) }
        return .object(["status": .string("ok"), "complete": .bool(true), "idempotency_epoch": .string(await ship.epoch), key: .array(rows)])
    }

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse {
        if request == .get, ["/~/scry/seer/preview-change/request/262.144.json", "/~/scry/seer/preview-proposal/draft/one/262.144.json"].contains(route.target) {
            return ShipResponse(status: 200, contentType: "application/json", body: preview.utf8())
        }
        return try await profiles.request(request, route: route)
    }
    func scry(app: Term, path: ShipPath) async throws -> JSONValue { try await ship.scry(app: app, path: path) }
    func subscribe(app: Term, path: ShipPath, ship owner: Ship?) async throws -> Subscription { try await ship.subscribe(app: app, path: path, ship: owner) }
    func unsubscribe(_ subscription: Subscription) async throws { try await ship.unsubscribe(subscription) }
}

@MainActor private struct InboxDetailRig {
    let store: SeerStore, pages: InboxDetailPages, ship: SeerTestShip
    init() async throws {
        let library = try seerFixture("stacks-synthetic.json"), owner = try SeerCursor(library).field("pubs").field("practice").field("info").field("owner").ship()
        ship = try SeerTestShip(stacks: library)
        let card = try CardKey(owner: owner, stack: StackName("practice"), item: ItemName("reviewed"))
        pages = InboxDetailPages(ship: ship, profiles: QuestionReads(ship, card: card, our: owner), owner: owner)
        store = SeerStore(client: SeerClient(access: pages, our: owner), openWeb: {})
        try #require(await store.refreshLibrary())
    }
    func stamp() async throws -> SeerInboxStamp { try await SeerInboxStamp(epoch: store.client.currentEpoch(), revision: store.contentRevision) }
    func capture() async throws -> CaptureDetail { try #require(try await CaptureDetail.read(store.client, id: "draft", stamp: stamp())) }
    func change() async throws -> ChangeDetail { try #require(try await ChangeDetail.read(store.client, id: "request", stamp: stamp())) }

    func send(_ action: SeerInboxAction, _ choice: SeerInboxChoice) async throws {
        await ship.drop(.htmlWithoutReceipt)
        let sending = store.submitInbox(.inbox(action), for: choice, while: { true })
        let task = try #require(sending)
        _ = await task.value
        let posts = await ship.posts
        let expected: (String, [String: String]) = switch action {
        case .discardCapture: ("discard-capture", ["capture": "draft"])
        case .rejectProposal: ("reject-proposal", ["capture": "draft", "proposal": "one", "reason": "Duplicate"])
        case .approveProposal: ("approve-proposal", ["capture": "draft", "proposal": "one", "digest": "0x1"])
        case .applyChange: ("apply-change", ["change-id": "request", "digest": "0x1"])
        case .rejectChange: ("reject-change", ["change-id": "request"])
        case .cancelChange: ("cancel-work", ["work-kind": "change", "work-owner": store.our.name, "work-scope": "root", "work-id": "request", "return": "inbox"])
        case .startChange: ("start-change", ["change-id": "request"])
        case .retryChange: ("retry-change", ["change-id": "request"])
        case .prepareCapture: ("prepare-capture", ["capture": "draft", "model": "mini", "context-source": "1", "max-bytes": "8192", "excerpt-bytes": "1024"])
        default: throw SeerDecodeError(path: "test", reason: "unexpected command")
        }
        #expect(posts.map(\.route) == [expected.0])
        let fields = try #require(posts.first?.form)
        #expect(fields.filter { $0.key != "operation-id" && $0.key != "idempotency-epoch" } == expected.1)
    }

    func stale(_ action: SeerInboxAction, _ choice: SeerInboxChoice, replace: () async throws -> Void) async throws {
        await ship.refuse(action.route, status: "blocked", reason: "stale-subject")
        await ship.holdNext(.epoch)
        let sending = store.submitInbox(.inbox(action), for: choice, while: { true })
        let task = try #require(sending)
        await ship.waitUntilHeld(.epoch)
        do { try await replace() } catch { await ship.release(.epoch); throw error }
        await ship.release(.epoch)
        if case .notSent = await task.value {} else { Issue.record("The replaced observation authorized a form") }
        #expect(await ship.posts.isEmpty)
        #expect(await ship.receiptQueries.isEmpty)
    }
}

@Test @MainActor func seerInboxDetailRejectsMisfiledIdentityBeforeShowingControls() async throws {
    let rig = try await InboxDetailRig()
    try await rig.pages.set(.change, ["ref", "id"], .string("other"))
    await #expect(throws: SeerDecodeError.self) { try await ChangeDetail.read(rig.store.client, id: "request", stamp: rig.stamp()) }
    try await rig.pages.set(.capture, ["ref", "scope"], .string("elsewhere"))
    await #expect(throws: SeerDecodeError.self) { try await CaptureDetail.read(rig.store.client, id: "draft", stamp: rig.stamp()) }
    try await rig.pages.set(.capture, ["ref", "scope"], .string("root"))
    try await rig.pages.set(.proposal, ["ref", "present"], .bool(false))
    await #expect(throws: SeerDecodeError.self) { try await CaptureDetail.read(rig.store.client, id: "draft", stamp: rig.stamp()) }
    #expect(await rig.ship.posts.isEmpty)
    try await rig.pages.set(.proposal, ["ref", "present"], .bool(true))
    let page = try await rig.capture()
    try await rig.send(.discardCapture("draft"), .discard(page.capture, suggestions: page.suggestions, stamp: page.stamp))
}

@Test @MainActor func seerInboxResolvesProposalsInPlaceOnlyForUnambiguousDecisionsOnTheSameDraft() async throws {
    let rig = try await InboxDetailRig()
    let page = try await rig.capture()
    let first = try #require(page.suggestions.first)
    let secondJSON = try seerReplacing(first.proposal.projection, ["proposal_id"], with: .string("two"))
    let second = try CaptureDetail.Suggestion(proposal: SeerProposal(SeerCursor(secondJSON)), preview: first.preview)
    func draft(_ suggestions: [CaptureDetail.Suggestion], approved: Int, rejected: Int, incarnation: Int = 1) throws -> CaptureDetail {
        var json = try seerReplacing(page.capture.projection, ["proposal_count"], with: .int(Int64(suggestions.count)))
        json = try seerReplacing(json, ["approved_count"], with: .int(Int64(approved)))
        json = try seerReplacing(json, ["rejected_count"], with: .int(Int64(rejected)))
        json = try seerReplacing(json, ["ref", "incarnation"], with: .int(Int64(incarnation)))
        return try CaptureDetail(capture: SeerCapture(SeerCursor(json)), suggestions: suggestions, sources: [], models: [],
                                 accounts: nil, stamp: page.stamp)
    }
    let open = try draft([first, second], approved: 0, rejected: 0)
    let partial = try draft([first], approved: 1, rejected: 0)
    let added = partial.resolutions(since: open, keeping: [])
    #expect(added.map(\.id) == ["two"])
    #expect(partial.rows(keeping: added).map(\.id) == ["one", "two"])
    let complete = try draft([], approved: 1, rejected: 1)
    let results = complete.resolutions(since: partial, keeping: added)
    #expect(results.map(\.message) == ["Rejected “Study”", "Added “Study”"])
    #expect(complete.resolutions(since: open, keeping: []).isEmpty)
    let replacement = try draft([], approved: 1, rejected: 1, incarnation: 2)
    #expect(replacement.resolutions(since: partial, keeping: added).isEmpty)
}

@Test @MainActor func seerInboxSuggestionRefusalAndDiscardBindHeadingAndIncarnation() async throws {
    for discard in [false, true] {
        let rig = try await InboxDetailRig()
        let original = try await rig.capture()
        func choice(_ page: CaptureDetail) throws -> SeerInboxChoice {
            if discard { return .discard(page.capture, suggestions: page.suggestions, stamp: page.stamp) }
            return try .proposal(#require(page.suggestions.first), in: page.capture, approving: false, stamp: page.stamp)
        }
        let action: SeerInboxAction = discard ? .discardCapture("draft") : .rejectProposal(capture: "draft", proposal: "one", reason: "Duplicate")
        try await rig.stale(action, choice(original)) { try await rig.pages.set(.capture, ["title"], .string("Another heading")) }
        let renamed = try await rig.capture()
        try await rig.stale(action, choice(renamed)) { try await rig.pages.set(.proposal, ["ref", "incarnation"], .int(2)) }
        let fresh = try await rig.capture()
        try await rig.send(action, choice(fresh))
    }
}

@Test @MainActor func seerInboxApprovalsRecheckTheCompleteReviewedEffectsAfterPrepare() async throws {
    for proposal in [true, false] {
        let rig = try await InboxDetailRig()
        let action: SeerInboxAction = proposal ? .approveProposal(capture: "draft", proposal: "one", digest: "0x1") : .applyChange("request", digest: "0x1")
        func choice() async throws -> SeerInboxChoice {
            if !proposal { return try await rig.change().choice(for: action) }
            let page = try await rig.capture()
            return try .proposal(#require(page.suggestions.first), in: page.capture, approving: true, stamp: page.stamp)
        }
        try await rig.stale(action, choice()) { try await rig.pages.set(.plan, ["diffs", "0", "after", "back"], .string("Different effect")) }
        try await rig.pages.set(.plan, ["diffs", "0", "after", "back"], .string("This."))
        try await rig.send(action, choice())
    }
}

@Test @MainActor func seerInboxCancelBindsTheWorkAttemptAndCurrentHistory() async throws {
    let rig = try await InboxDetailRig()
    try await rig.pages.set(.change, ["status"], .string("working"))
    try await rig.pages.set(.change, ["work"], .object(["attempt": .int(1), "execution": .string("running"), "effect": .string("none"), "checkpoint": .string("prepare")]))
    let old = try await rig.change(), action = SeerInboxAction.cancelChange("request", operator: rig.store.our)
    try await rig.stale(action, old.choice(for: action)) { try await rig.pages.set(.change, ["work", "checkpoint"], .string("dispatch")) }
    let updated = try await rig.change()
    try await rig.stale(action, updated.choice(for: action)) { await rig.pages.retireDuringNextChangeRead() }
    let fresh = try await rig.change()
    try await rig.send(action, fresh.choice(for: action))
}

@Test @MainActor func seerInboxPacketAndPaidRequestRecheckModelAccountAndSource() async throws {
    for kind in ["prepare", "start", "retry"] {
        let rig = try await InboxDetailRig()
        try await rig.pages.set(.capture, ["proposal_count"], .int(0))
        try await rig.pages.set(.change, ["status"], .string(kind == "start" ? "draft" : "failed"))
        let action: SeerInboxAction = switch kind {
        case "prepare": .prepareCapture("draft", model: "mini", sources: ["source"], maxBytes: 8192, excerptBytes: 1024)
        case "start": .startChange("request")
        default: .retryChange("request")
        }
        func choice() async throws -> SeerInboxChoice {
            if kind != "prepare" { return try await rig.change().choice(for: action) }
            let page = try await rig.capture(), model = try #require(page.models.first), accounts = try #require(page.accounts)
            return .prepare(page.capture, inputs: .init(model: model, account: accounts[model.provider], sources: page.sources), selection: action, stamp: page.stamp)
        }
        try await rig.stale(action, choice()) { await rig.pages.profiles.change(.model) }
        try await rig.stale(action, choice()) { await rig.pages.profiles.change(.account) }
        try await rig.stale(action, choice()) { try await rig.pages.set(.attachment, ["policy_revision"], .int(2)) }
        try await rig.send(action, choice())
    }
}

@Test @MainActor func seerInboxReturnedPlanCannotReusePreviousConfirmation() async throws {
    let rig = try await InboxDetailRig(), shown = SeerInboxDetailRead<ChangeDetail>()
    let original = try await rig.change(), action = SeerInboxAction.rejectChange("request")
    shown.publish(original, revision: original.stamp.revision)
    let same = try await rig.change()
    shown.publish(same, revision: same.stamp.revision)
    try #require(shown.shows(original.stamp), "An unchanged poll did not replace the displayed decision")
    await rig.ship.holdNext(.epoch)
    let submitting = rig.store.submitInbox(.inbox(action), for: original.choice(for: action), while: { shown.shows(original.stamp) })
    let request = try #require(submitting)
    await rig.ship.waitUntilHeld(.epoch)
    try await rig.pages.set(.plan, ["diffs", "0", "after", "back"], .string("Revised"))
    let changed = try await rig.change()
    shown.publish(changed, revision: changed.stamp.revision)
    try await rig.pages.set(.plan, ["diffs", "0", "after", "back"], .string("This."))
    let returned = try await rig.change()
    shown.publish(returned, revision: returned.stamp.revision)
    await rig.ship.release(.epoch)
    _ = await request.value
    #expect(await rig.ship.posts.isEmpty)
    let fresh = try await rig.change()
    try await rig.send(action, fresh.choice(for: action))
}

@Test @MainActor func seerInboxRefusedPaidAttemptCannotSubmitAgainFromSameDetail() async throws {
    let rig = try await InboxDetailRig(), request = SeerInboxPaidRequest()
    try await rig.pages.set(.change, ["status"], .string("draft"))
    await rig.ship.refuse("start-change", status: "blocked", reason: "change-not-draft")
    let page = try await rig.change()
    let sending = request.send(page, in: rig.store, while: { true })
    let first = try #require(sending)
    if case .refused = await first.value {} else { Issue.record("Expected a bound refusal") }
    let reloaded = try await rig.change()
    let repeated = request.send(reloaded, in: rig.store, while: { true })
    _ = await repeated?.value
    #expect(repeated == nil)
    let posts = await rig.ship.posts
    #expect(posts.map(\.route) == ["start-change"] && posts.first?.form["change-id"] == "request")
}
