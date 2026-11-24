import AeroKit
import Foundation

struct SeerWork: Equatable, Sendable {
    let attempt: Int
    let execution: String
    let effect: String
    let stopReason: String?

    init?(_ row: SeerCursor) throws(SeerDecodeError) {
        guard let work = try row.optional("work") else { return nil }
        attempt = try work.field("attempt").count()
        execution = try work.field("execution").string()
        effect = try work.field("effect").string()
        stopReason = try work.optional("stop_reason")?.string()
    }

    var shown: Bool {
        if attempt == 0, execution == "cancelled", effect == "none" { return false }
        return cancellable || stopReason != nil || resultMissing
    }

    var cancellable: Bool { execution == "queued" || execution == "running" }
    var problem: String? { stopReason.map(SeerReceipt.problem) }
    var resultMissing: Bool { effect == "unknown" }
}

struct SeerCitation: Equatable, Sendable {
    let snapshot: String
    let start: Int
    let end: Int
    let quote: String

    init(_ row: SeerCursor) throws(SeerDecodeError) {
        snapshot = try row.field("snapshot_ref").string()
        start = try row.field("start").count()
        end = try row.field("end").count()
        guard end >= start else { throw row.error("invalid quotation range") }
        quote = try row.field("quote").string()
    }

    static func read(_ row: SeerCursor) throws(SeerDecodeError) -> [Self]? {
        guard let field = try row.optional("citations") else { return nil }
        let rows = try field.array()
        guard rows.count <= 32 else { throw field.error("quotation limit exceeded") }
        return try rows.map(Self.init)
    }
}

struct SeerQuestion: Equatable, Sendable, Identifiable {
    let id: String
    let owner: String
    let stack: String
    let card: String
    let mode: String
    let prompt: String
    let status: String
    let response: String
    let before: (title: String, front: String, back: String)
    let after: (title: String, front: String, back: String)
    let modelLabel: String
    let modelRole: String
    let created: Date?
    let work: SeerWork?
    let packetRef: String?
    let citations: [SeerCitation]?

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id && lhs.owner == rhs.owner && lhs.stack == rhs.stack && lhs.card == rhs.card &&
        lhs.mode == rhs.mode && lhs.prompt == rhs.prompt && lhs.status == rhs.status && lhs.response == rhs.response &&
        lhs.before == rhs.before && lhs.after == rhs.after && lhs.modelLabel == rhs.modelLabel && lhs.modelRole == rhs.modelRole &&
        lhs.created == rhs.created && lhs.work == rhs.work && lhs.packetRef == rhs.packetRef && lhs.citations == rhs.citations
    }

    init(_ row: SeerCursor) throws(SeerDecodeError) {
        id = try row.field("question_id").string()
        owner = try row.field("owner").string()
        stack = try row.field("stack_id").string()
        card = try row.field("card_id").string()
        mode = try row.field("mode").string()
        prompt = try row.text("question")
        status = try row.field("status").string()
        response = try row.text("answer")
        before = (try row.text("title"), SeerBody.text(try row.text("front")), SeerBody.text(try row.text("back")))
        after = (try row.text("result_title"), try row.text("result_front"), try row.text("result_back"))
        modelLabel = try row.text("model_label")
        modelRole = try row.text("model_role")
        created = try row.optional("created_at")?.date()
        work = try SeerWork(row)
        packetRef = try row.optional("packet_ref")?.string()
        citations = try SeerCitation.read(row)
    }

    var active: Bool { status == "pending" || status == "working" }

    var pill: String {
        if status == "answered" { return "Response ready" }
        return active ? "In progress" : "Needs attention"
    }

    var meta: String {
        let speed = switch modelRole {
        case "smol": "Fast"
        case "default": "Balanced"
        case "slow": "Deep"
        default: modelRole
        }
        return [mode, speed, modelLabel].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var waiting: String? {
        switch status {
        case "pending": "Waiting for the assistant to start."
        case "working": mode == "edit" ? "\(modelLabel) is updating this card." : "\(modelLabel) is preparing an answer."
        default: nil
        }
    }
}
