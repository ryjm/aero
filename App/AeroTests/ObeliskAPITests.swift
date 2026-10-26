import AeroKit
import Foundation
import Testing
@testable import Aero

private func obeliskFixture(_ name: String) throws -> Data {
    try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures/Obelisk/\(name)"))
}

@Test(arguments: ["Bad DB", "", "1abc"])
func obeliskDatabaseRejectsInvalidTerms(_ raw: String) {
    #expect(throws: ObeliskWireError.invalidDatabase(raw)) { try ObeliskDatabase(raw) }
}

@Test(arguments: ["sys", "my-db2"])
func obeliskDatabasePreservesValidTerms(_ raw: String) throws {
    #expect(try ObeliskDatabase(raw).rawValue == raw)
}

@Test func obeliskRunDecodesEveryResultKindAndPostsTheExactRequest() async throws {
    let access = try ObeliskTestAccess(fixture: "obelisk-run-all-results.json")
    let run = try await ObeliskAPI(access: access).run("SELECT 1;\n'quoted'", database: ObeliskDatabase("sys"))
    #expect(run.resultID.value == 1000)
    #expect(run.resultID.rawValue == "1.000")
    #expect(run == ObeliskRun(resultID: run.resultID, commands: [
        ObeliskCommand(index: 0, results: [
            .text(.action, "SELECT"), .text(.relationName, "sys.public.items"), .text(.message, "done"),
            .count(1234567), .time(.server, "~2026.8.1"), .time(.security, "~2026.8.1..12.30.00..0a1b"),
            .time(.schema, "~2026.8.2"), .time(.data, "~2026.8.3")
        ]),
        ObeliskCommand(index: 1000, results: [
            .resultSet(ObeliskResultSet(
                columns: [ObeliskColumnHead(name: "id", aura: "ud"), ObeliskColumnHead(name: "text", aura: "t")],
                rows: [
                    [ObeliskCell(name: "id", aura: "ud", value: "1.000"),
                        ObeliskCell(name: "text", aura: "t", value: "'hi'")],
                    [ObeliskCell(name: "id", aura: "ud", value: "2"),
                        ObeliskCell(name: "text", aura: "t", value: "'bye'")]
                ]
            )),
            .text(.relations, "items"), .text(.selectRelation, "sys.public.items")
        ])
    ], schemaChanged: true))
    #expect(await access.calls == [ObeliskCall(request: .postJSON(.object([
        "type": .string("run"), "defaultDatabase": .string("sys"), "script": .string("SELECT 1;\n'quoted'")
    ])), path: try ShipPath("/apps/obelisk/api/run"))])
}

@Test func obeliskRunDecodesSmallNumbersAndUnchangedSchema() async throws {
    let access = try ObeliskTestAccess(fixture: "obelisk-run-small.json")
    let run = try await ObeliskAPI(access: access).run("", database: ObeliskDatabase("sys"))
    #expect(run.resultID.value == 7)
    #expect(run.resultID.rawValue == "7")
    #expect(run == ObeliskRun(
        resultID: run.resultID, commands: [ObeliskCommand(index: 0, results: [.count(42)])], schemaChanged: false
    ))
}

@Test func obeliskParsePostsItsScriptAndDecodesCommandsAndText() async throws {
    let access = try ObeliskTestAccess(fixture: "obelisk-parse.json")
    let parsed = try await ObeliskAPI(access: access).parse("SELECT 1;", database: ObeliskDatabase("my-db2"))
    #expect(parsed == ObeliskParse(commands: ["SELECT 1;", "INSERT ..."], text: "SELECT 1;\nINSERT ..."))
    #expect(await access.calls == [ObeliskCall(request: .postJSON(.object([
        "type": .string("parse"), "defaultDatabase": .string("my-db2"), "script": .string("SELECT 1;")
    ])), path: try ShipPath("/apps/obelisk/api/parse"))])
}

