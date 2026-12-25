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
    /// The ship's loader made this batch, with its own operation ID and epoch; it is sent as the loader's bytes.
    case rwkvPredictions(SeerPredictionBatch)
    case settings(SeerSettingsAction)
    case assistant(SeerAssistantAction)
    case inbox(SeerInboxAction)
    case newStack(id: StackName, title: String)
    case deleteStack(StackName)
    case newItem(stack: StackName, id: ItemName, title: String, front: String, back: String)
    case deleteItem(stack: StackName, item: ItemName)
    case raiseItem(stack: StackName, item: ItemName)
    case reviewStack(StackName)
    case follow(ship: Ship, stack: StackName)
    case copyStack(StackKey)

    /// An answer that cites a revision goes only to the route that checks it. The plain route grades whatever card
    /// a form names and ignores the field, and a desk without the checking route answers it 404 and records nothing
    /// (desk 9aa0d9d, `app/seer.hoon:1196–1211`). The route is part of the envelope, so every send of one answer,
    /// first or replay, goes to the same route.
    var route: String {
        switch self {
        case let .answer(_, _, revision): revision == nil ? "answer" : "conditional-answer"
        case .rwkvPredictions: "rwkv-predictions"
        case let .settings(action): action.route
        case let .assistant(action): action.route
        case let .inbox(action): action.route
        case .newStack: "new-stack"
        case .deleteStack: "delete-stack"
        case .newItem: "new-item"
        case .deleteItem: "delete-item"
        case .raiseItem: "raise-item"
        case .reviewStack: "review-stack"
        case .follow: "import"
        case .copyStack: "copy-stack"
        }
    }

    var receiptAction: String {
        if case .answer = self { return "answered-item" }
        if case let .settings(action) = self { return action.receiptAction }
        return route
    }

    var isGrade: Bool {
        switch self {
        case .answer: true
        case .inbox, .assistant, .settings, .rwkvPredictions, .newStack, .deleteStack, .newItem, .deleteItem, .raiseItem, .reviewStack, .follow, .copyStack: false
        }
    }

    /// Whether this form can change which card a ship that does not check answers serves first, and so the card a plain
    /// grade names. A new card and Review next queue cards and Start review sets a stack's queue; anywhere in the library,
    /// a delete takes cards and their answers out of the replay that keeps predictions fresh, and a copy adds cards that
    /// predictions can rank (desk `31c3f8f`, `app/seer.hoon:142–159,5563–5567,5632–5672`). An accepted prediction batch
    /// makes the ship serve its order while fresh (`:2977–2985,5611–5620`). Follow and a new, empty stack change no stack of
    /// ours.
    var movesReviewHead: Bool {
        switch self {
        case .newItem, .raiseItem, .reviewStack, .deleteItem, .deleteStack, .copyStack, .rwkvPredictions: true
        case let .inbox(form): form.approvalDigest != nil
        case .assistant, .settings, .answer, .newStack, .follow: false
        }
    }

    /// The stack this form stands for, which must still be the one the learner chose it on: the stack of ours it
    /// changes, or the followed stack it copies.
    func chosenStack(our: Ship) -> StackKey? {
        switch self {
        case let .deleteStack(stack), let .reviewStack(stack), let .newItem(stack, _, _, _, _), let .deleteItem(stack, _),
             let .raiseItem(stack, _):
            StackKey(owner: our, name: stack)
        case let .copyStack(source): source
        case .inbox, .assistant, .settings, .answer, .rwkvPredictions, .newStack, .follow: nil
        }
    }

    enum Readback { case library, related }
    var readback: Readback {
        switch self {
        case .settings, .assistant: .related
        case let .inbox(action): action.approvalDigest == nil ? .related : .library
        default: .library
        }
    }

    /// `apply-command` sets %committed only for changed card/stack entity keys.
    /// A move (queue publication, import watch, etc.) can succeed without changing one.
    func acceptsSuccess(reason: String, effect: String) -> Bool {
        switch self {
        case let .settings(action): action.acceptsSuccess(reason: reason, effect: effect)
        case let .assistant(action): action.acceptsSuccess(reason: reason, effect: effect)
        case let .inbox(action): action.acceptsSuccess(reason: reason, effect: effect)
        case .newStack, .newItem, .deleteStack: reason == "ok" && effect == "committed"
        case .follow, .rwkvPredictions: reason == "ok" && effect == "none"
        case .answer, .deleteItem, .raiseItem, .reviewStack, .copyStack: reason == "ok" && (effect == "committed" || effect == "none")
        }
    }

    /// The revision this form cites, which the ship checks in the event that would apply it.
    var headRevision: SeerReviewRevision? {
        switch self {
        case let .answer(_, _, revision): revision
        case .inbox, .assistant, .settings, .rwkvPredictions, .newStack, .deleteStack, .newItem, .deleteItem, .raiseItem, .reviewStack, .follow, .copyStack: nil
        }
    }

    /// The fields `web-post` reads. A prediction batch has none here: the envelope sends the loader's own bytes.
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
        case .rwkvPredictions:
            SeerForm([])
        case let .settings(action):
            action.fields
        case let .assistant(action):
            action.fields
        case let .inbox(action):
            action.fields
        case let .newStack(id, title):
            SeerForm([("name", id.rawValue), ("title", title)])
        case let .deleteStack(stack), let .reviewStack(stack):
            SeerForm([("stack", stack.rawValue)])
        case let .newItem(stack, id, title, front, back):
            SeerForm([("stack", stack.rawValue), ("name", id.rawValue), ("title", title), ("front", front), ("back", back)])
        case let .deleteItem(stack, item), let .raiseItem(stack, item):
            SeerForm([("stack", stack.rawValue), ("item", item.rawValue)])
        case let .follow(ship, stack):
            SeerForm([("ship", ship.name), ("stack", stack.rawValue)])
        case let .copyStack(key):
            SeerForm([("owner", key.owner.name), ("stack", key.name.rawValue)])
        }
    }

    fileprivate var isFormAddressable: Bool {
        switch self {
        case let .answer(card, _, _): card.isFormAddressable
        case let .newItem(stack, item, _, _, _), let .deleteItem(stack, item), let .raiseItem(stack, item):
            stack.isFormAddressable && item.isFormAddressable
        case let .newStack(stack, _), let .deleteStack(stack), let .reviewStack(stack), let .follow(_, stack):
            stack.isFormAddressable
        case let .copyStack(key): key.name.isFormAddressable
        case .rwkvPredictions: true
        case let .settings(action): action.isFormAddressable
        case let .assistant(action): action.isFormAddressable
        case let .inbox(action): action.isFormAddressable
        }
    }
}

