import AeroKit
import Foundation

struct DotSource: Hashable, Sendable {
    let text: String

    init(_ text: String) throws(GraphVizWireError) {
        guard !text.isEmpty else { throw .emptySource }
        self.text = text
    }
}

struct GraphVizSVG: Hashable, Sendable {
    let data: Data

    fileprivate init(_ response: ShipResponse) throws(GraphVizWireError) {
        guard GraphVizMedia.matches(response.contentType, "image/svg+xml") else {
            throw .malformedReply(status: response.status, reason: "content type is not image/svg+xml")
        }
        guard let text = String(data: response.body, encoding: .utf8), text.contains("<svg") else {
            throw .malformedReply(status: response.status, reason: "body is not SVG text")
        }
        data = response.body
    }
}

enum DotProblem: Error, Hashable, Sendable {
    case parse(line: Int, column: Int, message: String)
    case unsupportedEngine(engine: String, message: String)
    case unsupportedFormat(format: String, message: String)
    case unsupportedFeature(message: String)
    case layout(message: String)
    case other(kind: String, message: String)
}

enum GraphVizWireError: Error, Hashable, Sendable {
    case emptySource
    case malformedReply(status: Int, reason: String)
}

struct GraphVizAPI: Sendable {
    let access: any ShipAccess

    func render(_ source: DotSource) async throws -> GraphVizSVG {
        let response = try await access.request(
            .post(Data(source.text.utf8), contentType: "text/vnd.graphviz"), path: ShipPath("/apps/graph-viz/render")
        )
        switch response.status {
        case 200: return try GraphVizSVG(response)
        case 422: throw try GraphVizProblemReply(response).problem()
        default: throw GraphVizWireError.malformedReply(status: response.status, reason: "unexpected status")
        }
    }
}

private enum GraphVizMedia {
    static func matches(_ contentType: String?, _ mediaType: String) -> Bool {
        guard let contentType else { return false }
        let declared = contentType.prefix { $0 != ";" }.trimmingCharacters(in: .whitespaces)
        return declared.lowercased() == mediaType
    }
}

private struct GraphVizProblemReply {
    let status: Int
    let fields: [String: JSONValue]

    init(_ response: ShipResponse) throws(GraphVizWireError) {
        status = response.status
        guard GraphVizMedia.matches(response.contentType, "application/json") else {
            throw .malformedReply(status: status, reason: "content type is not application/json")
        }
        let data: Data
        do { data = try HoonNumberJSON.repair(response.body) }
        catch { throw .malformedReply(status: status, reason: "\(error)") }
        guard let parsed = try? JSONValue.parse(data), case let .object(fields) = parsed else {
            throw .malformedReply(status: status, reason: "body is not a JSON object")
        }
        self.fields = fields
    }

    func problem() throws(GraphVizWireError) -> DotProblem {
        let kind = try string("kind")
        let message = try string("message")
        switch kind {
        case "parse": return .parse(line: try count("line"), column: try count("column"), message: message)
        case "unsupported-engine": return .unsupportedEngine(engine: try string("engine"), message: message)
        case "unsupported-format": return .unsupportedFormat(format: try string("format"), message: message)
        case "unsupported-feature": return .unsupportedFeature(message: message)
        case "layout": return .layout(message: message)
        default: return .other(kind: kind, message: message)
        }
    }

    private func string(_ key: String) throws(GraphVizWireError) -> String {
        guard case let .string(text)? = fields[key] else { throw malformed("problem.\(key) must be a string") }
        return text
    }

    private func count(_ key: String) throws(GraphVizWireError) -> Int {
        guard case let .int(number)? = fields[key], number >= 0, let value = Int(exactly: number) else {
            throw malformed("problem.\(key) must be a non-negative integer")
        }
        return value
    }

    private func malformed(_ reason: String) -> GraphVizWireError {
        .malformedReply(status: status, reason: reason)
    }
}