@Test(arguments: [nil, "sys"] as [String?])
func obeliskSchemaDecodesTheFullStructureAndOmitsAnAbsentDatabase(_ database: String?) async throws {
    let access = try ObeliskTestAccess(fixture: "obelisk-schema.json")
    let schema = try await ObeliskAPI(access: access).schema(database: database.map { try ObeliskDatabase($0) })
    #expect(schema == ObeliskSchema(defaultDatabase: "sys", databases: [
        ObeliskSchemaDatabase(name: "sys", isDefault: true, namespaces: [
            ObeliskNamespace(name: "public", relations: [
                ObeliskRelation(database: "sys", namespace: "public", name: "items", kind: .table, columns: [
                    ObeliskColumn(name: "id", aura: "@ud", bunt: "0", ordinal: 0,
                        key: ObeliskKey(ordinal: 1000, ascending: true)),
                    ObeliskColumn(name: "parent-id", aura: "@ud", bunt: "0", ordinal: 1000, key: nil)
                ], foreignKeys: [ObeliskForeignKey(
                    parentNamespace: "public", parentTable: "parent", ordinal: 1000,
                    parentColumn: "id", childColumn: "parent-id", onDelete: "restrict", onUpdate: "cascade"
                )]),
                ObeliskRelation(database: "sys", namespace: "public", name: "item-view", kind: .view,
                    columns: [ObeliskColumn(name: "id", aura: "@ud", bunt: "0", ordinal: 0, key: nil)], foreignKeys: [])
            ])
        ]),
        ObeliskSchemaDatabase(name: "example", isDefault: false, namespaces: [])
    ]))
    var body: [String: JSONValue] = ["type": .string("schema")]
    if let database { body["defaultDatabase"] = .string(database) }
    #expect(await access.calls == [ObeliskCall(
        request: .postJSON(.object(body)), path: try ShipPath("/apps/obelisk/api/schema")
    )])
}

@Test(arguments: [
    ("obelisk-error-unprocessable.json", ObeliskFailure(
        status: 422, code: .unprocessable,
        message: "urQL parse failed", retryable: false, details: ["syntax error", "at line 1"]
    )),
    ("obelisk-error-queue-full.json", ObeliskFailure(
        status: 429, code: .queueFull,
        message: "Obelisk request queue is full", retryable: true, details: []
    )),
    ("obelisk-error-unavailable.json", ObeliskFailure(
        status: 503, code: .unavailable,
        message: "Obelisk is temporarily unavailable", retryable: true, details: []
    )),
    ("obelisk-error-timeout.json", ObeliskFailure(
        status: 504, code: .timeout,
        message: "Obelisk request timed out", retryable: true, details: []
    )),
    ("obelisk-error-unknown-code.json", ObeliskFailure(
        status: 418, code: .other("teapot"),
        message: "short and stout", retryable: false, details: []
    ))
])
func obeliskErrorsPreserveEveryFailureField(fixture: String, expected: ObeliskFailure) async throws {
    let access = try ObeliskTestAccess(fixture: fixture, status: expected.status)
    await #expect(throws: expected) {
        try await ObeliskAPI(access: access).run("", database: ObeliskDatabase("sys"))
    }
}

@Test(arguments: [
    (400, "bad-request", ObeliskFailureCode.badRequest), (401, "unauthorized", .unauthorized),
    (404, "not-found", .notFound), (405, "bad-request", .badRequest), (409, "conflict", .conflict),
    (413, "payload-too-large", .payloadTooLarge), (415, "unsupported-media", .unsupportedMedia),
    (500, "internal", .internal)
])
func obeliskErrorsDecodeRemainingCodesAndDefaultMissingDetails(
    status: Int, code: String, expected: ObeliskFailureCode
) async throws {
    let body = """
        {"type":"error","error":{"code":"\(code)","status":\(status),"message":"failed","retryable":false}}
        """
    let access = ObeliskTestAccess(body: Data(body.utf8), status: status)
    await #expect(throws: ObeliskFailure(
        status: status, code: expected, message: "failed", retryable: false, details: []
    )) {
        try await ObeliskAPI(access: access).schema(database: nil)
    }
}

private struct ObeliskCall: Equatable, Sendable {
    let request: ShipRequest
    let path: ShipPath
}

private enum ObeliskTestError: Error {
    case unexpectedCall
}

