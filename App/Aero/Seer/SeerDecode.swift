import Foundation
import AeroKit

struct SeerDecodeError: Error, Equatable, Sendable, CustomStringConvertible {
    let path: String
    let reason: String

    var description: String { "\(path): \(reason)" }
}

struct StackName: Hashable, Sendable, Comparable {
    let rawValue: String
    var isFormAddressable: Bool { rawValue.utf8.first.map { (97...122).contains($0) } == true }

    init(_ raw: String, path: @autoclosure () -> String = "$") throws(SeerDecodeError) {
        do {
            rawValue = try Term(raw).value
        } catch {
            throw SeerDecodeError(path: path(), reason: "expected @tas stack name")
        }
    }

    /// `import-from-file` maps each filename byte to a lowercase letter, digit or hyphen, including the first.
    init(stored raw: String, path: @autoclosure () -> String = "$") throws(SeerDecodeError) {
        guard !raw.isEmpty, raw.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }) else {
            throw SeerDecodeError(path: path(), reason: "expected stored stack ID")
        }
        rawValue = raw
    }

    static func < (lhs: StackName, rhs: StackName) -> Bool { lhs.rawValue < rhs.rawValue }
}

struct ItemName: Hashable, Sendable, Comparable {
    let rawValue: String
    var isFormAddressable: Bool { rawValue.utf8.first.map { (97...122).contains($0) } == true }

    init(_ raw: String, path: @autoclosure () -> String = "$") throws(SeerDecodeError) {
        do {
            rawValue = try Term(raw).value
        } catch {
            throw SeerDecodeError(path: path(), reason: "expected @tas item name")
        }
    }

    /// The file importer stores rendered hashes. Form handlers parse `@tas` and cannot address a digit-leading ID.
    init(stored raw: String, path: @autoclosure () -> String = "$") throws(SeerDecodeError) {
        if let first = raw.utf8.first, (48...57).contains(first) {
            guard raw.utf8.dropFirst().allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }) else {
                throw SeerDecodeError(path: path(), reason: "expected stored item ID")
            }
            self.rawValue = raw
        } else {
            self = try ItemName(raw, path: path())
        }
    }

    static func < (lhs: ItemName, rhs: ItemName) -> Bool { lhs.rawValue < rhs.rawValue }
}

struct SeerCursor {
    let value: JSONValue
    private let place: SeerPlace

    init(_ value: JSONValue, path: String = "$") {
        self.init(value, at: .named(path))
    }

    private init(_ value: JSONValue, at place: SeerPlace) {
        self.value = value
        self.place = place
    }

    var path: String { place.path }

    func error(_ reason: String) -> SeerDecodeError {
        SeerDecodeError(path: path, reason: reason)
    }

    func childPath(_ key: String) -> String { SeerPlace.key(place, key).path }

    func field(_ key: String) throws(SeerDecodeError) -> SeerCursor {
        let fields = try object()
        guard let child = fields[key] else {
            throw SeerDecodeError(path: childPath(key), reason: "missing required key")
        }
        return SeerCursor(child, at: .key(place, key))
    }

    func optional(_ key: String) throws(SeerDecodeError) -> SeerCursor? {
        let fields = try object()
        guard let child = fields[key], child != .null else { return nil }
        return SeerCursor(child, at: .key(place, key))
    }

    func object() throws(SeerDecodeError) -> JSONObject {
        guard case let .object(fields) = value else { throw error("expected object") }
        return fields
    }

    func entries() throws(SeerDecodeError) -> [(key: String, cursor: SeerCursor)] {
        try object().sorted().map { (key: $0.key, cursor: SeerCursor($0.value, at: .key(place, $0.key))) }
    }

    func array() throws(SeerDecodeError) -> [SeerCursor] {
        guard case let .array(values) = value else { throw error("expected array") }
        return values.enumerated().map { SeerCursor($0.element, at: .index(place, $0.offset)) }
    }

    func string() throws(SeerDecodeError) -> String {
        guard case let .string(text) = value else { throw error("expected string") }
        return text
    }

    func bool() throws(SeerDecodeError) -> Bool {
        guard case let .bool(flag) = value else { throw error("expected boolean") }
        return flag
    }

    func integer() throws(SeerDecodeError) -> Int64 {
        guard case let .int(number) = value else { throw error("expected integer") }
        return number
    }

    func count() throws(SeerDecodeError) -> Int {
        guard let number = Int(exactly: try integer()), number >= 0 else { throw error("expected non-negative count") }
        return number
    }

    func milliseconds() throws(SeerDecodeError) -> Date {
        let raw: Double
        switch value {
        case let .int(number): raw = Double(number)
        case let .double(number): raw = number
        default: throw error("expected Unix milliseconds")
        }
        guard raw.isFinite else { throw error("expected finite Unix milliseconds") }
        return Date(timeIntervalSince1970: raw / 1000)
    }

    func ship() throws(SeerDecodeError) -> Ship {
        guard let ship = Ship(try string()) else { throw error("expected canonical @p ship") }
        return ship
    }

    func stackName() throws(SeerDecodeError) -> StackName {
        try StackName(stored: string(), path: path)
    }

    func itemName() throws(SeerDecodeError) -> ItemName {
        try ItemName(stored: string(), path: path)
    }
}

/// Where a cursor points, written out only for an error: a library has a dozen cursors a card.
private indirect enum SeerPlace: Sendable {
    case named(String)
    case key(SeerPlace, String)
    case index(SeerPlace, Int)

    var path: String {
        switch self {
        case let .named(path): return path
        case let .key(parent, key):
            let path = parent.path
            return path == "$" ? key : "\(path).\(key)"
        case let .index(parent, index): return "\(parent.path)[\(index)]"
        }
    }
}

enum SeerEvidence {
    /// An evidence ID as `scot %ux` prints it, at most 256 bits.
    static func reference(_ raw: String) throws(SeerDecodeError) -> String {
        guard raw.utf8.count <= 81, SeerAura.isUX(raw) else {
            throw SeerDecodeError(path: "evidence", reason: "invalid evidence reference")
        }
        return raw
    }
}
