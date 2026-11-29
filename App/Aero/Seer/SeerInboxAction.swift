import AeroKit
import CryptoKit
import Foundation

enum SeerInboxCreation: String {
    case capture = "begin-capture"
    case change = "request-change"

    func route(for confirmed: SeerReceipt) -> SeerRoute? {
        guard confirmed.action == rawValue else { return nil }
        // +form-id hashes the printed epoch and operation as two distinct cords, not a parsed date or UUID.
        let pair = SeerNoun.cell(.cord(confirmed.epoch), .cord(confirmed.operation))
        let digest = SHA256.hash(data: pair.jam())
        let suffix = SeerAura.uv(Array(digest)).replacingOccurrences(of: ".", with: "")
        switch self {
        case .capture: return .capture("capture-" + suffix)
        case .change: return .change("change-" + suffix)
        }
    }
}

enum SeerInboxAction: Equatable, Sendable {
    case beginCapture(title: String, goal: String, source: String)
    case prepareCapture(String, model: String, sources: [String], maxBytes: Int, excerptBytes: Int)
    case approveProposal(capture: String, proposal: String, digest: String)
    case rejectProposal(capture: String, proposal: String, reason: String)
    case discardCapture(String), deleteCapture(String)
    case requestChange(prompt: String, target: String, model: String)
    case startChange(String), retryChange(String), rejectChange(String), deleteChange(String)
    case cancelChange(String, operator: Ship)
    case applyChange(String, digest: String)

    var route: String {
        switch self {
        case .beginCapture: SeerInboxCreation.capture.rawValue
        case .prepareCapture: "prepare-capture"
        case .approveProposal: "approve-proposal"
        case .rejectProposal: "reject-proposal"
        case .discardCapture: "discard-capture"
        case .deleteCapture: "delete-capture"
        case .requestChange: SeerInboxCreation.change.rawValue
        case .startChange: "start-change"
        case .retryChange: "retry-change"
        case .cancelChange: "cancel-work"
        case .rejectChange: "reject-change"
        case .deleteChange: "delete-change"
        case .applyChange: "apply-change"
        }
    }

    var approvalDigest: String? {
        switch self {
        case let .approveProposal(_, _, digest), let .applyChange(_, digest): digest
        default: nil
        }
    }

    var isFormAddressable: Bool {
        func term(_ raw: String) -> Bool { (try? Term(raw)) != nil }
        if let approvalDigest, (try? SeerClient.evidenceReference(approvalDigest)) == nil { return false }
        switch self {
        case .beginCapture: return true
        case let .requestChange(_, target, model): return (target == "library" || target == "desk") && term(model)
        case let .cancelChange(id, _): return term(id)
        case let .prepareCapture(id, model, sources, _, _): return term(id) && term(model) && sources.allSatisfy(term)
        case let .approveProposal(capture, proposal, _), let .rejectProposal(capture, proposal, _): return term(capture) && term(proposal)
        case let .discardCapture(id), let .deleteCapture(id), let .startChange(id), let .retryChange(id), let .rejectChange(id), let .deleteChange(id), let .applyChange(id, _): return term(id)
        }
    }

    func acceptsSuccess(reason: String, effect: String) -> Bool {
        if case .cancelChange = self, reason == "no-change" { return effect == "none" }
        guard reason == "ok" else { return false }
        switch self {
        case .approveProposal: return effect == "committed"
        case .applyChange: return effect == "committed" || effect == "none"
        default: return effect == "none"
        }
    }

    var fields: SeerForm {
        switch self {
        case let .beginCapture(title, goal, source):
            SeerForm([("title", title), ("goal", goal), ("source", source)])
        case let .prepareCapture(id, model, sources, total, excerpt):
            SeerForm([("capture", id), ("model", model), ("max-bytes", String(total)), ("excerpt-bytes", String(excerpt))]
                     + sources.map { ("context-" + $0, "1") })
        case let .approveProposal(capture, proposal, digest):
            SeerForm([("capture", capture), ("proposal", proposal), ("digest", digest)])
        case let .rejectProposal(capture, proposal, reason):
            SeerForm([("capture", capture), ("proposal", proposal), ("reason", reason)])
        case let .discardCapture(id), let .deleteCapture(id): SeerForm([("capture", id)])
        case let .requestChange(prompt, target, model):
            SeerForm([("start", "false"), ("prompt", prompt), ("target", target), ("model", model)])
        case let .startChange(id), let .retryChange(id), let .rejectChange(id), let .deleteChange(id): SeerForm([("change-id", id)])
        case let .cancelChange(id, owner):
            SeerForm([("work-kind", "change"), ("work-owner", owner.name), ("work-scope", "root"), ("work-id", id), ("return", "inbox")])
        case let .applyChange(id, digest): SeerForm([("change-id", id), ("digest", digest)])
        }
    }
}

extension SeerAction {
    /// Inbox may submit its own forms and sources attached to the displayed draft. Never a card request.
    var isInboxCommand: Bool {
        switch self {
        case .inbox: return true
        case let .assistant(request):
            let scope: SeerSource.Scope
            switch request {
            case let .addSource(target, _, _): scope = target
            case let .removeSource(row), let .renameSource(row, _), let .shareSource(row, _), let .retrySource(row), let .refreshSource(row):
                scope = row.scope
            case .askCard, .cancelQuestion, .deleteQuestion, .retryQuestion: return false
            }
            switch scope { case .capture, .change: return true; case .stack: return false }
        default: return false
        }
    }
}