private actor ObeliskTestAccess: ShipAccess {
    private(set) var calls: [ObeliskCall] = []
    private var responses: [Result<ShipResponse, AeroError>]

    init(body: Data, status: Int = 200) {
        responses = [.success(ShipResponse(status: status, contentType: "application/json", body: body))]
    }

    init(fixture: String, status: Int = 200) throws {
        responses = [.success(ShipResponse(
            status: status, contentType: "application/json", body: try obeliskFixture(fixture)
        ))]
    }

    init(error: AeroError) { responses = [.failure(error)] }

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse {
        guard let path = route.shipPath else {
            Issue.record("Non-path route \(route.target)")
            throw AeroError.invalidPath(route.target)
        }
        calls.append(ObeliskCall(request: request, path: path))
        guard !responses.isEmpty else {
            Issue.record("Unexpected request to \(path.wire)")
            throw ObeliskTestError.unexpectedCall
        }
        return try responses.removeFirst().get()
    }

    func scry(app: Term, path: ShipPath) async throws -> JSONValue {
        Issue.record("Unexpected scry")
        throw ObeliskTestError.unexpectedCall
    }

    func fetchJSON(path: ShipPath) async throws -> JSONValue {
        Issue.record("Unexpected fetchJSON")
        throw ObeliskTestError.unexpectedCall
    }

    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription {
        Issue.record("Unexpected subscribe")
        throw ObeliskTestError.unexpectedCall
    }

    func unsubscribe(_ subscription: Subscription) async throws {
        Issue.record("Unexpected unsubscribe")
        throw ObeliskTestError.unexpectedCall
    }
}

