import Foundation
import AeroKit

/// The version in the desk's exact metadata read. A stack's contents may change without replacing the stack.
struct SeerAssistantSubject: Equatable, Sendable {
    struct Card: Equatable, Sendable {
        let incarnation: Int
        let contentRevision: Int
    }

    let epoch: SeerEpoch
    let stackIncarnation: Int
    let card: Card?
}

/// A bounded, jammed `agent-read` query. Exact stack and card references also name their owner.
struct SeerReadQuery: Hashable, Sendable {
    enum Kind: String, Sendable {
        case stack, card, capture, proposal, question, change, context, login, model
    }

    /// The `context-scope` filter for sources attached to a draft or a change request.
    enum Scope: Hashable, Sendable {
        case capture(String)
        case change(String)
    }

    var kind: Kind
    /// The stack for questions and sources; the capture for proposals.
    var stack: String?
    var card: String?
    var id: String?
    var status: String?
    var detail = false
    var limit = 100
    var maxBytes = 262_144
    var cursor: String?
    var scope: Scope?
    var owner: Ship?

    var noun: SeerNoun {
        func text(_ value: String?) -> SeerNoun { .unit(value.map(SeerNoun.cord)) }
        let context: SeerNoun? = switch scope {
        case let .capture(id): .cell(.cord("capture"), .cord(id))
        case let .change(id): .cell(.cord("change"), .cord(id))
        case nil: nil
        }
        return .tuple([
            .cord(kind.rawValue), .unit(owner.map { .atom($0.atomBytes) }), text(stack), text(card), text(id), text(status),
            .cord(detail ? "detail" : "metadata"), .number(UInt64(clamping: limit)), .number(UInt64(clamping: maxBytes)),
            text(cursor), .null, .unit(context),
        ])
    }

    var path: ShipPath {
        get throws {
            guard (1...100).contains(limit), (1...262_144).contains(maxBytes) else {
                throw SeerDecodeError(path: "agent-read", reason: "invalid query limits")
            }
            return try ShipPath("/agent-read/\(SeerAura.uv(noun.jam()))")
        }
    }
}

/// An `agent-read` envelope: rows of one kind plus where the next page starts.
struct SeerReadPage: Sendable {
    let rows: [SeerCursor]
    let nextCursor: String?
    let complete: Bool

    init(_ json: JSONValue, kind: SeerReadQuery.Kind) throws(SeerDecodeError) {
        let root = SeerCursor(json)
        let status = try root.field("status").string()
        guard status == "ok" else { throw root.error("agent-read did not return rows") }
        let collection = switch kind {
        case .stack: "stacks"
        case .card: "cards"
        case .capture: "captures"
        case .proposal: "proposals"
        case .question: "questions"
        case .change: "changes"
        case .context: "contexts"
        case .login: "logins"
        case .model: "models"
        }
        if let omissions = try root.optional("omissions"), try !omissions.array().isEmpty {
            throw root.error("agent-read omitted rows")
        }
        rows = try root.field(collection).array()
        nextCursor = try root.optional("next_cursor")?.string()
        complete = try root.field("complete").bool()
        guard complete == (nextCursor == nil) else { throw root.error("inconsistent cursor") }
        if let nextCursor {
            guard nextCursor.utf8.count <= 4_096, nextCursor.wholeMatch(of: #/0v[0-9a-v]{1,5}(?:\.[0-9a-v]{5})*/#) != nil else {
                throw root.error("invalid next cursor")
            }
        }
    }
}

enum SeerTime {
    private static let displayFormat = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "UTC")
        format.gregorianStartDate = .distantPast
        format.dateFormat = "d MMM y, HH:mm 'UTC'"
        return format
    }()

    /// `display-time`: "23 Nov 2026, 21:00 UTC".
    static func display(_ date: Date) -> String {
        displayFormat.string(from: date)
    }

    /// An `@da` as `scot` prints it: `~2026.11.23..21.00.00..8a3f`. Fractions are 1/65536ths of a second.
    static func date(_ raw: String) -> Date? {
        guard raw.utf8.count <= 64, SeerEpoch(raw) != nil else { return nil }
        let parts = raw.dropFirst().components(separatedBy: "..")
        let day = parts[0].split(separator: ".").compactMap { Int($0) }
        guard day.count == 3, (1...9999).contains(day[0]) else { return nil }
        var seconds = days(year: day[0], month: day[1], day: day[2]) * 86_400
        if parts.count > 1 {
            let time = parts[1].split(separator: ".").compactMap { Int($0) }
            guard time.count == 3 else { return nil }
            seconds += time[0] * 3_600 + time[1] * 60 + time[2]
        }
        let date = Date(timeIntervalSince1970: Double(seconds))
        guard parts.count > 2 else { return date }
        let fraction = parts[2].split(separator: ".").reversed().reduce(0.0) { tail, word in
            (Double(UInt16(word, radix: 16) ?? 0) + tail) / 65536
        }
        return date.addingTimeInterval(fraction)
    }

    /// Days since 1970. Hoon's calendar is Gregorian all the way back; Foundation's are Julian before 15 October 1582.
    private static func days(year: Int, month: Int, day: Int) -> Int {
        let year = month > 2 ? year : year - 1, monthFromMarch = (month + 9) % 12
        return year * 365 + year / 4 - year / 100 + year / 400 + (153 * monthFromMarch + 2) / 5 + day - 719_469
    }
}

extension SeerCursor {
    func date() throws(SeerDecodeError) -> Date {
        let raw = try string()
        guard let date = SeerTime.date(raw) else { throw error("expected @da text") }
        return date
    }

    func text(_ key: String) throws(SeerDecodeError) -> String {
        try optional(key)?.string() ?? ""
    }
}
