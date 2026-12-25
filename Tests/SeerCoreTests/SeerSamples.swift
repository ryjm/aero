import AeroKit
import Foundation
import FuzzSupport
@testable import SeerCore

enum SeerSamples {
    static let our = Ship("~zod")!
    static let ships = ["~zod", "~nec", "~sampel-palnet", "~master-littel-wolfur"].map { Ship($0)! }

    static let library = fixture("stacks-synthetic.json")
    static let masterLibrary = fixture("stacks-master.json")

    static let capture = json(#"""
    {"capture_id":"draft-a","title":"Gates","goal":"Call a gate","source":"Lesson 2","created_by":"student","created_at":"~2026.11.23..21.00.00",
     "status":"open","packet_ref":"0x2","approved_count":1,"rejected_count":2,"proposal_count":3}
    """#)
    static let proposal = json(#"""
    {"proposal_id":"suggestion","stack_id":"gates","card_id":"call","title":"Call a gate","front":"Call inc?","back":"(inc 1)","rationale":"Practice",
     "created_by":"Example model","packet_ref":"0x2","citations":[{"snapshot_ref":"0x4","start":2,"end":6,"quote":"gate"}]}
    """#)
    static let change = json(#"""
    {"change_id":"change-a","target":"library","prompt":"Simplify gate","status":"ready","summary":"Shorten","response":"done","artifact":"",
     "plan_digest":"0x1234.abcd","model_label":"Example model","packet_ref":"0x7","citations":[],"updated_at":"~2026.11.23..21.15.00",
     "operations":[{"kind":"edit-card","stack_id":"gates","card_id":"call","title":"Gate","front":"What?","back":"A core",
     "original_title":"The gate","original_front":"What?","original_back":"A core with one arm"}],
     "work":{"attempt":1,"execution":"succeeded","effect":"committed","stop_reason":null}}
    """#)
    static let preview = json(#"""
    {"schema_version":3,"status":"ok","validation_status":"ok","reason":"ok","digest":"0x1234.abcd","detail_ref":"0x1234.abcd",
     "complete":true,"affected_count":2,"diff_count":1,"omitted_affected":0,"omitted_diffs":0,
     "affected":[{"kind":"stack","owner":"~zod","scope":"root","id":"gates"},{"kind":"card","owner":"~zod","scope":"gates","id":"call"}],
     "diffs":[{"operation":"create-card","stack_id":"gates","card_id":"call","before":null,
     "after":{"title":"Call a gate","front":"Call inc?","back":"(inc 1)"},"review_effect":"queued","learning_state":"preserved"}],
     "learning_state":"preserved-for-surviving-cards","automatic_grades":0}
    """#)
    static let question = json(#"""
    {"question_id":"q","owner":"~zod","stack_id":"practice","card_id":"gate","mode":"edit","question":"Why?","status":"working","model_label":"Example",
     "model_role":"smol","created_at":"~2026.11.23..21.00.00","citations":[],"work":{"attempt":1,"execution":"running","effect":"none"}}
    """#)
    static let source = json(#"""
    {"context_id":"ctx-one","scope":{"kind":"stack","owner":"~zod","stack_id":"practice","card_id":"remote"},"kind":"note","label":"Notes",
     "status":"ready","active":true,"generation":1,"created_at":"~2026.11.23..21.00.00","updated_at":"~2026.11.23..21.00.00..8a3f",
     "allowed_providers":["codex"],"policy_revision":1,"attempt":1,"locator":"","error":"","acquisition_status":"ready",
     "ref":{"kind":"context","id":"ctx-one","scope":"root","present":true,"owner":"~zod","incarnation":1,"content_revision":1,"review_revision":1}}
    """#)
    static let snapshot = json(#"{"status":"ok","snapshot_ref":"0x2","source_bytes":10,"text":"Start","retrieved_at":"~2026.11.23"}"#)
    static let receipt = json(#"""
    {"idempotency_epoch":"~2026.11.23","operation_id":"aero-1","action":"ask-card","status":"ok","reason":"ok","effect":"none","authority":"~zod",
     "revision":4,"observed_at":"~2026.11.23","plan_digest":"0x1","payload_digest":"0x2","attempt":1,"work_ref":{"kind":"question","scope":"root","id":"q"}}
    """#)
    static let accounts = json(#"""
    {"status":"ok","providers":[
     {"provider":"codex","signed_in":true,"method":"oauth","account":"a","expires_at":"~2026.11.23","renewing":false,"renewal_error":"","renewal_terminal":false},
     {"provider":"claude","signed_in":false}]}
    """#)
    static let model = json(#"{"model_id":"m","provider":"codex","model":"gpt-6.3-astra","role":"smol","label":"Astra"}"#)

    static func json(_ text: String) -> JSONValue { try! JSONValue.parse(Data(text.utf8)) }

    private static func fixture(_ name: String) -> JSONValue {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try! JSONValue.parse(Data(contentsOf: root.appending(path: "App/AeroTests/Fixtures/Seer/\(name)")))
    }
}

extension FuzzRandom {
    mutating func stored(_ choices: Int = 6) -> String { pick(["a", "b-1", "0c", "call", "gate-2", "z"].prefix(choices)) }

    mutating func stackJSON(owner: Ship, items: [String: JSONValue], slots: [String: JSONValue] = [:]) -> JSONValue {
        .object([
            "info": oneIn(8) ? .array([.string("nest-fail")]) : .object(["owner": .string(owner.name), "title": .string(text(upTo: 8))]),
            "items": .object(items), "review-items": .object(slots),
        ])
    }

    mutating func itemJSON(_ name: String, owner: Ship) -> JSONValue {
        var fields: [String: JSONValue] = [
            "name": .string(name),
            "content": .object(["author": .string(owner.name), "title": .string(text(upTo: 8)), "front": .string(text(upTo: 12)), "back": .string(text())]),
            "learn": .object(["ease": .string(".2.5"), "interval": .string(pick(["~s0", "~d1", "~d6.h2..8000", "~m15", "~s5"])), "box": .string(pick(["0", "1", "3", "1.000"]))]),
        ]
        if oneIn(2) { fields["last-review"] = .int(Int64(below(4_000_000)) * 1_000_000) }
        return .object(fields)
    }

    mutating func noun(depth: Int) -> SeerNoun {
        if depth > 0, !oneIn(3) { return .cell(noun(depth: depth - 1), noun(depth: depth - 1)) }
        switch below(4) {
        case 0: return .null
        case 1: return .number(next() >> UInt64(below(64)))
        case 2: return .cord(text(upTo: 12))
        default:
            var bytes = bytes(upTo: 40)
            while bytes.last == 0 { bytes.removeLast() }
            return .atom(bytes)
        }
    }
}
