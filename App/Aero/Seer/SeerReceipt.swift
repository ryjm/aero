import Foundation
import AeroKit

enum SeerWriteResult: Equatable, Sendable {
    case notSent
    case confirmed(SeerReceipt)
    case refused(SeerReceipt)
    /// The ship refused the answer because its card is no longer the review head, or no longer at the revision the
    /// form cited. Nothing was recorded, and the operation stays refused.
    case cardChanged(SeerReceipt)
    /// The ship refused the answer because grading its card would change another card: the head's stored row is
    /// missing or names another card (`review-card-misfiled`), or the review slot under its name holds another card
    /// (`review-slot-taken`). Nothing was recorded, and a fresh answer to the card at that revision is refused the same
    /// way until those rows change.
    case cardNotGradable(SeerReceipt)
    case receiptLimit(SeerReceipt)
    case lookupUnavailable
    case unknown(SeerReceipt?)
    /// The ship answered 404 to the route that checks answers, as a desk without it does (after a downgrade, say), and
    /// the lookup after it settled nothing: this is that lookup's result, a miss, no reply yet or an unreadable one. That
    /// delivery recorded nothing, but a miss proves nothing about another delivery of the same envelope, so the outcome
    /// is unknown. The 404 stays with the pending answer whatever later lookups find, until a matched result.
    indirect case checkLost(SeerWriteResult)
}

/// A rejection of the form and a rejection of its receipt GET have different consequences.
enum SeerRequestProblem: Equatable, Sendable {
    case permission, unsupported, format, cancelled, closed, unavailable

    init(_ error: any Error) {
        switch error {
        case AeroError.notAuthenticated, AeroError.unauthorized, AeroError.forbidden,
             AeroError.http(status: 401, body: _), AeroError.http(status: 403, body: _):
            self = .permission
        case let error as AeroError where error.isCredentialRejection: self = .permission
        case AeroError.http(status: 404, body: _), AeroError.http(status: 405, body: _): self = .unsupported
        case is SeerDecodeError, AeroError.invalidJSON: self = .format
        case is CancellationError: self = .cancelled
        case AeroError.closed: self = .closed
        default: self = .unavailable
        }
    }

    var message: String {
        switch self {
        case .permission: "This ship did not accept the saved sign-in. Sign in to the ship again."
        case .unsupported: "This ship does not support the requested Seer route."
        case .format: "This ship’s Seer data cannot be read in the app."
        case .cancelled: "The request was cancelled."
        case .closed: "Seer closed."
        case .unavailable: "Seer could not be reached. Check your connection, then try again."
        }
    }
}

/// Activity's technical details are not preconditions for confirming a grade or a change.
struct SeerActivityRecord: Equatable, Sendable {
    let receipt: SeerReceipt
    let digest: String?
    let plan: String?
    let attempt: Int?

    init(_ json: JSONValue) throws(SeerDecodeError) {
        receipt = try SeerReceipt(json)
        let root = SeerCursor(json)
        digest = try root.optional("payload_digest")?.string()
        plan = try root.optional("plan_digest")?.string()
        attempt = try root.optional("attempt")?.count()
    }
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
    let plan: String?
    let acceptedQuestionID: String?

    init(epoch: String, operation: String, action: String, status: String, reason: String, effect: String,
         authority: String? = nil, revision: Int? = nil, observedAt: String? = nil, plan: String? = nil) {
        self.epoch = epoch
        self.operation = operation
        self.action = action
        self.status = status
        self.reason = reason
        self.effect = effect
        self.authority = authority
        self.revision = revision
        self.observedAt = observedAt
        self.plan = plan
        acceptedQuestionID = nil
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
        if status == "ok", action == "ask-card" || action == "retry-card-question",
           let work = try? root.field("work_ref"), (try? work.field("kind").string()) == "question",
           (try? work.field("scope").string()) == "root" {
            acceptedQuestionID = try? work.field("id").string()
        } else {
            acceptedQuestionID = nil
        }
        // Only an approval uses the plan as receipt evidence. Other writes don't depend on Activity metadata.
        plan = action == "approve-proposal" || action == "apply-change" ? try root.optional("plan_digest")?.string() : nil
    }

    var isExpired: Bool {
        action == "unknown" && status == "replay-expired" && reason == "operation-epoch-expired" && effect == "unknown"
    }

    var isLookupMiss: Bool {
        action == "unknown" && status == "outcome-unknown" && reason == "receipt-not-found" && effect == "unknown"
    }

    func result(for envelope: SeerEnvelope) -> SeerWriteResult {
        result(for: envelope.action, epoch: envelope.epoch, operation: envelope.operation)
    }

    func result(for expected: SeerAction, epoch expectedEpoch: SeerEpoch, operation expectedID: SeerOperationID) -> SeerWriteResult {
        let digest: String? = if case let .inbox(form) = expected { form.approvalDigest } else { nil }
        return result(forAction: expected.receiptAction, epoch: expectedEpoch, operation: expectedID,
                      approvalDigest: digest, acceptsSuccess: expected.acceptsSuccess)
    }

    func result(forAction expectedAction: String, epoch expectedEpoch: SeerEpoch, operation expectedID: SeerOperationID,
                approvalDigest: String? = nil, acceptsSuccess: (String, String) -> Bool) -> SeerWriteResult {
        guard epoch == expectedEpoch.rawValue, operation == expectedID.rawValue else { return .unknown(nil) }
        if action == "unknown" {
            // These are synthesized by the lookup, not acknowledgements of the submitted action.
            if status == "budget-exhausted", reason == "receipt-limit", effect == "none" { return .receiptLimit(self) }
            if isExpired || isLookupMiss { return .unknown(self) }
            return .unknown(nil)
        }
        guard action == expectedAction else { return .unknown(nil) }
        if let expected = approvalDigest, plan != expected {
            // The desk retains these two refusals before assigning the plan digest.
            if plan == nil, effect == "none",
               (status == "invalid" && reason == "action-trapped") || (status == "budget-exhausted" && reason == "affected-limit") {
                return .refused(self)
            }
            return .unknown(nil)
        }
        if status == "ok", acceptsSuccess(reason, effect) { return .confirmed(self) }
        if status == "outcome-unknown", effect == "unknown", !isMissing { return .unknown(self) }
        // `+answer-refusal` (desk 44815e8, `app/seer.hoon:1762–1776,2900`) and its last check, `+misaddressed-grade`
        // (`lib/seer.hoon:442–466`): the first statement of `%answered-item`, before anything is logged, in this order. A
        // stale card is shown again as the ship has it now. A misfiled head, or one whose review slot holds another card,
        // is current: shown again, it is refused again, so it is not gradable here.
        if action == "answered-item", status == "conflict", effect == "none" {
            if reason == "review-head-moved" || reason == "review-card-changed" { return .cardChanged(self) }
            if reason == "review-card-misfiled" || reason == "review-slot-taken" { return .cardNotGradable(self) }
        }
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
