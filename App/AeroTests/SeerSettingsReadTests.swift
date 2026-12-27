import AeroKit
import Foundation
import Testing
@testable import Aero

private func da(_ unix: UInt64) -> SeerNoun {
    let high = unix + 0x8000_000C_CE9E_0D80
    return .atom([UInt8](repeating: 0, count: 8) + (0..<8).map { UInt8(high >> (8 * UInt64($0)) & 0xFF) })
}

private func login(_ id: String, _ provider: String, _ status: String, url: String = "", message: String = "", deadline: SeerNoun? = nil) -> SeerNoun {
    .tuple([
        .cord(id), .cord(provider), .cord(status), .cord(url), .null, .null, .cord(message), .null, .null, .null,
        .number(5), .null, .unit(deadline), .number(2), da(1_795_467_600), da(1_795_467_600),
    ])
}

@Test func loginsDecodeFromTheJamEyreServesForTheNounScry() throws {
    let codex = login("login-codex", "codex", "challenge", url: "https://example.invalid/device", deadline: da(1_795_468_500))
    let claude = login("login-claude", "claude", "failed", message: "denied")
    let map = SeerNoun.cell(.cell(.cord("login-codex"), codex), .cell(.null, .cell(.cell(.cord("login-claude"), claude), .cell(.null, .null))))
    let logins = try SeerLogin.all(SeerNoun.cue(map.jam()))
    let device = try #require(logins.first { $0.provider == .codex })
    #expect(device.status == .challenge)
    #expect(device.userCode.isEmpty)
    #expect(device.authURL == "https://example.invalid/device")
    #expect(device.deadline == Date(timeIntervalSince1970: 1_795_468_500))
    #expect(device.attempt == 2)
    #expect(device.inFlight)
    let failed = try #require(logins.first { $0.provider == .claude })
    #expect(!failed.inFlight)
    #expect(failed.failure == "Claude Code rejected this sign-in. Start again and approve access when asked.")
}

@Test func accountsComeFromTheOrientationRead() throws {
    let context = try JSONValue.parse(Data("""
    {"status":"ok","idempotency_epoch":"~2026.11.23..21.00.00","providers":[
      {"provider":"codex","signed_in":true,"method":"oauth","account":"reader@example.com","expires_at":"~2026.12.23..21.00.00","renewing":false,"renewal_error":"","renewal_terminal":false},
      {"provider":"claude","signed_in":false,"method":null,"account":null,"expires_at":null,"renewing":null,"renewal_error":null,"renewal_terminal":null}
    ]}
    """.utf8))
    let accounts = try SeerAccount.all(context)
    #expect(accounts[.claude] == nil)
    let codex = try #require(accounts[.codex])
    #expect(codex.methodTitle == "ChatGPT/Codex sign-in")
    #expect(codex.account == "reader@example.com")
    #expect(codex.expires.map(SeerTime.display) == "23 Dec 2026, 21:00 UTC")
}

@Test func seerAssistantPrefersTheExactCodexAstraProfile() throws {
    func profile(_ id: String, _ slug: String, provider: String = "codex", role: String = "default") throws -> SeerModel {
        try SeerModel(SeerCursor(.object([
            "model_id": .string(id), "provider": .string(provider), "role": .string(role),
            "label": .string("GPT-6.3-Astra"), "model": .string(slug),
        ])))
    }

    let mini = try profile("mini", "gpt-5-mini", role: "smol")
    let older = try profile("codex-gpt-6-3-astra", "gpt-6.2-astra")
    let other = try profile("other", "gpt-6.3-astra", provider: "claude")
    let preview = try profile("preview", "gpt-6.3-astra-preview")
    let astra = try profile("ship-astra", "gpt-6.3-astra")
    let alternatives = [other, older, preview, mini]
    let fallback = SeerModel.ordered(alternatives, codexSignedIn: true)
    #expect(fallback.first == mini)
    let profiles = SeerModel.ordered(alternatives + [astra], codexSignedIn: true)
    #expect(SeerModel.ordered(profiles, codexSignedIn: false).first == mini)
    #expect(profiles == [astra] + fallback)
    var selection = SeerInboxModelSelection()
    selection.read(profiles, hasPrompt: false)
    #expect(selection.selected == astra)
    selection.choose(older, hasPrompt: false)
    selection.read(profiles, hasPrompt: true)
    #expect(selection.selected == older)
    selection.read([astra], hasPrompt: true)
    #expect(selection.selected == nil && selection.replaced)
}

