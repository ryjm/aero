import AeroKit
import Foundation
import Testing
@testable import Aero

func uruiFixture(_ name: String) throws -> Data {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/Urui/\(name)")
    return try Data(contentsOf: url)
}

@Test func fileWireBrowsePostsScopeToItsRouteAndDecodesFilesAndDirectories() async throws {
    let (wire, access) = try fileWire(uruiReply(200, "browse.json"))
    let scope = try UruiPath(["data", "graph-viz"])

    let entries = try await wire.browse(scope)

    #expect(await access.calls == [uruiCall(wire, ["op": .string("browse"), "scope": scope.json])])
    #expect(entries == [
        UruiEntry(path: try UruiPath(["data", "graph-viz", "examples"]), kind: .directory),
        UruiEntry(path: try UruiPath(["data", "graph-viz", "examples", "cluster", "dot"]), kind: .file),
        UruiEntry(path: try UruiPath(["data", "graph-viz", "hello", "dot"]), kind: .file)
    ])
}

@Test func fileWireBrowseAcceptsAnEmptyScopeAndAnEmptyListing() async throws {
    let (wire, access) = try fileWire(uruiReply(200, json: .object(["ok": .bool(true), "entries": .array([])])))

    let entries = try await wire.browse(try UruiPath([]))

    #expect(await access.calls == [uruiCall(wire, ["op": .string("browse"), "scope": .array([])])])
    #expect(entries.isEmpty)
}

@Test func fileWireLoadPostsPathAndDecodesTheOlderWireAsEditable() async throws {
    let (wire, access) = try fileWire(uruiReply(200, "load.json"))
    let path = try UruiPath(["data", "graph-viz", "hello", "dot"])

    let document = try await wire.load(path)

    #expect(await access.calls == [uruiCall(wire, ["op": .string("load"), "path": path.json])])
    #expect(document.path == path)
    #expect(document.text == "digraph G {\n  a -> b;\n  b -> c;\n}\n")
    #expect(document.hash.rawValue == "0v1.0g1f4.7mv3p.k6n0q.ltlg7.8a2rb.o3hjt.sjuho.dsqnm.5e8pf.1p4bc")
    #expect(document.access == .editable)
}

@Test func fileWireLoadReadsReadonlyTrueAsReadOnly() async throws {
    let (wire, _) = try fileWire(uruiReply(200, "load-readonly.json"))
    let path = try UruiPath(["base", "mar", "txt", "hoon"])

    let document = try await wire.load(path)

    #expect(document.path == path)
    #expect(document.access == .readOnly)
    #expect(document.hash.rawValue == "0v3.hq8bn.5lk4u.9d2ta.r7c0e.q1v6m.i3s8j.b5n2o.f9g4h.u0k7l.6p1dc")
    #expect(document.text.hasPrefix("|_  txt=wain\n"))
}

@Test func fileWireLoadReadsReadonlyFalseAsEditable() async throws {
    let (wire, _) = try fileWire(uruiReply(200, "load.json", setting: "readonly", to: .bool(false)))

    let document = try await wire.load(try UruiPath(["data", "graph-viz", "hello", "dot"]))

    #expect(document.access == .editable)
}

@Test(arguments: [(UruiSave.create, JSONValue.null, false), (UruiSave.overwrite, JSONValue.null, true)])
func fileWireSaveCreateAndOverwriteSendNullBaseAndTheOverwriteFlag(
    mode: UruiSave, base: JSONValue, overwrite: Bool
) async throws {
    let (wire, access) = try fileWire(uruiReply(200, "save.json"))
    let path = try UruiPath(["data", "graph-viz", "hello", "dot"])

    let hash = try await wire.save(path, text: "digraph G {}\n", mode: mode)

    #expect(await access.calls == [uruiCall(wire, [
        "op": .string("save"), "path": path.json, "text": .string("digraph G {}\n"),
        "base": base, "overwrite": .bool(overwrite)
    ])])
    #expect(hash.rawValue == "0v2.k2q7m.h0t9f.n6s3c.3dl8v.p0r1a.5bo4u.cj9ei.v7f2g.8hm6n.tq1lk")
}

@Test func fileWireSaveReplaceEchoesTheLoadedHashAsBase() async throws {
    let (wire, access) = try fileWire(uruiReply(200, "load.json"), uruiReply(200, "save.json"))
    let path = try UruiPath(["data", "graph-viz", "hello", "dot"])

    let document = try await wire.load(path)
    let hash = try await wire.save(path, text: "digraph G {}\n", mode: .replace(document.hash))

    #expect(await access.calls.last == uruiCall(wire, [
        "op": .string("save"), "path": path.json, "text": .string("digraph G {}\n"),
        "base": .string("0v1.0g1f4.7mv3p.k6n0q.ltlg7.8a2rb.o3hjt.sjuho.dsqnm.5e8pf.1p4bc"), "overwrite": .bool(false)
    ]))
    #expect(hash.rawValue == "0v2.k2q7m.h0t9f.n6s3c.3dl8v.p0r1a.5bo4u.cj9ei.v7f2g.8hm6n.tq1lk")
    #expect(hash != document.hash)
}

