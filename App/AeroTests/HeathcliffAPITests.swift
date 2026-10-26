import AeroKit
import Foundation
import Testing
@testable import Aero

private func heathcliffFixture(_ name: String) throws -> Data {
    try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures/Heathcliff/\(name)"))
}

private func heathcliffCall(_ body: [String: JSONValue]) throws -> HeathcliffCall {
    HeathcliffCall(request: .postJSON(.object(body)), path: try ShipPath("/heathcliff/api"))
}

private func heathcliffPaths(_ lists: [[String]]) throws -> [UruiPath] {
    try lists.map { try UruiPath($0) }
}

private let heathcliffMarkdownSource = "# Hello\n\nA *preview*.\n"
private let heathcliffMarkdownHTML = "<h1 id=\"hello\">Hello</h1>\n<p>A <em>preview</em>.</p>\n"

@Test func heathcliffRootsPostsTheOpAndDecodesEveryRootWithItsHeadRevision() async throws {
    let access = try HeathcliffTestAccess(fixture: "heathcliff-roots.json")

    let roots = try await HeathcliffAPI(access: access).roots()

    #expect(roots == [
        HeathcliffRoot(desk: try HeathcliffDesk("base"), title: "base", head: 312),
        HeathcliffRoot(desk: try HeathcliffDesk("heathcliff"), title: "Heathcliff", head: 1204),
        HeathcliffRoot(desk: try HeathcliffDesk("landscape"), title: "Landscape", head: 87)
    ])
    #expect(await access.calls == [try heathcliffCall(["op": .string("roots")])])
}

@Test func heathcliffTreeAtNowPostsDeskCaseAndScopeAndDecodesPathsAndTombs() async throws {
    let access = try HeathcliffTestAccess(fixture: "heathcliff-tree.json")

    let tree = try await HeathcliffAPI(access: access).tree(HeathcliffDesk("base"), at: .now, scope: UruiPath([]))

    #expect(tree == HeathcliffTree(
        head: 312, at: .now,
        paths: try heathcliffPaths([["desk", "bill"], ["mar", "txt", "hoon"], ["sys", "hoon", "hoon"]]),
        tombs: [try UruiPath(["sys", "hoon", "hoon"])]
    ))
    #expect(await access.calls == [try heathcliffCall([
        "op": .string("tree"), "desk": .string("base"), "case": .string("now"), "scope": .array([])
    ])])
}

@Test func heathcliffTreeAtARevisionPostsItsDecimalAndDecodesTheCaseAndAnEmptyTombList() async throws {
    let access = try HeathcliffTestAccess(fixture: "heathcliff-tree-revision.json")

    let tree = try await HeathcliffAPI(access: access).tree(
        HeathcliffDesk("base"), at: .revision(HeathcliffRevision(12)), scope: UruiPath(["mar"])
    )

    #expect(tree == HeathcliffTree(
        head: 312, at: .revision(try HeathcliffRevision(12)),
        paths: try heathcliffPaths([["desk", "bill"], ["mar", "txt", "hoon"]]), tombs: []
    ))
    #expect(await access.calls == [try heathcliffCall([
        "op": .string("tree"), "desk": .string("base"), "case": .string("12"), "scope": .array([.string("mar")])
    ])])
}

@Test func heathcliffTreeAcceptsACaseEqualToTheHeadRevision() async throws {
    let access = HeathcliffTestAccess(body: try HeathcliffBody.edited(
        "heathcliff-tree.json", #""case":"now""#, #""case":"312""#
    ).data())

    let tree = try await HeathcliffAPI(access: access).tree(HeathcliffDesk("base"), at: .now, scope: UruiPath([]))

    #expect(tree.at == .revision(try HeathcliffRevision(312)))
    #expect(tree.head == 312)
}

@Test func heathcliffMarkdownPostsTheTextAndReturnsTheRenderedHTML() async throws {
    let access = try HeathcliffTestAccess(fixture: "heathcliff-markdown.json")

    let html = try await HeathcliffAPI(access: access).markdown(heathcliffMarkdownSource)

    #expect(html == heathcliffMarkdownHTML)
    #expect(await access.calls == [try heathcliffCall([
        "op": .string("markdown"), "text": .string(heathcliffMarkdownSource)
    ])])
}

