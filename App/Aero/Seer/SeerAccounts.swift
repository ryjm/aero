import AeroKit
import Foundation

enum SeerProvider: String, CaseIterable, Sendable, Identifiable {
    case codex, claude

    var id: String { rawValue }

    var title: String {
        switch self {
        case .codex: "Codex"
        case .claude: "Claude Code"
        }
    }

    /// The one sign-in request the ship keeps per provider (`login-panel`).
    var loginID: String { "login-\(rawValue)" }

    var credentialsHint: String {
        switch self {
        case .codex: "Paste Codex credential JSON or an API key."
        case .claude: "Paste Claude credential JSON, a setup token, or an API key."
        }
    }
}

/// What the ship holds for a provider, never the tokens themselves: the `providers` rows of the orientation read (`agent-context`).
struct SeerAccount: Equatable, Sendable {
    let provider: SeerProvider
    let method: String
    let account: String
    let expires: Date?
    let renewing: Bool
    let renewalError: String
    let renewalTerminal: Bool

    /// `account-method-label`.
    var methodTitle: String {
        switch method {
        case "oauth": provider == .codex ? "ChatGPT/Codex sign-in" : "Claude sign-in"
        case "setup-token": "Setup token"
        case "api-key": "API key"
        default: method
        }
    }

    /// Signed-in accounts by provider; a provider without one is absent.
    static func all(_ context: JSONValue) throws(SeerDecodeError) -> [SeerProvider: SeerAccount] {
        var accounts: [SeerProvider: SeerAccount] = [:]
        let root = SeerCursor(context)
        guard try root.field("status").string() == "ok" else { throw root.error("orientation unavailable") }
        var seen = Set<SeerProvider>()
        for row in try root.field("providers").array() {
            guard let provider = SeerProvider(rawValue: try row.field("provider").string()),
                  seen.insert(provider).inserted else { throw row.error("invalid provider row") }
            guard try row.field("signed_in").bool() else { continue }
            accounts[provider] = SeerAccount(
                provider: provider,
                method: try row.field("method").string(),
                account: try row.field("account").string(),
                expires: try row.optional("expires_at")?.date(),
                renewing: try row.field("renewing").bool(),
                renewalError: try row.field("renewal_error").string(),
                renewalTerminal: try row.field("renewal_terminal").bool()
            )
        }
        guard seen.count == SeerProvider.allCases.count else { throw root.error("incomplete provider list") }
        return accounts
    }
}

/// The scoped account view includes when the current credential was installed or rotated.
/// Two API keys can have the same empty account label.
struct SeerAccountSlot: Equatable, Sendable {
    let summary: SeerAccount
    let observedAt: SeerNoun

    static func all(_ noun: SeerNoun) throws -> [SeerProvider: Self] {
        var slots: [SeerProvider: Self] = [:]
        for (key, row) in try noun.mapValues() {
            let f = try row.fields(8)
            guard let provider = key.text.flatMap(SeerProvider.init(rawValue:)), slots[provider] == nil,
                  let method = f[0].text, ["oauth", "api-key", "setup-token"].contains(method),
                  let account = f[1].text, f[3].text != nil, f[4].isTimestamp,
                  let renewing = f[5].integer, renewing <= 1, let error = f[6].text,
                  let terminal = f[7].integer, terminal <= 1 else { throw SeerNoun.ShapeError() }
            let summary = SeerAccount(provider: provider, method: method, account: account,
                                      expires: try f[2].unitValue().map { try $0.date() },
                                      renewing: renewing == 0, renewalError: error, renewalTerminal: terminal == 0)
            slots[provider] = Self(summary: summary, observedAt: f[4])
        }
        return slots
    }
}

/// A sign-in the ship is running for a provider, from the redacted `%logins` scry (`redacted-logins`): pasted codes, device ids and verifiers are blanked before they leave the agent.
struct SeerLogin: Equatable, Sendable, Identifiable {
    enum Status: String, Sendable {
        case pending, working, challenge, done, failed
    }

    let id: String
    let provider: SeerProvider
    let status: Status
    let authURL: String
    let userCode: String
    let message: String
    let deadline: Date?
    let attempt: Int
    let createdAt: SeerNoun
    let updatedAt: SeerNoun

    /// The settings panel polls while the ship is still running a sign-in (`login-request-polling`).
    var inFlight: Bool { status == .pending || status == .working || status == .challenge }

    /// `login-failure-tape`.
    var failure: String {
        let label = provider.title
        switch message {
        case "cancelled": return "Cancelled."
        case "expired": return "The sign-in code expired before it was used. Start again."
        case "device-auth-disabled": return "Device code sign-in is turned off for this ChatGPT account. Turn it on under Security in the ChatGPT settings, then try again."
        case "denied": return "\(label) rejected this sign-in. Start again and approve access when asked."
        case "unreachable": return "\(label) could not be reached from this ship. Check the ship's network connection, then try again."
        case "invalid-login-challenge": return "\(label) returned sign-in instructions this ship could not use. Try again."
        default: return "Sign-in did not complete. Try again, and finish every step on the \(label) page."
        }
    }

