import Foundation
import AeroKit

enum SeerGrade: String, CaseIterable, Sendable {
    case again, hard, good, easy

    var title: String {
        switch self {
        case .again: "Again"
        case .hard: "Hard"
        case .good: "Good"
        case .easy: "Easy"
        }
    }

    /// The review page's keys: 1 to 4 grade, in this order.
    var key: Character {
        switch self {
        case .again: "1"
        case .hard: "2"
        case .good: "3"
        case .easy: "4"
        }
    }
}

/// One browser action of the %seer web app. Each case is a form the web renders under `/apps/seer/actions/<route>`, with the fields `web-post` reads (`desk/app/seer.hoon`). The envelope fields are added by `SeerClient`.
enum SeerAction: Equatable, Sendable {
    /// `headRevision` is the `head-revision` the card was presented with, on a ship that checks answers: that ship
    /// grades the form only while the card is its review head at that revision. Nil for an older ship, which has no
    /// route that checks the field, so the form omits it there and never sends it empty.
    case answer(CardKey, SeerGrade, headRevision: SeerReviewRevision? = nil)

    /// An answer that cites a revision goes only to the route that checks it. The plain route grades whatever card
    /// a form names and ignores the field, and a desk without the checking route answers it 404 and records nothing
    /// (desk 9aa0d9d, `app/seer.hoon:1196–1211`). The route is part of the envelope, so every send of one answer,
    /// first or replay, goes to the same route.
    var route: String {
        switch self {
        case let .answer(_, _, revision): revision == nil ? "answer" : "conditional-answer"
        }
    }

    var receiptAction: String {
        switch self {
        case .answer: "answered-item"
        }
    }

    /// Only routes that go through `apply-command`'s [epoch operation] fence may replay a missing command.
    fileprivate var supportsCommandReplay: Bool {
        switch self {
        case .answer: true
        }
    }

    /// A remote grade can emit a copy without changing the tracked card in this event.
    func acceptsSuccess(reason: String, effect: String) -> Bool {
        switch self {
        case .answer: reason == "ok" && (effect == "committed" || effect == "none")
        }
    }

    /// The revision this form cites, which the ship checks in the event that would apply it.
    var headRevision: SeerReviewRevision? {
        switch self {
        case let .answer(_, _, revision): revision
        }
    }

    var fields: SeerForm {
        switch self {
        case let .answer(card, grade, revision):
            // The web's grade form order (index.hoon:5256–5260).
            SeerForm([
                ("owner", card.owner.name),
                ("stack", card.stack.rawValue),
                ("item", card.item.rawValue),
            ] + (revision.map { [("head-revision", $0.rawValue)] } ?? []) + [
                ("answer", grade.rawValue),
            ])
        }
    }
}

struct SeerForm: Equatable, Sendable {
    struct Field: Equatable, Sendable {
        let name: String
        let value: String
    }

    private(set) var fields: [Field]

    init(_ pairs: [(String, String)]) {
        fields = pairs.map { Field(name: $0.0, value: $0.1) }
    }

    subscript(name: String) -> String? {
        fields.last { $0.name == name }?.value
    }

    func adding(_ name: String, _ value: String) -> SeerForm {
        var form = self
        form.fields.append(Field(name: name, value: value))
        return form
    }

    /// `application/x-www-form-urlencoded`, escaping every byte but the unreserved set so `+` and spaces survive `yquy:de-purl`.
    func encoded() -> Data {
        Data(fields.map { Self.escape($0.name) + "=" + Self.escape($0.value) }.joined(separator: "&").utf8)
    }

    private static let hex = Array("0123456789ABCDEF".utf8)

    private static func escape(_ text: String) -> String {
        var out: [UInt8] = []
        out.reserveCapacity(text.utf8.count)
        for byte in text.utf8 {
            switch byte {
            case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "0")...UInt8(ascii: "9"),
                 UInt8(ascii: "-"), UInt8(ascii: "."), UInt8(ascii: "_"), UInt8(ascii: "~"):
                out.append(byte)
            default:
                out.append(UInt8(ascii: "%"))
                out.append(hex[Int(byte >> 4)])
                out.append(hex[Int(byte & 0x0F)])
            }
        }
        return String(decoding: out, as: UTF8.self)
    }
}

/// The idempotency key is the pair of this identifier and the epoch, not this identifier alone.
struct SeerOperationID: Hashable, Sendable {
    let rawValue = "aero-" + UUID().uuidString.lowercased()
}

/// The form's `idempotency-epoch`, an `@da` the ship moves when activity history is cleared.
struct SeerEpoch: Hashable, Sendable {
    let rawValue: String

    init?(_ raw: String) {
        // `scot %da` omits midnight and trailing zero fraction words. The base
        // has printed both unpadded and two-digit month/day pairs.
        guard let date = raw.wholeMatch(of: #/~([1-9][0-9]*)(-?)\.([0-9]{1,2})\.([0-9]{1,2})(?:\.\.([0-9]{2})\.([0-9]{2})\.([0-9]{2}))?(?:\.\.([0-9a-f]{4}(?:\.[0-9a-f]{4}){0,3}))?/#),
              let month = Int(date.3), let day = Int(date.4), (1...12).contains(month),
              (date.3.count == 2 && date.4.count == 2) || (date.3.first != "0" && date.4.first != "0")
        else { return nil }
        let beforeEra = !date.2.isEmpty
        if beforeEra {
            guard let year = UInt64(date.1), year <= 292_277_024_401 else { return nil }
        }
        // Hoon's year has arbitrary precision. Leap days depend only on its
        // Gregorian cycle; 1 BCE is astronomical year zero.
        let cycle = date.1.utf8.reduce(0) { ($0 * 10 + Int($1 - 48)) % 400 }
        let year = beforeEra ? 1 - cycle : cycle
        let leap = year.isMultiple(of: 4) && (!year.isMultiple(of: 100) || year.isMultiple(of: 400))
        let lastDay = month == 2 ? (leap ? 29 : 28) : ([4, 6, 9, 11].contains(month) ? 30 : 31)
        guard (1...lastDay).contains(day) else { return nil }
        if let hour = date.5, let minute = date.6, let second = date.7 {
            guard hour < "24", minute < "60", second < "60",
                  hour != "00" || minute != "00" || second != "00" || date.8 != nil
            else { return nil }
        }
        if let fraction = date.8 {
            guard date.5 != nil, !fraction.hasSuffix("0000") else { return nil }
        }
        rawValue = raw
    }
}

struct SeerEnvelope: Equatable, Sendable {
    let action: SeerAction
    let operation = SeerOperationID()
    let epoch: SeerEpoch
    let postRoute: ShipRoute
    let body: Data
    let lookupRoute: ShipRoute

    init(action: SeerAction, epoch: SeerEpoch) throws {
        self.action = action
        self.epoch = epoch
        postRoute = try ShipRoute(ShipPath("/apps/seer/actions")).appending(action.route)
        body = action.fields.adding("operation-id", operation.rawValue).adding("idempotency-epoch", epoch.rawValue).encoded()
        lookupRoute = try ShipRoute(ShipPath("/apps/seer/operation-result"))
            .adding(query: "idempotency-epoch", epoch.rawValue)
            .adding(query: "operation-id", operation.rawValue)
    }

    func canReplay(after receipt: SeerReceipt?) -> Bool {
        guard action.supportsCommandReplay, let receipt else { return false }
        return receipt.epoch == epoch.rawValue && receipt.operation == operation.rawValue && receipt.isLookupMiss
    }
}
