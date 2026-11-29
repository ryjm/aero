import CryptoKit
import Foundation

/// Inbox projections in the in-process ship. Provider completion is a separate event from the operator POST.
struct FakeSeerInbox {
    typealias Row = [String: Any]
    enum Form: String {
        case begin = "begin-capture", prepare = "prepare-capture", approve = "approve-proposal", reject = "reject-proposal"
        case discard = "discard-capture", deleteCapture = "delete-capture", request = "request-change", start = "start-change"
        case retry = "retry-change", rejectChange = "reject-change", apply = "apply-change", deleteChange = "delete-change"

        func changeID(_ fields: [String: String]) -> String? {
            switch self {
            case .request: FakeSeerInbox.formID("change", fields: fields)
            case .start, .retry, .rejectChange, .apply, .deleteChange: fields["change-id"]
            default: nil
            }
        }
    }

    private static let digits = Array("0123456789abcdefghijklmnopqrstuv".utf8)

    /// The desk prints the full SHA-256 atom as @uv and strips dots, but keeps "0v".
    static func formID(_ prefix: String, fields: [String: String]) -> String {
        let pair = FakeNoun.cell(.cord(fields["idempotency-epoch"]!), .cord(fields["operation-id"]!))
        let hash = SHA256.hash(data: pair.jam())
        var lowFirst: [UInt8] = []
        lowFirst.reserveCapacity(52)
        var buffer = 0, bits = 0
        for byte in hash {
            buffer |= Int(byte) << bits
            bits += 8
            while bits >= 5 {
                lowFirst.append(digits[buffer & 31])
                buffer >>= 5
                bits -= 5
            }
        }
        if bits > 0 { lowFirst.append(digits[buffer]) }
        while lowFirst.count > 1, lowFirst.last == digits[0] { lowFirst.removeLast() }
        return prefix + "-0v" + String(decoding: lowFirst.reversed(), as: UTF8.self)
    }

    static let proposalDigest = "0x1234.abcd", changeDigest = "0x9876.abc1"
    static let suggested = ["title": "Call a gate", "front": "How do you call a gate `inc` with 1?", "back": "`(inc 1)`: the sample is replaced and `$` runs."]
    static let original = ["title": "Gate", "front": "What does `|=` produce?", "back": "A gate: a core with one arm, `$`, and a sample.\n\n`|=  a=@ud  (add a 1)` is a function that adds one."]
    static let edited = original.merging(["back": "A gate."]) { _, new in new }
    private static let date = "~2026.11.23..20.45.00"
    var captures: [String: Row] = [:], changes: [String: Row] = [:], packets: [String: Row] = [:]
    var proposals: [String: [Row]] = [:]
    var incomplete = false
    var currentProposalDigest = proposalDigest
    var proposalDigestAtNextApproval: String?

    func capture(_ id: String, title: String, goal: String, source: String) -> Row {
        ["ref": FakeSeerAI.entityRef(kind: "capture", id: id),
         "capture_id": id, "title": title, "goal": goal, "source": source, "status": "open", "created_by": "operator",
         "created_at": Self.date, "packet_ref": NSNull(), "approved_count": 0, "rejected_count": 0, "proposal_count": 0]
    }

    private func change(_ id: String, target: String, prompt: String, model: [String: String]) -> Row {
        ["ref": FakeSeerAI.entityRef(kind: "change", id: id), "change_id": id, "target": target, "prompt": prompt,
         "model_label": model["label", default: ""], "model_id": model["model_id", default: ""],
         "provider": model["provider", default: ""], "model_role": model["role", default: ""],
         "model": model["model", default: ""], "model_selector": model["selector", default: ""], "status": "draft", "summary": "", "artifact": "",
         "response": "", "plan_digest": NSNull(), "packet_ref": NSNull(), "operations": [], "created_at": Self.date,
         "updated_at": Self.date, "attempt": 0, "work": NSNull(), "citations": []]
    }

