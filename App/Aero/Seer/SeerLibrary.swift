import Foundation
import AeroKit

struct StackKey: Hashable, Sendable {
    let owner: Ship
    let name: StackName
}

struct CardKey: Hashable, Sendable {
    let owner: Ship
    let stack: StackName
    let item: ItemName

    var stackKey: StackKey { StackKey(owner: owner, name: stack) }
    var isFormAddressable: Bool { stack.isFormAddressable && item.isFormAddressable }
    var address: String { "\(owner.name)/\(stack.rawValue)/\(item.rawValue)" }

    init(owner: Ship, stack: StackName, item: ItemName) {
        self.owner = owner
        self.stack = stack
        self.item = item
    }

    init(_ cursor: SeerCursor) throws(SeerDecodeError) {
        owner = try cursor.field("who").ship()
        stack = try cursor.field("stack").stackName()
        item = try cursor.field("item").itemName()
    }

    static func queue(_ json: JSONValue) throws(SeerDecodeError) -> [CardKey] {
        try queue(SeerCursor(json))
    }

    static func queue(_ cursor: SeerCursor) throws(SeerDecodeError) -> [CardKey] {
        var keys: [CardKey] = []
        for row in try cursor.array() {
            keys.append(try CardKey(row))
        }
        return keys
    }
}

/// The ship's `head-revision` for a review card: opaque, compared only for equality, never parsed or built, never
/// empty (an empty field is a revision that never matches).
struct SeerReviewRevision: Hashable, Sendable {
    let rawValue: String

    init?(_ rawValue: String) {
        guard !rawValue.isEmpty else { return nil }
        self.rawValue = rawValue
    }
}

/// What `/seer/stacks.json` says about the head this library holds. A ship whose response has a top-level
/// `head-revision` key grades an answer that cites a revision only while that card is still its review head at that
/// revision, in the event that would record it; otherwise it records a `conflict` receipt and changes nothing.
enum SeerHeadRevision: Equatable, Sendable {
    /// No key: an older ship, which ignores the field and grades whatever card a form names.
    case unsupported
    /// The revision of this library's first review card, from the same response; nil when nothing is due.
    case read(SeerReviewRevision?)
    /// The ship checks answers, but a fact or a queue read changed this library after that response: it holds no
    /// revision for its head. Facts and `/seer/update-review.json` carry none.
    case unknown

    var checksAnswers: Bool { self != .unsupported }
}

/// `GET /seer/stacks.json`, the agent's `state-to-json`: our stacks, the stacks we follow, and the review queue in the ship's order.
struct SeerLibrary: Equatable, Sendable {
    let our: Ship
    private(set) var own: [StackName: SeerStack]
    private(set) var followed: [StackKey: SeerStack]
    let queue: [CardKey]
    private(set) var headRevision: SeerHeadRevision

    init(our: Ship, own: [StackName: SeerStack] = [:], followed: [StackKey: SeerStack] = [:], queue: [CardKey] = [],
         headRevision: SeerHeadRevision = .unsupported) {
        self.our = our
        self.own = own
        self.followed = followed
        self.queue = queue
        self.headRevision = headRevision
    }

    init(_ json: JSONValue, our: Ship) throws(SeerDecodeError) {
        let root = SeerCursor(json)
        self.our = our
        var own: [StackName: SeerStack] = [:]
        for (key, cursor) in try root.field("pubs").entries() {
            let name = try StackName(stored: key, path: cursor.path)
            own[name] = try SeerStack(cursor, key: StackKey(owner: our, name: name))
        }
        var followed: [StackKey: SeerStack] = [:]
        for (ship, stacks) in try root.field("subs").entries() {
            guard let owner = Ship("~" + ship) else { throw stacks.error("expected a ship name without its sig") }
            for (key, cursor) in try stacks.entries() {
                let stack = StackKey(owner: owner, name: try StackName(stored: key, path: cursor.path))
                followed[stack] = try SeerStack(cursor, key: stack)
            }
        }
        self.own = own
        self.followed = followed
        queue = try CardKey.queue(root.field("review"))
        // `head-revision` (desk 9aa0d9d, `app/seer.hoon:5527,5556–5591`): a string for the first review card, null
        // when nothing is due. Its presence, null included, is what says the ship checks answers.
        if let value = try root.object()["head-revision"] {
            let revision = SeerCursor(value, path: root.childPath("head-revision"))
            if value == .null {
                guard queue.isEmpty else { throw revision.error("expected a head revision for the first review card") }
                headRevision = .read(nil)
            } else {
                guard let read = SeerReviewRevision(try revision.string()), !queue.isEmpty else {
                    throw revision.error("expected a nonempty head revision, and only with a review card")
                }
                headRevision = .read(read)
            }
        } else {
            headRevision = .unsupported
        }
    }

