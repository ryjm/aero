import AeroKit
import Foundation

struct ObeliskDatabase: Hashable, Sendable {
    private let term: Term
    var rawValue: String { term.value }

    init(_ raw: String) throws(ObeliskWireError) {
        do { term = try Term(raw) }
        catch { throw .invalidDatabase(raw) }
    }
}

struct ObeliskResultID: Hashable, Sendable {
    let value: UInt64
    let rawValue: String

    fileprivate init(value: UInt64, rawValue: String) {
        self.value = value
        self.rawValue = rawValue
    }
}

struct ObeliskRun: Hashable, Sendable {
    let resultID: ObeliskResultID
    let commands: [ObeliskCommand]
    let schemaChanged: Bool
}

struct ObeliskCommand: Hashable, Sendable {
    let index: Int
    let results: [ObeliskResult]
}

enum ObeliskResult: Hashable, Sendable {
    case text(ObeliskTextKind, String)
    case count(Int)
    case time(ObeliskTimeKind, String)
    case resultSet(ObeliskResultSet)
}

enum ObeliskTextKind: Hashable, Sendable {
    case action, relationName, message, relations, selectRelation
}

enum ObeliskTimeKind: Hashable, Sendable {
    case server, security, schema, data
}

struct ObeliskResultSet: Hashable, Sendable {
    let columns: [ObeliskColumnHead]
    let rows: [[ObeliskCell]]
}

struct ObeliskColumnHead: Hashable, Sendable {
    let name: String
    let aura: String
}

struct ObeliskCell: Hashable, Sendable {
    let name: String
    let aura: String
    let value: String
}

struct ObeliskParse: Hashable, Sendable {
    let commands: [String]
    let text: String
}

struct ObeliskSchema: Hashable, Sendable {
    let defaultDatabase: String
    let databases: [ObeliskSchemaDatabase]
}

struct ObeliskSchemaDatabase: Hashable, Sendable {
    let name: String
    let isDefault: Bool
    let namespaces: [ObeliskNamespace]
}

struct ObeliskNamespace: Hashable, Sendable {
    let name: String
    let relations: [ObeliskRelation]
}

struct ObeliskRelation: Hashable, Sendable {
    let database: String
    let namespace: String
    let name: String
    let kind: ObeliskRelationKind
    let columns: [ObeliskColumn]
    let foreignKeys: [ObeliskForeignKey]
}

enum ObeliskRelationKind: String, Hashable, Sendable {
    case table, view
}

struct ObeliskColumn: Hashable, Sendable {
    let name: String
    let aura: String
    let bunt: String
    let ordinal: Int
    let key: ObeliskKey?
}

struct ObeliskKey: Hashable, Sendable {
    let ordinal: Int
    let ascending: Bool
}

struct ObeliskForeignKey: Hashable, Sendable {
    let parentNamespace: String
    let parentTable: String
    let ordinal: Int
    let parentColumn: String
    let childColumn: String
    let onDelete: String
    let onUpdate: String
}

enum ObeliskFailureCode: Hashable, Sendable {
    case badRequest, unauthorized, notFound, conflict, unprocessable, queueFull, payloadTooLarge,
         unsupportedMedia, `internal`, unavailable, timeout
    case other(String)

    fileprivate init(_ code: String) {
        switch code {
        case "bad-request": self = .badRequest
        case "unauthorized": self = .unauthorized
        case "not-found": self = .notFound
        case "conflict": self = .conflict
        case "unprocessable": self = .unprocessable
        case "queue-full": self = .queueFull
        case "payload-too-large": self = .payloadTooLarge
        case "unsupported-media": self = .unsupportedMedia
        case "internal": self = .internal
        case "unavailable": self = .unavailable
        case "timeout": self = .timeout
        default: self = .other(code)
        }
    }
}

struct ObeliskFailure: Error, Hashable, Sendable {
    let status: Int
    let code: ObeliskFailureCode
    let message: String
    let retryable: Bool
    let details: [String]
}

enum ObeliskWireError: Error, Hashable, Sendable {
    case invalidDatabase(String)
    case malformedReply(status: Int, reason: String)
}

struct ObeliskAPI: Sendable {
    let access: any ShipAccess

    func run(_ script: String, database: ObeliskDatabase) async throws -> ObeliskRun {
        try await reply("run", database: database, script: script).run()
    }

    func parse(_ script: String, database: ObeliskDatabase) async throws -> ObeliskParse {
        let reply = try await reply("parse", database: database, script: script)
        return try ObeliskParse(commands: reply.field("commands").strings(), text: reply.field("text").string())
    }

    func schema(database: ObeliskDatabase?) async throws -> ObeliskSchema {
        try await reply("schema", database: database).field("value").schema()
    }

    private func reply(_ op: String, database: ObeliskDatabase?, script: String? = nil) async throws -> ObeliskReply {
        var body: [String: JSONValue] = ["type": .string(op)]
        if let database { body["defaultDatabase"] = .string(database.rawValue) }
        if let script { body["script"] = .string(script) }
        let response = try await access.request(.postJSON(.object(body)), path: ShipPath("/apps/obelisk/api/\(op)"))
        return try ObeliskReply(response, op: op)
    }
}

private struct ObeliskReply {
    let value: JSONValue
    let status: Int
    let path: String

    init(_ response: ShipResponse, op: String) throws {
        status = response.status
        path = "reply"
        let data: Data
        do { data = try HoonNumberJSON.repair(response.body) }
        catch { throw ObeliskWireError.malformedReply(status: status, reason: "\(error)") }
        guard let parsed = try? JSONValue.parse(data) else {
            throw ObeliskWireError.malformedReply(status: status, reason: "body is not JSON")
        }
        value = parsed
        let type = try field("type").string()
        if (200..<300).contains(status), type == op { return }
        if !(200..<300).contains(status), type == "error" {
            throw try field("error").failure()
        }
        throw malformed("type \(type) does not match operation and status")
    }

