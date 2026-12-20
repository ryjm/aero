import AeroKit
import Foundation

/// Capture, proposal, and change routes accept bounded `@tas` identifiers.
func seerInboxID(_ raw: String) throws(SeerDecodeError) -> String {
    guard raw.utf8.count <= 128, (try? Term(raw)) != nil else {
        throw SeerDecodeError(path: "inbox", reason: "invalid Inbox identifier")
    }
    return raw
}

struct SeerCapture: Equatable, Sendable, Identifiable {
    let projection: JSONValue
    let id: String
    let title: String
    let goal: String
    let source: String
    let createdBy: String
    let created: Date?
    let open: Bool
    let packet: String?
    let approved: Int
    let rejected: Int
    let proposals: Int

    var approvalSummary: String {
        switch proposals {
        case 0: "No suggestions yet"
        case 1: "1 draft to approve"
        default: "\(proposals) drafts to approve"
        }
    }

    init(_ row: SeerCursor) throws(SeerDecodeError) {
        projection = row.value
        id = try seerInboxID(row.field("capture_id").string())
        title = try row.field("title").string()
        goal = try row.text("goal")
        source = try row.text("source")
        createdBy = try row.text("created_by")
        created = try row.optional("created_at")?.date()
        let status = try row.field("status").string()
        guard status == "open" || status == "complete" else { throw row.error("unknown capture status") }
        open = status == "open"
        packet = try row.optional("packet_ref")?.string()
        approved = try row.field("approved_count").count()
        rejected = try row.field("rejected_count").count()
        proposals = try row.field("proposal_count").count()
    }
}

struct SeerProposal: Equatable, Sendable, Identifiable {
    let projection: JSONValue
    let id: String
    let stack: String
    let card: String
    let title: String
    let front: String
    let back: String
    let rationale: String
    let source: String
    let createdBy: String
    let objective: String
    let claim: String
    let whyNew: String
    let caveat: String
    let packet: String?
    let citations: [SeerCitation]?

    init(_ row: SeerCursor) throws(SeerDecodeError) {
        projection = row.value
        id = try seerInboxID(row.field("proposal_id").string())
        stack = try seerInboxID(row.field("stack_id").string())
        card = try seerInboxID(row.field("card_id").string())
        title = try row.field("title").string()
        front = SeerBody.text(try row.field("front").string())
        back = SeerBody.text(try row.field("back").string())
        rationale = try row.text("rationale")
        source = try row.text("source")
        createdBy = try row.text("created_by")
        objective = try row.text("objective")
        claim = try row.text("claim")
        whyNew = try row.text("why_new")
        caveat = try row.text("caveat")
        packet = try row.optional("packet_ref")?.string()
        citations = try SeerCitation.read(row)
    }
}

struct SeerChange: Equatable, Sendable, Identifiable {
    /// Retain the versioned reference, exact timestamps, stored model and complete work attempt.
    let projection: JSONValue
    let id: String
    let target: String
    let prompt: String
    let status: String
    let summary: String
    let artifact: String
    let response: String
    let plan: String?
    let modelLabel: String?
    let packet: String?
    fileprivate let planOperations: [Operation]
    var operations: Int { planOperations.count }
    let updated: Date?
    let work: SeerWork?
    let citations: [SeerCitation]?

    init(_ row: SeerCursor) throws(SeerDecodeError) {
        projection = row.value
        id = try seerInboxID(row.field("change_id").string())
        target = try row.field("target").string()
        guard target == "library" || target == "desk" else { throw row.error("unknown change target") }
        prompt = try row.field("prompt").string()
        status = try row.field("status").string()
        guard ["draft", "pending", "working", "ready", "failed", "applied", "rejected"].contains(status) else {
            throw row.error("unknown change status")
        }
        summary = try row.text("summary")
        artifact = try row.text("artifact")
        response = try row.text("response")
        plan = try row.optional("plan_digest")?.string()
        modelLabel = try row.optional("model_label")?.string()
        packet = try row.optional("packet_ref")?.string()
        planOperations = try row.field("operations").array().map(Operation.init)
        updated = try row.optional("updated_at")?.date()
        work = try SeerWork(row)
        citations = try SeerCitation.read(row)
    }