@Test func heathcliffRepliesIgnoreUnknownFields() async throws {
    let access = HeathcliffTestAccess(body: try HeathcliffBody.edited(
        "heathcliff-markdown.json", #"{"ok":true,"#, #"{"ok":true,"extra":{"x":[1]},"#
    ).data())

    #expect(try await HeathcliffAPI(access: access).markdown(heathcliffMarkdownSource) == heathcliffMarkdownHTML)
}

@Test(arguments: [
    ("heathcliff-error-no-such-desk.json", UruiFailure(
        status: 404, code: .notFound, message: "no such desk", retryable: false, details: []
    )),
    ("heathcliff-error-bad-desk.json", UruiFailure(
        status: 400, code: .invalidPath, message: "bad desk name", retryable: false, details: []
    )),
    ("heathcliff-error-too-large.json", UruiFailure(
        status: 413, code: .payloadTooLarge, message: "Markdown preview limit is 64 KiB", retryable: false, details: []
    )),
    ("heathcliff-error-unrenderable.json", UruiFailure(
        status: 422, code: .unprocessable, message: "Markdown could not be rendered", retryable: false, details: []
    )),
    ("heathcliff-error-internal.json", UruiFailure(
        status: 500, code: .internal, message: "request failed", retryable: false,
        details: ["/lib/heathcliff-api/hoon:<[1.204 7].[1.204 44]>", "scry failed"]
    )),
    ("heathcliff-error-unauthorized.json", UruiFailure(
        status: 401, code: .other("unauthorized"), message: "authentication required", retryable: false, details: []
    ))
], [HeathcliffOp.roots, .tree, .markdown])
func heathcliffFailuresThrowTheServerFailureWithStatusCodeAndDetails(
    failure: (fixture: String, expected: UruiFailure), op: HeathcliffOp
) async throws {
    let (fixture, expected) = failure
    let access = try HeathcliffTestAccess(fixture: fixture, status: expected.status)

    await #expect(throws: expected) { try await op.run(HeathcliffAPI(access: access)) }
    #expect(await access.calls.count == 1)
}