    var ownStacks: [SeerStack] { own.values.sorted(by: SeerStack.displayOrder) }
    var followedStacks: [SeerStack] { followed.values.sorted(by: SeerStack.displayOrder) }

    func stack(_ key: StackKey) -> SeerStack? {
        key.owner == our ? own[key.name] : followed[key]
    }

    func item(_ key: CardKey) -> SeerItem? {
        stack(key.stackKey)?.item(named: key.item)
    }

    func due(in key: StackKey) -> Int {
        queue.reduce(0) { $0 + ($1.stackKey == key ? 1 : 0) }
    }

    /// An ordered prediction can omit due cards or include others. Only quote a change when the queue and review slots agree.
    func reviewAdditions(in stack: SeerStack) -> Int? {
        let queued = Set(queue)
        let missing = stack.cards.count { item in
            !queued.contains(CardKey(owner: stack.key.owner, stack: stack.key.name, item: item.name))
        }
        if missing == 0 { return 0 }
        guard queued.count == queue.count, queued == Set(own.values.flatMap { $0.slots.values }) else { return nil }
        return missing
    }

    /// A queue read's order over this library's stacks: no revision describes its head.
    func replacingQueue(_ queue: [CardKey]) -> SeerLibrary {
        SeerLibrary(our: our, own: own, followed: followed, queue: queue, headRevision: headRevision.checksAnswers ? .unknown : .unsupported)
    }

    /// Primary facts carry stack contents, but `update-review` carries a set,
    /// not the review order. Only the ordered GET replaces `queue`; the set is
    /// returned so a reader can tell whether a card is still under review.
    @discardableResult
    mutating func apply(_ fact: SeerPrimaryFact) throws(SeerDecodeError) -> Set<CardKey>? {
        if headRevision.checksAnswers { headRevision = .unknown }
        switch fact {
        case let .review(members):
            return members
        case let .stack(stack):
            setStack(stack, for: stack.key)
        case let .item(item, key):
            try change(key) { $0.put(item) }
        case let .stackDeleted(key):
            setStack(nil, for: key)
        case let .itemDeleted(card):
            try change(card.stackKey) { $0.remove(card.item) }
        }
        return nil
    }

    private mutating func change(_ key: StackKey, _ body: (inout SeerStack) -> Void) throws(SeerDecodeError) {
        guard var stack = stack(key) else {
            throw SeerDecodeError(path: "\(key.owner.name).\(key.name.rawValue)", reason: "missing parent stack")
        }
        body(&stack)
        setStack(stack, for: key)
    }

    private mutating func setStack(_ stack: SeerStack?, for key: StackKey) {
        if key.owner == our { own[key.name] = stack } else { followed[key] = stack }
    }
}

/// A `/seer-primary` fact, read apart from the library it changes: one can carry a whole stack.
enum SeerPrimaryFact: Equatable, Sendable {
    case review(Set<CardKey>)
    case stack(SeerStack)
    case item(SeerItem, StackKey)
    case stackDeleted(StackKey)
    case itemDeleted(CardKey)

    /// Cards, or keys of the review set, that decode well within a frame.
    private static let longestShort = 200

    /// Whether `json` carries so many cards or keys that decoding them could hold up a frame.
    static func isLong(_ json: JSONValue) -> Bool {
        guard let (_, payload) = try? SeerCursor(json).singleEntry() else { return false }
        if case let .array(keys) = payload.value { return keys.count > longestShort }
        guard let (_, stacks) = try? payload.singleEntry(), let (_, stack) = try? stacks.singleEntry() else { return false }
        return (try? stack.field("items").object().count) ?? 0 > longestShort
    }

