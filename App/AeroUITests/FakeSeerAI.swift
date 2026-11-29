import CryptoKit
import Foundation

/// The provider-side callback is separate from the operator's form receipt. Tests advance it
/// explicitly; neither the fake provider nor the ship's request history stores credentials.
struct FakeSeerAI {
    struct Login {
        enum Phase: String { case pending, challenge, working, done, failed }
        let provider: String
        let created: Int
        var phase: Phase = .pending
        var attempt = 0
        var id: String { "login-\(provider)" }
    }

    static func entityRef(kind: String, id: String, incarnation: Int = 1, contentRevision: Int = 1) -> [String: Any] {
        ["kind": kind, "owner": "~zod", "scope": "root", "id": id, "incarnation": incarnation,
         "content_revision": contentRevision, "review_revision": 1, "present": true]
    }

    struct Source {
        enum Scope: Equatable {
            case capture(String)
            case change(String)
            case stack(owner: String, stack: String, card: String?)

            func applies(owner: String, stack: String, card: String) -> Bool {
                self == .stack(owner: owner, stack: stack, card: nil) || self == .stack(owner: owner, stack: stack, card: card)
            }
        }
        let id: String
        var label: String
        let scope: Scope
        var snapshot: String? = nil
        var kind = "note"
        var locator = ""
        var text = ""
        var acquisition = "ready"
        var active = true
        var generation = 1
        var policy = 1
        var incarnation = 1
        var revision = 1
        var allowed: [String] = []

        func row(at date: String, detail: Bool) -> [String: Any] {
            let owner: String?, stack: String?, card: String?, scopeJSON: [String: Any]
            switch scope {
            case let .capture(id):
                (owner, stack, card) = (nil, nil, nil)
                scopeJSON = ["kind": "capture", "id": id]
            case let .change(id):
                (owner, stack, card) = (nil, nil, nil)
                scopeJSON = ["kind": "change", "id": id]
            case let .stack(who, name, item):
                (owner, stack, card) = (who, name, item)
                scopeJSON = ["kind": "stack", "owner": who, "stack_id": name, "card_id": item as Any? ?? NSNull()]
            }
            var row: [String: Any] = [
                "context_id": id, "kind": kind, "label": label, "scope": scopeJSON, "owner": owner as Any? ?? NSNull(),
                "stack_id": stack as Any? ?? NSNull(), "card_id": card as Any? ?? NSNull(),
                "snapshot_ref": snapshot as Any? ?? NSNull(), "generation": generation, "policy_revision": policy,
                "ref": FakeSeerAI.entityRef(kind: "context", id: id, incarnation: incarnation, contentRevision: revision),
                "status": active ? acquisition : "archived", "acquisition_status": acquisition, "attempt": 0,
                "active": active, "created_at": date, "updated_at": date
            ]
            if detail { row.merge(["allowed_providers": allowed, "error": "", "locator": locator]) { _, new in new } }
            return row
        }
    }

    enum AssistantForm: String {
        case ask = "ask-card", retry = "retry-card-question", delete = "delete-card-question", cancel = "cancel-work"
        case add = "add-context-source", remove = "remove-context-source", rename = "rename-context-source"
        case share = "set-context-egress", retrySource = "retry-context-source", refresh = "refresh-context-source"

        func work(_ fields: [String: String], key: String) -> (kind: String, id: String) {
            switch self {
            case .ask: ("question", "q-" + key)
            case .retry, .delete: ("question", fields["question-id"] ?? "")
            case .cancel: (fields["work-kind"] ?? "", fields["work-id"] ?? "")
            case .add: ("context", "ctx-" + key)
            default: ("context", fields["context-id"] ?? "")
            }
        }
    }

    struct CardText: Equatable {
        let title: String, front: String, back: String
        static let edited = Self(title: "Gate sample", front: "What input does a gate receive?", back: "Its sample.")
    }

    struct Question {
        let id: String, owner: String, stack: String, card: String, mode: String, prompt: String
        let model: [String: String]
        let before: CardText
        var sources: [Source]
        let excluded: [String]
        var packet: String
        var status = "working"
        var attempt = 1
        var response = ""
        var after: CardText?