    /// `(map @tas login-request)` as `cue` reads the jam Eyre serves for `/~/scry/seer/logins.noun`.
    static func all(_ noun: SeerNoun) throws -> [SeerLogin] {
        var ids = Set<String>()
        return try noun.mapValues().map { key, value in
            let fields = try value.fields(16)
            guard let id = fields[0].text, key.text == id, (try? Term(id)) != nil, ids.insert(id).inserted,
                  let provider = fields[1].text.flatMap(SeerProvider.init(rawValue:)),
                  let status = fields[2].text.flatMap(Status.init(rawValue:)),
                  let url = fields[3].text, let code = fields[4].text, let message = fields[6].text,
                  fields[5] == .null, fields[7] == .null, fields[8] == .null, fields[9] == .null,
                  let rawAttempt = fields[13].integer, let attempt = Int(exactly: rawAttempt),
                  fields[14].isTimestamp, fields[15].isTimestamp
            else { throw SeerNoun.ShapeError() }
            return SeerLogin(
                id: id, provider: provider, status: status,
                authURL: url, userCode: code, message: message,
                deadline: try fields[12].unitValue().map { try $0.date() },
                attempt: attempt, createdAt: fields[14], updatedAt: fields[15]
            )
        }
    }
}

/// An assistant model the ship can run (`assistant-model-json`).
struct SeerModel: Equatable, Sendable, Identifiable {
    let id: String
    let provider: SeerProvider
    let role: String
    private let isAstra: Bool
    let label: String
    /// Includes the selector, exact registration time and versioned entity reference. A replacement can keep its ID and label.
    let projection: JSONValue

    init(_ row: SeerCursor) throws(SeerDecodeError) {
        projection = row.value
        id = try row.field("model_id").string()
        guard let provider = SeerProvider(rawValue: try row.field("provider").string()) else { throw row.error("unknown provider") }
        self.provider = provider
        let model = try row.optional("model")?.string()
        isAstra = provider == .codex && model == "gpt-6.3-astra"
        role = try row.field("role").string()
        guard ["smol", "default", "slow"].contains(role), !id.isEmpty else { throw row.error("invalid model") }
        label = try row.field("label").string()
    }

    private var rank: Int {
        switch role {
        case "smol": 0
        case "default": 1
        default: 2
        }
    }

    /// `model-option-label`: "Fast · GPT-5 mini · Codex".
    var optionLabel: String {
        let speed = switch role {
        case "smol": "Fast"
        case "default": "Balanced"
        default: "Deep"
        }
        return "\(speed) · \(label) · \(provider.title)"
    }

    /// The ship keeps its catalog after sign-out. Only a connected Codex account gets the Astra default.
    static func ordered(_ models: [SeerModel], codexSignedIn: Bool) -> [SeerModel] {
        models.sorted {
            if codexSignedIn && $0.isAstra != $1.isAstra { return $0.isAstra }
            return $0.rank == $1.rank ? SeerAtomOrder.less($0.id, $1.id) : $0.rank < $1.rank
        }
    }
}

/// `lth` on two cords: as numbers, so the longer one is larger and the last character weighs most.
enum SeerAtomOrder {
    static func less(_ a: String, _ b: String) -> Bool {
        let x = a.utf8, y = b.utf8
        guard x.count == y.count else { return x.count < y.count }
        return x.reversed().lexicographicallyPrecedes(y.reversed())
    }
}

extension SeerNoun {
    struct ShapeError: Error {}

    /// Compare all timestamp bits for identity; Date rounds the low bits of a desk timestamp.
    fileprivate var isTimestamp: Bool { bytes.map { (9...16).contains($0.count) } == true }

    /// A tuple of `count` fields; the last field is everything that remains.
    func fields(_ count: Int) throws -> [SeerNoun] {
        guard count > 0 else { throw ShapeError() }
        var out: [SeerNoun] = []
        var rest = self
        for _ in 0..<(count - 1) {
            guard case let .cell(head, tail) = rest else { throw ShapeError() }
            out.append(head)
            rest = tail
        }
        out.append(rest)
        return out
    }

    /// `(unit a)`: `~` or `[~ a]`.
    func unitValue() throws -> SeerNoun? {
        switch self {
        case .atom([]): return nil
        case let .cell(.atom([]), value): return value
        default: throw ShapeError()
        }
    }

    /// The entries of a `map`: a treap of `[n=[key value] l r]` nodes, `~` at the leaves.
    func mapValues() throws -> [(SeerNoun, SeerNoun)] {
        var result: [(SeerNoun, SeerNoun)] = []
        var pending = [self]
        while let node = pending.popLast() {
            switch node {
            case .atom([]): continue
            case let .cell(.cell(key, value), .cell(left, right)):
                guard result.count < 1_024 else { throw ShapeError() }
                result.append((key, value))
                pending.append(right)
                pending.append(left)
            default: throw ShapeError()
            }
        }
        return result
    }

    /// An `@da`: seconds since the Urbit epoch in the high 64 bits, 2^-64ths of a second below.
    func date() throws -> Date {
        guard let bytes, bytes.count > 8, bytes.count <= 16 else { throw ShapeError() }
        let high = bytes[8...].enumerated().reduce(UInt64(0)) { $0 | UInt64($1.element) << (8 * UInt64($1.offset)) }
        let low = bytes[..<8].enumerated().reduce(UInt64(0)) { $0 | UInt64($1.element) << (8 * UInt64($1.offset)) }
        let unix = 0x8000_000C_CE9E_0D80 as UInt64
        guard high >= unix else { throw ShapeError() }
        return Date(timeIntervalSince1970: Double(high - unix) + Double(low) / 18_446_744_073_709_551_616)
    }
}
