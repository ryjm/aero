import Foundation

public enum Blob: Hashable, Sendable {
    case text(String)
    case binary(Data)

    public var byteCount: Int {
        switch self {
        case let .text(text): return text.utf8.count
        case let .binary(data): return data.count
        }
    }

    init(_ data: Data) {
        let text = String(decoding: data, as: UTF8.self)
        if !data.contains(0), text.utf8.elementsEqual(data) {
            self = .text(text)
        } else {
            self = .binary(data)
        }
    }
}

public enum Body: Hashable, Sendable {
    case inline(Blob)
    case tooLarge(byteCount: Int)
    case notLoaded

    var isWithheld: Bool {
        if case .tooLarge = self { return true }
        return false
    }
}

public struct FileChange: Hashable, Sendable {
    public let path: FilePath
    public let kind: Kind

    public enum Kind: Hashable, Sendable {
        case added(new: Body)
        case modified(old: Body, new: Body)
        case deleted(old: Body)
    }
}

public struct ChangeSet: Hashable, Sendable {
    public let items: [FileChange]
    public let total: Int

    public var isComplete: Bool {
        items.count == total
    }
}

public struct Comparison: Hashable, Sendable {
    public let base: GitOID
    public let head: GitOID
    public let changes: ChangeSet
}

private struct ChangeSide {
    let size: Int
    let content: String
    let sizeCursor: WireCursor
    let contentCursor: WireCursor

    init(_ cursor: WireCursor, size sizeKey: String, content contentKey: String) throws(UrgitError) {
        sizeCursor = try cursor.field(sizeKey)
        size = try sizeCursor.count()
        contentCursor = try cursor.field(contentKey)
        content = try contentCursor.string()
    }

    var isEmpty: Bool {
        size == 0 && content.isEmpty
    }

    func requireAbsent() throws(UrgitError) {
        guard size == 0 else { throw sizeCursor.error("absent side must have size 0") }
        guard content.isEmpty else { throw contentCursor.error("absent side must have empty content") }
    }

    func body() throws(UrgitError) -> Body {
        if !content.isEmpty {
            let data = try contentCursor.base64()
            guard data.count == size else {
                throw contentCursor.error("decoded \(data.count) bytes but size is \(size)")
            }
            return .inline(Blob(data))
        }
        return size > 0 ? .tooLarge(byteCount: size) : .inline(.text(""))
    }
}

extension FileChange: WireDecodable {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> FileChange {
        let path = try cursor.field("path").decode(FilePath.self)
        let statusCursor = try cursor.field("status")
        let status = try statusCursor.string()
        let old = try ChangeSide(cursor, size: "oldSize", content: "oldContent")
        let new = try ChangeSide(cursor, size: "newSize", content: "newContent")
        let truncatedCursor = try cursor.field("truncated")
        let truncated = try truncatedCursor.bool()
        let present: [ChangeSide]
        switch status {
        case "added":
            try old.requireAbsent()
            present = [new]
        case "modified":
            present = [old, new]
        case "deleted":
            try new.requireAbsent()
            present = [old]
        default:
            throw statusCursor.error("unknown status")
        }
        var bodies: [Body] = []
        if truncated, present.allSatisfy(\.isEmpty) {
            bodies = present.map { _ in .notLoaded }
        } else {
            for side in present {
                bodies.append(try side.body())
            }
            let withheld = bodies.contains(where: \.isWithheld)
            guard truncated == withheld else {
                throw truncatedCursor.error(truncated ? "truncated is set but no content was withheld" : "content was withheld but truncated is not set")
            }
        }
        let kind: Kind
        switch (status, bodies.count) {
        case ("added", 1):
            kind = .added(new: bodies[0])
        case ("modified", 2):
            kind = .modified(old: bodies[0], new: bodies[1])
        case ("deleted", 1):
            kind = .deleted(old: bodies[0])
        default:
            throw statusCursor.error("unknown status")
        }
        return FileChange(path: path, kind: kind)
    }
}

extension ChangeSet {
    static func decode(_ cursor: WireCursor, requiresTruncatedFlag: Bool) throws(UrgitError) -> ChangeSet {
        let totalCursor = try cursor.field("changedCount")
        let total = try totalCursor.count()
        let flagCursor = requiresTruncatedFlag ? try cursor.field("changesTruncated") : nil
        let items = try cursor.field("changes").elements(of: FileChange.self)
        guard items.count <= total else {
            throw totalCursor.error("more changes than changedCount")
        }
        if let flagCursor, try flagCursor.bool(), items.count == total {
            throw flagCursor.error("changesTruncated is set but every change is present")
        }
        return ChangeSet(items: items, total: total)
    }
}

extension Comparison {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> Comparison {
        let base = try cursor.field("base").decode(GitOID.self)
        let head = try cursor.field("head").decode(GitOID.self)
        let changes = try ChangeSet.decode(cursor, requiresTruncatedFlag: true)
        return Comparison(base: base, head: head, changes: changes)
    }
}
