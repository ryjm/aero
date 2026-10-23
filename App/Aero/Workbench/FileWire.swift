import AeroKit
import Foundation

struct UruiPath: Hashable, Sendable {
    let segments: [String]

    init(_ segments: [String]) throws(UruiWireError) {
        for segment in segments where !Self.isKnot(segment) {
            throw UruiWireError.invalidSegment(segment)
        }
        self.segments = segments
    }

    fileprivate var json: JSONValue {
        .array(segments.map(JSONValue.string))
    }

    private static func isKnot(_ segment: String) -> Bool {
        guard !segment.isEmpty, segment != ".", segment != ".." else { return false }
        return segment.unicodeScalars.allSatisfy { scalar in
            ("a"..."z").contains(scalar)
                || ("0"..."9").contains(scalar)
                || scalar == "-"
                || scalar == "."
                || scalar == "_"
                || scalar == "~"
        }
    }
}

struct UruiHash: Hashable, Sendable {
    let rawValue: String

    fileprivate init(rawValue: String) {
        self.rawValue = rawValue
    }
}

enum UruiEntryKind: Sendable {
    case file
    case directory
}

struct UruiEntry: Hashable, Sendable {
    let path: UruiPath
    let kind: UruiEntryKind
}

enum UruiAccess: Sendable {
    case editable
    case readOnly
}

struct UruiDocument: Hashable, Sendable {
    let path: UruiPath
    let text: String
    let hash: UruiHash
    let access: UruiAccess
}

enum UruiSave: Hashable, Sendable {
    case create
    case replace(UruiHash)
    case overwrite
}

enum UruiFailureCode: Hashable, Sendable {
    case badRequest, unsupportedMedia, invalidPath, payloadTooLarge, notFound, exists, changed,
         unprocessable, readOnly, unavailable, timeout, `internal`
    case other(String)

    fileprivate init(_ code: String) {
        switch code {
        case "bad-request": self = .badRequest
        case "unsupported-media": self = .unsupportedMedia
        case "invalid-path": self = .invalidPath
        case "payload-too-large": self = .payloadTooLarge
        case "not-found": self = .notFound
        case "exists": self = .exists
        case "changed": self = .changed
        case "unprocessable": self = .unprocessable
        case "read-only": self = .readOnly
        case "unavailable": self = .unavailable
        case "timeout": self = .timeout
        case "internal": self = .internal
        default: self = .other(code)
        }
    }
}

struct UruiFailure: Error, Hashable, Sendable {
    let status: Int
    let code: UruiFailureCode
    let message: String
    let retryable: Bool
    let details: [String]
}

enum UruiWireError: Error, Hashable, Sendable {
    case invalidSegment(String)
    case malformedReply(status: Int, reason: String)
}

struct FileWire: Sendable {
    let route: ShipPath
    let access: any ShipAccess

    func browse(_ scope: UruiPath) async throws -> [UruiEntry] {
        try await reply(["op": .string("browse"), "scope": scope.json]).entries()
    }

    func load(_ path: UruiPath) async throws -> UruiDocument {
        let reply = try await reply(["op": .string("load"), "path": path.json])
        return UruiDocument(
            path: path, text: try reply.string("text"), hash: try reply.hash(), access: try reply.access()
        )
    }

    func save(_ path: UruiPath, text: String, mode: UruiSave) async throws -> UruiHash {
        var body: [String: JSONValue] = [
            "op": .string("save"), "path": path.json, "text": .string(text), "base": .null, "overwrite": .bool(false)
        ]
        switch mode {
        case .create:
            break
        case let .replace(base):
            body["base"] = .string(base.rawValue)
        case .overwrite:
            body["overwrite"] = .bool(true)
        }
        return try await reply(body).hash()
    }

    func delete(_ path: UruiPath, base: UruiHash) async throws {
        _ = try await reply(["op": .string("delete"), "path": path.json, "base": .string(base.rawValue)])
    }

    private func reply(_ body: [String: JSONValue]) async throws -> UruiReply {
        try UruiReply(await access.request(.postJSON(.object(body)), path: route))
    }
}

private struct UruiReply {
    let status: Int
    let fields: [String: JSONValue]

    init(_ response: ShipResponse) throws {
        status = response.status
        guard let parsed = try? JSONValue.parse(response.body), case let .object(fields) = parsed else {
            throw UruiWireError.malformedReply(status: status, reason: "body is not a JSON object")
        }
        guard case let .bool(ok)? = fields["ok"] else {
            throw UruiWireError.malformedReply(status: status, reason: "missing ok")
        }
        switch ((200..<300).contains(status), ok) {
        case (true, true):
            self.fields = fields
        case (false, false):
            throw try Self.failure(status: status, fields)
        default:
            throw UruiWireError.malformedReply(status: status, reason: "ok does not match status \(status)")
        }
    }

    func string(_ key: String) throws(UruiWireError) -> String {
        guard case let .string(text)? = fields[key] else { throw malformed("\(key) must be a string") }
        return text
    }

    func hash() throws(UruiWireError) -> UruiHash {
        let text = try string("hash")
        guard !text.isEmpty else { throw malformed("hash must not be empty") }
        return UruiHash(rawValue: text)
    }

    func access() throws(UruiWireError) -> UruiAccess {
        switch fields["readonly"] {
        case nil, .bool(false)?: return .editable
        case .bool(true)?: return .readOnly
        default: throw malformed("readonly must be a bool")
        }
    }

    func entries() throws(UruiWireError) -> [UruiEntry] {
        guard case let .array(items)? = fields["entries"] else { throw malformed("entries must be an array") }
        var entries: [UruiEntry] = []
        for item in items {
            guard case let .object(entry) = item, case let .array(segments)? = entry["path"] else {
                throw malformed("entry must have a path array")
            }
            let path: UruiPath
            do {
                path = try UruiPath(try Self.strings(segments, status: status))
            } catch {
                throw malformed("entry path has an invalid segment")
            }
            switch entry["kind"] {
            case .string("file")?: entries.append(UruiEntry(path: path, kind: .file))
            case .string("directory")?: entries.append(UruiEntry(path: path, kind: .directory))
            default: throw malformed("entry kind must be file or directory")
            }
        }
        return entries
    }

    private func malformed(_ reason: String) -> UruiWireError {
        .malformedReply(status: status, reason: reason)
    }

    private static func failure(status: Int, _ fields: [String: JSONValue]) throws(UruiWireError) -> UruiFailure {
        guard case let .object(error)? = fields["error"],
              case let .string(code)? = error["code"],
              case let .string(message)? = error["message"],
              case let .bool(retryable)? = error["retryable"] else {
            throw .malformedReply(status: status, reason: "malformed error envelope")
        }
        let details: [String]
        switch error["details"] {
        case nil: details = []
        case let .array(lines)?: details = try strings(lines, status: status)
        default: throw .malformedReply(status: status, reason: "details must be an array")
        }
        return UruiFailure(
            status: status, code: UruiFailureCode(code), message: message, retryable: retryable, details: details
        )
    }

    private static func strings(_ values: [JSONValue], status: Int) throws(UruiWireError) -> [String] {
        var strings: [String] = []
        for value in values {
            guard case let .string(text) = value else {
                throw .malformedReply(status: status, reason: "expected an array of strings")
            }
            strings.append(text)
        }
        return strings
    }
}
