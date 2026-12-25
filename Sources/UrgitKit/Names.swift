import AeroKit

public struct RepositoryName: Hashable, Sendable, Comparable {
    public let value: String

    public init?(_ raw: String) {
        let bytes = raw.utf8
        guard (1...100).contains(bytes.count), bytes.allSatisfy(Self.isAllowed) else { return nil }
        value = raw
    }

    public static func < (a: Self, b: Self) -> Bool {
        precedesByBytes(a.value, b.value)
    }

    private static func isAllowed(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"),
             UInt8(ascii: "A")...UInt8(ascii: "Z"),
             UInt8(ascii: "0")...UInt8(ascii: "9"),
             UInt8(ascii: "-"), UInt8(ascii: "_"), UInt8(ascii: "."):
            return true
        default:
            return false
        }
    }
}

public struct RefName: Hashable, Sendable, Comparable {
    public let full: String

    public enum Kind: Hashable, Sendable {
        case branch
        case tag
        case other
    }

    private static let branchPrefix = "refs/heads/"
    private static let tagPrefix = "refs/tags/"

    public init?(_ full: String) {
        guard !full.isEmpty, !full.utf8.contains(0) else { return nil }
        self.full = full
    }

    public static func branch(_ short: String) -> RefName? {
        guard !short.isEmpty else { return nil }
        return RefName(branchPrefix + short)
    }

    public var kind: Kind {
        if hasNonEmptyRemainder(after: Self.branchPrefix) { return .branch }
        if hasNonEmptyRemainder(after: Self.tagPrefix) { return .tag }
        return .other
    }

    public var short: String {
        switch kind {
        case .branch: return remainder(after: Self.branchPrefix)
        case .tag: return remainder(after: Self.tagPrefix)
        case .other: return full
        }
    }

    public static func == (a: Self, b: Self) -> Bool {
        matchesByBytes(a.full, b.full)
    }

    public static func < (a: Self, b: Self) -> Bool {
        precedesByBytes(a.full, b.full)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(ByteKey(full))
    }

    private func hasNonEmptyRemainder(after prefix: String) -> Bool {
        full.utf8.starts(with: prefix.utf8) && full.utf8.count > prefix.utf8.count
    }

    private func remainder(after prefix: String) -> String {
        String(Substring(full.utf8.dropFirst(prefix.utf8.count)))
    }
}

public struct GitOID: Hashable, Sendable {
    public let hex: String

    public init?(_ hex: String) {
        let bytes = hex.utf8
        guard bytes.count == 40, bytes.allSatisfy(Self.isLowercaseHex) else { return nil }
        self.hex = hex
    }

    public var short: String {
        String(hex.prefix(7))
    }

    static func isLowercaseHex(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains(byte)
    }
}

public struct ClayRevision: Hashable, Sendable, Comparable {
    public let number: Int

    public init?(_ number: Int) {
        guard number >= 1 else { return nil }
        self.number = number
    }

    public static func < (a: Self, b: Self) -> Bool {
        a.number < b.number
    }

    var wire: String {
        "r" + HoonDecimal.format(number)
    }
}

public enum CommitID: Hashable, Sendable, CustomStringConvertible {
    case git(GitOID)
    case clay(ClayRevision)

    public var description: String {
        switch self {
        case let .git(oid): return oid.hex
        case let .clay(revision): return "r\(revision.number)"
        }
    }

    var pathSegment: String {
        switch self {
        case let .git(oid): return oid.hex
        case let .clay(revision):
            let wire = revision.wire
            return wire.contains(".") ? wire + "." : wire
        }
    }
}

public enum GitRevision: Hashable, Sendable {
    case ref(RefName)
    case commit(GitOID)

    var wire: String {
        switch self {
        case let .ref(name): return name.full
        case let .commit(oid): return oid.hex
        }
    }
}

public enum Revision: Hashable, Sendable {
    case git(GitRevision)
    case clay(ClayRevision)

    var wire: String {
        switch self {
        case let .git(revision): return revision.wire
        case let .clay(revision): return revision.wire
        }
    }
}

enum PathSegment {
    static let maxDepth = 128
    private static let slash = UInt8(ascii: "/")

