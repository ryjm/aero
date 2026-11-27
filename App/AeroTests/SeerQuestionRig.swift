import AeroKit
import Foundation
import Testing
@testable import Aero

/// The Assistant projections vary independently of the library and receipt endpoints. A held epoch read
/// lets the ship replace a row after the learner's tap, without relying on task scheduling or timers.
actor QuestionReads: ShipAccess {
    enum Change: Equatable, Sendable { case model, account, policy, grant, source, question, attempt, target }
    let ship: SeerTestShip
    let card: CardKey
    let our: Ship
    private var modelRevision: Int64 = 1
    private var retireAtModelRead: String?
    private var installed = false
    private var policy: Int64 = 1
    private var share = true
    private var contextRevision: Int64 = 1
    private var contextOwner: Ship?
    private var incarnation: Int64 = 1
    private var attempt: Int64 = 1
    private var sameCard = true
    private var status = "failed"
    private var mode = "ask"

    init(_ ship: SeerTestShip, card: CardKey, our: Ship) { self.ship = ship; self.card = card; self.our = our }

    func change(_ field: Change) {
        switch field {
        case .model: modelRevision += 1
        case .account: installed.toggle()
        case .policy: policy += 1
        case .grant: share.toggle()
        case .source: contextRevision += 1
        case .question: incarnation += 1
        case .attempt: attempt += 1
        case .target: sameCard.toggle()
        }
    }

    func setQuestion(status: String, mode: String = "ask") { self.status = status; self.mode = mode }
    func setContextOwner(_ owner: Ship) { contextOwner = owner }
    func retireOnNextModelRead(to epoch: String) { retireAtModelRead = epoch }

    private func ref(_ kind: String, _ id: String, life: Int64 = 1, revision: Int64 = 1, owner: Ship? = nil) -> JSONValue {
        .object(["kind": .string(kind), "owner": .string((owner ?? our).name), "scope": .string("root"), "id": .string(id),
                 "incarnation": .int(life), "content_revision": .int(revision), "review_revision": .int(1), "present": .bool(true)])
    }

    func fetchJSON(path: ShipPath) async throws -> JSONValue {
        let stack = card.stack.rawValue, item = card.item.rawValue
        func matches(_ query: SeerReadQuery) throws -> Bool { path.wire == (try "/~/scry/seer" + query.path.wire + ".json") }
        let row: JSONValue, key: String
        if try matches(SeerReadQuery(kind: .model)) {
            if let epoch = retireAtModelRead {
                retireAtModelRead = nil
                await ship.retire(to: epoch)
            }
            key = "models"
            row = .object(["model_id": .string("mini"), "provider": .string("codex"), "role": .string("smol"),
                           "selector": .string("mini"), "model": .string("mini"), "label": .string("Mini"),
                           "registered_at": .string("~2026.11.23"), "origin": .string("catalog"),
                           "ref": ref("model", "mini", revision: modelRevision)])
        } else if try matches(SeerReadQuery(kind: .context, stack: stack, detail: true)) {
            key = "contexts"
            row = .object(["context_id": .string("ctx-one"), "kind": .string("note"), "label": .string("Notes"),
                           "scope": .object(["kind": .string("stack"), "owner": .string(card.owner.name), "stack_id": .string(stack), "card_id": .string(item)]),
                           "locator": .string(""), "error": .string(""), "status": .string("ready"), "acquisition_status": .string("ready"),
                           "snapshot_ref": .string("0x1"), "active": .bool(true), "allowed_providers": .array(share ? [.string("codex")] : []),
                           "created_at": .string("~2026.11.23"), "updated_at": .string("~2026.11.23"), "generation": .int(1),
                           "attempt": .int(1), "policy_revision": .int(policy), "ref": ref("context", "ctx-one", revision: contextRevision, owner: contextOwner)])
        } else if try matches(SeerReadQuery(kind: .question, stack: stack, card: item, detail: true)) {
            key = "questions"
            row = .object(["question_id": .string("q-one"), "owner": .string(card.owner.name), "stack_id": .string(stack),
                           "card_id": .string(sameCard ? item : "other"), "mode": .string(mode), "question": .string("Explain this card."),
                           "status": .string(status), "model_id": .string("mini"), "model_label": .string("Mini"), "model_role": .string("smol"),
                           "created_at": .string("~2026.11.23"), "attempt": .int(attempt), "packet_ref": .string("0x1"),
                           "work": .object(["attempt": .int(attempt), "execution": .string(status == "working" ? "running" : "failed"), "effect": .string("none")]),
                           "ref": ref("question", "q-one", life: incarnation)])
        } else { return try await ship.fetchJSON(path: path) }
        let rows = key == "questions" ? [row] + (await ship.assistantQuestions(about: card)) : [row]
        return .object(["status": .string("ok"), "complete": .bool(true), key: .array(rows)])
    }

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse {
        if request == .get, route.target == "/~/scry/seer/accounts.noun", installed {
            let stamp = SeerNoun.atom([0, 0, 0, 0, 0, 0, 0, 0, 0x80, 0x0d, 0x9e, 0xce, 0x0c, 0, 0, 0x80])
            let row = SeerNoun.tuple([.cord("api-key"), .null, .null, .null, stamp, .number(1), .null, .number(1)])
            let slots = SeerNoun.cell(.cell(.cord("codex"), row), .cell(.null, .null))
            return ShipResponse(status: 200, contentType: "application/x-urb-jam", body: Data(slots.jam()))
        }
        return try await ship.request(request, route: route)
    }

    func scry(app: Term, path: ShipPath) async throws -> JSONValue { try await ship.scry(app: app, path: path) }
    func subscribe(app: Term, path: ShipPath, ship owner: Ship?) async throws -> Subscription {
        try await ship.subscribe(app: app, path: path, ship: owner)
    }
    func unsubscribe(_ subscription: Subscription) async throws { try await ship.unsubscribe(subscription) }
}

@MainActor struct QuestionRig {
    let store: SeerStore
    let ship: SeerTestShip
    let reads: QuestionReads
    let card: CardKey

    init(card: CardKey, checksAnswers: Bool = false) async throws {
        let root = try seerFixture("stacks-synthetic.json")
        let name = try SeerCursor(root).field("pubs").field("practice").field("info").field("owner").string()
        let our = try #require(Ship(name))
        self.card = card
        ship = try SeerTestShip(stacks: root, checksAnswers: checksAnswers)
        reads = QuestionReads(ship, card: card, our: our)
        store = SeerStore(client: SeerClient(access: reads, our: our), openWeb: {})
        let loaded = await store.refreshLibrary()
        try #require(loaded)
    }

    func choice(mode: String = "ask", question: String = "Why & when?") async throws -> SeerQuestionChoice {
        let model = try #require(try await store.client.models().first)
        let sources = try await store.client.sources(for: card)
        let inputs = try await SeerQuestionInputs(model: model, account: store.client.accountSlots()[model.provider], sources: sources)
        let row = try #require(store.library.value?.item(card))
        let action = SeerAssistantAction.askCard(card, mode: mode, model: model, question: question, sources: inputs.eligible.map(\.id), maxBytes: 32_768, excerptBytes: 8_192)
        let chosen = store.choice(of: card.stackKey, row: row)
        let subject = try await store.client.assistantSubject(for: chosen)
        return SeerQuestionChoice(chosen: chosen, revision: store.contentRevision, subject: subject, action: action, inputs: inputs)
    }

    func submit(_ choice: SeerQuestionChoice) -> Task<SeerMutationOutcome, Never>? {
        store.submit(choice.action, for: .question(choice), while: { true })
    }
}
