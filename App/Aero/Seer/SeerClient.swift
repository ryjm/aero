import Foundation
import AeroKit

enum SeerWriteError: Error, Equatable, Sendable {
    /// The ship could not be reached to send the action or read its receipt. The action may or may not have run; sending it again with the same operation id is safe.
    case unconfirmed(SeerOperationID)
    /// The ship's Seer has no form route for this action.
    case unsupported(String)
}

/// Reads and writes %seer the way its web pages do. Reads use the agent's JSON routes and scries. Writes are the browser's operator forms, one operation id per intent, confirmed by the receipt the ship keeps for that id.
struct SeerClient: Sendable {
    let access: any ShipAccess
    let our: Ship
    private let epochs: SeerEpochs
    private let pause: @Sendable (Duration) async throws -> Void

    init(access: any ShipAccess, our: Ship, pause: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.access = access
        self.our = our
        epochs = SeerEpochs()
        self.pause = pause
    }

    func library() async throws -> SeerLibrary {
        try SeerLibrary(try await access.fetchJSON(path: ShipPath("/seer/stacks.json")), our: our)
    }

    func queue() async throws -> [CardKey] {
        try CardKey.queue(try await access.fetchJSON(path: ShipPath("/seer/update-review.json")))
    }

    /// Renders the review page once, as a browser opening Review does. The ship records when its head card was first shown (`stamp-shown`) and logs that time with the answer.
    func stampReview() async throws {
        _ = try await access.request(.get, path: ShipPath("/apps/seer/review"))
    }

    func epoch(refresh: Bool = false) async throws -> SeerEpoch {
        if !refresh, let known = await epochs.current { return known }
        let context = try await access.scry(app: Term("seer"), path: ShipPath("/agent-context"))
        let raw = try SeerCursor(context).field("idempotency_epoch").string()
        guard let epoch = SeerEpoch(raw) else { throw SeerDecodeError(path: "idempotency_epoch", reason: "expected @da text") }
        await epochs.set(epoch)
        return epoch
    }

    /// Sends one action and returns the ship's receipt for it. A dropped request is sent again with the same operation id. A receipt for an epoch the ship has retired means the action did not run; it is sent once more under the current epoch.
    func perform(_ action: SeerAction, operation: SeerOperationID = .fresh()) async throws -> SeerReceipt {
        var epoch = try await epoch()
        var moved = false
        while true {
            try await send(action, operation: operation, epoch: epoch)
            let receipt = try await receipt(operation: operation, epoch: epoch)
            guard receipt.reason == "operation-epoch-expired", !moved else { return receipt }
            let current = try await self.epoch(refresh: true)
            guard current != epoch else { return receipt }
            epoch = current
            moved = true
        }
    }

    func receipt(operation: SeerOperationID, epoch: SeerEpoch) async throws -> SeerReceipt {
        let route = try ShipRoute(ShipPath("/apps/seer/operation-result"))
            .adding(query: "idempotency-epoch", epoch.rawValue)
            .adding(query: "operation-id", operation.rawValue)
        let response = try await resending(operation) { try await access.request(.get, route: route) }
        guard (200..<300).contains(response.status) else { throw SeerWriteError.unconfirmed(operation) }
        return try SeerReceipt(try JSONValue.parse(response.body))
    }

    private func send(_ action: SeerAction, operation: SeerOperationID, epoch: SeerEpoch) async throws {
        let body = action.fields
            .adding("operation-id", operation.rawValue)
            .adding("idempotency-epoch", epoch.rawValue)
            .encoded()
        let route = try ShipRoute(ShipPath("/apps/seer/actions")).appending(action.route)
        let response = try await resending(operation) {
            try await access.request(.post(body, contentType: "application/x-www-form-urlencoded"), route: route)
        }
        if response.status == 404 { throw SeerWriteError.unsupported(action.route) }
    }

    private static let backoff: [Duration] = [.milliseconds(400), .milliseconds(1200)]

    private func resending(_ operation: SeerOperationID, _ request: @Sendable () async throws -> ShipResponse) async throws -> ShipResponse {
        var attempt = 0
        while true {
            do {
                return try await request()
            } catch AeroError.http(status: 0, body: _) {
                guard attempt < Self.backoff.count else { throw SeerWriteError.unconfirmed(operation) }
                try await pause(Self.backoff[attempt])
                attempt += 1
            }
        }
    }
}

private actor SeerEpochs {
    private(set) var current: SeerEpoch?

    func set(_ epoch: SeerEpoch) {
        current = epoch
    }
}
