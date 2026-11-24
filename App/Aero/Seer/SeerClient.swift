import Foundation
import AeroKit

/// Every POST for an intent uses its original encoded form, epoch and operation ID.
struct SeerClient: Sendable {
    let access: any ShipAccess
    let our: Ship

    func library() async throws -> SeerLibrary {
        try SeerLibrary(try await json("/seer/stacks.json"), our: our)
    }

    func queue() async throws -> [CardKey] {
        try CardKey.queue(try await json("/seer/update-review.json"))
    }

    func renderedHead() async throws -> SeerRenderedHead {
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

    func perform(_ envelope: SeerEnvelope, isolation: isolated (any Actor)? = #isolation,
                 stillCurrent: @Sendable () async -> Bool = { true }) async -> SeerWriteResult {
        guard !Task.isCancelled else { return .notSent }
        do {
            let sent = try await post(envelope)
            guard sent else { return .notSent }
        } catch AeroError.http(status: 0, body: _) {
            if envelope.action.isGrade {
                return await lookupAndReplayIfMissing(envelope, stillCurrent: stillCurrent)
            }
        } catch {
            // Grades check their original receipt even on a rejected POST.
            if !envelope.action.isGrade {
                let problem = SeerRequestProblem(error)
                if problem == .permission || problem == .unsupported { return .postRejected(problem) }
            }
        }
        // A completed HTTP response, including an explanatory HTML page, never triggers an automatic replay.
        return await lookup(envelope)
    }

    func retryMissing(_ envelope: SeerEnvelope, after receipt: SeerReceipt,
                      stillCurrent: @Sendable () async -> Bool = { true }) async -> SeerWriteResult {
        guard envelope.canReplay(after: receipt) else { return await lookup(envelope) }
        return await lookupAndReplayIfMissing(envelope, stillCurrent: stillCurrent)
    }

    private func lookupAndReplayIfMissing(_ envelope: SeerEnvelope,
                                          stillCurrent: @Sendable () async -> Bool) async -> SeerWriteResult {
        let result = await lookup(envelope)
        guard case let .unknown(receipt) = result, envelope.canReplay(after: receipt),
              !Task.isCancelled, await stillCurrent(), !Task.isCancelled else { return result }
        // A delayed first delivery can race this GET. The ship, not this check, deduplicates the two arrivals.
        _ = try? await post(envelope)
        return await lookup(envelope)
    }

    /// Return false only before calling the scoped transport. Inherit the caller's actor
    /// so dispatch follows its final snapshot/lifetime check without another actor hop.
    private func post(_ envelope: SeerEnvelope, isolation: isolated (any Actor)? = #isolation) async throws -> Bool {
        guard !Task.isCancelled else { return false }
        let response = try await access.request(.post(envelope.body, contentType: "application/x-www-form-urlencoded"), route: envelope.postRoute)
        guard (200..<300).contains(response.status) else { throw AeroError.http(status: response.status, body: "") }
        return true
    }

    /// Keep transport and decode failures distinct from the desk's synthetic lookup results.
    private func readReceipt(_ envelope: SeerEnvelope) async throws -> SeerWriteResult {
        try Task.checkCancellation()
        let response = try await access.request(.get, route: envelope.lookupRoute)
        try Task.checkCancellation()
        guard (200..<300).contains(response.status) else { throw AeroError.http(status: response.status, body: "") }
        guard let value = try? JSONValue.parse(response.body) else {
            throw SeerDecodeError(path: "/apps/seer/operation-result", reason: "expected a JSON receipt")
        }
        return try SeerReceipt(value).result(for: envelope)
    }

    func lookup(_ envelope: SeerEnvelope) async -> SeerWriteResult {
        // Grade recovery retains the envelope on every post-dispatch failure.
        do {
            return try await readReceipt(envelope)
        } catch {
            if envelope.action.isGrade {
                if case let AeroError.http(status, _) = error, Self.isTransient(status), !Task.isCancelled {
                    return .lookupUnavailable
                }
                return .unknown(nil)
            }
            return .lookupFailed(SeerRequestProblem(error))
        }
    }

    private static func isTransient(_ status: Int) -> Bool {
        status == 0 || status == 408 || status == 429 || (500..<600).contains(status)
    }

    private func json(_ path: String) async throws -> JSONValue {
        do {
            return try await access.fetchJSON(path: ShipPath(path))
        } catch AeroError.invalidJSON {
            throw SeerDecodeError(path: path, reason: "expected JSON")
        }
    }
}
