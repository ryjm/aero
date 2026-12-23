import AeroKit
import Foundation
import Testing
@testable import Aero

private func projection(_ json: String) throws -> JSONValue { try JSONValue.parse(Data(json.utf8)) }

struct SeerAssistantReadTests {
    @Test func learningReadsUseTheDeskTupleAndSeparateProviderRoutes() async throws {
        let card = try seerCard("~poldec-tonteg", "practice", "gate")
        let reply = WorkbenchTestAccess.json(#"{"artifacts":[],"omitted":0,"blocked_reason":null}"#)
        let access = WorkbenchTestAccess([reply, reply])
        let client = SeerClient(access: access, our: card.owner)
        var calls: [WorkbenchCall] = []
        for provider in [SeerProvider.codex, .claude] {
            let scope = SeerNoun.tuple([.cord("stack"), .number(9_896_704), .cord("practice"), .cell(.null, .cord("gate"))])
            let query = SeerNoun.tuple([scope, .cord(""), .cord(provider.rawValue), .number(16), .number(32_768),
                                        .tuple([.cord(""), .cord(""), .cord("")]), .null])
            let path = try ShipPath("/~/scry/seer/learning/\(SeerAura.uv(query.jam())).json")
            calls.append(WorkbenchCall(request: .get, path: path))
            #expect(try await client.learning(for: card, provider: provider).artifacts.isEmpty)
        }
        #expect(await access.calls == calls)
    }

    @Test func learningKeepsUnavailableRowsWithoutSubstitutingTheirBodies() throws {
        let page = try SeerLearning(projection("""
        {"artifacts":[
          {"artifact_ref":"0x1","kind":"answer","decision":"approved","eligible":true,"body_omitted":false,
           "body":{"objective":"Earlier task","text":"Earlier answer","citations":[]}},
          {"artifact_ref":"0x2","kind":"edit","decision":"rejected","eligible":false,"unavailable_reason":"egress-denied",
           "body_omitted":false,"body":{"objective":"redacted","text":"redacted"}},
          {"artifact_ref":"0x3","kind":"answer","decision":"accepted","eligible":true,"body_omitted":true,"body":null}],"omitted":2}
        """))
        #expect(page.artifacts.map(\.text) == ["Earlier answer", nil, nil])
        #expect(page.artifacts[1].objective == nil && page.artifacts[1].unavailable == "egress-denied")
        #expect(page.artifacts[2].bodyOmitted && page.omitted == 2)
        let missing = try SeerLearning(projection(#"{"artifacts":[{"artifact_ref":"0x4","kind":"answer","decision":"accepted","eligible":true,"body_omitted":false,"body":{"objective":"Question only"}}],"omitted":0}"#))
        #expect(missing.artifacts.first?.text == nil)
    }

    @Test func packetAndSnapshotUseBoundedScopedGETs() async throws {
        let packet = WorkbenchTestAccess.json("""
        {"packet_ref":"0x1.abcd","complete":false,"entries":[
          {"source_id":"a","label":"Notes","included_bytes":10,"inclusion":"selected","reason":"budget-omitted"},
          {"source_id":"b","included_bytes":0,"inclusion":null,"reason":"excluded"}]}
        """)
        let snapshot = WorkbenchTestAccess.json(#"{"status":"ok","snapshot_ref":"0x2","source_bytes":10,"text":"Start"}"#)
        let access = WorkbenchTestAccess([packet, snapshot])
        let client = SeerClient(access: access, our: try #require(Ship("~zod")))
        let result = try await client.packet("0x1.abcd")
        #expect(result.entries?.map(\.state) == ["Excerpt only · 10 bytes", "Not included · excluded"])
        #expect(!result.complete)
        let copy = try await client.snapshot("0x2")
        #expect(copy.text == "Start" && copy.partial)
        #expect(await access.calls == [
            WorkbenchCall(request: .get, path: try ShipPath("/~/scry/seer/context-packet/0x1.abcd/262.144.json")),
            WorkbenchCall(request: .get, path: try ShipPath("/~/scry/seer/evidence-snapshot/0x2/0/32.768/65.536.json")),
        ])
    }

    @Test func invalidEvidenceReferencesNeverReachTransport() async throws {
        let access = WorkbenchTestAccess([])
        let client = SeerClient(access: access, our: try #require(Ship("~zod")))
        for raw in ["0xa/../b", "0x12345", "0x1.00", "0x001", "0xFF", "https://example.invalid", "0x1" + String(repeating: ".1234", count: 16)] {
            await #expect(throws: SeerDecodeError.self) { try await client.packet(raw) }
            await #expect(throws: SeerDecodeError.self) { try await client.snapshot(raw) }
        }
        #expect(await access.calls.isEmpty)
    }

    @Test func unavailablePacketIsNotAnEmptySelection() throws {
        let json = try projection(#"{"packet_ref":"0x1","complete":false,"blocked_reason":"limit-exceeded","canonical_prompt":null}"#)
        let packet = try SeerPacket(json, reference: "0x1")
        #expect(packet.entries == nil && packet.blocked == "limit-exceeded")
        #expect(throws: SeerDecodeError.self) { try SeerPacket(json, reference: "0x2") }
        let wrong = try projection(#"{"snapshot_ref":"0x1","status":"ok","text":"other source"}"#)
        #expect(throws: SeerDecodeError.self) { try SeerSnapshot(wrong, reference: "0x2") }
    }

    @Test func oversizedAndRedirectedProjectionsAreNotAccepted() async throws {
        let redirect = ShipResponse(status: 302, contentType: nil, body: Data())
        let oversized = WorkbenchTestAccess.json(String(repeating: " ", count: 65_537))
        let client = SeerClient(access: WorkbenchTestAccess([redirect, oversized]), our: try #require(Ship("~zod")))
        await #expect(throws: AeroError.http(status: 302, body: "")) { try await client.packet("0x1") }
        await #expect(throws: SeerDecodeError.self) { try await client.snapshot("0x1") }
    }

    @Test func acceptedQuestionReadsOnlyTheOptionalQuestionReference() throws {
        let json = try projection("""
        {"idempotency_epoch":"~2026.11.23","operation_id":"question-test","action":"ask-card","status":"ok","reason":"ok","effect":"none",
         "work_ref":{"kind":"question","owner":"~zod","scope":"root","id":"q-one"}}
        """)
        #expect(try SeerReceipt(json).acceptedQuestionID == "q-one")
        let retry = try seerReplacing(json, ["action"], with: .string("retry-card-question"))
        #expect(try SeerReceipt(retry).acceptedQuestionID == "q-one")
        let otherReferences: [([String], JSONValue?)] = [
            (["work_ref"], nil), (["work_ref"], .null), (["work_ref", "id"], .bool(false)),
            (["work_ref", "kind"], .string("context")), (["work_ref", "scope"], .string("capture")),
            (["action"], .string("cancel-work")), (["status"], .string("blocked"))
        ]
        for (path, value) in otherReferences {
            let receipt = try SeerReceipt(seerReplacing(json, path, with: value))
            #expect(receipt.acceptedQuestionID == nil)
            #expect(receipt.operation == "question-test")
        }
    }

    @Test func questionReadsPreservePacketReferenceQuotationAndWorkState() throws {
        let json = try projection("""
        {"question_id":"q","owner":"~zod","stack_id":"practice","card_id":"gate","mode":"edit","model_label":"Example","model_role":"smol",
         "question":"Shorten it","status":"working","packet_ref":"0x1","citations":[{"snapshot_ref":"0x2","start":1,"end":5,"quote":"gate"}],
         "work":{"attempt":1,"execution":"running","effect":"none"}}
        """)
        let question = try SeerQuestion(SeerCursor(json))
        #expect(question.modelLabel == "Example")
        #expect(question.mode == "edit" && question.modelRole == "smol" && question.active)
        #expect(question.work?.cancellable == true && question.work?.shown == true)
        #expect(question.packetRef == "0x1" && question.citations?.first?.quote == "gate")
        #expect(question.citations?.first?.start == 1 && question.citations?.first?.end == 5)
        let absent = try SeerQuestion(SeerCursor(seerReplacing(json, ["citations"], with: nil)))
        #expect(absent.citations == nil)
        let settled = try SeerWork(SeerCursor(projection(#"{"work":{"attempt":1,"execution":"succeeded","effect":"committed"}}"#)))
        #expect(settled?.shown == false)
    }
}
