import AeroKit
import Foundation

struct HeathcliffDesk: Hashable, Sendable {
    let name: String

    init(_ name: String) throws(HeathcliffWireError) {
        do { _ = try Term(name) }
        catch { throw .invalidDesk(name) }
        self.name = name
    }
}

struct HeathcliffRevision: Hashable, Sendable {
    let number: Int

    init(_ number: Int) throws(HeathcliffWireError) {
        guard number > 0 else { throw .invalidRevision(number) }
        self.number = number
    }
}

enum HeathcliffCase: Hashable, Sendable {
    case now
    case revision(HeathcliffRevision)

    fileprivate var segment: String {
        switch self {
        case .now: return "now"
        case let .revision(revision): return String(revision.number)
        }
    }
}

struct HeathcliffRoot: Hashable, Sendable {
    let desk: HeathcliffDesk
    let title: String
    let head: Int
}

struct HeathcliffTree: Hashable, Sendable {
    let head: Int
    let at: HeathcliffCase
    let paths: [UruiPath]
    let tombs: Set<UruiPath>
}

enum HeathcliffWireError: Error, Hashable, Sendable {
    case invalidDesk(String)
    case invalidRevision(Int)
}

struct HeathcliffAPI: Sendable {
    let access: any ShipAccess

    func roots() async throws -> [HeathcliffRoot] {
        try await reply(["op": .string("roots")]).field("roots").array().map { try $0.root() }
    }

    func tree(_ desk: HeathcliffDesk, at: HeathcliffCase, scope: UruiPath) async throws -> HeathcliffTree {
        try await reply([
            "op": .string("tree"), "desk": .string(desk.name), "case": .string(at.segment),
            "scope": .array(scope.segments.map(JSONValue.string))
        ]).tree()
    }

    func markdown(_ text: String) async throws -> String {
        try await reply(["op": .string("markdown"), "text": .string(text)]).field("html").string()
    }

    private func reply(_ body: [String: JSONValue]) async throws -> HeathcliffReply {
        let response = try await access.request(.postJSON(.object(body)), path: ShipPath("/heathcliff/api"))
        let repaired: Data
        do { repaired = try HoonNumberJSON.repair(response.body) }
        catch { throw UruiWireError.malformedReply(status: response.status, reason: "\(error)") }
        let envelope = try UruiReply(ShipResponse(status: response.status, contentType: response.contentType, body: repaired))
        return HeathcliffReply(value: .object(envelope.fields), status: envelope.status, path: "reply")
    }
}

private struct HeathcliffReply {
    let value: JSONValue
    let status: Int
    let path: String

    func field(_ key: String) throws(UruiWireError) -> Self {
        guard case let .object(fields) = value else { throw malformed("must be an object") }
        guard let child = fields[key] else { throw malformed("missing \(key)") }
        return Self(value: child, status: status, path: "\(path).\(key)")
    }

    func string() throws(UruiWireError) -> String {
        guard case let .string(text) = value else { throw malformed("must be a string") }
        return text
    }

    func count() throws(UruiWireError) -> Int {
        guard case let .int(number) = value, number >= 0, let integer = Int(exactly: number) else {
            throw malformed("must be a non-negative integer")
        }
        return integer
    }

    func array() throws(UruiWireError) -> [Self] {
        guard case let .array(items) = value else { throw malformed("must be an array") }
        return items.enumerated().map { Self(value: $0.element, status: status, path: "\(path)[\($0.offset)]") }
    }

    func root() throws -> HeathcliffRoot {
        let name = try field("desk").string()
        guard let desk = try? HeathcliffDesk(name) else { throw malformed("desk is not a desk name") }
        return try HeathcliffRoot(desk: desk, title: field("title").string(), head: field("rev").count())
    }

    func tree() throws -> HeathcliffTree {
        let head = try field("rev").count()
        let paths = try field("paths").array().map { try $0.uruiPath() }
        let tombs = try field("tombs").array().map { try $0.uruiPath() }
        let listed = Set(paths)
        for tomb in tombs where !listed.contains(tomb) {
            throw malformed("tombs names a path that is not in paths")
        }
        return HeathcliffTree(head: head, at: try field("case").at(head: head), paths: paths, tombs: Set(tombs))
    }

    func at(head: Int) throws(UruiWireError) -> HeathcliffCase {
        let segment = try string()
        if segment == "now" { return .now }
        guard Self.isPlainDecimal(segment), let number = Int(segment),
              let revision = try? HeathcliffRevision(number), revision.number <= head else {
            throw malformed("must be now or a revision no later than rev")
        }
        return .revision(revision)
    }

    func uruiPath() throws -> UruiPath {
        let segments = try array().map { try $0.string() }
        do { return try UruiPath(segments) }
        catch { throw malformed("has an invalid knot") }
    }

    private static func isPlainDecimal(_ text: String) -> Bool {
        guard let first = text.utf8.first, first != 48 else { return false }
        return text.utf8.allSatisfy { (48...57).contains($0) }
    }

    private func malformed(_ reason: String) -> UruiWireError {
        .malformedReply(status: status, reason: "\(path): \(reason)")
    }
}
