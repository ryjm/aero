import AeroKit
import Foundation
import Testing
@testable import Aero

private func inboxJSON(_ raw: String) throws -> JSONValue { try JSONValue.parse(Data(raw.utf8)) }

private let previewWire = #"""
{"schema_version":3,"status":"ok","validation_status":"ok","reason":"ok","digest":"0x1234.abcd","detail_ref":"0x1234.abcd",
 "complete":true,"affected_count":2,"diff_count":1,"omitted_affected":0,"omitted_diffs":0,
 "affected":[{"kind":"stack","owner":"~zod","scope":"root","id":"gates"},{"kind":"card","owner":"~zod","scope":"gates","id":"call"}],
 "diffs":[{"operation":"create-card","stack_id":"gates","card_id":"call","before":null,
           "after":{"title":"Call a gate","front":";author: ~zod;>\nCall inc?","back":"(inc 1)"},"review_effect":"queued","learning_state":"preserved"}],
 "learning_state":"preserved-for-surviving-cards","automatic_grades":0}
"""#

private let proposalWire = #"""
{"ref":{"kind":"proposal","owner":"~zod","scope":"draft-a","id":"suggestion"},"proposal_id":"suggestion","stack_id":"gates","card_id":"call",
 "title":"Call a gate","front":"Call inc?","back":"(inc 1)","rationale":"Practice","created_by":"Example model","packet_ref":"0x2",
 "objective":"Recall the call syntax","source":"Lesson 2","claim":"Example invocation","why_new":"First example","caveat":"For atoms",
 "citations":[{"snapshot_ref":"0x4","start":2,"end":6,"quote":"gate"}]}
"""#

private let changeWire = #"""
{"change_id":"change-a","target":"library","prompt":"Simplify gate","status":"ready","summary":"Shorten the answer","response":"done","artifact":"",
 "plan_digest":"0x1234.abcd","model_label":"Example model","packet_ref":"0x7","citations":[],"updated_at":"~2026.11.23..21.15.00",
 "operations":[{"kind":"edit-card","stack_id":"gates","card_id":"call","title":"Gate","front":"What?","back":"A core","original_title":"The gate","original_front":"What?","original_back":"A core with one arm"}],
 "work":{"attempt":1,"execution":"succeeded","effect":"committed","stop_reason":null}}