enum SeerFormError: Error { case unaddressableID, notOwner }

enum SeerSlug {
    static func make(from title: String, fallback: String) -> String {
        var slug = ""
        var dash = false
        for scalar in title.lowercased().folding(options: .diacriticInsensitive, locale: nil).unicodeScalars {
            if ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) {
                if dash, !slug.isEmpty { slug.append("-") }
                slug.unicodeScalars.append(scalar)
                dash = false
            } else {
                dash = true
            }
            if slug.utf8.count >= 48 { break }
        }
        if let first = slug.utf8.first, first < UInt8(ascii: "a") { return fallback + "-" + slug }
        return slug.isEmpty ? fallback : slug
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
    let rawValue: String

    init() { rawValue = "aero-" + UUID().uuidString.lowercased() }

    init?(rwkvID: Substring, head: Substring) {
        let parts = rwkvID.split(separator: "-", omittingEmptySubsequences: false)
        guard rwkvID.utf8.count <= 128, parts.count == 3, parts[0] == "rwkv", parts[1] == head,
              !head.isEmpty, head.utf8.allSatisfy({ (48...57).contains($0) }),
              !parts[2].isEmpty, parts[2].utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        rawValue = String(rwkvID)
    }
}

/// The form's `idempotency-epoch`, an `@da` the ship moves when activity history is cleared.
struct SeerEpoch: Hashable, Sendable {
    let rawValue: String

