import Foundation
import Testing
@testable import Aero
@testable import AeroKit

/// An in-memory %seer for app tests. It answers the JSON reads, applies the browser's form routes once per `[epoch operation]` as `apply-command` does, keeps receipts, and counts review page renders.
actor SeerTestShip: ShipAccess {
    struct Post: Equatable, Sendable {
        let route: String
        let form: [String: String]
    }

    enum Drop: Sendable {
        /// The request never reaches the ship.
        case beforeShip
        /// The ship applies the request but the response is lost.
        case afterApply
    }

    private(set) var stacks: JSONValue
    private(set) var queue: [CardKey]
    private(set) var epoch: String
    private(set) var posts: [Post] = []
    private(set) var applied: [Post] = []
    private(set) var stamps = 0
    private(set) var reads: [String] = []
    private var receipts: [String: JSONValue] = [:]
    private var drops: [Drop] = []
    private var refusals: [String: (status: String, reason: String)] = [:]
    private var missingRoutes: Set<String> = []
    private var tile: AsyncThrowingStream<ChannelEvent, Error>.Continuation?
    private var primary: AsyncThrowingStream<ChannelEvent, Error>.Continuation?

    init(stacks: JSONValue, epoch: String = "~2026.11.23..21.00.00") throws {
        self.stacks = stacks
        queue = try CardKey.queue(SeerCursor(stacks).field("review").value)
        self.epoch = epoch
    }

    func drop(_ drops: Drop...) { self.drops.append(contentsOf: drops) }
    func refuse(_ route: String, status: String, reason: String) { refusals[route] = (status, reason) }
    func remove(route: String) { missingRoutes.insert(route) }
    func retire(to epoch: String) { self.epoch = epoch; receipts.removeAll() }
    func setQueue(_ queue: [CardKey]) { self.queue = queue }
    func emitTile(_ count: Int) { tile?.yield(.fact(id: 1, json: .object(["review": .int(Int64(count))]), mark: "json")) }
    func emitPrimary(_ delta: JSONValue = .object(["update-review": .array([])])) { primary?.yield(.fact(id: 2, json: delta, mark: "seer-primary-delta")) }
    func replaceStacks(_ stacks: JSONValue) { self.stacks = stacks }

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse {
        let path = "/" + route.segments.joined(separator: "/")
        switch (request, path) {
        case (.get, "/apps/seer/review"):
            stamps += 1
            return ShipResponse(status: 200, contentType: "text/html", body: Data("<!doctype html>".utf8))
        case (.get, "/apps/seer/operation-result"):
            reads.append(path)
            let query = Dictionary(route.query.map { ($0.name, $0.value) }, uniquingKeysWith: { $1 })
            return ShipResponse(status: 200, contentType: "application/json", body: lookup(query).utf8())
        case let (.post(body, contentType), _) where path.hasPrefix("/apps/seer/actions/"):
            guard contentType == "application/x-www-form-urlencoded" else { return ShipResponse(status: 415, contentType: nil, body: Data()) }
            let action = String(path.dropFirst("/apps/seer/actions/".count))
            if missingRoutes.contains(action) { return ShipResponse(status: 404, contentType: nil, body: Data()) }
            let drop = drops.isEmpty ? nil : drops.removeFirst()
            if drop == .beforeShip { throw AeroError.http(status: 0, body: "") }
            let form = Self.decode(body)
            posts.append(Post(route: action, form: form))
            apply(action, form: form)
            if drop == .afterApply { throw AeroError.http(status: 0, body: "") }
            return ShipResponse(status: 200, contentType: "text/html", body: Data("<!doctype html>".utf8))
        default:
            reads.append(path)
            return ShipResponse(status: 404, contentType: nil, body: Data())
        }
    }

    func scry(app: Term, path: ShipPath) async throws -> JSONValue {
        reads.append("/~/scry/\(app.value)\(path.wire).json")
        guard path.wire == "/agent-context" else { throw AeroError.http(status: 404, body: "") }
        return .object(["schema_version": .int(3), "status": .string("ok"), "idempotency_epoch": .string(epoch), "work": .array([])])
    }

    func fetchJSON(path: ShipPath) async throws -> JSONValue {
        reads.append(path.wire)
        switch path.wire {
        case "/seer/stacks.json":
            guard case var .object(root) = stacks else { return stacks }
            root["review"] = Self.encode(queue)
            return .object(root)
        case "/seer/update-review.json":
            return Self.encode(queue)
        default:
            throw AeroError.http(status: 404, body: "")
        }
    }

    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription {
        let (events, continuation) = AsyncThrowingStream<ChannelEvent, Error>.makeStream()
        switch path.wire {
        case "/seertile":
            tile = continuation
            continuation.yield(.watchAck(id: 1, result: .ok))
            continuation.yield(.fact(id: 1, json: .object(["review": .int(Int64(queue.count))]), mark: "json"))
        case "/seer-primary":
            primary = continuation
            continuation.yield(.watchAck(id: 2, result: .ok))
        default:
            throw AeroError.subscribeRejected(path.wire)
        }
        return Subscription(events: events, token: UUID())
    }

    func unsubscribe(_ subscription: Subscription) async throws {}

    private func apply(_ action: String, form: [String: String]) {
        guard let operation = form["operation-id"], !operation.isEmpty, operation.utf8.count <= 128,
              let sent = form["idempotency-epoch"], sent == epoch else { return }
        let key = sent + "|" + operation
        guard receipts[key] == nil else { return }
        var status = "ok"
        var reason = "ok"
        var effect = "committed"
        if let refusal = refusals[action] {
            status = refusal.status
            reason = refusal.reason
            effect = "none"
        } else {
            applied.append(Post(route: action, form: form))
            if action == "answer", let owner = form["owner"].flatMap(Ship.init), let stack = try? StackName(form["stack"] ?? ""),
               let item = try? ItemName(form["item"] ?? "") {
                queue.removeAll { $0 == CardKey(owner: owner, stack: stack, item: item) }
                effect = "committed"
            }
        }
        receipts[key] = .object([
            "schema_version": .int(3), "idempotency_epoch": .string(sent), "operation_id": .string(operation),
            "payload_digest": .string("0x1"), "submission": .string("0x2"), "action": .string(Self.semantic(action)),
            "status": .string(status), "reason": .string(reason), "effect": .string(effect), "authority": .string("operator"),
            "work_ref": .null, "attempt": .null, "plan_digest": .null, "revision": .int(Int64(receipts.count + 1)),
            "observed_at": .string(epoch), "before_count": .int(0), "after_count": .int(0), "retry_authorized": .bool(false),
        ])
    }

    private func lookup(_ query: [String: String]) -> JSONValue {
        let asked = query["idempotency-epoch"] ?? ""
        let operation = query["operation-id"] ?? ""
        func miss(_ status: String, _ reason: String, _ effect: String) -> JSONValue {
            .object([
                "idempotency_epoch": .string(asked), "operation_id": .string(operation), "action": .string("unknown"),
                "status": .string(status), "reason": .string(reason), "effect": .string(effect), "authority": .string("operator"),
                "revision": .int(0), "observed_at": .null,
            ])
        }
        guard asked == epoch else { return miss("replay-expired", "operation-epoch-expired", "unknown") }
        return receipts[asked + "|" + operation] ?? miss("outcome-unknown", "receipt-not-found", "unknown")
    }

    private static func semantic(_ route: String) -> String {
        switch route {
        case "answer": "answered-item"
        case "import": "import"
        default: route
        }
    }

    static func encode(_ queue: [CardKey]) -> JSONValue {
        .array(queue.map { .object(["who": .string($0.owner.name), "stack": .string($0.stack.rawValue), "item": .string($0.item.rawValue)]) })
    }

    static func decode(_ body: Data) -> [String: String] {
        var fields: [String: String] = [:]
        for pair in String(decoding: body, as: UTF8.self).split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let name = String(parts[0]).removingPercentEncoding ?? ""
            let value = parts.count > 1 ? String(parts[1]).removingPercentEncoding ?? "" : ""
            fields[name] = value
        }
        return fields
    }
}

func seerCard(_ owner: String, _ stack: String, _ item: String) throws -> CardKey {
    CardKey(owner: try #require(Ship(owner)), stack: try StackName(stack), item: try ItemName(item))
}