"""#

/// Only the named, ship-relative JSON reads are available. A detail read cannot satisfy a metadata request.
private actor InboxPages: ShipAccess {
    let pages: [ShipPath: JSONValue]
    init(_ pages: [ShipPath: JSONValue]) { self.pages = pages }
    func fetchJSON(path: ShipPath) async throws -> JSONValue {
        guard let page = pages[path] else { throw AeroError.invalidPath(path.wire) }
        return page
    }
    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse { throw AeroError.closed }
    func scry(app: Term, path: ShipPath) async throws -> JSONValue { throw AeroError.closed }
    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription { throw AeroError.closed }
    func unsubscribe(_ subscription: Subscription) async throws { throw AeroError.closed }
}

private func path(_ query: SeerReadQuery) throws -> ShipPath { try ShipPath("/~/scry/seer\(query.path.wire).json") }
private func page(_ key: String, _ rows: [JSONValue], next: String? = nil) -> JSONValue {
    .object(["schema_version": .int(3), "status": .string("ok"), "complete": .bool(next == nil), "omissions": .array([]),
             "next_cursor": next.map(JSONValue.string) ?? .null, key: .array(rows)])
}

struct SeerInboxReadTests {
    @Test func inboxCountUsesOnlyMetadataAndIncludesEveryPage() async throws {
        let pages = try InboxPages([
            path(.init(kind: .capture)): page("captures", [.object(["proposal_count": .int(2)])], next: "0v3"),
            path(.init(kind: .capture, cursor: "0v3")): page("captures", [.object(["proposal_count": .int(3)])]),
            path(.init(kind: .change)): page("changes", ["ready", "draft", "failed", "applied", "rejected"].map { .object(["status": .string($0)]) }),
        ])
        let client = SeerClient(access: pages, our: try #require(Ship("~zod")))
        #expect(try await client.inboxCount() == 8)
    }

    @Test func scopedDraftAndChangeDetailsKeepSourceEvidenceAndWork() async throws {
        let draft = try inboxJSON(#"{"capture_id":"draft-a","title":"Gates","goal":"Call a gate","source":"Lesson 2","created_by":"student","created_at":"~2026.11.23..21.00.00","status":"open","packet_ref":"0x2","approved_count":1,"rejected_count":2,"proposal_count":3}"#)
        let proposal = try inboxJSON(proposalWire)
        let change = try inboxJSON(changeWire)
        let earlier = try seerReplacing(seerReplacing(change, ["change_id"], with: .string("change-b")), ["updated_at"], with: .string("~2026.11.23..20.00.00"))
        let pages = try InboxPages([
            path(.init(kind: .capture, detail: true)): page("captures", [draft]),
            path(.init(kind: .capture, id: "draft-a", detail: true)): page("captures", [draft]),
            path(.init(kind: .proposal, stack: "draft-a", detail: true)): page("proposals", [proposal]),
            path(.init(kind: .change, detail: true)): page("changes", [earlier, change]),
            path(.init(kind: .change, id: "change-a", detail: true)): page("changes", [change]),
        ])
        let client = SeerClient(access: pages, our: try #require(Ship("~zod")))
        #expect(try await client.captures().map(\.id) == ["draft-a"])
        let capture = try #require(try await client.capture("draft-a"))
        #expect(capture.goal == "Call a gate" && capture.open && capture.packet == "0x2")
        #expect(capture.approved == 1 && capture.rejected == 2 && capture.proposals == 3)
        let suggestion = try #require(try await client.proposals(capture: "draft-a").first)
        #expect(suggestion.createdBy == "Example model" && suggestion.packet == capture.packet && suggestion.whyNew == "First example")
        let citation = try #require(suggestion.citations?.first)
        #expect(citation.snapshot == "0x4" && citation.quote == "gate" && citation.start == 2 && citation.end == 6)
        #expect(try await client.changes().map(\.id) == ["change-a", "change-b"])
        let request = try #require(try await client.change("change-a"))
        #expect(request.pill == "Ready to review" && request.plan == "0x1234.abcd" && request.operations == 1)
        #expect(request.packet == "0x7" && request.work?.effect == "committed" && request.citations == [])
        let absent = try SeerChange(SeerCursor(seerReplacing(change, ["citations"], with: nil)))
        #expect(absent.citations == nil)
    }

    @Test func scopedReadsRefuseUnrelatedRowsAndPathTerms() async throws {
        let pages = try InboxPages([
            path(.init(kind: .proposal, stack: "other-draft", detail: true)): page("proposals", [inboxJSON(proposalWire)]),
            path(.init(kind: .change, id: "other-change", detail: true)): page("changes", [inboxJSON(changeWire)]),
        ])
        let client = SeerClient(access: pages, our: try #require(Ship("~zod")))
        await #expect(throws: SeerDecodeError.self) { try await client.proposals(capture: "other-draft") }
        await #expect(throws: SeerDecodeError.self) { try await client.change("other-change") }
        for invalid in ["a/../b", "", "9wrong", "a?path=b", String(repeating: "x", count: 129)] {
            await #expect(throws: SeerDecodeError.self) { try await client.previewChange(invalid) }
            await #expect(throws: SeerDecodeError.self) { try await client.previewProposal(capture: "draft-a", proposal: invalid) }
            await #expect(throws: SeerDecodeError.self) { try await client.capture(invalid) }
        }
    }

    @Test func previewGETsPreserveReviewableEffectsAndMatchTheDisplayedProposal() async throws {
        let response = WorkbenchTestAccess.json(previewWire)
        let access = WorkbenchTestAccess([response, response])
        let owner = try #require(Ship("~zod"))
        let client = SeerClient(access: access, our: owner)
        let preview = try await client.previewProposal(capture: "draft-a", proposal: "suggestion")
        let proposal = try SeerProposal(SeerCursor(inboxJSON(proposalWire)))
        #expect(preview.approvable && preview.matches(proposal) && preview.problem == nil && preview.digest == "0x1234.abcd")
        let diff = try #require(preview.diffs.first)
        #expect(diff.stack == "gates" && diff.card == "call" && diff.label == "Add card" && diff.before == nil)
        #expect(diff.after?.title == "Call a gate" && diff.after?.front == "Call inc?" && diff.after?.back == "(inc 1)")
        #expect(diff.reviewEffect == "queued" && diff.learningState == "preserved")
        #expect(try await client.previewChange("change-a") == preview)
        #expect(await access.calls == [WorkbenchCall(request: .get, path: try ShipPath("/~/scry/seer/preview-proposal/draft-a/suggestion/262.144.json")),
                                       WorkbenchCall(request: .get, path: try ShipPath("/~/scry/seer/preview-change/change-a/262.144.json"))])
        let wire = try inboxJSON(previewWire)
        let changed = try SeerPlanPreview(seerReplacing(wire, ["diffs", "0", "after", "back"], with: .string("Updated")), owner: owner)
        #expect(changed != preview && changed.diffs != preview.diffs && !changed.matches(proposal))
        var edit = try seerReplacing(wire, ["diffs", "0", "operation"], with: .string("edit-card"))
        edit = try seerReplacing(edit, ["diffs", "0", "before"], with: inboxJSON(#"{"title":"Earlier title","front":"Earlier question","back":"Earlier answer"}"#))
        edit = try seerReplacing(edit, ["diffs", "0", "review_effect"], with: .string("unchanged"))
        let editPreview = try SeerPlanPreview(edit, owner: owner)
        let oldChanged = try SeerPlanPreview(seerReplacing(edit, ["diffs", "0", "before", "front"], with: .string("Different question")), owner: owner)
        #expect(editPreview.diffs.first?.label == "Update card" && editPreview.diffs.first?.before?.back == "Earlier answer")
        #expect(oldChanged != editPreview && !editPreview.matches(proposal))
    }

    @Test func changeMustMatchTheOrderedPreviewIncludingExpandedStackDeletion() throws {
        let owner = try #require(Ship("~zod"))
        let deleteStack = try inboxJSON(#"{"kind":"delete-stack","stack_id":"gates","card_id":"","original_title":"Gates","original_front":"","original_back":"","title":"","front":"","back":""}"#)
        let stackDiff = try inboxJSON(#"{"operation":"delete-stack","stack_id":"gates","card_id":"","before":{"title":"Gates","front":"","back":""},"after":null,"review_effect":"removed","learning_state":"removed-with-entity"}"#)
        let cardDiff = try inboxJSON(#"{"operation":"delete-card","stack_id":"gates","card_id":"call","before":{"title":"Call a gate","front":"How?","back":"(inc 1)"},"after":null,"review_effect":"removed","learning_state":"removed-with-entity"}"#)
        var preview = try seerReplacing(inboxJSON(previewWire), ["diff_count"], with: .int(2))
        preview = try seerReplacing(preview, ["diffs"], with: .array([stackDiff, cardDiff]))
        let reviewed = try SeerPlanPreview(preview, owner: owner)
        let wire = try seerReplacing(inboxJSON(changeWire), ["operations"], with: .array([deleteStack]))
        let change = try SeerChange(SeerCursor(wire))
        #expect(change.operations == 1 && reviewed.diffs.count == 2 && reviewed.matches(change))
        let reordered = try SeerPlanPreview(seerReplacing(preview, ["diffs"], with: .array([cardDiff, stackDiff])), owner: owner)
        #expect(!reordered.matches(change))
        let mismatches: [([String], JSONValue)] = [
            (["plan_digest"], .string("0x2")), (["status"], .string("applied")), (["target"], .string("desk")),
            (["operations"], .array([])), (["operations", "0", "kind"], .string("unknown-operation")),
            (["operations", "0", "stack_id"], .string("another")), (["operations", "0", "original_title"], .string("Stale title")),
        ]
        for (key, replacement) in mismatches {
            let other = try SeerChange(SeerCursor(seerReplacing(wire, key, with: replacement)))
            #expect(!reviewed.matches(other))
        }
    }

    @Test func contradictoryMissingAndUnsupportedEffectsCannotApprove() throws {
        let wire = try inboxJSON(previewWire)
        let owner = try #require(Ship("~zod"))
        let changes: [([String], JSONValue?)] = [
            (["schema_version"], .int(4)), (["digest"], .string("")), (["digest"], .string("0x0001")), (["detail_ref"], .string("0x1")),
            (["status"], .string("conflict")), (["reason"], .string("stale-precondition")), (["diff_count"], .int(2)),
            (["affected"], .array([])), (["affected", "1", "owner"], .string("~bus")), (["affected", "1", "id"], .string("another")),
            (["omitted_diffs"], .int(1)), (["omitted_affected"], nil), (["automatic_grades"], .int(1)),
            (["diffs", "0", "operation"], .string("unknown-card")), (["diffs", "0", "before"], nil),
            (["diffs", "0", "review_effect"], .string("removed")), (["diffs", "0", "learning_state"], nil),
            (["diffs", "0", "after"], .null), (["diffs", "0", "after", "front"], nil), (["diffs", "0", "after", "back"], .string("")),
        ]
        for (path, replacement) in changes {
            let invalid = try seerReplacing(wire, path, with: replacement)
            #expect(throws: SeerDecodeError.self) { try SeerPlanPreview(invalid, owner: owner) }
        }
        var stale = try seerReplacing(wire, ["validation_status"], with: .string("conflict"))
        stale = try seerReplacing(stale, ["status"], with: .string("conflict"))
        stale = try seerReplacing(stale, ["reason"], with: .string("stale-precondition"))
        for field in ["affected", "diffs"] { stale = try seerReplacing(stale, [field], with: .array([])) }
        for field in ["affected_count", "diff_count"] { stale = try seerReplacing(stale, [field], with: .int(0)) }
        let conflict = try SeerPlanPreview(stale, owner: owner)
        #expect(!conflict.approvable && conflict.problem != nil)
        var partial = try seerReplacing(wire, ["complete"], with: .bool(false))
        partial = try seerReplacing(partial, ["status"], with: .string("limit-exceeded"))
        partial = try seerReplacing(partial, ["diffs"], with: .array([]))
        partial = try seerReplacing(partial, ["omitted_diffs"], with: .int(1))
        let truncated = try SeerPlanPreview(partial, owner: owner)
        #expect(!truncated.approvable && truncated.problem != nil && truncated.diffs.isEmpty)
    }
}

extension SeerInboxReadTests {
    @Test @MainActor func stackDeletionMustShowEveryCardAndAccountForEveryReviewSlot() throws {
        let root = try seerFixture("stacks-synthetic.json"), name = try StackName("practice")
        let owner = try SeerCursor(root).field("pubs").field(name.rawValue).field("info").field("owner").ship()
        let library = try SeerLibrary(root, our: owner), stack = try #require(library.own[name])
        func deletion(_ cards: [SeerItem]) throws -> SeerPlanPreview {
            let s = JSONValue.string(name.rawValue), who = JSONValue.string(owner.name)
            func face(_ title: String, _ front: String, _ back: String) -> JSONValue {
                .object(["title": .string(title), "front": .string(front), "back": .string(back)])
            }
            var refs: [JSONValue] = [.object(["kind": .string("stack"), "owner": who, "scope": .string("root"), "id": s])]
            var rows: [JSONValue] = [.object(["operation": .string("delete-stack"), "stack_id": s, "card_id": .string(""),
                "before": face(stack.title, "", ""), "after": .null, "review_effect": .string("removed"), "learning_state": .string("removed-with-entity")])]
            for row in cards {
                let id = JSONValue.string(row.name.rawValue)
                refs.append(.object(["kind": .string("card"), "owner": who, "scope": s, "id": id]))
                rows.append(.object(["operation": .string("delete-card"), "stack_id": s, "card_id": id,
                    "before": face(row.content.title, row.content.front, row.content.back), "after": .null,
                    "review_effect": .string(stack.slots[row.name] == nil ? "unchanged" : "removed"), "learning_state": .string("removed-with-entity")]))
            }
            var wire = try seerReplacing(inboxJSON(previewWire), ["affected"], with: .array(refs))
            wire = try seerReplacing(wire, ["affected_count"], with: .int(Int64(refs.count)))
            wire = try seerReplacing(wire, ["diffs"], with: .array(rows))
            wire = try seerReplacing(wire, ["diff_count"], with: .int(Int64(rows.count)))
            return try SeerPlanPreview(wire, owner: owner)
        }
        let partial = try deletion(Array(stack.cards.dropLast())), complete = try deletion(stack.cards)
        #expect(partial.approvable && !partial.canApply(in: library), "The counts in this preview agree with one another but omit an entire card")
        #expect(complete.canApply(in: library))
        let row = try #require(stack.cards.first)
        let occupant = try SeerCursor(root).field("pubs").field(name.rawValue).field("items").field(row.name.rawValue)
        let orphan = try seerReplacing(root, ["pubs", name.rawValue, "review-items", "unused"], with: occupant.value)
        #expect(try !complete.canApply(in: SeerLibrary(orphan, our: owner)), "An unlisted occupied slot is not part of the consent")
    }

    @Test @MainActor func proposedCardCannotBecomeTheDestinationOfAnotherRowsPlainGrade() throws {
        let root = try seerFixture("stacks-synthetic.json"), name = "practice", id = "fresh"
        let owner = try SeerCursor(root).field("pubs").field(name).field("info").field("owner").ship()
        var wire = try inboxJSON(previewWire)
        for path in [["affected", "0", "id"], ["affected", "1", "scope"], ["diffs", "0", "stack_id"]] {
            wire = try seerReplacing(wire, path, with: .string(name))
        }
        for path in [["affected", "1", "id"], ["diffs", "0", "card_id"]] {
            wire = try seerReplacing(wire, path, with: .string(id))
        }
        let plan = try SeerPlanPreview(wire, owner: owner)
        #expect(try plan.canApply(in: SeerLibrary(root, our: owner)))
        let misfiled = try seerReplacing(root, ["pubs", name, "items", "reviewed", "name"], with: .string(id))
        let checked = try SeerLibrary(misfiled, our: owner)
        #expect(checked.headRevision.checksAnswers && plan.canApply(in: checked))
        let plain = try SeerLibrary(seerReplacing(misfiled, ["head-revision"], with: nil), our: owner)
        #expect(!plain.headRevision.checksAnswers)
        #expect(!plan.canApply(in: plain))
    }
}