@Test func fileWireDeletePostsPathAndBaseAndSucceedsOnOk() async throws {
    let (wire, access) = try fileWire(uruiReply(200, "load.json"), uruiReply(200, "delete.json"))
    let path = try UruiPath(["data", "graph-viz", "hello", "dot"])

    let document = try await wire.load(path)
    try await wire.delete(path, base: document.hash)

    #expect(await access.calls.count == 2)
    #expect(await access.calls.last == uruiCall(wire, [
        "op": .string("delete"), "path": path.json,
        "base": .string("0v1.0g1f4.7mv3p.k6n0q.ltlg7.8a2rb.o3hjt.sjuho.dsqnm.5e8pf.1p4bc")
    ]))
}

@Test(arguments: [
    ("error-bad-request.json", UruiFailure(
        status: 400, code: .badRequest, message: "missing or ill-typed field", retryable: false, details: []
    )),
    ("error-bad-request-405.json", UruiFailure(
        status: 405, code: .badRequest, message: "method not allowed", retryable: false, details: []
    )),
    ("error-unsupported-media.json", UruiFailure(
        status: 415, code: .unsupportedMedia, message: "content-type must be application/json",
        retryable: false, details: []
    )),
    ("error-invalid-path.json", UruiFailure(
        status: 400, code: .invalidPath, message: "invalid file path", retryable: false, details: []
    )),
    ("error-payload-too-large.json", UruiFailure(
        status: 413, code: .payloadTooLarge, message: "request body is too large", retryable: false, details: []
    )),
    ("error-not-found.json", UruiFailure(
        status: 404, code: .notFound, message: "file not found", retryable: false, details: []
    )),
    ("error-exists.json", UruiFailure(
        status: 409, code: .exists, message: "file already exists", retryable: false, details: []
    )),
    ("error-changed.json", UruiFailure(
        status: 409, code: .changed, message: "file changed since it was loaded", retryable: false, details: []
    )),
    ("error-unprocessable.json", UruiFailure(
        status: 422, code: .unprocessable, message: "file content does not match its format", retryable: false,
        details: ["/data/graph-viz/hello/json", "round trip failed for /data/graph-viz/hello/json"]
    )),
    ("error-read-only.json", UruiFailure(
        status: 403, code: .readOnly, message: "file is read-only", retryable: false, details: []
    )),
    ("error-unavailable.json", UruiFailure(
        status: 503, code: .unavailable, message: "another file change is pending", retryable: true, details: []
    )),
    ("error-timeout.json", UruiFailure(
        status: 504, code: .timeout, message: "clay did not confirm the change", retryable: true, details: []
    )),
    ("error-internal.json", UruiFailure(
        status: 500, code: .internal, message: "clay load failed", retryable: false,
        details: ["/sys/vane/clay/hoon:<[1.204 7].[1.204 44]>", "unreadable stored file /data/graph-viz/hello/dot"]
    )),
    ("error-unknown.json", UruiFailure(
        status: 429, code: .other("quota-exceeded"), message: "store is full", retryable: false, details: []
    )),
    ("error-no-details.json", UruiFailure(
        status: 409, code: .exists, message: "file already exists", retryable: false, details: []
    ))
])
func fileWireThrowsTheServerFailureWithItsStatusCodeAndDetails(fixture: String, expected: UruiFailure) async throws {
    let (wire, access) = try fileWire(uruiReply(expected.status, fixture))

    await #expect(throws: expected) {
        try await wire.load(try UruiPath(["data", "graph-viz", "hello", "dot"]))
    }
    #expect(await access.calls.count == 1)
}

@Test func fileWireSaveAndDeleteThrowTheServerFailureUnchanged() async throws {
    let (wire, access) = try fileWire(
        uruiReply(200, "load.json"), uruiReply(409, "error-changed.json"), uruiReply(403, "error-read-only.json")
    )
    let path = try UruiPath(["data", "graph-viz", "hello", "dot"])
    let document = try await wire.load(path)

    await #expect(throws: UruiFailure(
        status: 409, code: .changed, message: "file changed since it was loaded", retryable: false, details: []
    )) {
        try await wire.save(path, text: "digraph G {}\n", mode: .replace(document.hash))
    }
    await #expect(throws: UruiFailure(
        status: 403, code: .readOnly, message: "file is read-only", retryable: false, details: []
    )) {
        try await wire.delete(path, base: document.hash)
    }
    #expect(await access.calls.count == 3)
}

