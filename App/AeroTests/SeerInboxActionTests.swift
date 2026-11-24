import Foundation
import Testing
@testable import Aero
@testable import AeroKit

@Test func seerInboxBindsEveryBrowserFormAndNeverReplaysAnApproval() throws {
    let epoch = try #require(SeerEpoch("~2026.11.23"))
    let forms: [(SeerInboxAction, String, [String: String])] = [
        (.beginCapture(title: "Maps", goal: "Read a bearing", source: "Notebook"), "begin-capture", ["title": "Maps", "goal": "Read a bearing", "source": "Notebook"]),
        (.prepareCapture("draft", model: "mini", sources: ["ctx-x"], maxBytes: 8192, excerptBytes: 2048), "prepare-capture", ["capture": "draft", "model": "mini", "max-bytes": "8192", "excerpt-bytes": "2048", "context-ctx-x": "1"]),
        (.approveProposal(capture: "draft", proposal: "bearing", digest: "0x12.abcd"), "approve-proposal", ["capture": "draft", "proposal": "bearing", "digest": "0x12.abcd"]),
        (.rejectProposal(capture: "draft", proposal: "bearing", reason: ""), "reject-proposal", ["capture": "draft", "proposal": "bearing", "reason": ""]),
        (.rejectProposal(capture: "draft", proposal: "bearing", reason: "Duplicate"), "reject-proposal", ["capture": "draft", "proposal": "bearing", "reason": "Duplicate"]),
        (.discardCapture("draft"), "discard-capture", ["capture": "draft"]), (.deleteCapture("draft"), "delete-capture", ["capture": "draft"]),
        (.requestChange(prompt: "Improve labels", target: "desk", model: "mini"), "request-change", ["start": "false", "prompt": "Improve labels", "target": "desk", "model": "mini"]),
        (.startChange("change"), "start-change", ["change-id": "change"]), (.retryChange("change"), "retry-change", ["change-id": "change"]),
        (.applyChange("change", digest: "0x12.abcd"), "apply-change", ["change-id": "change", "digest": "0x12.abcd"]),
        (.rejectChange("change"), "reject-change", ["change-id": "change"]), (.deleteChange("change"), "delete-change", ["change-id": "change"]),
    ]
    for (action, route, fields) in forms {
        let envelope = try SeerEnvelope(action: .inbox(action), epoch: epoch)
        let id = envelope.operation.rawValue
        #expect(envelope.postRoute.target == "/apps/seer/actions/" + route)
        #expect(SeerTestShip.decode(envelope.body) == fields.merging(["operation-id": id, "idempotency-epoch": epoch.rawValue]) { _, value in value })
        let miss = SeerReceipt(epoch: epoch.rawValue, operation: id, action: "unknown", status: "outcome-unknown", reason: "receipt-not-found", effect: "unknown")
        #expect(!envelope.canReplay(after: miss))
        if let digest = fields["digest"] {
            func receipt(_ plan: String?, status: String = "ok", reason: String = "ok", effect: String = "committed") -> SeerReceipt {
                SeerReceipt(epoch: epoch.rawValue, operation: id, action: route, status: status, reason: reason, effect: effect, plan: plan)
            }
            let ok = receipt(digest), stale = receipt(digest, status: "conflict", reason: "plan-digest-mismatch", effect: "none")
            #expect(ok.result(for: envelope) == .confirmed(ok))
            #expect(stale.result(for: envelope) == .refused(stale))
            #expect(receipt(nil).result(for: envelope) == .unknown(nil))
            #expect(receipt("0xd").result(for: envelope) == .unknown(nil))
            #expect(receipt(digest, effect: "staged").result(for: envelope) == .unknown(nil))
            for (status, reason) in [("invalid", "action-trapped"), ("budget-exhausted", "affected-limit")] {
                let refused = receipt(nil, status: status, reason: reason, effect: "none")
                #expect(refused.result(for: envelope) == .refused(refused))
                #expect(receipt("0xd", status: status, reason: reason, effect: "none").result(for: envelope) == .unknown(nil))
                #expect(receipt(nil, status: status, reason: reason, effect: "committed").result(for: envelope) == .unknown(nil))
            }
            #expect(receipt(nil, status: "conflict", reason: "plan-digest-mismatch", effect: "none").result(for: envelope) == .unknown(nil))
        }
    }
}
