import AeroKit
import Foundation

/// A source the assistant may read: a note, a ship file, a local file or a web page, attached to a stack, a card, a card draft or a change request (`context-source-json`).
struct SeerSource: Equatable, Sendable, Identifiable {
    enum Scope: Hashable, Sendable {
        case stack(owner: String, stack: String, card: String?)
        case capture(String)
        case change(String)
    }

    let id: String
    let scope: Scope
    let kind: String
    let label: String
    /// Detail projection only.
    let locator: String
    /// `pending`, `working`, `ready`, `failed`, or `archived` once inactive.
    let status: String
    let acquisition: String
    let error: String
    let active: Bool
    let snapshot: String?
    let providers: Set<SeerProvider>
    let generation: Int?
    let createdAt: String?
    let created: Date?
    let updated: Date?

    init(_ row: SeerCursor) throws(SeerDecodeError) {
        id = try row.field("context_id").string()
        let scope = try row.field("scope")
        switch try scope.field("kind").string() {
        case "stack":
            self.scope = .stack(owner: try scope.field("owner").string(), stack: try scope.field("stack_id").string(), card: try scope.optional("card_id")?.string())
        case "capture":
            self.scope = .capture(try scope.field("id").string())
        case "change":
            self.scope = .change(try scope.field("id").string())
        case let other:
            throw scope.error("unknown scope \(other)")
        }
        kind = try row.field("kind").string()
        label = try row.field("label").string()
        locator = try row.text("locator")
        status = try row.field("status").string()
        acquisition = try row.optional("acquisition_status")?.string() ?? status
        error = try row.text("error")
        active = try row.field("active").bool()
        snapshot = try row.optional("snapshot_ref")?.string()
        var providers: Set<SeerProvider> = []
        for provider in try row.optional("allowed_providers")?.array() ?? [] {
            if let known = SeerProvider(rawValue: try provider.string()) { providers.insert(known) }
        }
        self.providers = providers
        generation = try row.optional("generation")?.count()
        createdAt = try row.optional("created_at")?.string()
        created = createdAt.flatMap(SeerAtomOrder.date)
        updated = try row.optional("updated_at")?.date()
    }

    var cardScoped: Bool {
        if case .stack(_, _, let card) = scope { return card != nil }
        return false
    }

    var loading: Bool { acquisition == "pending" || acquisition == "working" }

    var statusName: String {
        switch acquisition {
        case "pending": "Queued"
        case "working": "Fetching source…"
        case "ready": "Ready"
        default: "Needs attention"
        }
    }

    var kindName: String { kind == "clay" ? "ship" : kind }

    static func newestFirst(_ sources: [SeerSource]) -> [SeerSource] {
        sources.sorted { a, b in
            let x = a.created ?? .distantPast, y = b.created ?? .distantPast
            return x == y ? SeerAtomOrder.less(b.id, a.id) : x > y
        }
    }

    /// `scope-exists`: whether the card, stack, draft or change request this source belongs to is still there.
    func scopeExists(in library: SeerLibrary, captures: Set<String>, changes: Set<String>) -> Bool {
        switch scope {
        case let .capture(id): return captures.contains(id)
        case let .change(id): return changes.contains(id)
        case let .stack(owner, stack, card):
            guard let ship = Ship(owner), let name = try? StackName(stored: stack),
                  let found = library.stack(StackKey(owner: ship, name: name)) else { return false }
            guard let card else { return true }
            guard let item = try? ItemName(stored: card) else { return false }
            return found.item(named: item) != nil
        }
    }
}

struct SeerSnapshot: Equatable, Sendable {
    let text: String
    let retrieved: Date?
    let partial: Bool

    init(_ json: JSONValue, reference: String) throws(SeerDecodeError) {
        let root = SeerCursor(json)
        let status = try root.field("status").string()
        guard status == "ok" || status == "budget-exhausted",
              let text = try root.optional("text")?.string() else {
            throw root.error("saved copy \(status)")
        }
        guard try root.field("snapshot_ref").string() == reference, text.utf8.count <= 32_768 else {
            throw root.error("invalid saved copy")
        }
        self.text = text
        retrieved = try root.optional("retrieved_at")?.date()
        let sourceBytes = try root.optional("source_bytes")?.count()
        partial = status == "budget-exhausted" || (sourceBytes.map { $0 > text.utf8.count } ?? false)
    }
}