@Test func fileWireIgnoresUnknownFieldsOnSuccessAndFailure() async throws {
    let (wire, _) = try fileWire(
        uruiReply(200, "load.json"),
        uruiReply(200, "load.json", setting: "extra", to: .object(["x": .int(1)])),
        uruiReply(409, json: .object([
            "ok": .bool(false), "extra": .object(["x": .int(1)]),
            "error": .object([
                "code": .string("exists"), "message": .string("file already exists"), "retryable": .bool(false),
                "details": .array([]), "hint": .string("pick another name")
            ])
        ]))
    )
    let path = try UruiPath(["data", "graph-viz", "hello", "dot"])

    let document = try await wire.load(path)
    let documentWithExtra = try await wire.load(path)

    #expect(documentWithExtra == document)
    await #expect(throws: UruiFailure(
        status: 409, code: .exists, message: "file already exists", retryable: false, details: []
    )) {
        try await wire.save(path, text: "digraph G {}\n", mode: .create)
    }
}

@Test(arguments: [
    (FileWireOp.load, 404, UruiBody.fixture("not-found.txt", contentType: "text/plain")),
    (FileWireOp.load, 500, .fixture("error.html", contentType: "text/html")),
    (FileWireOp.load, 200, .fixture("error-not-found.json")),
    (FileWireOp.load, 409, .fixture("load.json")),
    (FileWireOp.load, 200, .fixture("load.json", setting: "hash", to: nil)),
    (FileWireOp.load, 200, .fixture("load.json", setting: "hash", to: .string(""))),
    (FileWireOp.load, 200, .fixture("load.json", setting: "readonly", to: .string("yes"))),
    (FileWireOp.browse, 200, .json(.object(["ok": .bool(true), "entries": .array([
        .object(["path": .array([.string("data")]), "kind": .string("symlink")])
    ])]))),
    (FileWireOp.browse, 200, .json(.object(["ok": .bool(true), "entries": .array([
        .object(["path": .array([.string("Data")]), "kind": .string("directory")])
    ])]))),
    (FileWireOp.load, 404, .fixture("error-missing-retryable.json")),
    (FileWireOp.load, 409, .json(uruiExistsEnvelope(details: .string("x")))),
    (FileWireOp.load, 409, .json(uruiExistsEnvelope(details: .array([.int(1)])))),
    (FileWireOp.save, 200, .fixture("save.json", setting: "hash", to: nil)),
    (FileWireOp.save, 200, .fixture("save.json", setting: "hash", to: .string(""))),
    (FileWireOp.save, 200, .fixture("save.json", setting: "hash", to: .int(5))),
    (FileWireOp.save, 409, .fixture("save.json")),
    (FileWireOp.delete, 200, .fixture("error-not-found.json")),
    (FileWireOp.delete, 200, .fixture("not-found.txt", contentType: "text/plain")),
    (FileWireOp.delete, 200, .json(.object(["deleted": .bool(true)])))
])
func fileWireRejectsRepliesOffTheWireAsMalformedWithTheirStatus(op: FileWireOp, status: Int, body: UruiBody) async throws {
    let (wire, _) = try fileWire(op.replies(endingWith: body.reply(status)))

    do {
        try await op.run(wire)
        Issue.record("expected a malformed reply for \(body)")
    } catch let error as UruiWireError {
        #expect(error.malformedStatus == status)
    }
}

@Test func fileWirePassesAccessErrorsThroughUnchanged() async throws {
    let path = try UruiPath(["data", "graph-viz", "hello", "dot"])
    let (unauthorized, access) = try fileWire(error: AeroError.unauthorized)
    await #expect(throws: AeroError.unauthorized) { try await unauthorized.load(path) }
    #expect(await access.calls == [uruiCall(unauthorized, ["op": .string("load"), "path": path.json])])

    let (cancelled, _) = try fileWire(error: CancellationError())
    await #expect(throws: CancellationError.self) { try await cancelled.browse(path) }
}

@Test func uruiPathAcceptsKnotSegmentsIncludingTheEmptyPath() throws {
    #expect(try UruiPath([]).segments == [])
    #expect(try UruiPath(["data", "graph-viz", "x.dot"]).segments == ["data", "graph-viz", "x.dot"])
    #expect(try UruiPath(["a~b_c-1"]).segments == ["a~b_c-1"])
}

@Test(arguments: ["", ".", "..", "Data", "a/b", "a b"])
func uruiPathRejectsNonKnotSegments(segment: String) {
    #expect(throws: UruiWireError.invalidSegment(segment)) {
        try UruiPath(["data", segment])
    }
}

