import CryptoKit
import Foundation
import Testing
@testable import Aero
@testable import AeroKit

/// An in-memory model of the answer routes, their separate copy message, and `[epoch operation]` receipts. With
/// `checksAnswers`, it is the desk that checks answers (9aa0d9d): `/seer/stacks.json` and the review page return the
/// head's `head-revision`, and `conditional-answer` grades only the head at that revision; otherwise it is the older
/// desk, which has no such key and no such route (404, nothing recorded). On both, `answer` grades whatever card a
/// form names and ignores the field.
/// It also applies the library forms the store tests exercise (`applyLibrary`), which name no watch.
actor SeerTestShip: ShipAccess {
    struct Post: Equatable, Sendable {
        let route: String
        let body: Data
        var form: [String: String] { SeerTestShip.decode(body) }

        var recorded: Post {
            guard route == "import-account" || route == "submit-login-code" else { return self }
            let fields = form
            let identity = ["operation-id", "idempotency-epoch", "provider", "login-id", "return"].compactMap { name in
                fields[name].map { (name, $0) }
            }
            return Post(route: route, body: SeerForm(identity).encoded())
        }
    }

    enum Drop: Sendable {
        /// The request never reaches the ship.
        case beforeShip
        /// The client times out; the original packet can still reach the ship later.
        case delayed
        case unauthorized
        case forbiddenResponse
        case badGateway
        /// The ship applies the request but the response is lost.
        case afterApply
        /// A form validation page which retained no receipt.
        case htmlWithoutReceipt
        /// The transport refuses the form before any request exists (scope ended, session signed out).
        case notAdmitted
    }

    enum Endpoint: Hashable, Sendable { case epoch, rwkvConfig, library, queue, render, postResponse, receipt, primaryWatch, tileWatch, primaryUnwatch }

    enum ReceiptFault: Sendable {
        case malformed, missingField, wrongOperation, wrongEpoch, wrongAction
        case fields([String: String])
    }

    struct ReviewEntry: Equatable, Sendable {
        let card: CardKey
        let servedHead: CardKey?
        let grade: SeerGrade
        let shownAt: Int
        let answeredAt: Int
    }

    private(set) var stacks: JSONValue
    /// `sm2-reviews` (A:5602–5608): what the desk serves once predictions expire or while there are none.
    private(set) var sm2: [CardKey]
    /// `rwkv-queue` (A:142–159) while predictions are fresh, including an explicitly empty ranking; nil once expired.
    private(set) var predicted: [CardKey]?
    /// The order the desk serves now, `all-reviews` (A:5492–5513).
    var queue: [CardKey] { predicted ?? sm2 }
    private(set) var epoch: String
    private(set) var posts: [Post] = []
    private var delayed: Post?
    private var deliverBefore: String?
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
    private(set) var refusedCopies: [CardKey] = []
    private var holds: Set<Endpoint> = []
    private var held: [Endpoint: CheckedContinuation<Void, Never>] = [:]
    private var failures: [Endpoint: AeroError] = [:]
    private var receiptFault: ReceiptFault?
    private var renderReply: ShipResponse?
    private var postReply: ShipResponse?
    private var queueResponse: JSONValue?
    private var receipts: [String: JSONValue] = [:]
    private var occupiedReceiptSlots = 0
    var receiptCount: Int { receipts.count + occupiedReceiptSlots }
    private var drops: [Drop] = []
    private(set) var savedTexts: [String: String] = [:]
    private var questions: [String: (card: CardKey, mode: String, front: String, status: String)] = [:]
    private var inboxQueueChange: (id: String, digest: String, card: CardKey)?
    private(set) var inboxDrafts: [String: String] = [:]
    private var stackIncarnations: [StackKey: Int64] = [:]
    private var cardIncarnations: [CardKey: Int64] = [:]
    private var cardContentRevisions: [CardKey: Int64] = [:]
    private var refusals: [String: (status: String, reason: String)] = [:]
    private var missingRoutes: Set<String> = []
    private var tile: AsyncThrowingStream<ChannelEvent, Error>.Continuation?
    private var primary: AsyncThrowingStream<ChannelEvent, Error>.Continuation?
    /// The primary watch as the session knows it (`AeroSession.isLive`): the last primary subscription returned,
    /// live until it is interrupted, finished or unsubscribed, and live again once rebound. A once-only form
    /// naming any other watch, or none, is refused unsent.
    private(set) var primaryWatch: Subscription.ID?
    private var primaryLive = false
    /// Forms the session refused unsent because the watch they named was not live.
    private(set) var unsentForms = 0
    private(set) var checksAnswers: Bool

    init(stacks: JSONValue, epoch: String = "~2026.11.23..21.00.00", checksAnswers: Bool = false) throws {
        self.stacks = stacks
        let queue = try CardKey.queue(SeerCursor(stacks).field("review").value)
        self.sm2 = queue
        self.epoch = epoch
        self.checksAnswers = checksAnswers
        _ = Self.check(queue, in: stacks, maps: ["review-items"], "The snapshot's review queue cannot hold")
    }

    /// The ship goes back to the older desk, receipts and all: `/seer/stacks.json` loses `head-revision`, and the route
    /// that checks answers answers 404 and records nothing.
    func downgrade() { checksAnswers = false }
    /// The ship gains the desk that checks answers, receipts and all: `/seer/stacks.json` serves `head-revision`, and
    /// `conditional-answer` grades only the head at that revision. The plain route still grades whatever card a form names.
    func upgrade() { checksAnswers = true }

    /// `+review-revision` of the head (desk 9aa0d9d, `app/seer.hoon:5567–5591`), nil when nothing is due: opaque, and
    /// changed by the idempotency epoch (a reinstall or an activity-history clear renews it), anything in the card's
    /// row where it is read, the title of the stack it is read from, and every answer logged, a followed one
    /// included. Reorders, stamps and receipts leave it alone.
    var headRevision: String? { queue.first.map { revision(of: $0) } }

    private func revision(of card: CardKey) -> String {
        var hasher = Hasher()
        hasher.combine(epoch)
        hasher.combine(card)
        hasher.combine(itemData(card))
        hasher.combine(try? stackData(card)?.field("info").field("title").string())
        hasher.combine(revlog.count)
        return "0v" + String(UInt64(bitPattern: Int64(hasher.finalize())), radix: 32)
    }

    /// The stored receipt's status, reason and effect for an operation of the current epoch, if any.
    func storedReceipt(_ operation: String) -> [String]? {
        guard case let .object(receipt)? = receipts[epoch + "|" + operation] else { return nil }
        return ["status", "reason", "effect"].map { name in
            if case let .string(value)? = receipt[name] { return value }
            return ""
        }
    }

    /// An answer recorded elsewhere (another device, the CLI) to a followed card: it is logged, which moves every
    /// revision, and changes nothing the review shows (A:2851–2892).
    func logAnswerElsewhere(_ card: CardKey) {
        clock += 1
        revlog.append(ReviewEntry(card: card, servedHead: queue.first, grade: .good, shownAt: clock, answeredAt: clock))
    }

    func drop(_ drops: Drop...) { self.drops.append(contentsOf: drops) }

    /// The delayed packet reaches the ship as it is now: a desk without its route records nothing.
    func deliverDelayedPost() {
        guard let delayed else { Issue.record("No delayed POST"); return }
        self.delayed = nil
        deliverBefore = nil
        guard serves(delayed.route) else { return }
        apply(delayed.route, form: delayed.form)
        if delayed.route == "answer" || delayed.route == "review-stack" { _ = render() }
    }

    /// The delayed packet reaches the ship just before the next form sent to `route`, as one the network delayed past it
    /// would: the ship applies it first, and the app hears its facts only after that form is applied.
    func deliverDelayedPost(beforeNext route: String) { deliverBefore = route }

    func refuse(_ route: String, status: String, reason: String) { refusals[route] = (status, reason) }

    func offerQueueChange(_ id: String, digest: String, card: CardKey) {
        inboxQueueChange = (id, digest, card)
    }

    func replaceAssistantStack(_ stack: StackKey) { stackIncarnations[stack, default: 1] += 1 }
    func replaceAssistantSubject(of card: CardKey) { cardIncarnations[card, default: 1] += 1 }

    func assistantQuestions(about card: CardKey) -> [JSONValue] {
        questions.compactMap { id, q in
            guard q.card == card else { return nil }
            return .object(["question_id": .string(id), "owner": .string(card.owner.name), "stack_id": .string(card.stack.rawValue),
                            "card_id": .string(card.item.rawValue), "mode": .string(q.mode), "status": .string(q.status)])
        }
    }

    /// The provider finishes in another event. Neither the POST nor the receipt has changed the card.
    func finishProviderEdit(of card: CardKey, front: String) throws {
        let id = try #require(questions.first { $0.value.card == card && $0.value.mode == "edit" && $0.value.status == "working" }?.key)
        let row = try #require(itemData(card))
        guard try SeerCursor(row).field("content").field("front").string() == questions[id]?.front else {
            questions[id]?.status = "failed"
            return
        }
        let name = try SeerCursor(row).field("name").string(), path = ["pubs", card.stack.rawValue]
        let edited = try seerReplacing(row, ["content", "front"], with: .string(front))
        stacks = try seerReplacing(stacks, path + ["items", name], with: edited)
        if try stackData(card)?.field("review-items").optional(name) != nil {
            stacks = try seerReplacing(stacks, path + ["review-items", name], with: edited)
        }
        questions[id]?.status = "answered"
        cardContentRevisions[card, default: 1] += 1
        emitStack(card)
    }

    private static func formID(_ prefix: String, _ form: [String: String]) throws -> String {
        let epoch = try #require(form["idempotency-epoch"]), op = try #require(form["operation-id"])
        let digest = SHA256.hash(data: Data(SeerNoun.cell(.cord(epoch), .cord(op)).jam()))
        return prefix + "-" + SeerAura.uv(Array(digest)).replacingOccurrences(of: ".", with: "")
    }
    func remove(route: String) { missingRoutes.insert(route) }

    /// Only the desk that checks answers has `conditional-answer` (desk 9aa0d9d, `app/seer.hoon:1196–1211`).
    private func serves(_ route: String) -> Bool {
        !missingRoutes.contains(route) && (route != "conditional-answer" || checksAnswers)
    }
    func retire(to epoch: String) { self.epoch = epoch; receipts.removeAll(); occupiedReceiptSlots = 0 }
    func fillReceiptBudget(leaving slots: Int = 0) { occupiedReceiptSlots = 4_096 - receipts.count - slots }
    /// Sets the SM-2 order (A:5602–5608): each review item of our stacks keyed by its author, so a followed key is
    /// due only through our fork's review snapshot. It never repeats a key. A refused order is recorded and the
    /// last valid one is kept. Fresh predictions still lead until `expirePredictions`.
    func setQueue(_ queue: [CardKey]) {
        guard Self.check(queue, in: stacks, maps: ["review-items"], "SM-2 cannot queue") else { return }
        sm2 = queue
    }

    /// Fresh predictions: `rwkv-queue` ranks every item of our stacks by its author (`all-cards`, A:142–159,
    /// 5558–5564), so a scored card can lead without being a review item, and a ranking that suppresses every due
    /// card serves none. The SM-2 order is unchanged. A refused ranking is recorded and the last valid one is kept.
    func predict(_ ranking: [CardKey]) {
        guard Self.check(ranking, in: stacks, maps: ["items"], "A prediction cannot rank") else { return }
        predicted = ranking
    }

    /// The predictions expire: the desk serves the SM-2 order again, without any fact (A:5498–5513).
    func expirePredictions() { predicted = nil }

    /// The ranking an accepted prediction batch makes the ship serve while fresh (`rwkv-predictions`), as `predict`
    /// does. A batch must name the replay input the ship has now, `rwkvHead`, which every logged answer changes
    /// (`+live-head`, desk `31c3f8f`, `app/seer.hoon:2977–2985,5656–5665`); any other is stale.
    private var batchRanking: [CardKey]?
    func rankAcceptedBatches(_ ranking: [CardKey]) { batchRanking = ranking }
    var rwkvHead: Int { revlog.count }
    static let rwkvArtifact = String(repeating: "a", count: 64)

    private static func check(_ queue: [CardKey], in stacks: JSONValue, maps: [String], _ refusal: String) -> Bool {
        var seen: Set<CardKey> = []
        var valid = true
        for card in queue {
            if !seen.insert(card).inserted {
                Issue.record("\(refusal) \(card) twice")
                valid = false
            } else if !isQueueable(card, in: stacks, maps: maps) {
                Issue.record("\(refusal) \(card): no \(maps.joined()) entry of our stack authored by that ship")
                valid = false
            }
        }
        return valid
    }

    /// Both queue sources enumerate row values. The filing key need not equal the embedded item name.
    private static func isQueueable(_ card: CardKey, in stacks: JSONValue, maps: [String]) -> Bool {
        maps.contains { map in
            guard let rows = try? SeerCursor(stacks).field("pubs").field(card.stack.rawValue).field(map).object() else { return false }
            return rows.values.contains { value in
                let row = SeerCursor(value)
                return (try? row.field("name").string()) == card.item.rawValue
                    && (try? row.field("content").field("author").string()) == card.owner.name
            }
        }
    }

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
        if path == "/seer-primary" { primaryLive = false }
        if let event { continuation?.yield(event) }
        continuation?.finish()
    }

    func holdNext(_ endpoint: Endpoint) { holds.insert(endpoint) }
    func release(_ endpoint: Endpoint) { held.removeValue(forKey: endpoint)?.resume() }
    func failNext(_ endpoint: Endpoint, with error: AeroError = .http(status: 0, body: "")) { failures[endpoint] = error }
    func nextReceipt(_ fault: ReceiptFault) { receiptFault = fault }
    func nextPost(_ response: ShipResponse) { postReply = response }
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
        case (.get, "/~/scry/seer/rwkv.json"):
            reads.append(path)
            let config: JSONValue = .object([
                "idempotency_epoch": .string(epoch), "head": .int(Int64(rwkvHead)),
                "artifact_hash": .string(Self.rwkvArtifact),
                "revlog": .array(revlog.map { entry in
                    .object(["owner": .string(entry.card.owner.name), "stack": .string(entry.card.stack.rawValue),
                             "item": .string(entry.card.item.rawValue)])
                }),
            ])
            try await arrive(.rwkvConfig)
            return ShipResponse(status: 200, contentType: "application/json", body: config.utf8())
        case (.get, "/~/scry/seer/accounts.noun"), (.get, "/~/scry/seer/logins.noun"):
            reads.append(path)
            return ShipResponse(status: 200, contentType: "application/x-urb-jam", body: Data(SeerNoun.null.jam()))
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
        case (.post, _) where path.hasPrefix("/apps/seer/actions/"):
            Issue.record("A Seer form must be sent once: a transport resend after signing in again bypasses the receipt check")
            return ShipResponse(status: 400, contentType: nil, body: Data())
        case let (.postOnce(body, contentType, whileLive), _) where path.hasPrefix("/apps/seer/actions/"):
            guard contentType == "application/x-www-form-urlencoded" else { return ShipResponse(status: 415, contentType: nil, body: Data()) }
            let action = String(path.dropFirst("/apps/seer/actions/".count))
            // An answer form must name the live primary watch. A library form names none; one that does is held to it.
            if action.hasSuffix("answer") || whileLive != nil {
                guard let whileLive, whileLive == primaryWatch, primaryLive else {
                    unsentForms += 1
                    throw ShipRequestNotSent(reason: .watchNotLive)
                }
            }
            if let route = deliverBefore, route == action, delayed != nil { deliverDelayedPost() }
            if drops.first == .notAdmitted {
                drops.removeFirst()
                throw ShipRequestNotSent(reason: .refused(.closed))
            }
            let post = Post(route: action, body: body)
            let recorded = post.recorded
            posts.append(recorded)
            if let reply = postReply { postReply = nil; return reply }
            let drop = drops.isEmpty ? nil : drops.removeFirst()
            if drop == .beforeShip { throw AeroError.http(status: 0, body: "") }
            if drop == .delayed { delayed = recorded; throw AeroError.http(status: 0, body: "") }
            if drop == .unauthorized { throw AeroError.unauthorized }
            // Eyre's answer for a route the agent lacks (`not-found:gen`): nothing is recorded.
            guard serves(action) else { return ShipResponse(status: 404, contentType: nil, body: Data()) }
            if drop == .forbiddenResponse { return ShipResponse(status: 403, contentType: nil, body: Data()) }
            if drop == .badGateway { return ShipResponse(status: 502, contentType: "text/html", body: Data("Bad Gateway".utf8)) }
            if drop == .htmlWithoutReceipt {
                try await arrive(.postResponse)
                return ShipResponse(status: 200, contentType: "text/html", body: Data("<p>Check the form.</p>".utf8))
            }
            apply(action, form: post.form)
            var page = action == "answer" || action == "conditional-answer" || action == "review-stack"
                ? render() : ShipResponse(status: 200, contentType: "text/html", body: Data())
            if refusedConditionally(action, post.form) { page = ShipResponse(status: 409, contentType: page.contentType, body: page.body) }
            if action == "rwkv-predictions" {
                // A background request: the route answers with the batch's receipt, 409 unless the ship took it
                // (desk `31c3f8f`, `app/seer.hoon:1213–1228`).
                let receipt = lookup(["idempotency-epoch": post.form["idempotency-epoch"] ?? "", "operation-id": post.form["operation-id"] ?? ""])
                let taken = (try? SeerCursor(receipt).field("status").string()) == "ok"
                page = ShipResponse(status: taken ? 200 : 409, contentType: "application/json", body: receipt.utf8())
            }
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
                // The key's presence is the capability; null when nothing is due (desk 9aa0d9d, `app/seer.hoon:5527`).
                root["head-revision"] = checksAnswers ? (headRevision.map(JSONValue.string) ?? .null) : nil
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
        case let path where path.hasPrefix("/~/scry/seer/agent-read/"):
            if let page = try assistantSubjectPage(path) { return page }
            throw AeroError.http(status: 404, body: "")
        default:
            throw AeroError.http(status: 404, body: "")
        }
    }

    private func assistantSubjectPage(_ path: String) throws -> JSONValue? {
        let root = SeerCursor(stacks)
        func match(_ row: SeerCursor, owner: Ship, name: StackName) throws -> JSONValue? {
            let key = StackKey(owner: owner, name: name)
            func page(_ kind: String, scope: String, id: String, life: Int64, revision: Int64) -> JSONValue {
                var item: [String: JSONValue] = ["owner": .string(owner.name), "stack_id": .string(name.rawValue)]
                if kind == "card" { item["card_id"] = .string(id) }
                item["ref"] = .object(["kind": .string(kind), "owner": .string(owner.name), "scope": .string(scope), "id": .string(id),
                                       "present": .bool(true), "incarnation": .int(life), "content_revision": .int(revision)])
                return .object(["status": .string("ok"), "complete": .bool(true), "idempotency_epoch": .string(epoch),
                                kind + "s": .array([.object(item)])])
            }
            func matches(_ query: SeerReadQuery) throws -> Bool { path == (try "/~/scry/seer" + query.path.wire + ".json") }
            if try matches(SeerReadQuery(kind: .stack, id: name.rawValue, limit: 1, owner: owner)) {
                return page("stack", scope: "root", id: name.rawValue, life: stackIncarnations[key, default: 1], revision: 1)
            }
            for id in try row.field("items").object().keys {
                if try matches(SeerReadQuery(kind: .card, stack: name.rawValue, id: id, limit: 1, owner: owner)) {
                    let card = CardKey(owner: owner, stack: name, item: try ItemName(stored: id))
                    return page("card", scope: name.rawValue, id: id, life: cardIncarnations[card, default: 1], revision: cardContentRevisions[card, default: 1])
                }
            }
            return nil
        }
        for (name, row) in try root.field("pubs").entries() {
            if let owner = try? row.field("info").field("owner").ship(),
               let page = try match(row, owner: owner, name: StackName(stored: name)) { return page }
        }
        for (bare, decks) in try root.field("subs").entries() {
            guard let owner = Ship("~" + bare) else { continue }
            for (name, row) in try decks.entries() {
                if let page = try match(row, owner: owner, name: StackName(stored: name)) { return page }
            }
        }
        return nil
    }

    /// Like `AeroSession`, the subscribe call itself carries the first acknowledgement; the stream
    /// reports an acknowledgement only when the watch is rebound on a new channel.
    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription {
        subscriptions.append(path.wire)
        let (events, continuation) = AsyncThrowingStream<ChannelEvent, Error>.makeStream()
        switch path.wire {
        case "/seertile":
            try await arrive(.tileWatch)
            tile = continuation
            continuation.yield(.fact(id: 1, json: .object(["review": .int(Int64(queue.count))]), mark: "json"))
        case "/seer-primary":
            try await arrive(.primaryWatch)
            primary = continuation
        default:
            throw AeroError.subscribeRejected(path.wire)
        }
        let token = UUID()
        activeWatches[token] = path.wire
        let subscription = Subscription(events: events, token: token)
        if path.wire == "/seer-primary" {
            primaryWatch = subscription.id
            primaryLive = true
        }
        return subscription
    }

    /// A primary watch for a client driven without a store: its forms name it.
    func watchPrimary() async throws -> Subscription.ID {
        try await subscribe(app: Term("seer"), path: ShipPath("/seer-primary"), ship: nil).id
    }

    func unsubscribe(_ subscription: Subscription) async throws {
        if activeWatches[subscription.token] == "/seer-primary" { try await arrive(.primaryUnwatch) }
        activeWatches.removeValue(forKey: subscription.token)
        if subscription.id == primaryWatch { primaryLive = false }
    }

    /// The session replaced a reaped channel and rebound the primary watch; facts sent in between are lost.
    func rebindPrimary() {
        primaryLive = true
        primary?.yield(.watchAck(id: 3, result: .ok))
    }

    /// The session retired the channel carrying the primary watch; the replacement is not acknowledged yet.
    func interruptPrimary() {
        primaryLive = false
        primary?.yield(.interrupted(id: 2))
    }

    /// The session already knows the primary watch is interrupted, but its `.interrupted` event has not reached
    /// the store: the store still believes the watch is live.
    func interruptPrimaryUnheard() { primaryLive = false }

    /// The session rebound the primary watch before the store heard of the interruption: nothing is delivered.
    func restorePrimaryUnheard() { primaryLive = true }

    private func stackData(_ card: CardKey) -> SeerCursor? { stackData(card.stackKey) }

    private func stackData(_ key: StackKey) -> SeerCursor? {
        let root = SeerCursor(stacks)
        if key.owner.name == "~zod" { return try? root.field("pubs").field(key.name.rawValue) }
        return try? root.field("subs").field(key.owner.bare).field(key.name.rawValue)
    }

    private func itemData(_ card: CardKey) -> JSONValue? {
        try? stackData(card)?.field("items").field(card.item.rawValue).value
    }

    /// The desk's review page for the current head, with the card's current title, origin, box, prompt and answer.
    private func render() -> ShipResponse {
        stamps += 1
        clock += 1
        var card: SeerReviewDocument.Card?
        if let head = queue.first {
            if shownAt[head] == nil { shownAt[head] = clock }
            if let item = itemData(head) {
                let cursor = SeerCursor(item)
                func text(_ path: String...) -> String {
                    var field = cursor
                    for name in path { guard let next = try? field.field(name) else { return "" }; field = next }
                    return (try? field.string()) ?? ""
                }
                // `stack-title`, with ` · ~owner` for a followed stack (index.hoon:4749–4752, 6654–6659).
                let title = (try? stackData(head)?.field("info").field("title").string()) ?? head.stack.rawValue
                card = SeerReviewDocument.Card(owner: head.owner.name, stack: head.stack.rawValue, item: head.item.rawValue,
                                               title: text("content", "title"),
                                               origin: head.owner.name == "~zod" ? title : "\(title) · \(head.owner.name)",
                                               front: SeerBody.text(text("content", "front")),
                                               back: SeerBody.text(text("content", "back")), box: text("learn", "box"))
            }
        }
        let page = SeerReviewDocument.render(remaining: queue.count, card: card, our: "~zod", epoch: epoch, stacks: 1, followed: 1,
                                             headRevision: checksAnswers ? headRevision : nil)
        return ShipResponse(status: 200, contentType: "text/html", body: Data(page.utf8))
    }

    /// The ship's `now`: `clock` whole seconds after ~2026.11.23..21.00.00.
    private var now: Date { Date(timeIntervalSince1970: 1_795_467_600 + TimeInterval(clock)) }

    /// Deliver the later local `%new-item` pokes (A:2758–2777). Their results are not part of the answer receipt.
    func deliverCopies() throws {
        let our = try #require(Ship("~zod"))
        for (card, source) in copies {
            // The poke names the followed item's `name` (A:2868–2877).
            let name = try SeerCursor(source).field("name").string()
            let localKey = CardKey(owner: our, stack: card.stack, item: try ItemName(name))
            // `new-item` refuses an id our stack already has (A:2758–2762).
            guard itemData(localKey) == nil else { refusedCopies.append(localKey); continue }
            let content = try SeerCursor(source).field("content")
            let item = Self.newItem(name, title: try content.field("title").string(), front: try content.field("front").string(),
                                    back: try content.field("back").string(), by: our.name, at: now)
            let local = ["pubs", card.stack.rawValue]
            guard (try? SeerCursor(stacks).field("pubs").field(card.stack.rawValue)) != nil else {
                // No stack of ours by that name: `create-stack` from the followed stack's info, owned by us and
                // holding only the copy; `add-stack` neither adds a review item nor rereads the queue (A:699–710).
                guard let sub = stackData(card) else { continue }
                let info = try sub.field("info")
                let stack: JSONValue = .object([
                    "info": try seerReplacing(info.value, ["owner"], with: .string(our.name)),
                    "items": .object([name: item]), "review-items": .object([:]),
                    // The bunt: `?(%white %black)` defaults to its last member.
                    "contributors": .object(["mod": .string("black"), "who": .array([])]), "subscribers": .array([]),
                    "last-update": try info.field("last-modified").value,
                ])
                stacks = try seerReplacing(stacks, local, with: stack)
                emitPrimary(.object(["add-stack": .object([our.name: .object([card.stack.rawValue: stack])])]))
                continue
            }
            // `add-item`, then `add-review-item` (A:777–787, 801–810).
            stacks = try seerReplacing(stacks, local + ["items", name], with: item)
            emitPrimary(.object(["add-item": .object([our.name: .object([card.stack.rawValue: item])])]))
            emitStack(localKey)
            stacks = try seerReplacing(stacks, local + ["review-items", name], with: item)
            emitStack(localKey)
            if !sm2.contains(localKey) { sm2.append(localKey) }
            emitPrimary()
            emitTile(queue.count)
        }
        copies.removeAll()
    }

    /// `create-item` (`desk/lib/seer-effects.hoon:13–35`) as `item-to-json` serves it: `%new-item` rebuilds the item
    /// rather than cloning the publisher's. Both sides get our front matter in place of any they had, both dates are
    /// `now`, the snippet is the front's first body line, comments are empty and learn starts fresh.
    private static func newItem(_ name: String, title: String, front: String, back: String, by actor: String, at now: Date) -> JSONValue {
        let stamp = SeerDa.text(now)
        // `front-to-wain` lists the map in `tap:by` order, descending `mug` of each key.
        let matter = [("author", actor), ("last-modified", stamp), ("title", title), ("date-created", stamp)]
        let header = ([":-  :~"] + matter.map { "  [%\($0.0) \(cord($0.1))]" } + ["    =="]).joined(separator: "\n")
        // `add-front-matter`: the text from its first `;>`, else a body opened before all of it.
        func dressed(_ udon: String) -> String {
            let bytes = Array(udon.utf8)
            let marker = bytes.indices.first { bytes[$0] == UInt8(ascii: ";") && $0 + 1 < bytes.count && bytes[$0 + 1] == UInt8(ascii: ">") }
            return header + "\n" + (marker.map { String(decoding: bytes[$0...], as: UTF8.self) } ?? ";>\n" + udon)
        }
        let face = dressed(front)
        // `form-snippet`: the first line of the front's body.
        let snippet = String(decoding: SeerBody.text(face).utf8.prefix { $0 != UInt8(ascii: "\n") }, as: UTF8.self)
        return .object([
            "name": .string(name),
            "content": .object([
                "note-id": .string(name), "author": .string(actor), "title": .string(title),
                "date-created": .int(Int64(now.timeIntervalSince1970 * 1_000)), "snippet": .string(snippet),
                "front": .string(face), "back": .string(dressed(back)), "num-comments": .int(0), "comments": .array([]),
                "read": .bool(true), "pending": .bool(false),
            ]),
            "learn": .object(["ease": .string(".2.5"), "interval": .string("~s0"), "box": .string("0")]),
            "last-review": .null,
        ])
    }

    /// A cord as `<…>` prints it (`dash`): quoted, with `'` and `\` escaped and control bytes as `\` and two hex digits.
    private static func cord(_ text: String) -> String {
        var bytes = [UInt8(ascii: "'")]
        for byte in text.utf8 {
            if byte == UInt8(ascii: "'") || byte == UInt8(ascii: "\\") {
                bytes += [UInt8(ascii: "\\"), byte]
            } else if byte >= 0x20 {
                bytes.append(byte)
            } else {
                bytes += [UInt8(ascii: "\\")] + Array(String(format: "%02x", byte).utf8)
            }
        }
        bytes.append(UInt8(ascii: "'"))
        return String(decoding: bytes, as: UTF8.self)
    }

    private func emitStack(_ card: CardKey) {
        let stack = stackData(card)!.value
        emitPrimary(.object(["update-stack": .object([card.owner.name: .object([card.stack.rawValue: stack])])]))
    }

    /// `update-learn` (desk `47720e2`, `app/seer.hoon:812–843`; `31c3f8f`, `:815–846`): the graded row is written back
    /// under the name the row holds, not the key it is filed under (`edit-item`, `47720e2` `:789–798`), and the review
    /// slot under that name is cleared. So grading a row that holds another card's name writes over that card.
    private func localGrade(_ card: CardKey, _ grade: SeerGrade, source: JSONValue) throws {
        let path = ["pubs", card.stack.rawValue]
        let name = try SeerCursor(source).field("name").string()
        if let slot = try stackData(card)?.field("review-items").optional(name) {
            let occupant = try seerCard(slot.field("content").field("author").string(), card.stack.rawValue, slot.field("name").string())
            stacks = try seerReplacing(stacks, path + ["review-items", name], with: nil)
            if !Self.isQueueable(occupant, in: stacks, maps: ["review-items"]) { sm2.removeAll { $0 == occupant } }
        }
        emitStack(card)
        emitPrimary()
        emitTile(queue.count)
        let learn = try SeerCursor(source).field("learn")
        let next = SeerGradeFixture.learn(after: grade.rawValue, box: try learn.field("box").string(),
                                          ease: try learn.field("ease").string(), interval: try learn.field("interval").string())
        var updated = try seerReplacing(source, ["learn"], with: .object(next.mapValues(JSONValue.string)))
        updated = try seerReplacing(updated, ["last-review"], with: .int(Int64(clock)))
        stacks = try seerReplacing(stacks, path + ["items", name], with: updated)
        emitStack(card)
    }

    private func apply(_ action: String, form: [String: String]) {
        guard let operation = form["operation-id"], !operation.isEmpty, operation.utf8.count <= 128,
              let sent = form["idempotency-epoch"], sent == epoch else { return }
        let key = sent + "|" + operation
        guard receipts[key] == nil, receiptCount < 4_096 || action == "retire-operation-epoch" else { return }
        var status = "ok"
        var reason = "ok"
        var effect = "committed"
        if let refusal = refusals[action] {
            status = refusal.status
            reason = refusal.reason
            effect = "none"
        } else if action == "retire-operation-epoch" {
            guard let year = Int(epoch.dropFirst().prefix(while: \.isNumber)) else { Issue.record("Invalid epoch"); return }
            retire(to: "~\(year + 1).1.1")
            effect = "none"
        } else if action == "answer" || action == "conditional-answer", let owner = form["owner"].flatMap(Ship.init),
                  let stack = try? StackName(form["stack"] ?? ""), let item = try? ItemName(form["item"] ?? ""),
                  let grade = form["answer"].flatMap(SeerGrade.init(rawValue:)) {
            let card = CardKey(owner: owner, stack: stack, item: item)
            if action == "answer", form["head-revision"] != nil {
                Issue.record("A form citing head-revision went to the plain answer route, which grades it whatever its card is now")
            }
            // The conditional route reads a missing field as an empty one, which matches no revision.
            if action == "conditional-answer", let refused = refusal(of: card, citing: form["head-revision"] ?? "") {
                // The first statement of `%answered-item` (desk 9aa0d9d, `app/seer.hoon:2889–2893`): nothing is
                // logged, no shown time is consumed, no learning changes and no copy is sent.
                status = "conflict"
                reason = refused
                effect = "none"
            } else if let source = itemData(card) {
                clock += 1
                revlog.append(ReviewEntry(card: card, servedHead: queue.first, grade: grade,
                                          shownAt: shownAt.removeValue(forKey: card) ?? clock, answeredAt: clock))
                if owner.name == "~zod" {
                    predicted?.removeAll { $0 == card }
                    do { try localGrade(card, grade, source: source) }
                    catch { Issue.record("Invalid grade fixture: \(error)"); return }
                } else {
                    // Only the owner branch updates learn, and the queue derives from it; a followed
                    // answer is logged and pokes a separate local copy (A:2851–2892, 5602–5608).
                    copies.append((card, source))
                    effect = "none"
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
            "work_ref": .null, "attempt": .null,
            "plan_digest": action == "apply-change" && reason != "action-trapped" && reason != "affected-limit"
                ? form["digest"].map(JSONValue.string) ?? .null : .null,
            "revision": .int(Int64(receipts.count + 1)),
            "observed_at": .string(epoch), "before_count": .int(0), "after_count": .int(0), "retry_authorized": .bool(false),
        ])
    }

    /// `+answer-refusal` and its last check, `+misaddressed-grade` (desk 44815e8, `app/seer.hoon:1762–1776`,
    /// `lib/seer.hoon:442–466`): why a conditional answer citing `cited` may not grade `card`, in the desk's order. A
    /// grade writes the row under the name the row holds, so a head whose row is missing or names another card is
    /// refused. Grading one of our cards also clears the review slot under its name, which the queue reads as
    /// `[author stack name]` (`+sm2-reviews`), so one whose slot holds another card is refused too.
    private func refusal(of card: CardKey, citing cited: String) -> String? {
        if queue.first != card { return "review-head-moved" }
        if cited != revision(of: card) { return "review-card-changed" }
        if itemData(card).flatMap({ try? SeerCursor($0).field("name").string() }) != card.item.rawValue { return "review-card-misfiled" }
        if card.owner.name == "~zod", let slot = try? stackData(card)?.field("review-items").field(card.item.rawValue),
           (try? slot.field("content").field("author").string()) != card.owner.name
            || (try? slot.field("name").string()) != card.item.rawValue {
            return "review-slot-taken"
        }
        return nil
    }

    /// A conditional answer gets a 409 whenever its operation's receipt is a conflict: the first delivery and every
    /// replay alike (desk 9aa0d9d, `app/seer.hoon:1657–1661`).
    private func refusedConditionally(_ action: String, _ form: [String: String]) -> Bool {
        guard action == "conditional-answer", let operation = form["operation-id"], let sent = form["idempotency-epoch"],
              case let .object(receipt)? = receipts[sent + "|" + operation] else { return false }
        return receipt["status"] == .string("conflict")
    }

    // Model the edits exercised by the store tests. An unimplemented route never creates a success receipt.
    private func applyLibrary(_ action: String, form: [String: String]) throws -> (String, String, String)? {
        switch action {
        case "begin-capture":
            guard let title = form["title"], !title.isEmpty, let goal = form["goal"], !goal.isEmpty else { return nil }
            inboxDrafts[try Self.formID("capture", form)] = title
            return ("ok", "ok", "none")
        case "apply-change":
            guard let plan = inboxQueueChange, form["change-id"] == plan.id else { return nil }
            guard form["digest"] == plan.digest else { return ("conflict", "plan-digest-mismatch", "none") }
            // A queue-card plan puts the stored row in the slot under the requested key, not its embedded name.
            let card = plan.card, parent = ["pubs", card.stack.rawValue], id = card.item.rawValue
            guard let row = itemData(card) else { return ("conflict", "missing-card", "none") }
            let slots = try SeerCursor(stacks).field("pubs").field(card.stack.rawValue).field("review-items")
            if let old = try? slots.field(id) {
                let previous = try seerCard(old.field("content").field("author").string(), card.stack.rawValue, old.field("name").string())
                sm2.removeAll { $0 == previous }
            }
            let queued = try seerCard(SeerCursor(row).field("content").field("author").string(), card.stack.rawValue, SeerCursor(row).field("name").string())
            stacks = try seerReplacing(stacks, parent + ["review-items", id], with: row)
            sm2.removeAll { $0 == queued }
            sm2.insert(queued, at: 0)
            inboxQueueChange = nil
            emitStack(card)
            emitPrimary()
            return ("ok", "ok", (try? slots.field(id)) == nil ? "committed" : "none")
        case "add-context-source":
            guard let kind = form["kind"], ["note", "file"].contains(kind), let text = form["content"], !text.isEmpty,
                  let name = form["stack"], let owner = form["owner"].flatMap(Ship.init),
                  let stack = try stackData(StackKey(owner: owner, name: StackName(name))),
                  let rows = try? stack.field("items").object(), form["card", default: ""].isEmpty || rows[form["card", default: ""]] != nil else {
                return ("blocked", "action-not-applicable", "none")
            }
            savedTexts[try Self.formID("ctx", form)] = text
            return ("ok", "ok", "none")
        case "ask-card":
            guard let owner = form["owner"].flatMap(Ship.init), let stack = try? StackName(form["stack"] ?? ""),
                  let item = try? ItemName(form["item"] ?? ""), let mode = form["mode"], let prompt = form["question"],
                  !prompt.isEmpty else { return ("blocked", "action-not-applicable", "none") }
            let card = CardKey(owner: owner, stack: stack, item: item)
            guard let row = itemData(card), let front = try? SeerCursor(row).field("content").field("front").string() else {
                return ("blocked", "subject-not-found", "none")
            }
            questions[try Self.formID("q", form)] = (card, mode, front, "working")
            return ("ok", "ok", "none")
        case "collect-retained":
            // This fixture has no retained source text to collect.
            return ("ok", "no-change", "none")
        case "raise-item":
            // `add-review-item` (desk `31c3f8f`, `app/seer.hoon:804–813,2882–2887`): the row filed under `item` takes the
            // review slot under the row's own name, which the queue reads as the row's `[author stack name]`, whatever
            // that slot held. The desk keeps no queue position. SM-2 lists a stack's slots in map order (`+sm2-reviews`),
            // in which `reviewed` comes before `new-card` (`mug` 1767699075 > 1729285730), so a newly queued key leads
            // here. Predictions stay fresh, and rank as they did.
            guard let name = form["stack"], let id = form["item"] else { return nil }
            guard let row = try? SeerCursor(stacks).field("pubs").field(name).field("items").field(id) else {
                return ("invalid", "action-trapped", "none")
            }
            let key = try seerCard(try row.field("content").field("author").string(), name, try row.field("name").string())
            let slots = try SeerCursor(stacks).field("pubs").field(name).field("review-items")
            let previous = try? slots.field(key.item.rawValue)
            if let previous, let occupant = try? seerCard(previous.field("content").field("author").string(), name,
                                                         previous.field("name").string()), occupant != key {
                sm2.removeAll { $0 == occupant }
                predicted?.removeAll { $0 == occupant }
            }
            stacks = try seerReplacing(stacks, ["pubs", name, "review-items", key.item.rawValue], with: row.value)
            if !sm2.contains(key) { sm2.insert(key, at: 0) }
            emitStack(try seerCard("~zod", name, id))
            emitPrimary()
            emitTile(queue.count)
            return ("ok", "ok", previous?.value == row.value ? "none" : "committed")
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
            sm2.removeAll { $0.stack.rawValue == name }
            predicted?.removeAll { $0.stack.rawValue == name }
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
            sm2.removeAll { $0.stack == card.stack && $0.item == card.item }
            // A card's answers leave the replay that predictions are made from once it is deleted (`+live-revlog`, desk
            // `31c3f8f`, `app/seer.hoon:5632–5664`), so predictions made with them are stale (`+live-predictions`) and the
            // desk serves SM-2's order again, whichever stack the card was in.
            if revlog.contains(where: { $0.card == card }) { predicted = nil }
            predicted?.removeAll { $0.stack == card.stack && $0.item == card.item }
            emitPrimary(.object(["delete-item": .object(["who": .string("~zod"), "stack": .string(name), "item": .string(id)])]))
            emitStack(card)
            return ("ok", "ok", existed ? "committed" : "none")
        case "new-item":
            // The older desk's `%new-item` (desk `47720e2`, `app/seer.hoon:2758–2777`): it refuses an ID among the stack's
            // rows, then `add-item` files the new card under that ID and `add-review-item` takes the review slot under it,
            // whatever card that slot held (`777–787,801–810`). Without a stack of that name it does nothing. A newly
            // queued key goes last here.
            guard let name = form["stack"], let id = form["name"], let title = form["title"], let front = form["front"],
                  let back = form["back"] else { return nil }
            guard (try? SeerCursor(stacks).field("pubs").field(name)) != nil else { return ("ok", "ok", "none") }
            let key = try seerCard("~zod", name, id)
            guard itemData(key) == nil else { return ("conflict", "card-id-in-use", "none") }
            let item = Self.newItem(id, title: title, front: front, back: back, by: "~zod", at: now)
            if let previous = try? SeerCursor(stacks).field("pubs").field(name).field("review-items").field(id),
               let occupant = try? seerCard(previous.field("content").field("author").string(), name, previous.field("name").string()),
               occupant != key {
                sm2.removeAll { $0 == occupant }
                predicted?.removeAll { $0 == occupant }
            }
            stacks = try seerReplacing(stacks, ["pubs", name, "items", id], with: item)
            emitPrimary(.object(["add-item": .object(["~zod": .object([name: item])])]))
            emitStack(key)
            stacks = try seerReplacing(stacks, ["pubs", name, "review-items", id], with: item)
            emitStack(key)
            if !sm2.contains(key) { sm2.append(key) }
            emitPrimary()
            emitTile(queue.count)
            return ("ok", "ok", "committed")
        case "review-stack":
            // `+review-stack` (desk `31c3f8f`, `app/seer.hoon:759–767`): the stack's review slots become its rows, each
            // under its own key, so a slot with no row under its key is dropped. The receipt tracks each row and whether it
            // has a slot (`lib/seer.hoon:655–674`), so a dropped slot alone changes nothing it reports.
            guard let name = form["stack"] else { return nil }
            guard let stack = try? SeerCursor(stacks).field("pubs").field(name) else { return ("invalid", "action-trapped", "none") }
            let rows = try stack.field("items").object()
            let slots = try stack.field("review-items").object()
            func card(_ value: JSONValue) throws -> CardKey {
                let row = SeerCursor(value)
                return try seerCard(try row.field("content").field("author").string(), name, try row.field("name").string())
            }
            let kept = try rows.sorted(by: { $0.key < $1.key }).map { try card($0.value) }
            for value in slots.values {
                let occupant = try card(value)
                guard !kept.contains(occupant) else { continue }
                sm2.removeAll { $0 == occupant }
                predicted?.removeAll { $0 == occupant }
            }
            for key in kept where !sm2.contains(key) { sm2.append(key) }
            stacks = try seerReplacing(stacks, ["pubs", name, "review-items"], with: .object(rows))
            emitPrimary(.object(["update-stack": .object(["~zod": .object([name: try SeerCursor(stacks).field("pubs").field(name).value])])]))
            emitPrimary()
            emitTile(queue.count)
            return ("ok", "ok", rows.keys.contains { slots[$0] == nil } ? "committed" : "none")
        case "copy-stack":
            // `%copy-stack` as the web form sends it, keeping what was learned (desk `31c3f8f`, `app/seer.hoon:1589–1596,
            // 2888–2901`): the followed stack is re-owned, its rows ours and its review slots still the publisher's
            // (`+update-owner`, `:855–868`), and put under its name among our stacks, over any stack there (`:702–712,
            // 749–756`). The slots it brings are due as the publisher's cards.
            guard let owner = form["owner"].flatMap(Ship.init), let name = form["stack"] else { return nil }
            guard let source = try? SeerCursor(stacks).field("subs").field(owner.bare).field(name) else {
                return ("invalid", "action-trapped", "none")
            }
            var copy = try seerReplacing(source.value, ["info", "owner"], with: .string("~zod"))
            for id in try source.field("items").object().keys {
                copy = try seerReplacing(copy, ["items", id, "content", "author"], with: .string("~zod"))
            }
            let replaced = (try? SeerCursor(stacks).field("pubs").field(name)) != nil
            stacks = try seerReplacing(stacks, ["pubs", name], with: copy)
            for slot in try source.field("review-items").object().values {
                let row = SeerCursor(slot)
                let key = try seerCard(try row.field("content").field("author").string(), name, try row.field("name").string())
                if !sm2.contains(key) { sm2.append(key) }
            }
            emitPrimary(.object([replaced ? "update-stack" : "add-stack": .object(["~zod": .object([name: copy])])]))
            return ("ok", "ok", "committed")
        case "import":
            return ("ok", "ok", "none")
        case "rwkv-predictions":
            // `%rwkv-predictions` (desk `31c3f8f`, `app/seer.hoon:2977–2985`): a batch made from another replay input is
            // stale; an accepted one is served while fresh (`+all-reviews`), here as the ranking the test set.
            guard form["head"] == String(rwkvHead) else { return ("conflict", "stale-predictions", "none") }
            if let ranking = batchRanking, Self.check(ranking, in: stacks, maps: ["items"], "A prediction cannot rank") {
                predicted = ranking
            }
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
        if case let .object(fields)? = receipts[asked + "|" + operation],
           asked == epoch || fields["action"] == .string("retire-operation-epoch") { return .object(fields) }
        guard asked == epoch else { return miss("replay-expired", "operation-epoch-expired", "unknown") }
        if receiptCount >= 4_096 { return miss("budget-exhausted", "receipt-limit", "none") }
        return miss("outcome-unknown", "receipt-not-found", "unknown")
    }

    private static func semantic(_ route: String) -> String {
        switch route {
        case "answer", "conditional-answer": "answered-item"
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
