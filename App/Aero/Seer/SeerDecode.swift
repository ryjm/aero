import Foundation
import AeroKit

struct SeerDecodeError: Error, Equatable, Sendable, CustomStringConvertible {
    let path: String
    let reason: String

    var description: String { "\(path): \(reason)" }
}

struct StackName: Hashable, Sendable {
    private let term: Term
    var rawValue: String { term.value }

    init(_ raw: String, path: String = "$") throws(SeerDecodeError) {
        do {
            term = try Term(raw)
        } catch {
            throw SeerDecodeError(path: path, reason: "expected @tas stack name")
        }
    }
}

struct ItemName: Hashable, Sendable {
    private let term: Term
    var rawValue: String { term.value }

    init(_ raw: String, path: String = "$") throws(SeerDecodeError) {
        do {
            term = try Term(raw)
        } catch {
            throw SeerDecodeError(path: path, reason: "expected @tas item name")
        }
    }
}

struct SeerCursor {
    let value: JSONValue
    let path: String

    init(_ value: JSONValue, path: String = "$") {
        self.value = value
        self.path = path
    }

    func error(_ reason: String) -> SeerDecodeError {
        SeerDecodeError(path: path, reason: reason)
    }

    func childPath(_ key: String) -> String {
        path == "$" ? key : "\(path).\(key)"
    }

    func field(_ key: String) throws(SeerDecodeError) -> SeerCursor {
        let fields = try object()
        guard let child = fields[key] else {
            throw SeerDecodeError(path: childPath(key), reason: "missing required key")
        }
        return SeerCursor(child, path: childPath(key))
    }

    func object() throws(SeerDecodeError) -> [String: JSONValue] {
        guard case let .object(fields) = value else { throw error("expected object") }
        return fields
    }

    func array() throws(SeerDecodeError) -> [SeerCursor] {
        guard case let .array(values) = value else { throw error("expected array") }
        return values.enumerated().map { SeerCursor($0.element, path: "\(path)[\($0.offset)]") }
    }

    func string() throws(SeerDecodeError) -> String {
        guard case let .string(text) = value else { throw error("expected string") }
        return text
    }

    func integer() throws(SeerDecodeError) -> Int64 {
        guard case let .int(number) = value else { throw error("expected integer") }
        return number
    }

    func ship() throws(SeerDecodeError) -> Ship {
        guard let ship = Ship(try string()) else { throw error("expected canonical @p ship") }
        return ship
    }

    func stackName() throws(SeerDecodeError) -> StackName {
        try StackName(string(), path: path)
    }

    func itemName() throws(SeerDecodeError) -> ItemName {
        try ItemName(string(), path: path)
    }
}