    mutating func seed(target: String = "library") {
        let captureID = "capture-1", proposal = "proposal-1"
        captures[captureID] = capture(captureID, title: "How gates work", goal: "Learn what |= builds and how to call it.", source: "Hoon school, lesson 2")
        captures[captureID]?["proposal_count"] = 1
        var row: Row = Self.suggested
        let reference = FakeSeerAI.entityRef(kind: "proposal", id: proposal).merging(["scope": captureID]) { _, new in new }
        row.merge(["ref": reference, "proposal_id": proposal,
                   "stack_id": "hoon-runes", "card_id": "gate-call", "created_by": "Study mini", "created_at": Self.date,
                   "objective": "Recall the call syntax.", "rationale": "Calling is the other half of building.", "source": "lesson 2",
                   "why_new": "No card covers calling yet.", "claim": "", "caveat": "", "packet_ref": "0x123a", "artifact_ref": "0x123b",
                   "citations": [], "preconditions": []]) { _, new in new }
        proposals[captureID] = [row]
        packets["0x123a"] = ["schema_version": 3, "packet_ref": "0x123a", "complete": true, "entries": []]
        changes["change-1"] = change("change-1", target: target, prompt: "Shorten the answers in Hoon runes.", model: FakeSeerAI.studyMini)
        changes["change-1"]?["status"] = "pending"
        finish("change-1")
    }

    mutating func finish(_ id: String) {
        guard changes[id]?["status"] as? String == "pending" else { return }
        changes[id]?["status"] = "ready"
        let attempt = (changes[id]?["attempt"] as? Int ?? 0) + 1
        changes[id]?["attempt"] = attempt
        changes[id]?["work"] = ["attempt": attempt, "execution": "succeeded", "effect": "none", "stop_reason": NSNull()] as Row
        if changes[id]?["target"] as? String == "desk" {
            changes[id]?["artifact"] = "Propose a shorter answer format for future cards."
            changes[id]?["summary"] = "A written proposal for the desk."
        } else {
            changes[id]?["plan_digest"] = Self.changeDigest
            changes[id]?["summary"] = "One answer trimmed to its first sentence."
            changes[id]?["operations"] = [["kind": "edit-card", "stack_id": "hoon-runes", "card_id": "bartis", "title": "Gate", "front": Self.original["front"]!, "back": "A gate.", "original_title": "Gate", "original_front": Self.original["front"]!, "original_back": Self.original["back"]!]]
        }
    }

    func preview(_ path: String, owner: String) -> Row? {
        let parts = path.split(separator: "/").map(String.init)
        guard parts.last == "262.144.json" else { return nil }
        let change: Bool
        if parts.count == 6, parts[3] == "preview-change", let row = changes[parts[4]], row["target"] as? String == "library", row["status"] as? String == "ready" { change = true }
        else if parts.count == 7, parts[3] == "preview-proposal", proposals[parts[4]]?.contains(where: { $0["proposal_id"] as? String == parts[5] }) == true { change = false }
        else { return nil }
        let id = change ? "bartis" : "gate-call", digest = change ? Self.changeDigest : currentProposalDigest
        let affected = [["kind": "stack", "owner": owner, "scope": "root", "id": "hoon-runes"],
                        ["kind": "card", "owner": owner, "scope": "hoon-runes", "id": id]]
        let diff: Row = ["operation": change ? "edit-card" : "create-card", "stack_id": "hoon-runes", "card_id": id,
                         "before": change ? Self.original as Any : NSNull(), "after": change ? Self.edited : Self.suggested,
                         "review_effect": change ? "unchanged" : "queued", "learning_state": "preserved"]
        return ["schema_version": 3, "status": incomplete ? "limit-exceeded" : "ok", "validation_status": "ok", "reason": "ok",
                "digest": digest, "detail_ref": digest, "complete": !incomplete, "affected_count": 2, "diff_count": 1,
                "affected": affected, "diffs": incomplete ? [] : [diff], "omitted_affected": 0, "omitted_diffs": incomplete ? 1 : 0,
                "learning_state": "preserved-for-surviving-cards", "automatic_grades": 0]
    }

