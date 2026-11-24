import Foundation
import AeroKit

/// `receipt-json` from `GET /apps/seer/operation-result` (`desk/lib/seer-effects.hoon`). The ship returns a receipt for every lookup; a miss is `outcome-unknown` / `receipt-not-found`.
struct SeerReceipt: Equatable, Sendable {
    let epoch: String
    let operation: String
    let action: String
    let status: String
    let reason: String
    let effect: String
    let authority: String?
    let revision: Int?
    let observedAt: String?

    init(epoch: String, operation: String, action: String, status: String, reason: String, effect: String,
         authority: String? = nil, revision: Int? = nil, observedAt: String? = nil) {
        self.epoch = epoch
        self.operation = operation
        self.action = action
        self.status = status
        self.reason = reason
        self.effect = effect
        self.authority = authority
        self.revision = revision
        self.observedAt = observedAt
    }

    init(_ json: JSONValue) throws(SeerDecodeError) {
        let root = SeerCursor(json)
        if let code = try root.optional("code"), try root.optional("status") == nil {
            throw code.error("receipt lookup refused: \(try code.string())")
        }
        epoch = try root.field("idempotency_epoch").string()
        operation = try root.field("operation_id").string()
        action = try root.field("action").string()
        status = try root.field("status").string()
        reason = try root.field("reason").string()
        effect = try root.field("effect").string()
        authority = try root.optional("authority")?.string()
        if let revision = try root.optional("revision") {
            self.revision = try revision.count()
        } else {
            revision = nil
        }
        observedAt = try root.optional("observed_at")?.string()
    }

    var isOK: Bool { status == "ok" }
    var changedNothing: Bool { isOK && reason == "no-change" }
    var isUncertain: Bool { effect == "unknown" || status == "outcome-unknown" || reason == "outcome-unknown" }
    var isMissing: Bool { reason == "receipt-not-found" || reason == "operation-epoch-expired" }

    /// `operation-title`.
    var title: String { SeerOutcomeText.titles[action] ?? SeerOutcomeText.titleDefault }

    /// `operation-outcome`.
    var outcome: String {
        if isMissing { return Self.problem(reason) }
        if isUncertain { return Self.problem("outcome-unknown") }
        if !isOK { return Self.problem(reason) }
        if reason == "no-change" { return Self.problem("no-change") }
        if let text = SeerOutcomeText.outcomes[action] { return text }
        switch effect {
        case "staged": return SeerOutcomeText.stagedOutcome
        case "committed": return SeerOutcomeText.committedOutcome
        default: return SeerOutcomeText.recordedOutcome
        }
    }

    /// `operation-state`, the short chip text.
    var state: String {
        if isMissing { return "Result unavailable" }
        if isUncertain { return "Outcome uncertain" }
        if !isOK { return SeerOutcomeText.statusStates[status] ?? SeerOutcomeText.statusStateDefault }
        if reason == "no-change" { return "No change needed" }
        if effect == "staged" { return "Needs review" }
        if effect == "committed" { return "Completed" }
        return SeerOutcomeText.actionStates[action] ?? SeerOutcomeText.actionStateDefault
    }

    /// `problem-description`.
    static func problem(_ reason: String) -> String {
        SeerOutcomeText.problems[reason] ?? SeerOutcomeText.problemDefault
    }
}