        var citations: [[String: Any]] {
            guard status == "answered" else { return [] }
            return sources.compactMap { source in
                guard let ref = source.snapshot, !source.text.isEmpty else { return nil }
                return ["snapshot_ref": ref, "start": 0, "end": source.text.utf8.count, "quote": source.text]
            }
        }

        func row(at date: String, detail: Bool) -> [String: Any] {
            let execution = status == "answered" ? "succeeded" : status == "working" ? "running" : response == "cancelled" ? "cancelled" : "failed"
            var row: [String: Any] = [
                "question_id": id, "owner": owner, "stack_id": stack, "card_id": card, "title": before.title,
                "ref": FakeSeerAI.entityRef(kind: "question", id: id, contentRevision: attempt),
                "mode": mode, "provider": model["provider"]!, "model_id": model["model_id"]!, "status": status,
                "attempt": attempt, "created_at": date, "updated_at": date, "packet_ref": packet,
                "work": ["attempt": attempt, "execution": execution, "effect": after == nil ? "none" : "committed",
                         "stop_reason": status == "failed" ? response as Any : NSNull()] as [String: Any]
            ]
            if detail {
                row.merge(["front": before.front, "back": before.back, "question": prompt, "answer": response,
                           "result_title": after?.title ?? "", "result_front": after?.front ?? "", "result_back": after?.back ?? "",
                           "model_label": model["label"]!, "model_role": model["role"]!, "citations": citations]) { _, new in new }
            }
            return row
        }
    }

    static let answer = "A gate receives its input as a sample."
    static func model(_ id: String, role: String = "default", label: String, provider: String = "codex") -> [String: String] {
        ["model_id": id, "provider": provider, "role": role, "selector": id, "model": id, "label": label,
         "description": "", "origin": "catalog", "registered_at": "~2026.11.23..20.00.00"]
    }

