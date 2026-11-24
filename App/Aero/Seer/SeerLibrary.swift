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

/// `GET /seer/stacks.json`, the agent's `state-to-json`: our stacks, the stacks we follow, and the review queue in the ship's order.
struct SeerLibrary: Equatable, Sendable {
    let our: Ship
    private(set) var own: [StackName: SeerStack]
    private(set) var followed: [StackKey: SeerStack]
    let queue: [CardKey]

    init(our: Ship, own: [StackName: SeerStack] = [:], followed: [StackKey: SeerStack] = [:], queue: [CardKey] = []) {
        self.our = our
        self.own = own
        self.followed = followed
        self.queue = queue
    }

    init(_ json: JSONValue, our: Ship) throws(SeerDecodeError) {
        let root = SeerCursor(json)
        self.our = our
        var own: [StackName: SeerStack] = [:]
        for (key, cursor) in try root.field("pubs").entries() {
            let name = try StackName(key, path: cursor.path)
            own[name] = try SeerStack(cursor, key: StackKey(owner: our, name: name))
        }
        var followed: [StackKey: SeerStack] = [:]
        for (ship, stacks) in try root.field("subs").entries() {
            guard let owner = Ship("~" + ship) else { throw stacks.error("expected a ship name without its sig") }
            for (key, cursor) in try stacks.entries() {
                let stack = StackKey(owner: owner, name: try StackName(key, path: cursor.path))
                followed[stack] = try SeerStack(cursor, key: stack)
            }
        }
        self.own = own
        self.followed = followed
        queue = try CardKey.queue(root.field("review"))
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

    func replacingQueue(_ queue: [CardKey]) -> SeerLibrary {
        SeerLibrary(our: our, own: own, followed: followed, queue: queue)
    }

    /// Primary facts carry stack contents, but `update-review` carries a set,
    /// not the review order. Only the ordered GET replaces `queue`.
    mutating func apply(_ delta: JSONValue) throws(SeerDecodeError) {
        let (tag, payload) = try SeerCursor(delta).singleEntry()
        switch tag {
        case "update-review":
            guard case let .array(rows) = payload.value else { throw payload.error("expected review set") }
            for row in rows { _ = try CardKey(SeerCursor(row)) }
        case "add-stack", "update-stack", "add-item":
            let (who, stacks) = try payload.singleEntry()
            guard let owner = Ship(who) else { throw stacks.error("expected stack owner") }
            let (name, value) = try stacks.singleEntry()
            let key = StackKey(owner: owner, name: try StackName(name, path: value.path))
            if tag == "add-item" {
                guard var stack = stack(key) else { throw value.error("missing parent stack") }
                let id = try value.field("name").itemName()
                stack.put(try SeerItem(value, name: id))
                setStack(stack, for: key)
            } else {
                setStack(try SeerStack(value, key: key), for: key)
            }
        case "delete-stack":
            let key = StackKey(owner: try payload.field("who").ship(), name: try payload.field("stack").stackName())
            setStack(nil, for: key)
        case "delete-item":
            let card = try CardKey(payload)
            guard var stack = stack(card.stackKey) else { throw payload.error("missing parent stack") }
            stack.remove(card.item)
            setStack(stack, for: card.stackKey)
        default:
            throw payload.error("unknown primary fact")
        }
    }

    private mutating func setStack(_ stack: SeerStack?, for key: StackKey) {
        if key.owner == our { own[key.name] = stack } else { followed[key] = stack }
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
    private(set) var queued: Set<ItemName>
    let subscribers: [Ship]
    let lastUpdate: Date?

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
        let itemMap = try cursor.field("items")
        let fields = try itemMap.object()
        var cards: [SeerItem] = []
        cards.reserveCapacity(fields.count)
        for (raw, value) in fields {
            let item = SeerCursor(value, path: itemMap.childPath(raw))
            let name = try ItemName(stored: raw, path: item.path)
            cards.append(try SeerItem(item, name: name))
        }
        cards.sort { $0.name < $1.name }
        self.cards = cards
        var queued: Set<ItemName> = []
        let reviewItems = try cursor.field("review-items")
        for raw in try reviewItems.object().keys {
            queued.insert(try ItemName(stored: raw, path: reviewItems.childPath(raw)))
        }
        self.queued = queued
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
        queued.remove(name)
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
    let name: ItemName
    let content: SeerContent
    let learn: SeerLearn
    let lastReview: Date?

    fileprivate init(_ cursor: SeerCursor, name: ItemName) throws(SeerDecodeError) {
        self.name = name
        content = try SeerContent(cursor.field("content"))
        learn = try SeerLearn(cursor.field("learn"))
        lastReview = try cursor.optional("last-review")?.milliseconds()
    }

    init(name: ItemName, content: SeerContent, learn: SeerLearn, lastReview: Date?) {
        self.name = name
        self.content = content
        self.learn = learn
        self.lastReview = lastReview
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