    static func areValid(_ segments: [String]) -> Bool {
        segments.count <= maxDepth && segments.allSatisfy(isValid)
    }

    static func isValid(_ segment: String) -> Bool {
        guard !segment.isEmpty, segment != ".", segment != "..", segment.utf8.count <= 255 else { return false }
        return !segment.utf8.contains { $0 == 0 || $0 == slash }
    }

    static func split(_ slashed: String) -> [String] {
        let body = slashed.utf8.first == slash ? slashed.utf8.dropFirst() : slashed.utf8[...]
        guard !body.isEmpty else { return [] }
        return body.split(separator: slash, omittingEmptySubsequences: false).map { String(Substring($0)) }
    }

    static func match(_ a: [String], _ b: [String]) -> Bool {
        a.elementsEqual(b, by: matchesByBytes)
    }

    static func precedes(_ a: [String], _ b: [String]) -> Bool {
        for (left, right) in zip(a, b) where !matchesByBytes(left, right) {
            return precedesByBytes(left, right)
        }
        return a.count < b.count
    }

    static func hash(_ segments: [String], into hasher: inout Hasher) {
        hasher.combine(segments.count)
        for segment in segments { hasher.combine(ByteKey(segment)) }
    }
}

public struct FilePath: Hashable, Sendable, Comparable {
    public let segments: [String]

    public init?(_ slashed: String) {
        self.init(segments: PathSegment.split(slashed))
    }

    /// Fails for an empty path, an invalid segment, or more than 128 segments.
    public init?(segments: [String]) {
        guard !segments.isEmpty, PathSegment.areValid(segments) else { return nil }
        self.segments = segments
    }

    public var name: String {
        segments.last ?? ""
    }

    public var parent: DirectoryPath {
        DirectoryPath(validated: Array(segments.dropLast()))
    }

    public static func == (a: Self, b: Self) -> Bool {
        PathSegment.match(a.segments, b.segments)
    }

    public static func < (a: Self, b: Self) -> Bool {
        PathSegment.precedes(a.segments, b.segments)
    }

    public func hash(into hasher: inout Hasher) {
        PathSegment.hash(segments, into: &hasher)
    }
}

public struct DirectoryPath: Hashable, Sendable, Comparable {
    public let segments: [String]

    public static let root = DirectoryPath(validated: [])

    public init?(segments: [String]) {
        guard PathSegment.areValid(segments) else { return nil }
        self.segments = segments
    }

    public init?(_ slashed: String) {
        var segments = PathSegment.split(slashed)
        if segments.count > 1, segments.last == "" {
            segments.removeLast()
        }
        self.init(segments: segments)
    }

    init(validated segments: [String]) {
        self.segments = segments
    }

    public var isRoot: Bool {
        segments.isEmpty
    }

    public var name: String? {
        segments.last
    }

    public var parent: DirectoryPath? {
        segments.isEmpty ? nil : DirectoryPath(validated: Array(segments.dropLast()))
    }

    public func appending(_ segment: String) -> DirectoryPath? {
        DirectoryPath(segments: segments + [segment])
    }

    public func isAncestor(of file: FilePath) -> Bool {
        file.segments.count > segments.count && file.segments.starts(with: segments, by: matchesByBytes)
    }

    public static func == (a: Self, b: Self) -> Bool {
        PathSegment.match(a.segments, b.segments)
    }

    public static func < (a: Self, b: Self) -> Bool {
        PathSegment.precedes(a.segments, b.segments)
    }

    public func hash(into hasher: inout Hasher) {
        PathSegment.hash(segments, into: &hasher)
    }
}

public struct ItemNumber: Hashable, Sendable, Comparable {
    public let value: Int

    public init?(_ value: Int) {
        guard value >= 1 else { return nil }
        self.value = value
    }

    public static func < (a: Self, b: Self) -> Bool {
        a.value < b.value
    }
}

public struct SearchQuery: Hashable, Sendable {
    public let text: String

    public init?(_ text: String) {
        guard (2...200).contains(text.utf8.count) else { return nil }
        self.text = text
    }
}