    var finished: Bool { status == "applied" || status == "rejected" }
    var thinking: Bool { status == "pending" || status == "working" }
    var pill: String {
        switch status {
        case "draft": "Draft"
        case "pending": "Queued"
        case "working": "Preparing changes"
        case "ready": "Ready to review"
        case "failed": "Needs attention"
        case "applied": "Applied"
        default: "Closed"
        }
    }

    fileprivate struct Operation: Equatable, Sendable {
        let kind: String
        let stack: String
        let card: String
        let before: SeerPlanPreview.Face?
        let after: SeerPlanPreview.Face?

        init(_ row: SeerCursor) throws(SeerDecodeError) {
            kind = try row.field("kind").string()
            stack = try seerInboxID(row.field("stack_id").string())
            card = try row.field("card_id").string()
            let original = try SeerPlanPreview.Face(row, prefix: "original_")
            let proposed = try SeerPlanPreview.Face(row, prefix: "")
            before = original.empty ? nil : original
            after = proposed.empty ? nil : proposed
        }

        func matches(_ diff: SeerPlanPreview.Diff) -> Bool {
            guard kind == diff.operation, stack == diff.stack, card == diff.card, before == diff.before else { return false }
            if kind == "queue-card" { return after == nil && before == diff.after }
            return after == diff.after
        }
    }
}

/// `preview-envelope` from `seer-effects.hoon`. A complete plan accounts for each affected entity,
/// including the cards removed by a stack deletion, not just the number of requested operations.
struct SeerPlanPreview: Equatable, Sendable {
    struct Face: Equatable, Sendable {
        let title: String
        let front: String
        let back: String

        init?(_ side: SeerCursor) throws(SeerDecodeError) {
            guard side.value != .null else { return nil }
            try self.init(side, prefix: "")
        }

        fileprivate init(_ row: SeerCursor, prefix: String) throws(SeerDecodeError) {
            title = try row.field(prefix + "title").string()
            front = SeerBody.text(try row.field(prefix + "front").string())
            back = SeerBody.text(try row.field(prefix + "back").string())
        }

        fileprivate var empty: Bool { title.isEmpty && front.isEmpty && back.isEmpty }
    }

    struct Diff: Equatable, Sendable, Identifiable {
        let id: Int
        let operation: String
        let stack: String
        let card: String
        let before: Face?
        let after: Face?
        let reviewEffect: String
        let learningState: String

        init(_ row: SeerCursor, index: Int) throws(SeerDecodeError) {
            id = index
            operation = try row.field("operation").string()
            stack = try seerInboxID(row.field("stack_id").string())
            card = try row.field("card_id").string()
            before = try Face(row.field("before"))
            after = try Face(row.field("after"))
            reviewEffect = try row.field("review_effect").string()
            learningState = try row.field("learning_state").string()
            let valid: Bool = switch operation {
            case "create-stack": card.isEmpty && before == nil && after != nil && reviewEffect == "unchanged"
            case "rename-stack": card.isEmpty && before != nil && after != nil && reviewEffect == "unchanged"
            case "delete-stack": card.isEmpty && before != nil && after == nil && (reviewEffect == "removed" || reviewEffect == "unchanged")
            case "create-card": !card.isEmpty && before == nil && after != nil && reviewEffect == "queued"
            case "edit-card": !card.isEmpty && before != nil && after != nil && reviewEffect == "unchanged"
            case "delete-card": !card.isEmpty && before != nil && after == nil && (reviewEffect == "removed" || reviewEffect == "unchanged")
            case "queue-card": !card.isEmpty && before != nil && before == after && (reviewEffect == "queued" || reviewEffect == "unchanged")
            default: false
            }
            guard valid, learningState == (after == nil ? "removed-with-entity" : "preserved") else {
                throw row.error("unsupported plan operation or effect")
            }
            if !card.isEmpty { _ = try ItemName(stored: card, path: row.childPath("card_id")) }
            if let after {
                guard !after.title.isEmpty,
                      card.isEmpty || operation == "queue-card" || (!after.front.isEmpty && !after.back.isEmpty) else {
                    throw row.error("missing proposed content")
                }
            }
            if card.isEmpty, before?.front.isEmpty == false || before?.back.isEmpty == false ||
                after?.front.isEmpty == false || after?.back.isEmpty == false {
                throw row.error("unexpected stack faces")
            }
        }

