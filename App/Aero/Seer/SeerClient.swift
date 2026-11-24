import Foundation
import AeroKit

/// A write crosses the dispatch boundary once. Recovery reads the receipt; it never constructs another form.
struct SeerClient: Sendable {
    let access: any ShipAccess
    let our: Ship

    func library() async throws -> SeerLibrary {
        try SeerLibrary(try await json("/seer/stacks.json"), our: our)
    }

    func queue() async throws -> [CardKey] {
        try CardKey.queue(try await json("/seer/update-review.json"))
    }

    func renderedHead() async throws -> CardKey? {
        let response = try await access.request(.get, path: ShipPath("/apps/seer/review"))
        if response.status == 401 { throw AeroError.unauthorized }
        if response.status == 403 { throw AeroError.forbidden }
        guard (200..<300).contains(response.status) else { throw AeroError.http(status: response.status, body: "") }
        guard response.contentType?.split(separator: ";").first?.trimmingCharacters(in: .whitespaces).lowercased() == "text/html" else {
            throw SeerDecodeError(path: "/apps/seer/review", reason: "expected HTML")
        }
        return try SeerRenderedHead.read(response.body)
    }

    /// Failure (including cancellation) here means no POST was dispatched.
    func prepare(_ action: SeerAction) async throws -> SeerEnvelope {
        try Task.checkCancellation()
        let context = try await json("/~/scry/seer/agent-context.json")
        let raw = try SeerCursor(context).field("idempotency_epoch").string()
        guard let epoch = SeerEpoch(raw) else { throw SeerDecodeError(path: "idempotency_epoch", reason: "expected @da text") }
        let envelope = try SeerEnvelope(action: action, epoch: epoch)
        try Task.checkCancellation()
        return envelope
    }

    func perform(_ envelope: SeerEnvelope) async -> SeerWriteResult {
        guard !Task.isCancelled else { return .notSent }
        // A lost response (including auth or cancellation) does not retract a dispatched form.
        // Conversely, even a 200 HTML page can be an explanation with no retained receipt.
        _ = try? await access.request(.post(envelope.body, contentType: "application/x-www-form-urlencoded"), route: envelope.postRoute)
        return await lookup(envelope)
    }

    func lookup(_ envelope: SeerEnvelope) async -> SeerWriteResult {
        guard !Task.isCancelled else { return .unknown(nil) }
        do {
            let response = try await access.request(.get, route: envelope.lookupRoute)
            guard !Task.isCancelled else { return .unknown(nil) }
            guard (200..<300).contains(response.status) else { return .unknown(nil) }
            let receipt = try SeerReceipt(JSONValue.parse(response.body))
            return receipt.result(for: envelope)
        } catch {
            return .unknown(nil)
        }
    }

    private func json(_ path: String) async throws -> JSONValue {
        do {
            return try await access.fetchJSON(path: ShipPath(path))
        } catch AeroError.invalidJSON {
            throw SeerDecodeError(path: path, reason: "expected JSON")
        }
    }
}