    mutating func perform(_ form: Form, fields: [String: String], model: [String: String]?, notes: [FakeSeerAI.Source]) -> (String, String) {
        let captureID = fields["capture", default: ""], changeID = form.changeID(fields) ?? ""
        let blocked = ("blocked", "action-not-applicable")
        switch form {
        case .begin:
            let id = Self.formID("capture", fields: fields)
            captures[id] = capture(id, title: fields["title", default: ""], goal: fields["goal", default: ""], source: fields["source", default: ""])
        case .prepare:
            guard captures[captureID]?["status"] as? String == "open", let model else { return blocked }
            let ref = FakeSeerAI.reference(FakeSeerAI.formKey(fields))
            let entries: [Row] = notes.filter { $0.active && $0.scope == .capture(captureID) }.map {
                let selected = fields["context-" + $0.id] == "1", allowed = $0.allowed.contains(model["provider", default: ""])
                return ["source_id": $0.id, "label": $0.label, "snapshot_ref": $0.snapshot as Any? ?? NSNull(),
                        "inclusion": selected && allowed ? "mandatory" as Any : NSNull(), "reason": selected && allowed ? NSNull() as Any : (selected ? "egress-denied" : "excluded"),
                        "included_bytes": selected && allowed ? $0.text.utf8.count : 0]
            }
            let denied = entries.contains { $0["reason"] as? String == "egress-denied" }
            packets[ref] = ["schema_version": 3, "packet_ref": ref, "complete": entries.allSatisfy { $0["reason"] is NSNull },
                            "blocked_reason": denied ? "egress-denied" as Any : NSNull(), "entries": entries]
            captures[captureID]?["packet_ref"] = ref
        case .approve, .reject:
            guard let index = proposals[captureID]?.firstIndex(where: { $0["proposal_id"] as? String == fields["proposal"] }) else { return blocked }
            if form == .approve && fields["digest"] != currentProposalDigest { return ("conflict", "plan-digest-mismatch") }
            proposals[captureID]?.remove(at: index)
            let count = proposals[captureID]?.count ?? 0, key = form == .approve ? "approved_count" : "rejected_count"
            let previous = captures[captureID]?[key] as? Int ?? 0
            captures[captureID]?[key] = previous + 1
            captures[captureID]?["proposal_count"] = count
            captures[captureID]?["status"] = count == 0 ? "complete" : "open"
        case .discard:
            guard captures[captureID] != nil else { return blocked }
            let rejected = (captures[captureID]?["rejected_count"] as? Int ?? 0) + (proposals[captureID]?.count ?? 0)
            captures[captureID]?["rejected_count"] = rejected
            proposals[captureID] = []
            captures[captureID]?["proposal_count"] = 0
            captures[captureID]?["status"] = "complete"
        case .deleteCapture:
            guard captures[captureID]?["status"] as? String == "complete" else { return blocked }
            captures[captureID] = nil
            proposals[captureID] = nil
        case .request:
            guard let model else { return blocked }
            changes[changeID] = change(changeID, target: fields["target", default: "library"], prompt: fields["prompt", default: ""], model: model)
        case .start, .retry:
            guard changes[changeID]?["status"] as? String == (form == .start ? "draft" : "failed") else { return blocked }
            changes[changeID]?["status"] = "pending"
            let attempt = changes[changeID]?["attempt"] as? Int ?? 0
            changes[changeID]?["work"] = ["attempt": attempt, "execution": "queued", "effect": "none", "stop_reason": NSNull()] as Row
            changes[changeID]?["response"] = ""
        case .apply:
            guard let row = changes[changeID], row["target"] as? String == "library", row["status"] as? String == "ready" else { return blocked }
            guard fields["digest"] == Self.changeDigest, fields["digest"] == row["plan_digest"] as? String else { return ("conflict", "plan-digest-mismatch") }
            changes[changeID]?["status"] = "applied"
            changes[changeID]?["response"] = "Plan applied after approval."
        case .rejectChange:
            guard let status = changes[changeID]?["status"] as? String, ["ready", "draft", "failed"].contains(status) else { return blocked }
            changes[changeID]?["status"] = "rejected"
            changes[changeID]?["response"] = "Request rejected."
        case .deleteChange:
            guard let status = changes[changeID]?["status"] as? String, ["applied", "rejected", "failed"].contains(status) else { return blocked }
            changes[changeID] = nil
        }
        return ("ok", "ok")
    }
}