@Test(arguments: [
    ("run", "", "", "not JSON", 200),
    ("run", "", "", "[]", 200),
    ("run", "", "", "{}", 200),
    ("run", "", "", #"{"type":5}"#, 200),
    ("run", "obelisk-error-unavailable.json", "", "", 200),
    ("run", "obelisk-run-small.json", "", "", 422),
    ("run", "obelisk-parse.json", "", "", 200),
    ("run", "obelisk-run-small.json", #""type":"run""#, #""type":"unknown""#, 200),
    ("run", "obelisk-run-small.json", "vector-count", "unknown", 200),
    ("run", "obelisk-run-small.json", #""value":42"#, #""value":"5""#, 200),
    ("run", "obelisk-run-small.json", #""value":42"#, #""value":-5"#, 200),
    ("run", "obelisk-run-small.json", #""value":42"#, #""value":1e3"#, 200),
    ("run", "obelisk-run-small.json", #""index":0"#, #""index":-1"#, 200),
    ("run", "obelisk-run-small.json", #""index":0"#, #""index":1.5"#, 200),
    ("run", "obelisk-run-small.json", #""index":0"#, #""index":"0""#, 200),
    ("run", "obelisk-run-small.json", #""index":0"#, #""index":9223372036854775808"#, 200),
    ("run", "obelisk-run-small.json", #""resultId":"7""#, #""resultId":"01""#, 200),
    ("run", "obelisk-run-small.json", #""resultId":"7""#, #""resultId":7"#, 200),
    ("run", "obelisk-run-small.json", #","schemaChanged":false"#, "", 200),
    ("run", "obelisk-error-unavailable.json", #""status":503"#, #""status":500"#, 503),
    ("run", "obelisk-error-unavailable.json", #""status":503"#, #""status":"503""#, 503),
    ("run", "obelisk-error-unavailable.json", #""details":[]"#, #""details":[5]"#, 503),
    ("run", "obelisk-error-unavailable.json", #""details":[]"#, #""details":null"#, 503),
    ("run", "obelisk-error-unavailable.json", #""status":503"#, #""status":200"#, 200),
    ("parse", "obelisk-parse.json", #""SELECT 1;","#, "5,", 200),
    ("parse", "obelisk-parse.json", #","text":"SELECT 1;\nINSERT ...""#, "", 200),
    ("parse", "obelisk-parse.json", "", "", 422),
    ("run", "obelisk-run-all-results.json", #""rows":[["#, #""rows":[5,["#, 200),
    ("run", "obelisk-run-all-results.json", #""value":"'hi'""#, #""value":5"#, 200),
    ("run", "obelisk-run-all-results.json", #"{"name":"id","aura":"ud"},{"name":"text","aura":"t"}"#,
        #"{"name":"id"},{"name":"text","aura":"t"}"#, 200),
    ("schema", "obelisk-schema.json", #""ordinal":1.000"#, #""ordinal":1.00"#, 200),
    ("schema", "obelisk-schema.json", #""ordinal":1.000"#, #""ordinal":-1"#, 200),
    ("schema", "obelisk-schema.json", #""kind":"table""#, #""kind":"index""#, 200),
    ("schema", "obelisk-schema.json", #","ascending":true"#, "", 200),
    ("schema", "obelisk-schema.json", #","key":null"#, "", 200),
    ("schema", "obelisk-schema.json", #""key":null"#, #""key":false"#, 200)
])
func obeliskMalformedRepliesThrowWireErrorsWithTheHTTPStatus(
    op: String, fixture: String, original: String, replacement: String, status: Int
) async throws {
    let text: String
    if fixture.isEmpty {
        text = replacement
    } else {
        let source = String(decoding: try obeliskFixture(fixture), as: UTF8.self)
        if original.isEmpty {
            text = source
        } else {
            #expect(source.contains(original))
            text = source.replacingOccurrences(of: original, with: replacement)
        }
    }
    let api = ObeliskAPI(access: ObeliskTestAccess(body: Data(text.utf8), status: status))
    do {
        switch op {
        case "schema": _ = try await api.schema(database: nil)
        case "parse": _ = try await api.parse("", database: ObeliskDatabase("sys"))
        default: _ = try await api.run("", database: ObeliskDatabase("sys"))
        }
        Issue.record("Malformed reply succeeded")
    } catch let error as ObeliskWireError {
        guard case let .malformedReply(actualStatus, _) = error else {
            Issue.record("Expected malformedReply, got \(error)")
            return
        }
        #expect(actualStatus == status)
    }
}

@Test(arguments: [
    ("obelisk-run-small.json", #"[{"index":0,"results":[{"type":"vector-count","value":42}]}]"#,
        "[5]", "reply.commands[0]: must be an object", 200),
    ("obelisk-run-small.json", #"{"type":"vector-count","value":42}"#,
        #"{"type":"other"}"#, "unknown result type other", 200),
    ("obelisk-error-unavailable.json", #""details":[]"#, #""details":[5]"#, "details[0]: must be a string", 503)
])
func obeliskMalformedReasonsNameTheProblem(
    fixture: String, original: String, replacement: String, fragment: String, status: Int
) async throws {
    let source = String(decoding: try obeliskFixture(fixture), as: UTF8.self)
    #expect(source.contains(original))
    let text = source.replacingOccurrences(of: original, with: replacement)
    let api = ObeliskAPI(access: ObeliskTestAccess(body: Data(text.utf8), status: status))
    do {
        _ = try await api.run("", database: ObeliskDatabase("sys"))
        Issue.record("Malformed reply succeeded")
    } catch let error as ObeliskWireError {
        guard case let .malformedReply(actualStatus, reason) = error else {
            Issue.record("Expected malformedReply, got \(error)")
            return
        }
        #expect(actualStatus == status)
        #expect(reason.contains(fragment))
    }
}

@Test func obeliskBadNumberErrorsIncludeTheOffendingToken() async throws {
    let source = String(decoding: try obeliskFixture("obelisk-run-small.json"), as: UTF8.self)
        .replacingOccurrences(of: #""index":0"#, with: #""index":1.00"#)
    let api = ObeliskAPI(access: ObeliskTestAccess(body: Data(source.utf8)))
    do {
        _ = try await api.run("", database: ObeliskDatabase("sys"))
        Issue.record("Malformed number succeeded")
    } catch let error as ObeliskWireError {
        guard case let .malformedReply(status, reason) = error else {
            Issue.record("Expected malformedReply, got \(error)")
            return
        }
        #expect(status == 200)
        #expect(reason.contains("1.00"))
    }
}

@Test(arguments: [AeroError.unauthorized, .closed, .http(status: 502, body: "gateway")], ["run", "parse", "schema"])
func obeliskTransportErrorsPropagateUnchanged(error: AeroError, op: String) async throws {
    let api = ObeliskAPI(access: ObeliskTestAccess(error: error))
    let database = try ObeliskDatabase("sys")
    await #expect(throws: error) {
        switch op {
        case "run": _ = try await api.run("", database: database)
        case "parse": _ = try await api.parse("", database: database)
        default: _ = try await api.schema(database: database)
        }
    }
}

@Test func obeliskRepliesIgnoreExtraFieldsAndAcceptOtherSuccessfulStatuses() async throws {
    let access = ObeliskTestAccess(
        body: Data(#"{"type":"parse","commands":[],"text":"","extra":{"anything":true}}"#.utf8), status: 201
    )
    #expect(
        try await ObeliskAPI(access: access).parse("", database: ObeliskDatabase("sys"))
            == ObeliskParse(commands: [], text: "")
    )
}
