import AeroKit
import Foundation
import Testing
@testable import Aero

private func graphVizFixture(_ name: String) throws -> Data {
    try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures/GraphViz/\(name)"))
}

private let graphVizSVGType = "image/svg+xml; charset=utf-8"
private let graphVizJSONType = "application/json; charset=utf-8"
private let graphVizTextType = "text/plain; charset=utf-8"

@Test func graphVizRenderPostsTheDotBytesAsGraphvizTextAndReturnsTheSVGBytesVerbatim() async throws {
    let dot = try graphVizFixture("graphviz-hello.dot")
    let svg = try graphVizFixture("graphviz-hello.svg")
    let access = GraphVizTestAccess(ShipResponse(status: 200, contentType: graphVizSVGType, body: svg))

    let rendered = try await GraphVizAPI(access: access).render(DotSource(String(decoding: dot, as: UTF8.self)))

    #expect(rendered.data == svg)
    #expect(await access.calls == [GraphVizCall(
        request: .post(dot, contentType: "text/vnd.graphviz"), path: try ShipPath("/apps/graph-viz/render")
    )])
}

@Test(arguments: ["image/svg+xml", "IMAGE/SVG+XML;charset=UTF-8", "image/svg+xml ; charset=utf-8"])
func graphVizRenderAcceptsAnySpellingOfTheSVGContentType(contentType: String) async throws {
    let svg = try graphVizFixture("graphviz-hello.svg")
    let access = GraphVizTestAccess(ShipResponse(status: 200, contentType: contentType, body: svg))

    #expect(try await GraphVizAPI(access: access).render(DotSource("digraph G {}")).data == svg)
}

@Test(arguments: [
    ("graphviz-problem-parse.json",
        DotProblem.parse(line: 1204, column: 7, message: "syntax error: expected a node id")),
    ("graphviz-problem-parse-wide.json",
        .parse(line: 1204, column: 2048, message: "syntax error: expected a node id")),
    ("graphviz-problem-unsupported-engine.json", .unsupportedEngine(engine: "neato", message: "unsupported engine")),
    ("graphviz-problem-unsupported-format.json", .unsupportedFormat(format: "png", message: "unsupported format")),
    ("graphviz-problem-unsupported-feature.json", .unsupportedFeature(message: "html labels are not supported")),
    ("graphviz-problem-layout.json", .layout(message: "rank assignment did not converge")),
    ("graphviz-problem-unknown-kind.json", .other(kind: "timeout", message: "render took too long"))
])
func graphVizRenderThrowsTheFullProblemBehindA422(fixture: String, expected: DotProblem) async throws {
    let access = GraphVizTestAccess(
        ShipResponse(status: 422, contentType: graphVizJSONType, body: try graphVizFixture(fixture))
    )

    await #expect(throws: expected) { try await GraphVizAPI(access: access).render(DotSource("digraph G {")) }
    #expect(await access.calls.count == 1)
}

