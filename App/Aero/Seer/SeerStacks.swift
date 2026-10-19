import Foundation
import AeroKit

struct SeerStacks: Equatable, Sendable {
    let pubs: [StackName: SeerStack]
    let reviewQueue: [SeerReview]

    init(_ json: JSONValue) throws(SeerDecodeError) {
        let root = SeerCursor(json)
        let published = try root.field("pubs")
        var stacks: [StackName: SeerStack] = [:]
        for (key, value) in try published.object() {
            let path = published.childPath(key)
            let name = try StackName(key, path: path)
            stacks[name] = try SeerStack(SeerCursor(value, path: path))
        }
        var queue: [SeerReview] = []
        for row in try root.field("review").array() {
            queue.append(try SeerReview(row, pubs: stacks, queueIndex: queue.count))
        }
        pubs = stacks
        reviewQueue = queue
    }
}

struct SeerStack: Equatable, Sendable {
    let header: SeerStackHeader
    let items: [ItemName: SeerItem]
    let reviewItems: [ItemName: SeerItem]

    fileprivate init(_ cursor: SeerCursor) throws(SeerDecodeError) {
        header = try SeerStackHeader(cursor.field("info"))
        items = try Self.items(cursor.field("items"))
        reviewItems = try Self.items(cursor.field("review-items"))
    }

    private static func items(_ cursor: SeerCursor) throws(SeerDecodeError) -> [ItemName: SeerItem] {
        var items: [ItemName: SeerItem] = [:]
        for (key, value) in try cursor.object() {
            let path = cursor.childPath(key)
            let name = try ItemName(key, path: path)
            items[name] = try SeerItem(SeerCursor(value, path: path), name: name)
        }
        return items
    }
}

enum SeerStackHeader: Equatable, Sendable {
    case built(StackInfo)
    case failed([String])

    fileprivate init(_ cursor: SeerCursor) throws(SeerDecodeError) {
        switch cursor.value {
        case .object:
            self = .built(try StackInfo(cursor))
        case .array:
            var lines: [String] = []
            for line in try cursor.array() {
                lines.append(try line.string())
            }
            self = .failed(lines)
        default:
            throw cursor.error("expected stack info object or build failure lines")
        }
    }
}

struct StackInfo: Equatable, Sendable {
    let owner: Ship
    let title: String

    fileprivate init(_ cursor: SeerCursor) throws(SeerDecodeError) {
        owner = try cursor.field("owner").ship()
        title = try cursor.field("title").string()
    }
}

struct SeerItem: Equatable, Sendable {
    let name: ItemName
    let content: SeerContent
    let learn: SeerLearn
    let lastReviewMilliseconds: Int64?

    fileprivate init(_ cursor: SeerCursor, name: ItemName) throws(SeerDecodeError) {
        let identity = try cursor.field("name")
        guard try identity.itemName() == name else {
            throw identity.error("item name does not match dictionary key")
        }
        self.name = name
        content = try SeerContent(cursor.field("content"), name: name)
        learn = try SeerLearn(cursor.field("learn"))
        let lastReview = try cursor.field("last-review")
        if case .null = lastReview.value {
            lastReviewMilliseconds = nil
        } else {
            lastReviewMilliseconds = try lastReview.integer()
        }
    }
}

struct SeerContent: Equatable, Sendable {
    let author: Ship
    let title: String
    let front: String
    let back: String

    fileprivate init(_ cursor: SeerCursor, name: ItemName) throws(SeerDecodeError) {
        let noteID = try cursor.field("note-id")
        guard try noteID.itemName() == name else {
            throw noteID.error("note-id does not match item name")
        }
        author = try cursor.field("author").ship()
        title = try cursor.field("title").string()
        front = try cursor.field("front").string()
        back = try cursor.field("back").string()
    }
}

struct SeerReview: Equatable, Sendable {
    let who: Ship
    let stack: StackName
    let item: SeerItem
    let queueIndex: Int

    fileprivate init(_ cursor: SeerCursor, pubs: [StackName: SeerStack], queueIndex: Int) throws(SeerDecodeError) {
        let stackField = try cursor.field("stack")
        let stackName = try stackField.stackName()
        guard let resolvedStack = pubs[stackName] else {
            throw stackField.error("review stack is not in pubs")
        }
        let itemField = try cursor.field("item")
        let itemName = try itemField.itemName()
        guard let resolvedItem = resolvedStack.reviewItems[itemName] else {
            throw itemField.error("review item is not in stack review-items")
        }
        let whoField = try cursor.field("who")
        let author = try whoField.ship()
        guard author == resolvedItem.content.author else {
            throw whoField.error("review who does not match card author")
        }
        who = author
        stack = stackName
        item = resolvedItem
        self.queueIndex = queueIndex
    }
}