    /// An opaque identity for a fake `form-id`, keyed by the same epoch and operation as the desk.
    static func formKey(_ fields: [String: String]) -> String {
        let pair = FakeNoun.cell(.cord(fields["idempotency-epoch"]!), .cord(fields["operation-id"]!))
        return SHA256.hash(data: pair.jam()).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    static func reference(_ key: String) -> String {
        let hex = key.drop(while: { $0 == "0" })
        var digits = ""
        for (i, digit) in hex.enumerated() {
            if i > 0, (hex.count - i).isMultiple(of: 4) { digits.append(".") }
            digits.append(digit)
        }
        return "0x" + (digits.isEmpty ? "0" : digits)
    }

    mutating func assist(_ form: AssistantForm, fields: [String: String], id: String, key: String,
                         our: String, cardText: CardText?, stackExists: Bool) -> (String, String) {
        let blocked = ("blocked", "action-not-applicable")
        switch form {
        case .ask:
            guard let owner = fields["owner"], let stack = fields["stack"], let card = fields["item"],
                  let text = cardText, let model = models.first(where: { $0["model_id"] == fields["model"] }),
                  let mode = fields["mode"], mode == "ask" || (mode == "edit" && owner == our),
                  let prompt = fields["question"], !prompt.isEmpty else { return blocked }
            let applicable = notes.filter { $0.active && $0.scope.applies(owner: owner, stack: stack, card: card) }
            let sources = applicable.filter { fields["context-" + $0.id] == "1" }
            let excluded = applicable.filter { fields["context-" + $0.id] != "1" }.map(\.id)
            var question = Question(id: id, owner: owner, stack: stack, card: card, mode: mode, prompt: prompt,
                                    model: model, before: text, sources: sources, excluded: excluded, packet: Self.reference(key))
            if let problem = evidenceProblem(question, provider: model["provider"]!) {
                question.status = "failed"
                question.attempt = 0
                question.response = problem
                questions.append(question)
                return ("blocked", problem)
            }
            questions.append(question)
        case .retry:
            guard let index = questions.firstIndex(where: { $0.id == id }), questions[index].status == "failed" else { return blocked }
            var question = questions[index]
            question.sources = question.sources.map { old in notes.first(where: { $0.id == old.id }) ?? old }
            question.packet = Self.reference(key)
            questions[index] = question
            if let problem = evidenceProblem(question, provider: question.model["provider"]!) {
                questions[index].response = problem
                return ("blocked", problem)
            }
            questions[index].attempt += 1
            questions[index].status = "working"
            questions[index].response = ""
        case .delete:
            guard let index = questions.firstIndex(where: { $0.id == id }) else { return blocked }
            questions.remove(at: index)
        case .cancel:
            guard fields["work-owner"] == our else { return ("unauthorized", "wrong-owner") }
            if fields["work-kind"] == "change", fields["work-scope"] == "root" {
                guard let status = inbox.changes[id]?["status"] as? String, ["pending", "working"].contains(status) else { return ("blocked", "work-already-settled") }
                inbox.changes[id]?["status"] = "failed"
                let attempt = inbox.changes[id]?["attempt"] as? Int ?? 0
                inbox.changes[id]?["work"] = ["attempt": attempt, "execution": "cancelled", "effect": "none", "stop_reason": "cancelled"] as [String: Any]
                inbox.changes[id]?["response"] = "cancelled"
                return ("ok", "ok")
            }
            guard fields["work-kind"] == "question", fields["work-scope"] == "root",
                  let index = questions.firstIndex(where: { $0.id == id }) else { return ("blocked", "work-not-found") }
            guard questions[index].status == "working" else { return ("blocked", "work-already-settled") }
            questions[index].status = "failed"
            questions[index].response = "cancelled"
        case .add:
            guard let kind = fields["kind"] else { return blocked }
            let scope: Source.Scope
            switch fields["scope-kind"] {
            case "capture":
                guard let id = fields["scope-id"], inbox.captures[id] != nil else { return blocked }
                scope = .capture(id)
            case "change":
                guard let id = fields["scope-id"], inbox.changes[id] != nil else { return blocked }
                scope = .change(id)
            default:
                guard stackExists, let owner = fields["owner"], let stack = fields["stack"] else { return blocked }
                let card = fields["card"].flatMap { $0.isEmpty ? nil : $0 }
                guard card == nil || cardText != nil else { return blocked }
                scope = .stack(owner: owner, stack: stack, card: card)
            }
            let locator = fields[kind == "web" ? "web-locator" : "locator"] ?? ""
            let label = fields["label", default: ""]
            let text = fields["content", default: ""]
            let inline = kind == "note" || kind == "file"
            guard inline ? !text.isEmpty : (["web", "clay"].contains(kind) && !locator.isEmpty) else { return blocked }
            notes.append(Source(id: id, label: label.isEmpty ? (kind == "note" ? "Context note" : locator) : label,
                                scope: scope, snapshot: inline ? Self.reference(key) : nil,
                                kind: kind, locator: locator, text: text, acquisition: inline ? "ready" : "pending"))
        case .remove, .rename, .share, .refresh, .retrySource:
            guard let index = notes.firstIndex(where: { $0.id == id && $0.active }) else { return blocked }
            switch form {
            case .remove:
                notes[index].active = false
                notes[index].generation += 1
            case .rename:
                guard let label = fields["label"], !label.isEmpty else { return blocked }
                notes[index].label = label
            case .share:
                let providers = ["codex", "claude"].filter { fields[$0] == "1" }
                guard providers != notes[index].allowed else { return ("ok", "no-change") }
                notes[index].allowed = providers
                notes[index].policy += 1
            case .refresh, .retrySource:
                guard form == .refresh ? notes[index].kind == "clay" : (notes[index].kind == "web" && notes[index].acquisition == "failed") else { return blocked }
                notes[index].acquisition = "pending"
                notes[index].generation += 1
            default: preconditionFailure("Not a source mutation")
            }
            notes[index].revision += 1
        }
        return ("ok", "ok")
    }

    private func evidenceProblem(_ question: Question, provider: String) -> String? {
        guard question.model["provider"] == provider else { return "provider-mismatch" }
        for saved in question.sources {
            guard let current = notes.first(where: { $0.id == saved.id }) else { return "missing-source" }
            guard current.active else { return "archived" }
            guard current.allowed.contains(provider) else { return "egress-denied" }
            guard current.policy == saved.policy else { return "policy-changed" }
            guard current.acquisition == "ready", current.snapshot != nil else { return "source-not-ready" }
            guard current.snapshot == saved.snapshot else { return "stale-snapshot" }
        }
        return nil
    }

    /// Provider completion is a separate event; reads and form receipt lookup never advance a job.
    mutating func finishQuestion(_ id: String, currentCard: CardText?, attempt: Int) -> Question? {
        guard let i = questions.firstIndex(where: { $0.id == id && $0.status == "working" && $0.attempt == attempt }) else { return nil }
        let q = questions[i]
        let conflict = q.mode == "edit" && currentCard != q.before
        if let problem = evidenceProblem(q, provider: q.model["provider"]!) ?? (conflict ? "content-conflict" : nil) {
            questions[i].status = "failed"
            questions[i].response = problem
        } else {
            questions[i].status = "answered"
            questions[i].response = q.mode == "edit" ? "Clarified the sample on both sides." : Self.answer
            if q.mode == "edit" { questions[i].after = .edited }
            learningRecords.append(questions[i])
        }
        return questions[i]
    }

    mutating func finishSource(_ id: String, text: String) -> Bool {
        guard let i = notes.firstIndex(where: { $0.id == id && $0.active && $0.acquisition == "pending" }) else { return false }
        notes[i].acquisition = text.isEmpty ? "failed" : "ready"
        notes[i].revision += 1
        notes[i].text = text
        notes[i].snapshot = text.isEmpty ? nil : Self.reference(SHA256.hash(data: Data(text.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined())
        return true
    }

    func snapshot(_ ref: String, at date: String) -> [String: Any] {
        guard let source = notes.first(where: { $0.snapshot == ref }) else {
            return ["schema_version": 3, "snapshot_ref": ref, "status": "missing", "complete": false, "text": NSNull()]
        }
        let bytes = source.text.utf8
        guard let slice = String(bytes: bytes.prefix(32_768), encoding: .utf8) else {
            return ["schema_version": 3, "snapshot_ref": ref, "status": "invalid", "complete": false, "text": NSNull()]
        }
        return ["schema_version": 3, "snapshot_ref": ref, "status": "ok", "complete": true, "available": true,
                "label": source.label, "retrieved_at": date, "source_bytes": bytes.count, "included_bytes": slice.utf8.count, "text": slice]
    }

    func packet(_ ref: String) -> [String: Any]? {
        if let packet = inbox.packets[ref] { return packet }
        guard let q = (questions.first { $0.packet == ref } ?? learningRecords.first { $0.packet == ref }) else { return nil }
        var entries: [[String: Any]] = q.sources.map {
            ["source_id": $0.id, "label": $0.label, "snapshot_ref": $0.snapshot as Any? ?? NSNull(),
             "inclusion": "mandatory: selected as required evidence for this request", "included_bytes": $0.text.utf8.count,
             "reason": NSNull()]
        }
        entries += q.excluded.map { ["source_id": $0, "snapshot_ref": NSNull(), "inclusion": NSNull(), "included_bytes": 0, "reason": "excluded"] }
        let reason = evidenceProblem(q, provider: q.model["provider"]!)
        return ["schema_version": 3, "packet_ref": ref, "complete": reason == nil && q.excluded.isEmpty,
                "blocked_reason": reason as Any? ?? NSNull(), "entries": entries]
    }

    private static func studyOwner(_ atom: FakeNoun) -> String? {
        [0: "~zod", 1: "~nec"][atom.integer ?? -1]
    }

    func learning(_ encoded: String, currentCard: (String, String, String) -> CardText?) -> [String: Any]? {
        guard let data = FakeNoun.uv(encoded), let query = FakeNoun.cue(data)?.fields(7),
              let scope = query[0].fields(4), scope[0].text == "stack", let stack = scope[2].text, let card = scope[3].unitText,
              let provider = query[2].text, ["codex", "claude"].contains(provider),
              let limit = query[3].integer, let budget = query[4].integer, (1...32).contains(limit) else { return nil }
        let owner = Self.studyOwner(scope[1])
        let matches = learningRecords.filter { $0.owner == owner && $0.stack == stack && $0.card == card }
        let rows: [[String: Any]] = matches.prefix(limit).map { q in
            let stale = currentCard(q.owner, q.stack, q.card) != q.before
            let error = evidenceProblem(q, provider: provider) ?? (stale ? "stale-subject" : nil)
            let body: [String: Any] = ["objective": q.prompt, "text": q.response, "citations": q.citations]
            let artifact = Self.reference(String(q.packet.dropFirst(2)).replacingOccurrences(of: ".", with: "") + "a")
            return ["artifact_ref": artifact, "kind": q.mode == "edit" ? "correction" : "explanation", "decision": "proposed",
                    "packet_ref": q.packet, "eligible": error == nil, "unavailable_reason": error as Any? ?? NSNull(),
                    "body_omitted": false, "body": error == nil ? body as Any : NSNull()]
        }
        return ["schema_version": 3, "artifacts": rows, "returned": rows.count, "matched": matches.count,
                "omitted": matches.count - rows.count, "body_omissions": 0, "complete": rows.count == matches.count,
                "blocked_reason": NSNull(), "max_bytes": budget]
    }

    enum Form: String {
        case start = "request-login", retry = "retry-login", cancel = "cancel-login", submit = "submit-login-code"
        case logout = "request-logout", catalog = "refresh-catalog", importAccount = "import-account"
        case archive = "archive-orphan-contexts", collect = "collect-retained", retire = "retire-operation-epoch"

        var action: String { self == .logout ? "clear-account" : rawValue }
    }

    /// Account method only, not the provider's credentials.
    var accounts: [String: String] = [:]
    private var credentialWrites: [String: Int] = [:]

    mutating func install(_ method: String, for provider: String) {
        accounts[provider] = method
        credentialWrites[provider, default: 0] += 1
    }

    var accountsJam: Data {
        FakeNoun.map(accounts.sorted { $0.key < $1.key }.map { provider, method in
            let stamp = Self.observed.addingTimeInterval(Double(credentialWrites[provider, default: 0]))
            return (.cord(provider), .tuple([.cord(method), .null, .null, .null, .date(stamp), .number(1), .null, .number(1)]))
        }).jam()
    }
    private var logins: [String: Login] = [:]
    private var loginStarts = 0
    private var catalogPending: Set<String> = []
    var captures: Set<String> = []
    var inbox = FakeSeerInbox()
    var notes: [Source] = []
    var models: [[String: String]] = []
    private(set) var questions: [Question] = []
    private var learningRecords: [Question] = []
    /// Unreferenced snapshots below the fixture's 30-day cutoff are eligible for collection.
    var oldSnapshots: Set<String> = []
    private static let observed = Date(timeIntervalSince1970: 1_795_467_600)
    private static let deviceInstruction = "DEMO ONLY"

    var providers: [[String: Any]] {
        ["codex", "claude"].map { provider in
            var row: [String: Any] = ["provider": provider, "catalog_models": models.filter { $0["provider"] == provider }.count, "catalog_observed_at": NSNull(),
                                      "signed_in": false, "method": NSNull(), "account": NSNull(), "expires_at": NSNull(),
                                      "renewing": NSNull(), "renewal_error": NSNull(), "renewal_terminal": NSNull()]
            if let method = accounts[provider] {
                row.merge(["signed_in": true, "method": method, "account": "", "renewing": false,
                           "renewal_error": "", "renewal_terminal": false]) { _, new in new }
            }
            return row
        }
    }

    func attempt(for loginID: String) -> Int? { logins[loginID]?.attempt }

    mutating func offerChallenge(_ provider: String) -> Bool {
        let id = "login-\(provider)"
        guard logins[id]?.phase == .pending else { return false }
        logins[id]?.attempt += 1
        logins[id]?.phase = .challenge
        return true
    }

    mutating func finishExchange(_ provider: String) -> Bool {
        let id = "login-\(provider)"
        guard logins[id]?.phase == .working else { return false }
        install("oauth", for: provider)
        logins[id]?.phase = .done
        return true
    }

    /// `redacted-logins` preserves the public challenge. Pasted code, device ID,
    /// verifier and nonce are empty cords in every phase, including exchange.
    var loginsJam: Data {
        let observed = Self.observed
        return FakeNoun.map(logins.values.sorted { $0.id < $1.id }.map { login in
            let date = FakeNoun.date(observed.addingTimeInterval(Double(login.created)))
            let codex = login.provider == "codex"
            let challenge = login.phase == .challenge
            let url = codex ? "https://auth.openai.com/codex/device" : "https://platform.claude.com/oauth/authorize"
            let request = FakeNoun.tuple([
                .cord(login.id), .cord(login.provider), .cord(login.phase.rawValue), .cord(challenge ? url : ""),
                .cord(challenge && codex ? Self.deviceInstruction : ""), .null,
                .cord(login.phase == .failed ? "cancelled" : ""), .null, .null, .null,
                .number(challenge && codex ? 5 : 0), .unit(login.phase == .working ? .cord("exchange") : nil),
                .unit(challenge ? .date(Self.observed.addingTimeInterval(900)) : nil),
                .number(UInt64(login.attempt)), date, date,
            ])
            return (.cord(login.id), request)
        }).jam()
    }

    func read(_ path: String, epoch: String, subject: (String, String, String?) -> [String: Any]?) -> [String: Any]? {
        guard path.hasSuffix(".json") else { return nil }
        let raw = String(path.dropFirst("/~/scry/seer/agent-read/".count).dropLast(5))
        guard let bytes = FakeNoun.uv(raw), let fields = FakeNoun.cue(bytes)?.fields(12),
              let kind = fields[0].text, let limit = fields[7].integer, (1...100).contains(limit) else { return nil }
        let rows: [[String: Any]]
        let collection: String
        let stack = fields[2].unitText, card = fields[3].unitText, id = fields[4].unitText
        let detail = fields[6].text == "detail"
        switch kind {
        case "card", "stack":
            guard let id, case let .cell(.atom([]), atom) = fields[1], let owner = Self.studyOwner(atom),
                  let name = kind == "card" ? stack : id else { return nil }
            rows = subject(owner, name, kind == "card" ? id : nil).map { [$0] } ?? []
            collection = kind + "s"
        case "context":
            rows = notes.filter { source in
                guard id == nil || source.id == id else { return false }
                if case let .cell(.atom([]), .cell(kind, key)) = fields[11] {
                    guard let id = key.text else { return false }
                    return (kind.text == "capture" && source.scope == .capture(id)) || (kind.text == "change" && source.scope == .change(id))
                }
                guard stack != nil || card != nil else { return true }
                guard case let .stack(_, name, item) = source.scope else { return false }
                return (stack == nil || stack == name) && (card == nil || card == item)
            }.map { $0.row(at: epoch, detail: detail) }
            collection = "contexts"
        case "capture":
            rows = (Array(inbox.captures.values) + captures.sorted().map { inbox.capture($0, title: $0, goal: "", source: "") })
                .filter { id == nil || $0["capture_id"] as? String == id }
            collection = "captures"
        case "proposal":
            rows = (inbox.proposals[stack ?? ""] ?? []).filter { id == nil || $0["proposal_id"] as? String == id }
            collection = "proposals"
        case "question":
            rows = questions.filter { (stack == nil || $0.stack == stack) && (card == nil || $0.card == card) && (id == nil || $0.id == id) }
                .map { $0.row(at: epoch, detail: detail) }
            collection = "questions"
        case "model":
            rows = models.filter { id == nil || $0["model_id"] == id }
                .map { model -> [String: Any] in
                    var row: [String: Any] = model
                    row["ref"] = Self.entityRef(kind: "model", id: model["model_id"]!)
                    return row
                }
            collection = "models"
        case "change":
            rows = inbox.changes.values.filter { id == nil || $0["change_id"] as? String == id }
            collection = "changes"
        case "login":
            collection = "logins"
            let id = fields[4].unitText
            let status = fields[5].unitText
            rows = logins.values.sorted { $0.id < $1.id }.filter {
                (id == nil || id == $0.id) && (status == nil || status == $0.phase.rawValue)
            }.map {
                ["login_id": $0.id, "provider": $0.provider, "status": $0.phase.rawValue, "attempt": $0.attempt,
                 "created_at": epoch, "updated_at": epoch, "code_ready": false]
            }
        default: return nil
        }
        guard rows.count <= limit else { return nil }
        return ["schema_version": 3, "status": "ok", "idempotency_epoch": epoch, "complete": true,
                "next_cursor": NSNull(), "omissions": [], collection: rows]
    }

    /// Only the method survives parsing. In particular, `{}` and whitespace-separated
    /// bare words fail before a web command exists (`parse-pasted:oa`).
    static func importMethod(_ text: String, provider: String) -> String? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        let access: String
        var renewable = false
        if let object = (try? JSONSerialization.jsonObject(with: Data(value.utf8))) as? [String: Any] {
            let tokens = object["tokens"] as? [String: Any]
            let claude = object["claudeAiOauth"] as? [String: Any]
            let keys = ["access_token", "accessToken", "auth-token", "oauth_token", "token", "api_key", "OPENAI_API_KEY"]
            let candidates = [tokens?["access_token"], claude?["accessToken"]] + keys.map { object[$0] }
            guard let found = candidates.compactMap({ $0 as? String }).first(where: { !$0.isEmpty }) else { return nil }
            access = found
            renewable = [tokens?["refresh_token"], claude?["refreshToken"], object["refresh_token"], object["refreshToken"]]
                .contains { !($0 as? String ?? "").isEmpty }
        } else {
            guard value.utf8.count <= 8_192, !value.contains(where: \.isWhitespace) else { return nil }
            access = value
        }
        if access.hasPrefix("sk-ant-oat") { return renewable ? "oauth" : "setup-token" }
        let apiKey = provider == "claude" ? access.hasPrefix("sk-ant-api") : access.hasPrefix("sk-") && !access.hasPrefix("sk-ant")
        if apiKey { return "api-key" }
        return "oauth"
    }

    mutating func apply(_ form: Form, _ fields: [String: String], importMethod: String?,
                        linkedStack: (String, String, String?) -> Bool) -> (status: String, reason: String) {
        let provider = fields["provider"] == "claude" ? "claude" : "codex"
        let id = fields["login-id"] ?? "login-\(provider)"
        let blocked = ("blocked", "action-not-applicable")
        switch form {
        case .start:
            if let login = logins[id], login.phase != .done && login.phase != .failed { return blocked }
            loginStarts += 1
            logins[id] = Login(provider: provider, created: loginStarts)
        case .retry:
            guard logins[id]?.phase == .failed else { return blocked }
            logins[id]?.phase = .pending
        case .cancel:
            guard let login = logins[id] else { return blocked }
            if login.phase == .done || login.phase == .failed { logins[id] = nil }
            else { logins[id]?.phase = .failed }
        case .submit:
            guard let login = logins[id], login.phase == .challenge, login.provider == "claude" else { return blocked }
            guard let code = fields["code"], (1...8_192).contains(code.utf8.count),
                  !code.utf8.contains(where: { $0 == 0 || $0 == 10 || $0 == 13 }) else { return ("invalid", "invalid-login-code") }
            logins[id]?.phase = .working
        case .logout:
            guard accounts.removeValue(forKey: provider) != nil else { return ("ok", "no-change") }
            catalogPending.remove(provider)
        case .catalog:
            guard accounts[provider] != nil else { return ("blocked", "sign-in-required") }
            guard catalogPending.insert(provider).inserted else { return ("ok", "no-change") }
        case .importAccount:
            guard let importMethod else { preconditionFailure("Invalid imports return HTML before apply-command") }
            install(importMethod, for: provider)
        case .archive:
            var archived = false
            for i in notes.indices where notes[i].active {
                switch notes[i].scope {
                case let .capture(id): if captures.contains(id) || inbox.captures[id] != nil { continue }
                case let .change(id): if inbox.changes[id] != nil { continue }
                case let .stack(owner, stack, card): if linkedStack(owner, stack, card) { continue }
                }
                notes[i].active = false
                notes[i].generation += 1
                archived = true
            }
            if !archived { return ("ok", "no-change") }
        case .collect:
            let previous = oldSnapshots.count
            var retained = Set(notes.lazy.filter(\.active).compactMap(\.snapshot))
            for request in questions { retained.formUnion(request.sources.lazy.compactMap(\.snapshot)) }
            for artifact in learningRecords { retained.formUnion(artifact.sources.lazy.compactMap(\.snapshot)) }
            oldSnapshots.formIntersection(retained)
            if previous == oldSnapshots.count { return ("ok", "no-change") }
        case .retire: break // FakeSeerAgent owns the epoch and retained receipts.
        }
        return ("ok", "ok")
    }
}

extension FakeSeerAI.Source {
    init(id: String, label: String, capture: String, snapshot: String) {
        self.init(id: id, label: label, scope: .capture(capture), snapshot: snapshot)
    }
}