@Test(arguments: [
    (HeathcliffOp.roots, 200, HeathcliffBody.edited("heathcliff-roots.json", #""desk":"base""#, #""desk":"Base""#)),
    (.roots, 200, .edited("heathcliff-roots.json", #""desk":"base""#, #""desk":"""#)),
    (.roots, 200, .edited("heathcliff-roots.json", #""desk":"base""#, #""desk":5"#)),
    (.roots, 200, .edited("heathcliff-roots.json", #""rev":312"#, #""rev":-1"#)),
    (.roots, 200, .edited("heathcliff-roots.json", #""rev":312"#, #""rev":1.5"#)),
    (.roots, 200, .edited("heathcliff-roots.json", #""rev":312"#, #""rev":"312""#)),
    (.roots, 200, .edited("heathcliff-roots.json", #""title":"base","#, "")),
    (.roots, 200, .edited("heathcliff-roots.json", #""roots":["#, #""roots":5,"x":["#)),
    (.roots, 200, .edited("heathcliff-roots.json", #"{"desk":"base","title":"base","rev":312}"#, "7")),
    (.roots, 200, .edited("heathcliff-roots.json", #""roots""#, #""desks""#)),
    (.tree, 200, .edited("heathcliff-tree.json", #""case":"now""#, #""case":"0""#)),
    (.tree, 200, .edited("heathcliff-tree.json", #""case":"now""#, #""case":"01""#)),
    (.tree, 200, .edited("heathcliff-tree.json", #""case":"now""#, #""case":"313""#)),
    (.tree, 200, .edited("heathcliff-tree.json", #""case":"now""#, #""case":"1.204""#)),
    (.tree, 200, .edited("heathcliff-tree.json", #""case":"now""#, #""case":"-1""#)),
    (.tree, 200, .edited("heathcliff-tree.json", #""case":"now""#, #""case":"later""#)),
    (.tree, 200, .edited("heathcliff-tree.json", #""case":"now""#, #""case":12"#)),
    (.tree, 200, .edited("heathcliff-tree.json", #""case":"now","#, "")),
    (.tree, 200, .edited("heathcliff-tree.json", #""rev":312"#, #""rev":-312"#)),
    (.tree, 200, .edited("heathcliff-tree.json", #""rev":312"#, #""rev":31.2"#)),
    (.tree, 200, .edited("heathcliff-tree.json", #""rev":312,"#, "")),
    (.tree, 200, .edited("heathcliff-tree.json", #""tombs":[["sys","hoon","hoon"]]"#, #""tombs":[["sys","hoon","txt"]]"#)),
    (.tree, 200, .edited("heathcliff-tree.json", #""tombs":[["sys","hoon","hoon"]]"#, #""tombs":["sys"]"#)),
    (.tree, 200, .edited("heathcliff-tree.json", #"["mar","txt","hoon"]"#, #"["Mar","txt","hoon"]"#)),
    (.tree, 200, .edited("heathcliff-tree.json", #"["desk","bill"]"#, #"["desk",5]"#)),
    (.tree, 200, .edited("heathcliff-tree.json", #"["desk","bill"]"#, #"["desk",".."]"#)),
    (.tree, 200, .edited("heathcliff-tree.json", #""paths":["#, #""paths":"x","y":["#)),
    (.markdown, 200, .edited("heathcliff-markdown.json", #""html""#, #""text""#)),
    (.markdown, 200, .edited("heathcliff-markdown.json", #""html":""#, #""html":5,"x":""#)),
    (.roots, 404, .fixture("heathcliff-roots.json")),
    (.roots, 200, .fixture("heathcliff-error-no-such-desk.json")),
    (.roots, 404, .edited("heathcliff-error-no-such-desk.json", #""retryable":false,"#, "")),
    (.roots, 500, .edited("heathcliff-error-internal.json", #""scry failed""#, "5")),
    (.markdown, 200, .text("not json")),
    (.markdown, 200, .text("[]")),
    (.markdown, 200, .text(#"{"html":"<p>no envelope</p>"}"#))
] as [(HeathcliffOp, Int, HeathcliffBody)])
func heathcliffRejectsRepliesOffTheWireAsMalformedWithTheirStatus(
    op: HeathcliffOp, status: Int, body: HeathcliffBody
) async throws {
    let access = HeathcliffTestAccess(body: try body.data(), status: status)

    do {
        try await op.run(HeathcliffAPI(access: access))
        Issue.record("expected a malformed reply for \(body)")
    } catch let error as UruiWireError {
        guard case let .malformedReply(actual, _) = error else {
            Issue.record("expected malformedReply, got \(error)")
            return
        }
        #expect(actual == status)
    }
}

@Test(arguments: [
    (HeathcliffOp.roots, HeathcliffBody.edited("heathcliff-roots.json", #""rev":312"#, #""rev":31.2"#), "31.2"),
    (.roots, .edited("heathcliff-roots.json", #""desk":"base""#, #""desk":"Base""#), "roots[0]"),
    (.tree, .edited("heathcliff-tree.json", #""case":"now""#, #""case":"313""#), "case"),
    (.tree, .edited("heathcliff-tree.json", #""tombs":[["sys","hoon","hoon"]]"#, #""tombs":[["sys"]]"#), "tombs"),
    (.markdown, .edited("heathcliff-markdown.json", #""html""#, #""text""#), "html")
])
func heathcliffMalformedReasonsNameTheOffendingTokenOrField(
    op: HeathcliffOp, body: HeathcliffBody, fragment: String
) async throws {
    let access = HeathcliffTestAccess(body: try body.data())

    do {
        try await op.run(HeathcliffAPI(access: access))
        Issue.record("expected a malformed reply")
    } catch let error as UruiWireError {
        guard case let .malformedReply(status, reason) = error else {
            Issue.record("expected malformedReply, got \(error)")
            return
        }
        #expect(status == 200)
        #expect(reason.contains(fragment))
    }
}

@Test(arguments: ["Base", "", "1abc", "a_b", "a/b", "my desk", "a.b"])
func heathcliffDeskRejectsNamesThatAreNotTerms(raw: String) {
    #expect(throws: HeathcliffWireError.invalidDesk(raw)) { try HeathcliffDesk(raw) }
}

@Test(arguments: ["base", "my-desk2", "a"])
func heathcliffDeskKeepsValidNames(raw: String) throws {
    #expect(try HeathcliffDesk(raw).name == raw)
}

@Test(arguments: [0, -1, Int.min])
func heathcliffRevisionRejectsNonPositiveNumbers(number: Int) {
    #expect(throws: HeathcliffWireError.invalidRevision(number)) { try HeathcliffRevision(number) }
}

@Test(arguments: [1, 12, 1204, Int.max])
func heathcliffRevisionKeepsPositiveNumbers(number: Int) throws {
    #expect(try HeathcliffRevision(number).number == number)
}

@Test(arguments: [AeroError.unauthorized, .closed, .http(status: 502, body: "gateway")], [HeathcliffOp.roots, .tree, .markdown])
func heathcliffPassesTransportErrorsThroughUnchanged(error: AeroError, op: HeathcliffOp) async throws {
    let access = HeathcliffTestAccess(error: error)

    await #expect(throws: error) { try await op.run(HeathcliffAPI(access: access)) }
    #expect(await access.calls.count == 1)
}

@Test func heathcliffPassesCancellationThrough() async throws {
    let access = HeathcliffTestAccess(error: CancellationError())

    await #expect(throws: CancellationError.self) { try await HeathcliffAPI(access: access).roots() }
}

enum HeathcliffOp: Sendable {
    case roots
    case tree
    case markdown

    fileprivate func run(_ api: HeathcliffAPI) async throws {
        switch self {
        case .roots: _ = try await api.roots()
        case .tree: _ = try await api.tree(HeathcliffDesk("base"), at: .now, scope: UruiPath([]))
        case .markdown: _ = try await api.markdown(heathcliffMarkdownSource)
        }
    }
}

enum HeathcliffBody: Sendable {
    case fixture(String)
    case edited(String, String, String)
    case text(String)

    fileprivate func data() throws -> Data {
        switch self {
        case let .fixture(name):
            return try heathcliffFixture(name)
        case let .edited(name, original, replacement):
            let source = String(decoding: try heathcliffFixture(name), as: UTF8.self)
            #expect(source.contains(original))
            return Data(source.replacingOccurrences(of: original, with: replacement).utf8)
        case let .text(text):
            return Data(text.utf8)
        }
    }
}

private struct HeathcliffCall: Equatable {
    let request: ShipRequest
    let path: ShipPath
}

private enum HeathcliffTestError: Error {
    case unexpectedCall
}

private actor HeathcliffTestAccess: ShipAccess {
    private(set) var calls: [HeathcliffCall] = []
    private var replies: [ShipResponse]
    private let error: (any Error)?

    init(body: Data, status: Int = 200) {
        replies = [ShipResponse(status: status, contentType: "application/json; charset=utf-8", body: body)]
        error = nil
    }

    init(fixture: String, status: Int = 200) throws {
        self.init(body: try heathcliffFixture(fixture), status: status)
    }

    init(error: any Error) {
        replies = []
        self.error = error
    }

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse {
        guard let path = route.shipPath else {
            Issue.record("Non-path route \(route.target)")
            throw AeroError.invalidPath(route.target)
        }
        calls.append(HeathcliffCall(request: request, path: path))
        if let error { throw error }
        guard !replies.isEmpty else {
            Issue.record("Unscripted request to \(path.wire)")
            throw HeathcliffTestError.unexpectedCall
        }
        return replies.removeFirst()
    }

    func scry(app: Term, path: ShipPath) async throws -> JSONValue {
        Issue.record("Unexpected scry")
        throw HeathcliffTestError.unexpectedCall
    }

    func fetchJSON(path: ShipPath) async throws -> JSONValue {
        Issue.record("Unexpected fetchJSON")
        throw HeathcliffTestError.unexpectedCall
    }

    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription {
        Issue.record("Unexpected subscribe")
        throw HeathcliffTestError.unexpectedCall
    }

    func unsubscribe(_ subscription: Subscription) async throws {
        Issue.record("Unexpected unsubscribe")
        throw HeathcliffTestError.unexpectedCall
    }
}