    init(_ json: JSONValue) throws(SeerDecodeError) {
        let (tag, payload) = try SeerCursor(json).singleEntry()
        switch tag {
        case "update-review":
            guard case let .array(rows) = payload.value else { throw payload.error("expected review set") }
            var members: Set<CardKey> = []
            for row in rows { members.insert(try CardKey(SeerCursor(row))) }
            self = .review(members)
        case "add-stack", "update-stack", "add-item":
            let (who, stacks) = try payload.singleEntry()
            guard let owner = Ship(who) else { throw stacks.error("expected stack owner") }
            let (name, value) = try stacks.singleEntry()
            let key = StackKey(owner: owner, name: try StackName(stored: name, path: value.path))
            if tag == "add-item" {
                self = .item(try SeerItem(value, name: value.field("name").itemName()), key)
            } else {
                self = .stack(try SeerStack(value, key: key))
            }
        case "delete-stack":
            self = .stackDeleted(StackKey(owner: try payload.field("who").ship(), name: try payload.field("stack").stackName()))
        case "delete-item":
            self = .itemDeleted(try CardKey(payload))
        default:
            throw payload.error("unknown primary fact")
        }
    }
}

private extension SeerCursor {
    func singleEntry() throws(SeerDecodeError) -> (String, SeerCursor) {
        let fields = try object()
        guard fields.count == 1, let entry = fields.first else { throw error("expected one entry") }
        return (entry.key, SeerCursor(entry.value, path: childPath(entry.key)))
    }
}

enum SeerStackHeader: Equatable, Sendable {
    case built(StackInfo)
    case failed([String])
}

struct StackInfo: Equatable, Sendable {
    let owner: Ship
    let title: String
    let created: Date?
    let modified: Date?
}

struct SeerStack: Equatable, Sendable {
    let key: StackKey
    let header: SeerStackHeader
    /// Sorted by stored ID, as in the desk's `card-list`; queue order is independent.
    private(set) var cards: [SeerItem]
    /// `review-items`, by the key each slot is filed under: the card the queue reads the slot as, `[author stack name]`
    /// from the slot's own snapshot (`+sm2-reviews`). A copy of a followed stack keeps the publisher's slots, still
    /// authored by the publisher, under the keys of our copies of its cards (`+update-owner` re-owns only `items`).
    private(set) var slots: [ItemName: CardKey]
    let subscribers: [Ship]
    let lastUpdate: Date?

    var queued: Set<ItemName> { Set(slots.keys) }

    fileprivate init(_ cursor: SeerCursor, key: StackKey) throws(SeerDecodeError) {
        self.key = key
        let info = try cursor.field("info")
        switch info.value {
        case .object:
            header = .built(StackInfo(
                owner: try info.field("owner").ship(),
                title: try info.field("title").string(),
                created: try info.optional("date-created")?.milliseconds(),
                modified: try info.optional("last-modified")?.milliseconds()
            ))
        case .array:
            var lines: [String] = []
            for line in try info.array() { lines.append(try line.string()) }
            header = .failed(lines)
        default:
            throw info.error("expected stack info object or build failure lines")
        }
        let items = try cursor.field("items").entries()
        var cards: [SeerItem] = []
        cards.reserveCapacity(items.count)
        for (raw, item) in items {
            cards.append(try SeerItem(item, name: ItemName(stored: raw, path: item.path)))
        }
        self.cards = cards
        var slots: [ItemName: CardKey] = [:]
        for (raw, slot) in try cursor.field("review-items").entries() {
            let name = try ItemName(stored: raw, path: slot.path)
            slots[name] = CardKey(owner: try slot.field("content").field("author").ship(), stack: key.name,
                                  item: try slot.field("name").itemName())
        }
        self.slots = slots
        var subscribers: [Ship] = []
        for ship in try cursor.optional("subscribers")?.array() ?? [] { subscribers.append(try ship.ship()) }
        self.subscribers = subscribers
        lastUpdate = try cursor.optional("last-update")?.milliseconds()
    }

    /// `stack-title` in the web renderer: the stack's title, or its name when the stack failed to build.
    var title: String {
        if case let .built(info) = header { return info.title }
        return key.name.rawValue
    }