    init?(_ raw: String) {
        // `scot %da` omits midnight and trailing zero fraction words. The base
        // has printed both unpadded and two-digit month/day pairs.
        let fields = raw.utf8.split(separator: UInt8(ascii: "."), maxSplits: 12, omittingEmptySubsequences: false)
        guard [3, 7, 9, 10, 11, 12].contains(fields.count), fields[0].first == UInt8(ascii: "~"),
              let month = Self.number(fields[1], widths: 1...2), (1...12).contains(month),
              let day = Self.number(fields[2], widths: 1...2),
              (fields[1].count == 2 && fields[2].count == 2) || ![fields[1].first, fields[2].first].contains(UInt8(ascii: "0"))
        else { return nil }
        let beforeEra = fields[0].last == UInt8(ascii: "-")
        let digits = fields[0].dropFirst().dropLast(beforeEra ? 1 : 0)
        guard !digits.isEmpty, digits.first != UInt8(ascii: "0"), digits.allSatisfy(Self.isDigit) else { return nil }
        if beforeEra {
            guard let year = UInt64(Substring(digits)), year <= 292_277_024_401 else { return nil }
        }
        // Hoon's year has arbitrary precision. Leap days depend only on its
        // Gregorian cycle; 1 BCE is astronomical year zero.
        let cycle = digits.reduce(0) { ($0 * 10 + Int($1 - 48)) % 400 }
        let year = beforeEra ? 1 - cycle : cycle
        let leap = year.isMultiple(of: 4) && (!year.isMultiple(of: 100) || year.isMultiple(of: 400))
        let lastDay = month == 2 ? (leap ? 29 : 28) : ([4, 6, 9, 11].contains(month) ? 30 : 31)
        guard (1...lastDay).contains(day) else { return nil }
        if fields.count >= 7 {
            guard fields[3].isEmpty,
                  let hour = Self.number(fields[4], widths: 2...2), hour < 24,
                  let minute = Self.number(fields[5], widths: 2...2), minute < 60,
                  let second = Self.number(fields[6], widths: 2...2), second < 60,
                  hour + minute + second > 0 || fields.count > 7
            else { return nil }
        }
        if fields.count > 7 {
            let words = fields[8...]
            guard fields[7].isEmpty, words.allSatisfy({ $0.count == 4 && $0.allSatisfy(SeerAura.isHexDigit) }),
                  words.last?.allSatisfy({ $0 == UInt8(ascii: "0") }) == false
            else { return nil }
        }
        rawValue = raw
    }

    private static func isDigit(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
    }

    private static func number(_ field: Substring.UTF8View, widths: ClosedRange<Int>) -> Int? {
        guard widths.contains(field.count), field.allSatisfy(isDigit) else { return nil }
        return Int(Substring(field))
    }
}

struct SeerEnvelope: Equatable, Sendable {
    let action: SeerAction
    let operation: SeerOperationID
    let epoch: SeerEpoch
    let postRoute: ShipRoute
    let body: Data
    let lookupRoute: ShipRoute

    init(action: SeerAction, epoch: SeerEpoch) throws {
        guard action.isFormAddressable else { throw SeerFormError.unaddressableID }
        self.action = action
        self.epoch = epoch
        postRoute = try ShipRoute(ShipPath("/apps/seer/actions")).appending(action.route)
        if case let .rwkvPredictions(batch) = action {
            // The loader bound the batch to its operation ID and epoch; its bytes go as they are.
            guard epoch == batch.epoch else { throw SeerPredictionBatch.InvalidForm() }
            operation = batch.operation
            body = batch.body
        } else {
            operation = SeerOperationID()
            body = action.fields.adding("operation-id", operation.rawValue).adding("idempotency-epoch", epoch.rawValue).encoded()
        }
        lookupRoute = try ShipRoute(ShipPath("/apps/seer/operation-result"))
            .adding(query: "idempotency-epoch", epoch.rawValue)
            .adding(query: "operation-id", operation.rawValue)
    }

    func canReplay(after receipt: SeerReceipt?) -> Bool {
        // Only a grade can replay, after proving the same presented face.
        guard action.isGrade, let receipt else { return false }
        return receipt.epoch == epoch.rawValue && receipt.operation == operation.rawValue && receipt.isLookupMiss
    }
}
