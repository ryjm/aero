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

    struct Note {
        let id: String
        let label: String
        let capture: String
        let snapshot: String
        var active = true

        func metadata(at date: String) -> [String: Any] {
            ["context_id": id, "kind": "note", "label": label, "scope": ["kind": "capture", "id": capture],
             "owner": NSNull(), "stack_id": NSNull(), "card_id": NSNull(), "snapshot_ref": snapshot,
             "generation": active ? 1 : 2, "policy_revision": 1, "status": active ? "ready" : "archived",
             "acquisition_status": "ready", "active": active, "created_at": date, "updated_at": date]
        }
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
    var notes: [Note] = []
    /// Unreferenced snapshots below the fixture's 30-day cutoff are eligible for collection.
    var oldSnapshots: Set<String> = []
    private static let observed = Date(timeIntervalSince1970: 1_795_467_600)
    private static let deviceInstruction = "DEMO ONLY"

    var providers: [[String: Any]] {
        ["codex", "claude"].map { provider in
            var row: [String: Any] = ["provider": provider, "catalog_models": 0, "catalog_observed_at": NSNull(),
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

    func read(_ path: String, epoch: String) -> [String: Any]? {
        guard path.hasSuffix(".json") else { return nil }
        let raw = String(path.dropFirst("/~/scry/seer/agent-read/".count).dropLast(5))
        guard let bytes = FakeNoun.uv(raw), let fields = FakeNoun.cue(bytes)?.fields(12),
              let kind = fields[0].text, let limit = fields[7].integer, (1...100).contains(limit) else { return nil }
        let rows: [[String: Any]]
        let collection: String
        switch kind {
        case "context":
            rows = notes.map { $0.metadata(at: epoch) }
            collection = "contexts"
        case "capture":
            rows = captures.sorted().map { ["capture_id": $0] }
            collection = "captures"
        case "change", "model":
            rows = []
            collection = kind + "s"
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

    mutating func apply(_ form: Form, _ fields: [String: String], importMethod: String?) -> (status: String, reason: String) {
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
            for i in notes.indices where notes[i].active && !captures.contains(notes[i].capture) {
                notes[i].active = false
                archived = true
            }
            if !archived { return ("ok", "no-change") }
        case .collect:
            let previous = oldSnapshots.count
            oldSnapshots.formIntersection(notes.lazy.filter(\.active).map(\.snapshot))
            if previous == oldSnapshots.count { return ("ok", "no-change") }
        case .retire: break // FakeSeerAgent owns the epoch and retained receipts.
        }
        return ("ok", "ok")
    }
}