    func matchingCards(_ query: String) -> [SeerItem] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return cards }
        func matches(_ text: String) -> Bool {
            text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
        return cards.filter {
            matches($0.content.title) || matches($0.name.rawValue) || matches($0.content.frontText) || matches($0.content.backText)
        }
    }

    func item(named name: ItemName) -> SeerItem? {
        let index = insertionIndex(for: name)
        return index < cards.count && cards[index].name == name ? cards[index] : nil
    }

    /// The card the desk queues for `item`: the row's own `[author stack name]`, whatever key it is filed under
    /// (`+add-review-item`, `+sm2-reviews`).
    func queueKey(of item: SeerItem) -> CardKey {
        CardKey(owner: item.content.author, stack: key.name, item: item.rowName)
    }

    /// A grade writes the row back under its embedded name. An owned grade also clears the slot under
    /// that name, even if it belongs to another card. A scored card need not have a slot.
    func permitsPlainGrade(of card: CardKey, row: SeerItem, our: Ship) -> Bool {
        guard row.rowName == card.item else { return false }
        guard card.owner == our, let slot = slots[card.item] else { return true }
        return slot == card
    }

    fileprivate mutating func put(_ item: SeerItem) {
        let index = insertionIndex(for: item.name)
        if index < cards.count && cards[index].name == item.name {
            cards[index] = item
        } else {
            cards.insert(item, at: index)
        }
    }

    fileprivate mutating func remove(_ name: ItemName) {
        let index = insertionIndex(for: name)
        if index < cards.count && cards[index].name == name { cards.remove(at: index) }
        slots[name] = nil
    }

    private func insertionIndex(for name: ItemName) -> Int {
        var low = 0
        var high = cards.count
        while low < high {
            let mid = low + (high - low) / 2
            if cards[mid].name < name { low = mid + 1 } else { high = mid }
        }
        return low
    }

    static func displayOrder(_ lhs: SeerStack, _ rhs: SeerStack) -> Bool {
        let order = lhs.title.localizedStandardCompare(rhs.title)
        if order != .orderedSame { return order == .orderedAscending }
        return lhs.key.name < rhs.key.name
    }
}

struct SeerItem: Equatable, Sendable {
    /// The key the row is filed under in its stack's `items`, which forms address.
    let name: ItemName
    /// The `name` the row itself holds. The desk queues and grades a row under this name, not its key: a row filed
    /// under another card's key stands for that card (desk `31c3f8f`, `tests/seer.hoon:3146–3167`).
    let rowName: ItemName
    let content: SeerContent
    let learn: SeerLearn
    let lastReview: Date?

    fileprivate init(_ cursor: SeerCursor, name: ItemName) throws(SeerDecodeError) {
        self.name = name
        rowName = try cursor.field("name").itemName()
        content = try SeerContent(cursor.field("content"))
        learn = try SeerLearn(cursor.field("learn"))
        lastReview = try cursor.optional("last-review")?.milliseconds()
    }
}

struct SeerContent: Equatable, Sendable {
    let author: Ship
    let title: String
    let front: String
    let back: String
    let frontText: String
    let backText: String
    let created: Date?

    init(author: Ship, title: String, front: String, back: String, created: Date? = nil) {
        self.author = author
        self.title = title
        self.front = front
        self.back = back
        frontText = SeerBody.text(front)
        backText = SeerBody.text(back)
        self.created = created
    }

    fileprivate init(_ cursor: SeerCursor) throws(SeerDecodeError) {
        try self.init(author: cursor.field("author").ship(), title: cursor.field("title").string(),
                      front: cursor.field("front").string(), back: cursor.field("back").string(),
                      created: cursor.optional("date-created")?.milliseconds())
    }
}

enum SeerBody {
    /// The web's `body-text`: everything after the first `;>` marker and the byte that follows it, else the whole text.
    static func text(_ raw: String) -> String {
        let bytes = raw.utf8
        var rest = bytes[...]
        while let marker = rest.firstIndex(of: UInt8(ascii: ";")) {
            rest = rest[rest.index(after: marker)...]
            if rest.first == UInt8(ascii: ">") {
                return String(decoding: rest.dropFirst(2), as: UTF8.self)
            }
        }
        return raw
    }
}
