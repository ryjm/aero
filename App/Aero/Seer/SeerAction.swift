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
    case answer(CardKey, SeerGrade)

    var route: String {
        switch self {
        case .answer: "answer"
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

    var fields: SeerForm {
        switch self {
        case let .answer(card, grade):
            SeerForm([
                ("owner", card.owner.name),
                ("stack", card.stack.rawValue),
                ("item", card.item.rawValue),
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
        guard raw.hasPrefix("~"), raw.count > 1,
              raw.dropFirst().allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "." || ($0.isLetter && $0.isLowercase)) })
        else { return nil }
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