private func fileWire(_ replies: ShipResponse..., error: (any Error)? = nil) throws -> (FileWire, FileWireTestAccess) {
    try fileWire(replies, error: error)
}

private func fileWire(_ replies: [ShipResponse], error: (any Error)? = nil) throws -> (FileWire, FileWireTestAccess) {
    let access = FileWireTestAccess(replies, error: error)
    return (FileWire(route: try ShipPath("/apps/graph-viz/files"), access: access), access)
}

private func uruiExistsEnvelope(details: JSONValue) -> JSONValue {
    .object(["ok": .bool(false), "error": .object([
        "code": .string("exists"), "message": .string("file already exists"), "retryable": .bool(false),
        "details": details
    ])])
}

private func uruiCall(_ wire: FileWire, _ body: [String: JSONValue]) -> FileWireCall {
    FileWireCall(request: .postJSON(.object(body)), path: wire.route)
}

private func uruiReply(_ status: Int, _ name: String, contentType: String = "application/json; charset=utf-8") throws -> ShipResponse {
    ShipResponse(status: status, contentType: contentType, body: try uruiFixture(name))
}

private func uruiReply(_ status: Int, json: JSONValue) -> ShipResponse {
    ShipResponse(status: status, contentType: "application/json; charset=utf-8", body: json.utf8())
}

private func uruiReply(_ status: Int, _ name: String, setting key: String, to value: JSONValue?) throws -> ShipResponse {
    guard case var .object(fields) = try JSONValue.parse(uruiFixture(name)) else {
        throw FileWireTestError.fixture
    }
    fields[key] = value
    return uruiReply(status, json: .object(fields))
}

enum FileWireOp: Sendable {
    case browse
    case load
    case save
    case delete

    fileprivate func replies(endingWith reply: ShipResponse) throws -> [ShipResponse] {
        switch self {
        case .browse, .load, .save: return [reply]
        case .delete: return [try uruiReply(200, "load.json"), reply]
        }
    }

    fileprivate func run(_ wire: FileWire) async throws {
        let path = try UruiPath(["data", "graph-viz", "hello", "dot"])
        switch self {
        case .browse: _ = try await wire.browse(path)
        case .load: _ = try await wire.load(path)
        case .save: _ = try await wire.save(path, text: "digraph G {}\n", mode: .create)
        case .delete: try await wire.delete(path, base: try await wire.load(path).hash)
        }
    }
}

enum UruiBody: Sendable {
    case fixture(String, contentType: String = "application/json; charset=utf-8", setting: String? = nil, to: JSONValue? = nil)
    case json(JSONValue)

    fileprivate func reply(_ status: Int) throws -> ShipResponse {
        switch self {
        case let .fixture(name, contentType, nil, _):
            return try uruiReply(status, name, contentType: contentType)
        case let .fixture(name, _, key?, value):
            return try uruiReply(status, name, setting: key, to: value)
        case let .json(value):
            return uruiReply(status, json: value)
        }
    }
}

private extension UruiPath {
    var json: JSONValue { .array(segments.map(JSONValue.string)) }
}

private extension UruiWireError {
    var malformedStatus: Int? {
        guard case let .malformedReply(status, _) = self else { return nil }
        return status
    }
}

private struct FileWireCall: Equatable {
    let request: ShipRequest
    let path: ShipPath
}

private enum FileWireTestError: Error {
    case fixture
    case unexpectedCall
    case unscripted
}

private actor FileWireTestAccess: ShipAccess {
    private(set) var calls: [FileWireCall] = []
    private var replies: [ShipResponse]
    private let error: (any Error)?

    init(_ replies: [ShipResponse], error: (any Error)?) {
        self.replies = replies
        self.error = error
    }

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse {
        guard let path = route.shipPath else {
            Issue.record("Non-path route \(route.target)")
            throw AeroError.invalidPath(route.target)
        }
        calls.append(FileWireCall(request: request, path: path))
        if let error { throw error }
        guard !replies.isEmpty else {
            Issue.record("Unscripted request to \(path.wire)")
            throw FileWireTestError.unscripted
        }
        return replies.removeFirst()
    }

    func scry(app: Term, path: ShipPath) async throws -> JSONValue {
        Issue.record("Unexpected scry call")
        throw FileWireTestError.unexpectedCall
    }

    func fetchJSON(path: ShipPath) async throws -> JSONValue {
        Issue.record("Unexpected fetchJSON call")
        throw FileWireTestError.unexpectedCall
    }

    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription {
        Issue.record("Unexpected subscribe call")
        throw FileWireTestError.unexpectedCall
    }

    func unsubscribe(_ subscription: Subscription) async throws {
        Issue.record("Unexpected unsubscribe call")
        throw FileWireTestError.unexpectedCall
    }
}