@Test func modelsSortByRoleThenByIdAsTheShipComparesAtoms() throws {
    func model(_ id: String, _ role: String) throws -> SeerModel {
        try SeerModel(SeerCursor(JSONValue.parse(Data(#"{"model_id":"\#(id)","provider":"codex","role":"\#(role)","label":"\#(id)"}"#.utf8))))
    }
    let ordered = SeerModel.ordered([try model("gpt-5", "default"), try model("opus", "default"), try model("mini", "smol"), try model("deep", "slow")], codexSignedIn: true)
    #expect(ordered.map(\.id) == ["mini", "opus", "gpt-5", "deep"])
    #expect(ordered[0].optionLabel == "Fast · mini · Codex")
}


@Test func loginReadRejectsPrivateFieldsAndUnrepresentableAttempts() throws {
    let request = login("login-codex", "codex", "pending")
    for (index, value) in [(5, SeerNoun.number(1)), (7, .number(1)), (8, .number(1)), (9, .number(1)), (13, .number(UInt64.max))] {
        var fields = try request.fields(16)
        fields[index] = value
        let entry = SeerNoun.cell(.cord("login-codex"), .tuple(fields))
        #expect(throws: SeerNoun.ShapeError.self) { try SeerLogin.all(.cell(entry, .cell(.null, .null))) }
    }
}

@Test func accountsRejectMalformedOrientationInsteadOfReportingSignedOut() {
    for json: JSONValue in [.object(["status": .string("ok")]), .object(["status": .string("invalid-query"), "providers": .array([])])] {
        #expect(throws: SeerDecodeError.self) { try SeerAccount.all(json) }
    }
}

private actor PageAccess: ShipAccess {
    let pages: [ShipPath: JSONValue]
    init(_ pages: [ShipPath: JSONValue]) { self.pages = pages }

    func fetchJSON(path: ShipPath) async throws -> JSONValue {
        guard let page = pages[path] else { throw AeroError.closed }
        return page
    }
    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse { throw AeroError.closed }
    func scry(app: Term, path: ShipPath) async throws -> JSONValue { throw AeroError.closed }
    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription { throw AeroError.closed }
    func unsubscribe(_ subscription: Subscription) async throws { throw AeroError.closed }
}

private func modelPage(_ id: String, next: String?) -> JSONValue {
    .object(["models": .array([.object(["model_id": .string(id), "role": .string("default"), "provider": .string("codex"), "label": .string(id)])]),
             "status": .string("ok"), "complete": .bool(next == nil), "next_cursor": next.map(JSONValue.string) ?? .null])
}

private func modelPath(_ cursor: String?) throws -> ShipPath {
    let query = SeerReadQuery(kind: .model, cursor: cursor)
    return try ShipPath("/~/scry/seer\(query.path.wire).json")
}

@Test func modelReadFollowsScopedPagesAndSortsAllRows() async throws {
    let access = try PageAccess([modelPath(nil): modelPage("beta", next: "0v2"), modelPath("0v2"): modelPage("a", next: nil)])
    let client = SeerClient(access: access, our: try #require(Ship("~zod")))
    let models = try await client.models()
    #expect(models.map(\.id) == ["beta", "a"])
    #expect(SeerModel.ordered(models, codexSignedIn: false).map(\.id) == ["a", "beta"])
}

@Test func modelReadRejectsCursorCyclesAndIncompleteResults() async throws {
    let start = try modelPath(nil), middle = try modelPath("0v2"), end = try modelPath("0v3")
    let cycle = [start: modelPage("a", next: "0v2"), middle: modelPage("b", next: "0v3"), end: modelPage("c", next: "0v2")]
    let incomplete: JSONValue = .object(["models": .array([]), "status": .string("ok"), "complete": .bool(false)])
    let omitted: JSONValue = .object(["models": .array([]), "status": .string("ok"), "complete": .bool(true), "omissions": .array([.object([:])])])
    for pages in [cycle, [start: incomplete], [start: omitted]] {
        let client = SeerClient(access: PageAccess(pages), our: try #require(Ship("~zod")))
        await #expect(throws: SeerDecodeError.self) { try await client.models() }
    }
}

@Test func userLookupUsesRequestedIdentityAndOptionalFingerprint() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let client = SeerClient(access: ship, our: try #require(Ship("~zod")))
    let first = try await client.currentEpoch()
    await ship.retire(to: "~2026.11.24")
    let current = try await client.currentEpoch()
    #expect(first != current)
    let record = try await client.lookup(operation: "example", epoch: first, digest: "0x1")
    #expect(record.receipt.isExpired)
    #expect(await ship.receiptQueries == [["operation-id": "example", "idempotency-epoch": first.rawValue, "digest": "0x1"]])
    for fault in [SeerTestShip.ReceiptFault.wrongOperation, .wrongEpoch] {
        await ship.nextReceipt(fault)
        await #expect(throws: SeerDecodeError.self) { try await client.lookup(operation: "example", epoch: current, digest: nil) }
    }
    #expect(await ship.posts.isEmpty)
}

@Test func userReceiptDetailsDecodeWhenPresent() throws {
    let receipt = try SeerActivityRecord(JSONValue.parse(Data(#"{"idempotency_epoch":"~2026.11.24","operation_id":"example","action":"request-login","status":"ok","reason":"ok","effect":"committed","payload_digest":"0x1","plan_digest":"0x2","attempt":3}"#.utf8)))
    #expect(receipt.digest == "0x1")
    #expect(receipt.plan == "0x2")
    #expect(receipt.attempt == 3)
}

@Test func seerActivityDetailsCannotInvalidateAnAppliedGrade() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let card = try #require(await ship.queue.first)
    let client = SeerClient(access: ship, our: card.owner), watch = try await ship.watchPrimary()
    let answer = try await client.prepare(.answer(card, .good))
    await ship.nextReceipt(.fields(["attempt": "not a count"]))
    if case .confirmed = await client.perform(answer, whileLive: watch) {} else { Issue.record("Activity metadata hid a confirmed answer") }
    #expect(await ship.posts.map(\.route) == ["answer"])
    #expect(await ship.revlog.map(\.card) == [card])
}

@Test func seerActivityDoesNotDisplayAnotherFingerprintsSuccess() async throws {
    let ship = try SeerTestShip(stacks: seerFixture("stacks-synthetic.json"))
    let card = try #require(await ship.queue.first)
    let client = SeerClient(access: ship, our: card.owner), epoch = try await client.currentEpoch()
    await ship.nextReceipt(.fields(["action": "request-login", "status": "ok", "reason": "ok", "effect": "none", "payload_digest": "0x2"]))
    await #expect(throws: SeerDecodeError.self) { try await client.lookup(operation: "example", epoch: epoch, digest: "0x1") }
    await ship.nextReceipt(.fields(["action": "request-login", "status": "conflict", "reason": "operation-digest-conflict", "effect": "none", "payload_digest": "0x2"]))
    let conflict = try await client.lookup(operation: "example", epoch: epoch, digest: "0x1")
    #expect(conflict.receipt.reason == "operation-digest-conflict")
    #expect(await ship.posts.isEmpty)
}

@Test func importedStackAndCardAreNotOrphanedSources() throws {
    var root = try seerFixture("stacks-synthetic.json")
    var stack = try SeerCursor(root).field("pubs").field("practice").value
    let item = try SeerCursor(stack).field("items").field("reviewed").value
    let renamed = try seerReplacing(item, ["name"], with: .string("0v1"))
    for map in ["items", "review-items"] {
        stack = try seerReplacing(stack, [map], with: .object(["0v1": renamed]))
    }
    root = try seerReplacing(root, ["pubs", "2024-atlas"], with: stack)
    let library = try SeerLibrary(root, our: #require(Ship("~zod")))
    func source(_ card: String) throws -> SeerSource {
        try SeerSource(SeerCursor(.object([
            "context_id": .string("source"), "kind": .string("note"), "label": .string("Example"),
            "status": .string("ready"), "active": .bool(true), "scope": .object([
                "kind": .string("stack"), "owner": .string("~zod"), "stack_id": .string("2024-atlas"), "card_id": .string(card)
            ])
        ])))
    }
    #expect(try source("0v1").scopeExists(in: library, captures: [], changes: []))
    #expect(try !source("absent").scopeExists(in: library, captures: [], changes: []))
}

@Test func signInNounUsesScopedGETAndPreservesPermissionFailures() async throws {
    let ship = try #require(Ship("~zod"))
    let success = ShipResponse(status: 200, contentType: "application/x-urb-jam", body: Data([2]))
    let denied = ShipResponse(status: 403, contentType: nil, body: Data())
    let access = WorkbenchTestAccess([success, denied])
    let client = SeerClient(access: access, our: ship)
    #expect(try await client.logins().isEmpty)
    await #expect(throws: AeroError.http(status: 403, body: "")) { try await client.logins() }
    let call = try WorkbenchCall(request: .get, path: ShipPath("/~/scry/seer/logins.noun"))
    #expect(await access.calls == [call, call])
}

@Test func assistantDetailReadsFilterOwnerStackCardAndArchiveStatus() async throws {
    let card = try seerCard("~zod", "practice", "gate")
    func scope(_ owner: String, _ stack: String, _ item: String?) -> JSONValue {
        .object(["kind": .string("stack"), "owner": .string(owner), "stack_id": .string(stack), "card_id": item.map(JSONValue.string) ?? .null])
    }
    func source(_ id: String, _ scope: JSONValue, active: Bool = true) -> JSONValue {
        .object(["context_id": .string(id), "scope": scope, "kind": .string("note"), "label": .string(id),
                 "status": .string("ready"), "active": .bool(active)])
    }
    func question(_ id: String, _ owner: String, _ stack: String, _ item: String) -> JSONValue {
        .object(["question_id": .string(id), "owner": .string(owner), "stack_id": .string(stack), "card_id": .string(item),
                 "mode": .string("ask"), "status": .string("pending")])
    }
    let stack = scope("~zod", "practice", nil), item = scope("~zod", "practice", "gate")
    let contexts = [
        source("stack", stack), source("card", item), source("archived", item, active: false),
        source("unrelated", scope("~zod", "practice", "other")), source("subscriber", scope("~nec", "practice", "gate")),
    ]
    let questions = [
        question("a", "~zod", "practice", "gate"), question("b", "~nec", "practice", "gate"),
        question("c", "~zod", "practice", "other"), question("d", "~zod", "elsewhere", "gate"),
    ]
    func page(_ query: SeerReadQuery, _ collection: String, _ rows: [JSONValue]) throws -> (ShipPath, JSONValue) {
        (try ShipPath("/~/scry/seer\(query.path.wire).json"),
         .object(["status": .string("ok"), "complete": .bool(true), collection: .array(rows)]))
    }
    let access = try PageAccess(Dictionary(uniqueKeysWithValues: [
        page(.init(kind: .context, stack: "practice", detail: true), "contexts", contexts),
        page(.init(kind: .question, stack: "practice", card: "gate", detail: true), "questions", questions),
    ]))
    let client = SeerClient(access: access, our: card.owner)
    #expect(try await client.questions(about: card).map(\.id) == ["a"])
    #expect(try await Set(client.sources(for: card).map(\.id)) == Set(["stack", "card"]))
    #expect(try await client.sources(for: card.stackKey).map(\.id) == ["stack"])
}
