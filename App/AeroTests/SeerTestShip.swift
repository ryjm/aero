import Foundation
import Testing
@testable import Aero
@testable import AeroKit

/// An in-memory ship for scoped intent, snapshot ordering and grade tests.
actor SeerTestShip: ShipAccess {
    struct Post: Equatable, Sendable {
        let route: String
        let body: Data
        var form: [String: String] { SeerTestShip.decode(body) }
    }

    enum Drop: Sendable {
        /// The request never reaches the ship.
        case beforeShip
        /// The client times out; the original packet can still reach the ship later.
        case delayed
        case unauthorized
        case forbiddenResponse
        /// The ship applies the request but the response is lost.
        case afterApply
        /// A form validation page which retained no receipt.
        case htmlWithoutReceipt
    }

    enum Endpoint: Hashable, Sendable { case epoch, library, queue, render, postResponse, receipt, primaryWatch, tileWatch }

    enum ReceiptFault: Sendable {
        case malformed, missingField, wrongOperation, wrongEpoch, wrongAction
        case fields([String: String])
    }

    struct ReviewEntry: Equatable, Sendable {
        let card: CardKey
        let grade: SeerGrade
        let shownAt: Int
        let answeredAt: Int
    }

    private(set) var stacks: JSONValue
    private(set) var queue: [CardKey]
    private(set) var epoch: String
    private(set) var posts: [Post] = []
    private var delayed: Post?
    private(set) var stamps = 0
    private(set) var reads: [String] = []
    private(set) var receiptQueries: [[String: String]] = []
    var stacksRequestCount: Int { reads.filter { $0 == "/seer/stacks.json" }.count }
    private(set) var primaryFacts: [JSONValue] = []
    private(set) var subscriptions: [String] = []
    private(set) var activeWatches: [UUID: String] = [:]
    private(set) var revlog: [ReviewEntry] = []
    private(set) var shownAt: [CardKey: Int] = [:]
    private var clock = 0
    private var copies: [(CardKey, JSONValue)] = []
    private var holds: Set<Endpoint> = []
    private var held: [Endpoint: CheckedContinuation<Void, Never>] = [:]
    private var failures: [Endpoint: AeroError] = [:]
    private var receiptFault: ReceiptFault?
    private var renderReply: ShipResponse?
    private var queueResponse: JSONValue?
    private var receipts: [String: JSONValue] = [:]
    private var occupiedReceiptSlots = 0
    var receiptCount: Int { receipts.count + occupiedReceiptSlots }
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

    func deliverDelayedPost() {
        guard let delayed else { Issue.record("No delayed POST"); return }
        self.delayed = nil
        apply(delayed.route, form: delayed.form)
        if delayed.route == "answer" || delayed.route == "review-stack" { _ = render() }
    }
    func refuse(_ route: String, status: String, reason: String) { refusals[route] = (status, reason) }
    func remove(route: String) { missingRoutes.insert(route) }
    func retire(to epoch: String) { self.epoch = epoch; receipts.removeAll(); occupiedReceiptSlots = 0 }
    func fillReceiptBudget(leaving slots: Int = 0) { occupiedReceiptSlots = 4_096 - receipts.count - slots }
    func setQueue(_ queue: [CardKey]) { self.queue = queue }
    func emitTile(_ count: Int) { tile?.yield(.fact(id: 1, json: .object(["review": .int(Int64(count))]), mark: "json")) }
    func emitPrimary(_ delta: JSONValue? = nil) {
        let fact = delta ?? .object(["update-review": Self.encode(Array(queue.reversed()))])
        primaryFacts.append(fact)
        primary?.yield(.fact(id: 2, json: fact, mark: "seer-primary-delta"))
    }
    func replaceStacks(_ stacks: JSONValue) { self.stacks = stacks }
    func setQueueResponse(_ value: JSONValue?) { queueResponse = value }
    func emitTile(_ json: JSONValue) { tile?.yield(.fact(id: 1, json: json, mark: "json")) }

    func finishFeed(_ path: String, with event: ChannelEvent? = nil) {
        let continuation = path == "/seer-primary" ? primary : tile
        if let event { continuation?.yield(event) }
        continuation?.finish()
    }

    func holdNext(_ endpoint: Endpoint) { holds.insert(endpoint) }
    func release(_ endpoint: Endpoint) { held.removeValue(forKey: endpoint)?.resume() }
    func failNext(_ endpoint: Endpoint, with error: AeroError = .http(status: 0, body: "")) { failures[endpoint] = error }
    func nextReceipt(_ fault: ReceiptFault) { receiptFault = fault }
    func nextRender(status: Int, html: String) {
        renderReply = ShipResponse(status: status, contentType: "text/html", body: Data(html.utf8))
    }

    func waitUntilHeld(_ endpoint: Endpoint) async {
        let deadline = ContinuousClock.now + .seconds(5)
        while held[endpoint] == nil {
            guard ContinuousClock.now < deadline, !Task.isCancelled else {
                Issue.record("No request held at \(endpoint)")
                return
            }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    private func arrive(_ endpoint: Endpoint) async throws {
        if holds.remove(endpoint) != nil {
            await withCheckedContinuation { held[endpoint] = $0 }
        }
        if let error = failures.removeValue(forKey: endpoint) { throw error }
    }

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse {
        let path = "/" + route.segments.joined(separator: "/")
        switch (request, path) {
        case (.get, "/apps/seer/review"):
            reads.append(path)
            try await arrive(.render)
            if let reply = renderReply { renderReply = nil; return reply }
            return render()
        case (.get, "/apps/seer/operation-result"):
            reads.append(path)
            let query = Dictionary(route.query.map { ($0.name, $0.value) }, uniquingKeysWith: { $1 })
            receiptQueries.append(query)
            try await arrive(.receipt)
            var value = lookup(query)
            if let fault = receiptFault, case var .object(fields) = value {
                receiptFault = nil
                switch fault {
                case .malformed: return ShipResponse(status: 200, contentType: "application/json", body: Data("{".utf8))
                case .missingField: fields["status"] = nil
                case .wrongOperation: fields["operation_id"] = .string("someone-else")
                case .wrongEpoch: fields["idempotency_epoch"] = .string("~2026.1.1")
                case .wrongAction: fields["action"] = fields["action"] == .string("new-stack") ? .string("answered-item") : .string("new-stack")
                case let .fields(overrides): for (key, value) in overrides { fields[key] = .string(value) }
                }
                value = .object(fields)
            }
            return ShipResponse(status: 200, contentType: "application/json", body: value.utf8())
        case let (.post(body, contentType), _) where path.hasPrefix("/apps/seer/actions/"):
            guard contentType == "application/x-www-form-urlencoded" else { return ShipResponse(status: 415, contentType: nil, body: Data()) }
            let action = String(path.dropFirst("/apps/seer/actions/".count))
            let post = Post(route: action, body: body)
            posts.append(post)
            if missingRoutes.contains(action) { return ShipResponse(status: 404, contentType: nil, body: Data()) }
            let drop = drops.isEmpty ? nil : drops.removeFirst()
            if drop == .beforeShip { throw AeroError.http(status: 0, body: "") }
            if drop == .delayed { delayed = post; throw AeroError.http(status: 0, body: "") }
            if drop == .unauthorized { throw AeroError.unauthorized }
            if drop == .forbiddenResponse { return ShipResponse(status: 403, contentType: nil, body: Data()) }
            if drop == .htmlWithoutReceipt {
                return ShipResponse(status: 200, contentType: "text/html", body: Data("<p>Check the form.</p>".utf8))
            }
            apply(action, form: post.form)
            let page = action == "answer" || action == "review-stack" ? render() : ShipResponse(status: 200, contentType: "text/html", body: Data())
            try await arrive(.postResponse)
            if drop == .afterApply { throw AeroError.http(status: 0, body: "") }
            return page
        default:
            reads.append(path)
            return ShipResponse(status: 404, contentType: nil, body: Data())
        }
    }

    func scry(app: Term, path: ShipPath) async throws -> JSONValue {
        Issue.record("Expected a fixed JSON GET, not a redirect-following scry")
        throw AeroError.http(status: 404, body: "")
    }

    func fetchJSON(path: ShipPath) async throws -> JSONValue {
        reads.append(path.wire)
        switch path.wire {
        case "/~/scry/seer/agent-context.json":
            try await arrive(.epoch)
            return .object(["idempotency_epoch": .string(epoch)])
        case "/seer/stacks.json":
            let snapshot: JSONValue
            if case var .object(root) = stacks {
                root["review"] = Self.encode(queue)
                snapshot = .object(root)
            } else {
                snapshot = stacks
            }
            try await arrive(.library)
            return snapshot
        case "/seer/update-review.json":
            let snapshot = queueResponse ?? Self.encode(queue)
            try await arrive(.queue)
            return snapshot
        default:
            throw AeroError.http(status: 404, body: "")
        }
    }

    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription {
        subscriptions.append(path.wire)
        let (events, continuation) = AsyncThrowingStream<ChannelEvent, Error>.makeStream()
        switch path.wire {
        case "/seertile":
            try await arrive(.tileWatch)
            tile = continuation
            continuation.yield(.watchAck(id: 1, result: .ok))
            continuation.yield(.fact(id: 1, json: .object(["review": .int(Int64(queue.count))]), mark: "json"))
        case "/seer-primary":
            try await arrive(.primaryWatch)
            primary = continuation
            continuation.yield(.watchAck(id: 2, result: .ok))
        default:
            throw AeroError.subscribeRejected(path.wire)
        }
        let token = UUID()
        activeWatches[token] = path.wire
        return Subscription(events: events, token: token)
    }

    func unsubscribe(_ subscription: Subscription) async throws {
        activeWatches.removeValue(forKey: subscription.token)
    }

    private func stackData(_ card: CardKey) -> SeerCursor? {
        let root = SeerCursor(stacks)
        if card.owner.name == "~zod" { return try? root.field("pubs").field(card.stack.rawValue) }
        return try? root.field("subs").field(card.owner.bare).field(card.stack.rawValue)
    }

    private func itemData(_ card: CardKey) -> JSONValue? {
        try? stackData(card)?.field("items").field(card.item.rawValue).value
    }

    private func render() -> ShipResponse {
        stamps += 1
        clock += 1
        var article = ""
        if let head = queue.first {
            if shownAt[head] == nil { shownAt[head] = clock }
            if itemData(head) != nil {
                article = "<article data-review-card=\"\" data-key-item=\"review|\(head.owner.name)|\(head.stack.rawValue)|\(head.item.rawValue)\"></article>"
            } else {
                article = "<div class=\"empty\">This review points to a card that is no longer available.</div>"
            }
        }
        let page = "<section data-review=\"\" data-remaining=\"\(queue.count)\">\(article)</section>"
        return ShipResponse(status: 200, contentType: "text/html", body: Data(page.utf8))
    }

    /// Deliver the later local `new-item` message. Its result is not part of the answer receipt.
    func deliverCopies() throws {
        for (card, source) in copies {
            let local = ["pubs", card.stack.rawValue]
            if (try? SeerCursor(stacks).field("pubs").field(card.stack.rawValue)) == nil {
                var base = try #require(stackData(card)?.value)
                base = try seerReplacing(base, ["info", "owner"], with: .string("~zod"))
                base = try seerReplacing(base, ["items"], with: .object([:]))
                base = try seerReplacing(base, ["review-items"], with: .object([:]))
                stacks = try seerReplacing(stacks, local, with: base)
                emitPrimary(.object(["add-stack": .object(["~zod": .object([card.stack.rawValue: base])])]))
            }
            let localKey = CardKey(owner: try #require(Ship("~zod")), stack: card.stack, item: card.item)
            guard itemData(localKey) == nil else { continue }
            var copy = try seerReplacing(source, ["content", "author"], with: .string("~zod"))
            copy = try seerReplacing(copy, ["learn"], with: .object(["ease": .string(".2.5"), "box": .string("0"), "interval": .string("~s0")]))
            copy = try seerReplacing(copy, ["last-review"], with: .null)
            stacks = try seerReplacing(stacks, local + ["items", card.item.rawValue], with: copy)
            emitPrimary(.object(["add-item": .object(["~zod": .object([card.stack.rawValue: copy])])]))
            emitStack(localKey)
            stacks = try seerReplacing(stacks, local + ["review-items", card.item.rawValue], with: copy)
            emitStack(localKey)
            if !queue.contains(localKey) { queue.append(localKey) }
            emitPrimary()
            emitTile(queue.count)
        }
        copies.removeAll()
    }

    private func emitStack(_ card: CardKey) {
        let stack = stackData(card)!.value
        emitPrimary(.object(["update-stack": .object([card.owner.name: .object([card.stack.rawValue: stack])])]))
    }

    private func localGrade(_ card: CardKey, _ grade: SeerGrade, source: JSONValue) throws {
        let path = ["pubs", card.stack.rawValue]
        stacks = try seerReplacing(stacks, path + ["review-items", card.item.rawValue], with: nil)
        emitStack(card)
        emitPrimary()
        emitTile(queue.count)
        let learn = try SeerCursor(source).field("learn")
        let next = SeerGradeFixture.learn(after: grade.rawValue, box: try learn.field("box").string(),
                                          ease: try learn.field("ease").string(), interval: try learn.field("interval").string())
        var updated = try seerReplacing(source, ["learn"], with: .object(next.mapValues(JSONValue.string)))
        updated = try seerReplacing(updated, ["last-review"], with: .int(Int64(clock)))
        stacks = try seerReplacing(stacks, path + ["items", card.item.rawValue], with: updated)
        emitStack(card)
    }

    private func apply(_ action: String, form: [String: String]) {
        guard let operation = form["operation-id"], !operation.isEmpty, operation.utf8.count <= 128,
              let sent = form["idempotency-epoch"], sent == epoch else { return }
        let key = sent + "|" + operation
        guard receipts[key] == nil, receiptCount < 4_096 else { return }
        var status = "ok"
        var reason = "ok"
        var effect = "committed"
        if let refusal = refusals[action] {
            status = refusal.status
            reason = refusal.reason
            effect = "none"
        } else if action == "answer", let owner = form["owner"].flatMap(Ship.init), let stack = try? StackName(form["stack"] ?? ""),
                  let item = try? ItemName(form["item"] ?? ""), let grade = form["answer"].flatMap(SeerGrade.init(rawValue:)) {
            let card = CardKey(owner: owner, stack: stack, item: item)
            if let source = itemData(card) {
                clock += 1
                revlog.append(ReviewEntry(card: card, grade: grade, shownAt: shownAt.removeValue(forKey: card) ?? clock, answeredAt: clock))
                queue.removeAll { $0 == card }
                if owner.name == "~zod" {
                    do { try localGrade(card, grade, source: source) }
                    catch { Issue.record("Invalid grade fixture: \(error)"); return }
                } else {
                    copies.append((card, source))
                    effect = "none"
                    emitPrimary()
                    emitTile(queue.count)
                }
            } else {
                status = "invalid"
                reason = "action-trapped"
                effect = "none"
            }
        } else {
            do {
                guard let applied = try applyLibrary(action, form: form) else { return }
                (status, reason, effect) = applied
            } catch { Issue.record("Invalid library fixture: \(error)"); return }
        }
        receipts[key] = .object([
            "schema_version": .int(3), "idempotency_epoch": .string(sent), "operation_id": .string(operation),
            "payload_digest": .string("0x1"), "submission": .string("0x2"), "action": .string(Self.semantic(action)),
            "status": .string(status), "reason": .string(reason), "effect": .string(effect), "authority": .string("operator"),
            "work_ref": .null, "attempt": .null, "plan_digest": .null, "revision": .int(Int64(receipts.count + 1)),
            "observed_at": .string(epoch), "before_count": .int(0), "after_count": .int(0), "retry_authorized": .bool(false),
        ])
    }

    // Model the edits exercised by the store tests. An unimplemented route never creates a success receipt.
    private func applyLibrary(_ action: String, form: [String: String]) throws -> (String, String, String)? {
        switch action {
        case "new-stack":
            guard let name = form["name"], let title = form["title"] else { return nil }
            let pubs = try SeerCursor(stacks).field("pubs").object()
            guard pubs[name] == nil else { return ("conflict", "stack-id-in-use", "none") }
            let stack: JSONValue = .object([
                "info": .object(["owner": .string("~zod"), "title": .string(title), "filename": .string(name)]),
                "items": .object([:]), "review-items": .object([:]), "subscribers": .array([]),
            ])
            stacks = try seerReplacing(stacks, ["pubs", name], with: stack)
            emitPrimary(.object(["add-stack": .object(["~zod": .object([name: stack])])]))
            return ("ok", "ok", "committed")
        case "delete-stack":
            guard let name = form["stack"] else { return nil }
            guard try SeerCursor(stacks).field("pubs").object()[name] != nil else { return ("invalid", "action-trapped", "none") }
            stacks = try seerReplacing(stacks, ["pubs", name], with: nil)
            queue.removeAll { $0.stack.rawValue == name }
            emitPrimary(.object(["delete-stack": .object(["who": .string("~zod"), "stack": .string(name)])]))
            emitPrimary()
            emitTile(queue.count)
            return ("ok", "ok", "committed")
        case "delete-item":
            guard let name = form["stack"], let id = form["item"] else { return nil }
            let card = try seerCard("~zod", name, id)
            guard stackData(card) != nil else { return ("invalid", "action-trapped", "none") }
            let existed = itemData(card) != nil
            stacks = try seerReplacing(stacks, ["pubs", name, "items", id], with: nil)
            stacks = try seerReplacing(stacks, ["pubs", name, "review-items", id], with: nil)
            queue.removeAll { $0.stack == card.stack && $0.item == card.item }
            emitPrimary(.object(["delete-item": .object(["who": .string("~zod"), "stack": .string(name), "item": .string(id)])]))
            emitStack(card)
            return ("ok", "ok", existed ? "committed" : "none")
        case "import":
            return ("ok", "ok", "none")
        default: return nil
        }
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
        if let receipt = receipts[asked + "|" + operation] { return receipt }
        if receiptCount >= 4_096 { return miss("budget-exhausted", "receipt-limit", "none") }
        return miss("outcome-unknown", "receipt-not-found", "unknown")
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