    private init(value: JSONValue, status: Int, path: String) {
        self.value = value
        self.status = status
        self.path = path
    }

    func field(_ key: String) throws(ObeliskWireError) -> Self {
        guard case let .object(fields) = value else { throw malformed("must be an object") }
        guard let child = fields[key] else { throw malformed("missing \(key)") }
        return Self(value: child, status: status, path: "\(path).\(key)")
    }

    func optionalField(_ key: String) throws(ObeliskWireError) -> Self? {
        guard case let .object(fields) = value else { throw malformed("must be an object") }
        guard let child = fields[key] else { return nil }
        return Self(value: child, status: status, path: "\(path).\(key)")
    }

    func string() throws(ObeliskWireError) -> String {
        guard case let .string(text) = value else { throw malformed("must be a string") }
        return text
    }

    func bool() throws(ObeliskWireError) -> Bool {
        guard case let .bool(flag) = value else { throw malformed("must be a bool") }
        return flag
    }

    func number() throws(ObeliskWireError) -> Int {
        guard case let .int(number) = value, number >= 0, let integer = Int(exactly: number) else {
            throw malformed("must be a non-negative integer")
        }
        return integer
    }

    func array() throws(ObeliskWireError) -> [Self] {
        guard case let .array(items) = value else { throw malformed("must be an array") }
        return items.enumerated().map { Self(value: $0.element, status: status, path: "\(path)[\($0.offset)]") }
    }

    func strings() throws -> [String] { try array().map { try $0.string() } }

    func run() throws -> ObeliskRun {
        let raw = try field("resultId").string()
        guard let id = HoonNumberJSON.ud(raw) else { throw malformed("invalid resultId") }
        return try ObeliskRun(
            resultID: ObeliskResultID(value: id, rawValue: raw),
            commands: field("commands").array().map {
                try ObeliskCommand(
                    index: $0.field("index").number(),
                    results: $0.field("results").array().map { try $0.result() }
                )
            },
            schemaChanged: field("schemaChanged").bool()
        )
    }

    func result() throws -> ObeliskResult {
        let type = try field("type").string()
        switch type {
        case "action": return .text(.action, try field("value").string())
        case "relation-name": return .text(.relationName, try field("value").string())
        case "message": return .text(.message, try field("value").string())
        case "relations": return .text(.relations, try field("value").string())
        case "select-relation": return .text(.selectRelation, try field("value").string())
        case "vector-count": return .count(try field("value").number())
        case "server-time": return .time(.server, try field("value").string())
        case "security-time": return .time(.security, try field("value").string())
        case "schema-time": return .time(.schema, try field("value").string())
        case "data-time": return .time(.data, try field("value").string())
        case "result-set":
            let content = try field("value")
            return try .resultSet(ObeliskResultSet(
                columns: content.field("columns").array().map {
                    try ObeliskColumnHead(name: $0.field("name").string(), aura: $0.field("aura").string())
                },
                rows: content.field("rows").array().map {
                    try $0.array().map {
                        try ObeliskCell(
                            name: $0.field("name").string(), aura: $0.field("aura").string(),
                            value: $0.field("value").string()
                        )
                    }
                }
            ))
        default: throw malformed("unknown result type \(type)")
        }
    }

    func schema() throws -> ObeliskSchema {
        try ObeliskSchema(
            defaultDatabase: field("defaultDatabase").string(),
            databases: field("databases").array().map { database in
                try ObeliskSchemaDatabase(
                    name: database.field("name").string(), isDefault: database.field("default").bool(),
                    namespaces: database.field("namespaces").array().map { namespace in
                        try ObeliskNamespace(
                            name: namespace.field("name").string(),
                            relations: namespace.field("relations").array().map { try $0.relation() }
                        )
                    }
                )
            }
        )
    }

    func relation() throws -> ObeliskRelation {
        guard let kind = ObeliskRelationKind(rawValue: try field("kind").string()) else {
            throw malformed("kind must be table or view")
        }
        return try ObeliskRelation(
            database: field("database").string(), namespace: field("namespace").string(), name: field("name").string(),
            kind: kind, columns: field("columns").array().map { try $0.column() },
            foreignKeys: field("foreignKeys").array().map {
                try ObeliskForeignKey(
                    parentNamespace: $0.field("parentNamespace").string(),
                    parentTable: $0.field("parentTable").string(),
                    ordinal: $0.field("ordinal").number(), parentColumn: $0.field("parentColumn").string(),
                    childColumn: $0.field("childColumn").string(), onDelete: $0.field("onDelete").string(),
                    onUpdate: $0.field("onUpdate").string()
                )
            }
        )
    }

    func column() throws -> ObeliskColumn {
        let key = try field("key")
        return try ObeliskColumn(
            name: field("name").string(), aura: field("aura").string(), bunt: field("bunt").string(),
            ordinal: field("ordinal").number(),
            key: key.value == .null ? nil : ObeliskKey(
                ordinal: key.field("ordinal").number(), ascending: key.field("ascending").bool()
            )
        )
    }

    func failure() throws -> ObeliskFailure {
        guard try field("status").number() == status else { throw malformed("status does not match HTTP status") }
        let details = try optionalField("details")?.strings() ?? []
        return try ObeliskFailure(
            status: status, code: ObeliskFailureCode(field("code").string()), message: field("message").string(),
            retryable: field("retryable").bool(), details: details
        )
    }

    private func malformed(_ reason: String) -> ObeliskWireError {
        .malformedReply(status: status, reason: "\(path): \(reason)")
    }
}
