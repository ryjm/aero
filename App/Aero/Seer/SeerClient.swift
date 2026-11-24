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
        try SeerRenderedHead.read(try await renderReview())
    }

    /// The review page, whose first render of the head records when it was shown (`stamp-shown`, A:1727–1745): the
    /// time an answer to that card logs. Where the ship checks answers, the page is read for that alone.
    @discardableResult
    func renderReview() async throws -> Data {
        let response = try await access.request(.get, path: ShipPath("/apps/seer/review"))
        if response.status == 401 { throw AeroError.unauthorized }
        if response.status == 403 { throw AeroError.forbidden }
        guard (200..<300).contains(response.status) else { throw AeroError.http(status: response.status, body: "") }
        guard response.contentType?.split(separator: ";").first?.trimmingCharacters(in: .whitespaces).lowercased() == "text/html" else {
            throw SeerDecodeError(path: "/apps/seer/review", reason: "expected HTML")
        }
        return response.body
    }

    /// Failure (including cancellation) here means no POST was dispatched.
    func prepare(_ action: SeerAction) async throws -> SeerEnvelope {
        try Task.checkCancellation()
        if case let .rwkvPredictions(batch) = action {
            return try SeerEnvelope(action: action, epoch: batch.epoch)
        }
        let context = try await json("/~/scry/seer/agent-context.json")
        let raw = try SeerCursor(context).field("idempotency_epoch").string()
        guard let epoch = SeerEpoch(raw) else { throw SeerDecodeError(path: "idempotency_epoch", reason: "expected @da text") }
        let envelope = try SeerEnvelope(action: action, epoch: epoch)
        try Task.checkCancellation()
        return envelope
    }

    /// `watch` fences every send of this form, first and replay: the session sends it only while that primary
    /// watch is live by what the session itself has read, in the turn that would send it.
    func perform(_ envelope: SeerEnvelope, whileLive watch: Subscription.ID,
                 stillCurrent: @Sendable () async -> Bool = { true }) async -> SeerWriteResult {
        guard !Task.isCancelled else { return .notSent }
        let status: Int
        do {
            // The transport refused this first send before any request existed: nothing to look up or replay.
            guard let answered = try await post(envelope, whileLive: watch) else { return .notSent }
            status = answered
        } catch AeroError.http(status: 0, body: _) {
            return await lookupAndReplayIfMissing(envelope, whileLive: watch, stillCurrent: stillCurrent)
        } catch {
            // Auth, network, cancellation after dispatch and other errors do not retract a dispatched form.
            return await lookup(envelope)
        }
        // A completed HTTP response, including an explanatory HTML page, never triggers an automatic replay.
        return await lookup(envelope, answered: status)
    }

    func retryMissing(_ envelope: SeerEnvelope, after receipt: SeerReceipt, whileLive watch: Subscription.ID,
                      stillCurrent: @Sendable () async -> Bool = { true }) async -> SeerWriteResult {
        guard envelope.canReplay(after: receipt) else { return await lookup(envelope) }
        return await lookupAndReplayIfMissing(envelope, whileLive: watch, stillCurrent: stillCurrent)
    }

    private func lookupAndReplayIfMissing(_ envelope: SeerEnvelope, whileLive watch: Subscription.ID,
                                          stillCurrent: @Sendable () async -> Bool) async -> SeerWriteResult {
        let result = await lookup(envelope)
        guard case let .unknown(receipt) = result, envelope.canReplay(after: receipt),
              !Task.isCancelled, await stillCurrent(), !Task.isCancelled else { return result }
        // A delayed first delivery can race this GET. The ship, not this check, deduplicates the two arrivals.
        // A replay refused unsent settles nothing: the lookup below still decides.
        let status = try? await post(envelope, whileLive: watch)
        return await lookup(envelope, answered: status)
    }

    /// Sends `envelope` once; every Seer form, grade, library or prediction batch, leaves the app here. The transport
    /// must not resend it after signing in again: only a grade's receipt and current-card checks may send the same bytes
    /// again, and a library form or prediction batch is never sent again. Every send uses the envelope's own route and
    /// bytes.
    ///
    /// Returns the ship's response, or nil when the form was refused before any request existed for it
    /// (`ShipRequestNotSent`, or this task was cancelled first), so the ship cannot have received it. Any error thrown
    /// may have followed dispatch: only the form's receipt decides its outcome. The caller's isolation is inherited, so
    /// a send follows the caller's last check without another actor hop.
    func send(_ envelope: SeerEnvelope, whileLive watch: Subscription.ID? = nil,
              isolation: isolated (any Actor)? = #isolation) async throws -> ShipResponse? {
        guard !Task.isCancelled else { return nil }
        do {
            return try await access.request(.postOnce(envelope.body, contentType: "application/x-www-form-urlencoded", whileLive: watch),
                                            route: envelope.postRoute)
        } catch is ShipRequestNotSent {
            return nil
        }
    }

    /// `send`, keeping the ship's HTTP status: a grade's or library form's page is not its outcome.
    func post(_ envelope: SeerEnvelope, whileLive watch: Subscription.ID? = nil,
              isolation: isolated (any Actor)? = #isolation) async throws -> Int? {
        try await send(envelope, whileLive: watch)?.status
    }

    /// The lookup after a delivery the ship answered with `status`. A desk without the route that checks answers
    /// answers it 404 and records nothing for that delivery (desk 9aa0d9d, `app/seer.hoon:1198–1211`). Only a matched
    /// receipt decides the outcome, whatever the 404 said. Anything else keeps it unknown and carries the 404 with it:
    /// another delivery of the same bytes may have reached a desk that had the route, and the route is gone now.
    private func lookup(_ envelope: SeerEnvelope, answered status: Int?) async -> SeerWriteResult {
        let result = await lookup(envelope)
        guard status == 404, envelope.action.headRevision != nil else { return result }
        switch result {
        case .lookupUnavailable, .unknown: return .checkLost(result)
        default: return result
        }
    }

    /// A library form's receipt. Transport and decode failures are thrown, distinct from the desk's synthetic lookup
    /// results; a library form is never sent again, whatever this returns.
    func readReceipt(_ envelope: SeerEnvelope) async throws -> SeerWriteResult {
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
        guard !Task.isCancelled else { return .unknown(nil) }
        do {
            let response = try await access.request(.get, route: envelope.lookupRoute)
            guard !Task.isCancelled else { return .unknown(nil) }
            if Self.isTransient(response.status) { return .lookupUnavailable }
            guard (200..<300).contains(response.status) else { return .unknown(nil) }
            let receipt = try SeerReceipt(JSONValue.parse(response.body))
            return receipt.result(for: envelope)
        } catch let AeroError.http(status, _) where Self.isTransient(status) && !Task.isCancelled {
            return .lookupUnavailable
        } catch {
            return .unknown(nil)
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
