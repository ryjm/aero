import Foundation
import AeroKit

enum SeerWriteResult: Equatable, Sendable {
    case notSent
    case confirmed(SeerReceipt)
    case refused(SeerReceipt)
    /// The ship refused the answer because its card is no longer the review head, or no longer at the revision the
    /// form cited. Nothing was recorded, and the operation stays refused.
    case cardChanged(SeerReceipt)
    case receiptLimit(SeerReceipt)
    case lookupUnavailable
    case unknown(SeerReceipt?)
    /// The ship answered 404 to the route that checks answers, as a desk without it does (after a downgrade, say),
    /// and the lookup then found no receipt. That delivery recorded nothing, but a miss proves nothing about another
    /// delivery of the same envelope, so the outcome is unknown, like `.unknown` with this miss.
    case checkLost(SeerReceipt)
}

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
            throw code.error("lookup did not return a receipt")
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

    var isExpired: Bool {
        action == "unknown" && status == "replay-expired" && reason == "operation-epoch-expired" && effect == "unknown"
    }

    var isLookupMiss: Bool {
        action == "unknown" && status == "outcome-unknown" && reason == "receipt-not-found" && effect == "unknown"
    }

    func result(for envelope: SeerEnvelope) -> SeerWriteResult {
        guard epoch == envelope.epoch.rawValue, operation == envelope.operation.rawValue else { return .unknown(nil) }
        if action == "unknown" {
            // These are synthesized by the lookup, not acknowledgements of the submitted action.
            if status == "budget-exhausted", reason == "receipt-limit", effect == "none" { return .receiptLimit(self) }
            if isExpired || isLookupMiss { return .unknown(self) }
            return .unknown(nil)
        }
        guard action == envelope.action.receiptAction else { return .unknown(nil) }
        if status == "ok", envelope.action.acceptsSuccess(reason: reason, effect: effect) { return .confirmed(self) }
        if status == "outcome-unknown", effect == "unknown", !isMissing { return .unknown(self) }
        // `+answer-refusal` (desk aa14b17, `app/seer.hoon:1769–1780,2889–2893`): the first statement of
        // `%answered-item`, before anything is logged. A stale card is shown again as the ship has it now. Its third
        // reason, `review-card-misfiled` (the head's row names another card), is no stale card: showing the card again
        // changes nothing, so it is an ordinary refusal below, in the ship's words.
        if action == "answered-item", status == "conflict", effect == "none",
           reason == "review-head-moved" || reason == "review-card-changed" { return .cardChanged(self) }
        switch status {
        case "invalid", "blocked", "conflict", "unauthorized", "budget-exhausted":
            guard effect == "none", !reason.isEmpty, !isUncertain, !isMissing,
                  reason != "operation-digest-conflict", reason != "ok", reason != "no-change" else { return .unknown(nil) }
            return .refused(self)
        default:
            return .unknown(nil)
        }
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