        var label: String {
            switch operation {
            case "create-stack": "Create stack"
            case "rename-stack": "Rename stack"
            case "delete-stack": "Delete stack"
            case "create-card": "Add card"
            case "edit-card": "Update card"
            case "delete-card": "Delete card"
            case "queue-card": "Add to review queue"
            default: operation
            }
        }
    }

    private enum Target: Hashable {
        case stack(String)
        case card(String, String)
    }

    let ok: Bool
    let complete: Bool
    let reason: String
    let digest: String
    let diffs: [Diff]

    init(_ json: JSONValue, owner: Ship) throws(SeerDecodeError) {
        let root = SeerCursor(json)
        let status = try root.field("status").string()
        let validation = try root.field("validation_status").string()
        ok = validation == "ok"
        reason = try root.field("reason").string()
        complete = try root.field("complete").bool()
        digest = try SeerClient.evidenceReference(root.field("digest").string())
        guard try root.field("schema_version").count() == 3,
              status == (complete ? validation : "limit-exceeded"),
              ok == (reason == "ok"), !ok || digest != "0x0",
              try root.field("detail_ref").string() == digest,
              try root.field("learning_state").string() == "preserved-for-surviving-cards",
              try root.field("automatic_grades").count() == 0 else { throw root.error("unsupported plan preview") }

        let refs = try root.field("affected").array()
        let rows = try root.field("diffs").array()
        let affectedCount = try root.field("affected_count").count()
        let diffCount = try root.field("diff_count").count()
        guard affectedCount <= 256, diffCount <= 256, affectedCount >= refs.count, diffCount >= rows.count,
              try root.field("omitted_affected").count() == affectedCount - refs.count,
              try root.field("omitted_diffs").count() == diffCount - rows.count,
              !complete || (affectedCount == refs.count && diffCount == rows.count) else { throw root.error("inconsistent plan detail counts") }

        var affected = Set<Target>()
        for ref in refs {
            let scope = try ref.field("scope").string()
            let id = try ref.field("id").string()
            let target: Target
            switch try ref.field("kind").string() {
            case "stack" where scope == "root": target = .stack(try seerInboxID(id))
            case "card": target = .card(try seerInboxID(scope), try ItemName(stored: id).rawValue)
            default: throw ref.error("unsupported affected entity")
            }
            guard try ref.field("owner").ship() == owner, affected.insert(target).inserted else {
                throw ref.error("wrong owner or duplicate affected entity")
            }
        }
        var decoded: [Diff] = []
        var covered = Set<Target>()
        var edited = Set<Target>()
        for (index, row) in rows.enumerated() {
            let diff = try Diff(row, index: index)
            let target: Target = diff.card.isEmpty ? .stack(diff.stack) : .card(diff.stack, diff.card)
            guard edited.insert(target).inserted else { throw row.error("duplicate plan target") }
            covered.insert(.stack(diff.stack))
            covered.insert(target)
            decoded.append(diff)
        }
        if complete, ok, decoded.isEmpty || covered != affected { throw root.error("missing plan effects") }
        diffs = decoded
    }

    var approvable: Bool { ok && complete }

    func matches(_ proposal: SeerProposal) -> Bool {
        guard approvable, diffs.count == 1, let diff = diffs.first, let face = diff.after else { return false }
        return diff.operation == "create-card" && diff.stack == proposal.stack && diff.card == proposal.card &&
            face.title == proposal.title && face.front == proposal.front && face.back == proposal.back
    }

    func matches(_ change: SeerChange) -> Bool {
        guard approvable, change.target == "library", change.status == "ready", change.plan == digest,
              !change.planOperations.isEmpty else { return false }
        var index = diffs.startIndex
        for operation in change.planOperations {
            guard index < diffs.endIndex, operation.matches(diffs[index]) else { return false }
            index += 1
            // `deletion-diffs` follows each deleted stack with one row per removed card.
            if operation.kind == "delete-stack" {
                while index < diffs.endIndex, diffs[index].operation == "delete-card", diffs[index].stack == operation.stack {
                    index += 1
                }
            }
        }
        return index == diffs.endIndex
    }

    var problem: String? {
        if !ok { return SeerReceipt.problem(reason) }
        if !complete { return "This change is too large to review here. Ask for a smaller plan before approving it." }
        return nil
    }
}