@Test(arguments: [
    (422, graphVizJSONType, GraphVizBody.edited("graphviz-problem-parse.json", "1.204", "12.5")),
    (422, graphVizJSONType, .edited("graphviz-problem-parse.json", "1.204", "1.20")),
    (422, graphVizJSONType, .edited("graphviz-problem-parse.json", #""column":7"#, #""column":-7"#)),
    (422, graphVizJSONType, .edited("graphviz-problem-parse.json", #""column":7"#, #""column":"7""#)),
    (422, graphVizJSONType, .edited("graphviz-problem-parse.json", #""column":7"#, #""column":9223372036854775808"#)),
    (422, graphVizJSONType, .edited("graphviz-problem-parse.json", #""line":1.204,"#, "")),
    (422, graphVizJSONType, .edited("graphviz-problem-unsupported-engine.json", #""engine":"neato","#, "")),
    (422, graphVizJSONType, .edited("graphviz-problem-unsupported-format.json", #""format":"png""#, #""format":3"#)),
    (422, graphVizJSONType, .edited("graphviz-problem-layout.json", #""kind":"layout","#, "")),
    (422, graphVizJSONType, .edited("graphviz-problem-layout.json", #""kind":"layout""#, #""kind":5"#)),
    (422, graphVizJSONType,
        .edited("graphviz-problem-layout.json", #""message":"rank assignment did not converge""#, #""message":null"#)),
    (422, graphVizJSONType, .text("not json")),
    (422, graphVizJSONType, .text("[]")),
    (422, graphVizJSONType, .text("")),
    (422, graphVizTextType, .fixture("graphviz-unexpected.txt")),
    (422, graphVizSVGType, .fixture("graphviz-hello.svg")),
    (422, graphVizSVGType, .fixture("graphviz-problem-parse.json")),
    (422, nil, .fixture("graphviz-problem-parse.json")),
    (200, graphVizJSONType, .fixture("graphviz-hello.svg")),
    (200, graphVizJSONType, .fixture("graphviz-problem-parse.json")),
    (200, graphVizSVGType, .fixture("graphviz-problem-parse.json")),
    (200, graphVizSVGType, .text("hello")),
    (200, graphVizSVGType, .text("")),
    (200, graphVizSVGType, .bytes([0x3C, 0x73, 0x76, 0x67, 0xFF])),
    (200, graphVizTextType, .fixture("graphviz-hello.svg")),
    (200, nil, .fixture("graphviz-hello.svg")),
    (201, graphVizSVGType, .fixture("graphviz-hello.svg")),
    (400, graphVizTextType, .fixture("graphviz-missing-source.txt")),
    (404, graphVizTextType, .text("not found")),
    (500, graphVizTextType, .fixture("graphviz-unexpected.txt")),
    (500, graphVizJSONType, .fixture("graphviz-problem-parse.json"))
] as [(Int, String?, GraphVizBody)])
func graphVizRenderRejectsRepliesOffTheWireAsMalformedWithTheirStatus(
    status: Int, contentType: String?, body: GraphVizBody
) async throws {
    let access = GraphVizTestAccess(ShipResponse(status: status, contentType: contentType, body: try body.data()))

    do {
        _ = try await GraphVizAPI(access: access).render(DotSource("digraph G {}"))
        Issue.record("expected a malformed reply for \(body)")
    } catch let error as GraphVizWireError {
        guard case let .malformedReply(actual, _) = error else {
            Issue.record("expected malformedReply, got \(error)")
            return
        }
        #expect(actual == status)
    }
}

@Test(arguments: [
    (GraphVizBody.edited("graphviz-problem-parse.json", "1.204", "12.5"), "12.5"),
    (.edited("graphviz-problem-parse.json", #""line":1.204,"#, ""), "line"),
    (.edited("graphviz-problem-parse.json", #""column":7"#, #""column":-7"#), "column"),
    (.edited("graphviz-problem-unsupported-engine.json", #""engine":"neato","#, ""), "engine")
])
func graphVizMalformedReasonsNameTheOffendingTokenOrField(body: GraphVizBody, fragment: String) async throws {
    let access = GraphVizTestAccess(ShipResponse(status: 422, contentType: graphVizJSONType, body: try body.data()))

    do {
        _ = try await GraphVizAPI(access: access).render(DotSource("digraph G {}"))
        Issue.record("expected a malformed reply")
    } catch let error as GraphVizWireError {
        guard case let .malformedReply(status, reason) = error else {
            Issue.record("expected malformedReply, got \(error)")
            return
        }
        #expect(status == 422)
        #expect(reason.contains(fragment))
    }
}

@Test func dotSourceRejectsEmptyTextAndKeepsEverythingElseVerbatim() throws {
    #expect(throws: GraphVizWireError.emptySource) { try DotSource("") }
    #expect(try DotSource(" ").text == " ")
    #expect(try DotSource("digraph G {hello->world}\n").text == "digraph G {hello->world}\n")
}

@Test func graphVizRenderPassesAccessErrorsThroughUnchanged() async throws {
    let unauthorized = GraphVizTestAccess(error: AeroError.unauthorized)
    await #expect(throws: AeroError.unauthorized) {
        try await GraphVizAPI(access: unauthorized).render(DotSource("digraph G {}"))
    }
    #expect(await unauthorized.calls.count == 1)

    let cancelled = GraphVizTestAccess(error: CancellationError())
    await #expect(throws: CancellationError.self) {
        try await GraphVizAPI(access: cancelled).render(DotSource("digraph G {}"))
    }
}

enum GraphVizBody: Sendable {
    case fixture(String)
    case edited(String, String, String)
    case text(String)
    case bytes([UInt8])

    fileprivate func data() throws -> Data {
        switch self {
        case let .fixture(name):
            return try graphVizFixture(name)
        case let .edited(name, original, replacement):
            let source = String(decoding: try graphVizFixture(name), as: UTF8.self)
            #expect(source.contains(original))
            return Data(source.replacingOccurrences(of: original, with: replacement).utf8)
        case let .text(text):
            return Data(text.utf8)
        case let .bytes(bytes):
            return Data(bytes)
        }
    }
}

private struct GraphVizCall: Equatable {
    let request: ShipRequest
    let path: ShipPath
}

private enum GraphVizTestError: Error {
    case unexpectedCall
}

private actor GraphVizTestAccess: ShipAccess {
    private(set) var calls: [GraphVizCall] = []
    private var replies: [ShipResponse]
    private let error: (any Error)?

    init(_ reply: ShipResponse) {
        replies = [reply]
        error = nil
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
        calls.append(GraphVizCall(request: request, path: path))
        if let error { throw error }
        guard !replies.isEmpty else {
            Issue.record("Unscripted request to \(path.wire)")
            throw GraphVizTestError.unexpectedCall
        }
        return replies.removeFirst()
    }

    func scry(app: Term, path: ShipPath) async throws -> JSONValue {
        Issue.record("Unexpected scry")
        throw GraphVizTestError.unexpectedCall
    }

    func fetchJSON(path: ShipPath) async throws -> JSONValue {
        Issue.record("Unexpected fetchJSON")
        throw GraphVizTestError.unexpectedCall
    }

    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription {
        Issue.record("Unexpected subscribe")
        throw GraphVizTestError.unexpectedCall
    }

    func unsubscribe(_ subscription: Subscription) async throws {
        Issue.record("Unexpected unsubscribe")
        throw GraphVizTestError.unexpectedCall
    }
}
