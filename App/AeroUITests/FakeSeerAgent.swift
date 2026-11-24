import Foundation

/// The %seer agent behind `FakeSeerShip`: its JSON reads, the browser's form routes applied once per `[epoch operation]`, the receipts it keeps, and the review page render that stamps when the head card was shown.
final class FakeSeerAgent: @unchecked Sendable {
    struct Post: Equatable, Sendable {
        let route: String
        let fields: [String: String]
    }

    struct Grade: Sendable {
        let key: String
        let answer: String
        let shownAt: UInt64
        let answeredAt: UInt64
    }

    struct Reply {
        let status: Int
        let contentType: String
        let body: String
        var tile: Int?
        var primary: [String] = []
    }

    private let lock = NSLock()
    private var root: [String: Any]
    private var queue: [[String: String]]
    private var receipts: [String: [String: Any]] = [:]
    private var shown: [String: UInt64] = [:]
    private var grades: [Grade] = []
    private var copies: [(stack: String, item: String, source: [String: Any])] = []
    private var requestedImports: [String: Set<String>] = [:]
    private var queueAfterFailure: [[String: String]]?
    private var lookupIDs: [String] = []
    private var mismatchedReceipt = false
    private var skipNextCommand = false
    private var changeHeadOnMiss = false
    private var retireAfterCommand = false
    private var fillBudgetOnCommand = false
    private var occupiedReceiptSlots = 0
    private var retirements = 0
    private let our: String
    private var posts: [Post] = []
    private var refusals: [String: (status: String, reason: String)] = [:]
    private var currentEpoch = "~2026.11.23..21.00.00"
    var epoch: String { locked { currentEpoch } }

    init(stacksJSON: String, our: String) {
        self.our = our
        let parsed = (try? JSONSerialization.jsonObject(with: Data(stacksJSON.utf8))) as? [String: Any] ?? [:]
        root = parsed
        queue = (parsed["review"] as? [[String: String]]) ?? []
    }

    var formPosts: [Post] { locked { posts } }
    var queueCount: Int { locked { queue.count } }
    var revlog: [Grade] { locked { grades } }
    func shownAt(_ key: String) -> UInt64? { locked { shown[key] } }
    var lookupOperations: [String] { locked { lookupIDs } }
    func returnAfterFailedPoll(owner: String, stack: String, item: String) {
        locked { queueAfterFailure = [["who": owner, "stack": stack, "item": item]] }
    }
    func mismatchReceipt(_ enabled: Bool) { locked { mismatchedReceipt = enabled } }

    func returnFormWithoutReceipt() { locked { skipNextCommand = true } }

    func missNextCommandChangingHead() { locked { changeHeadOnMiss = true } }
    func expireNextCommand() { locked { retireAfterCommand = true } }
    func exhaustNextCommand() { locked { fillBudgetOnCommand = true } }

    func deleteStack(named name: String) -> [String] {
        locked {
            var pubs = root["pubs"] as! [String: [String: Any]]
            reconcileQueue(name, before: pubs.removeValue(forKey: name), after: nil)
            root["pubs"] = pubs
            return [json(["delete-stack": ["who": our, "stack": name]]).body, reviewFact()]
        }
    }

    /// Install a concurrent writer's destination without advancing the UI's last snapshot.
    func createLocalDestination(_ deck: FakeSeerDeck) {
        locked {
            var pubs = root["pubs"] as! [String: [String: Any]]
            precondition(deck.owner == our && pubs[deck.name] == nil && deck.queuedIDs.isEmpty)
            pubs[deck.name] = deck.encoded()
            root["pubs"] = pubs
        }
    }

    /// The import POST only sends a watch. This separate peer fact supplies the publication.
    func receivePublication(_ deck: FakeSeerDeck) -> String? {
        locked {
            guard requestedImports[deck.owner]?.remove(deck.name) != nil else { return nil }
            var subs = root["subs"] as? [String: [String: [String: Any]]] ?? [:]
            let peer = String(deck.owner.dropFirst())
            guard subs[peer]?[deck.name] == nil else { return nil }
            let stack = deck.encoded()
            subs[peer, default: [:]][deck.name] = stack
            root["subs"] = subs
            return json(["add-stack": [deck.owner: [deck.name: stack]]]).body
        }
    }

    /// The later %new-item poke is separate from the answer receipt.
    func deliverCopy() -> [String]? {
        locked {
            guard let copy = copies.first, var pubs = root["pubs"] as? [String: [String: Any]],
                  var stack = pubs[copy.stack], var items = stack["items"] as? [String: Any],
                  items[copy.item] == nil, var content = copy.source["content"] as? [String: Any] else { return nil }
            copies.removeFirst()
            content["author"] = our
            content["date-created"] = Int64(Date().timeIntervalSince1970 * 1000)
            let item: [String: Any] = ["name": copy.item, "content": content, "last-review": NSNull(),
                                       "learn": ["ease": ".2.5", "interval": "~s0", "box": "0"]]
            items[copy.item] = item
            stack["items"] = items
            let added = stackFact(owner: our, name: copy.stack, stack: stack)
            var due = stack["review-items"] as? [String: Any] ?? [:]
            due[copy.item] = item
            stack["review-items"] = due
            pubs[copy.stack] = stack
            root["pubs"] = pubs
            queue.append(["who": our, "stack": copy.stack, "item": copy.item])
            return [
                json(["add-item": [our: [copy.stack: item]]]).body, added,
                stackFact(owner: our, name: copy.stack, stack: stack), reviewFact()
            ]
        }
    }

    private func reviewFact() -> String { json(["update-review": Array(queue.reversed())]).body }

    private func stackFact(owner: String, name: String, stack: [String: Any]) -> String {
        json(["update-stack": [owner: [name: stack]]]).body
    }

    func refuse(_ route: String, status: String, reason: String) {
        locked { refusals[route] = (status, reason) }
    }

    func allow(_ route: String) {
        locked { refusals[route] = nil }
    }

    /// Answers a %seer route, or nil when the path is not one.
    func handle(method: String, target: String, body: Data) -> Reply? {
        let parts = target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let path = String(parts[0])
        let query = parts.count > 1 ? Self.form(String(parts[1])) : [:]
        return locked {
            switch (method, path) {
            case ("GET", "/seer/stacks.json"):
                var library = root
                library["review"] = queue
                if library["subs"] == nil { library["subs"] = [String: Any]() }
                return json(library)
            case ("GET", "/seer/update-review.json"):
                if let next = queueAfterFailure {
                    queueAfterFailure = nil
                    queue = next
                    return Reply(status: 500, contentType: "text/plain", body: "Queue unavailable")
                }
                return json(queue)
            case ("GET", "/apps/seer/review"):
                return render()
            case ("GET", "/~/scry/seer/agent-context.json"):
                return json(["schema_version": 3, "status": "ok", "idempotency_epoch": currentEpoch, "work": [Any]()])
            case ("GET", "/apps/seer/operation-result"):
                lookupIDs.append(query["operation-id"] ?? "")
                var receipt = lookup(query)
                if mismatchedReceipt { receipt["operation_id"] = "another-operation" }
                return json(receipt)
            case ("POST", _) where path.hasPrefix("/apps/seer/actions/"):
                return apply(String(path.dropFirst("/apps/seer/actions/".count)), fields: Self.form(String(decoding: body, as: UTF8.self)))
            default:
                return nil
            }
        }
    }

    private func deck(owner: String, name: String) -> [String: Any]? {
        let stacks: [String: [String: Any]]?
        if owner == our {
            stacks = root["pubs"] as? [String: [String: Any]]
        } else {
            let subs = root["subs"] as? [String: [String: [String: Any]]]
            stacks = subs?[String(owner.dropFirst())]
        }
        return stacks?[name]
    }

    private func item(owner: String, stack: String, name: String) -> [String: Any]? {
        (deck(owner: owner, name: stack)?["items"] as? [String: [String: Any]])?[name]
    }

    private func render() -> Reply {
        var card: SeerReviewDocument.Card?
        if let head = queue.first, let owner = head["who"], let stack = head["stack"], let name = head["item"] {
            let key = "\(owner)|\(stack)|\(name)"
            if shown[key] == nil { shown[key] = DispatchTime.now().uptimeNanoseconds }
            if let deck = deck(owner: owner, name: stack), let items = deck["items"] as? [String: [String: Any]],
               let item = items[name], let content = item["content"] as? [String: Any],
               let title = content["title"] as? String, let front = content["front"] as? String, let back = content["back"] as? String,
               let box = (item["learn"] as? [String: Any])?["box"] as? String {
                let stackTitle = (deck["info"] as? [String: Any])?["title"] as? String ?? stack
                card = .init(owner: owner, stack: stack, item: name, title: title,
                             origin: owner == our ? stackTitle : "\(stackTitle) · \(owner)", front: front, back: back, box: box)
            }
        }
        let stacks = (root["pubs"] as? [String: Any])?.count ?? 0
        let followed = (root["subs"] as? [String: [String: Any]])?.values.reduce(0) { $0 + $1.count } ?? 0
        return Reply(status: 200, contentType: "text/html", body: SeerReviewDocument.render(
            remaining: queue.count, card: card, our: our, epoch: currentEpoch, stacks: stacks, followed: followed
        ))
    }

    private func apply(_ route: String, fields: [String: String]) -> Reply {
        posts.append(Post(route: route, fields: fields))
        guard ["answer", "new-stack", "new-item", "delete-stack", "delete-item", "raise-item",
               "review-stack", "import", "copy-stack"].contains(route) else {
            return Reply(status: 404, contentType: "text/plain", body: "Unknown action")
        }
        if skipNextCommand {
            skipNextCommand = false
            return Reply(status: 200, contentType: "text/html", body: "<p>No operation was applied.</p>")
        }
        func landingPage() -> Reply {
            if route == "answer" || route == "review-stack" { return render() }
            return Reply(status: 200, contentType: "text/html", body: "<!doctype html><title>Seer</title>")
        }
        guard let operation = fields["operation-id"], !operation.isEmpty, fields["idempotency-epoch"] == currentEpoch else { return landingPage() }
        let key = currentEpoch + "|" + operation
        guard receipts[key] == nil else { return landingPage() }
        if fillBudgetOnCommand {
            fillBudgetOnCommand = false
            occupiedReceiptSlots = 4_096 - receipts.count
        }
        guard receipts.count + occupiedReceiptSlots < 4_096 else { return landingPage() }
        if changeHeadOnMiss {
            changeHeadOnMiss = false
            if !queue.isEmpty { queue.removeFirst() }
            var reply = landingPage()
            reply.primary = [reviewFact()]
            reply.tile = queue.count
            return reply
        }
        var status = "ok"
        var reason = "ok"
        var effect = "committed"
        var primary: [String] = []
        var sendsTile = false
        if let refusal = refusals[route] {
            status = refusal.status
            reason = refusal.reason
            effect = "none"
        } else if route == "answer", let owner = fields["owner"], let stack = fields["stack"], let name = fields["item"],
                  let answer = fields["answer"], ["again", "hard", "good", "easy"].contains(answer),
                  let source = item(owner: owner, stack: stack, name: name) {
            sendsTile = true
            let card = "\(owner)|\(stack)|\(name)"
            let now = DispatchTime.now().uptimeNanoseconds
            grades.append(Grade(key: card, answer: answer, shownAt: shown.removeValue(forKey: card) ?? now, answeredAt: now))
            let key = ["who": owner, "stack": stack, "item": name]
            // A remote grade cannot change the remote-authored snapshot inside an owned copy.
            if owner == our || !queueKeys(stack, in: deck(owner: our, name: stack)).contains(key) {
                queue.removeAll { $0 == key }
            }
            if owner == our {
                var pubs = root["pubs"] as! [String: [String: Any]]
                var deck = pubs[stack]!
                var due = deck["review-items"] as! [String: Any]
                due.removeValue(forKey: name)
                deck["review-items"] = due
                primary = [stackFact(owner: owner, name: stack, stack: deck), reviewFact()]
                var updated = source
                let learn = source["learn"] as! [String: String]
                updated["learn"] = SeerGradeFixture.learn(after: answer, box: learn["box"]!, ease: learn["ease"]!, interval: learn["interval"]!)
                updated["last-review"] = Int64(Date().timeIntervalSince1970 * 1_000)
                var items = deck["items"] as! [String: Any]
                items[name] = updated
                deck["items"] = items
                pubs[stack] = deck
                root["pubs"] = pubs
                primary.append(stackFact(owner: owner, name: stack, stack: deck))
            } else {
                copies.append((stack, name, source))
                effect = "none"
                primary = [reviewFact()]
            }
        } else {
            let mutation = applyLibrary(route, fields)
            status = mutation.status
            reason = mutation.reason
            effect = mutation.effect
            primary = mutation.facts
            sendsTile = mutation.updatesReview
        }
        receipts[key] = [
            "schema_version": 3, "idempotency_epoch": currentEpoch, "operation_id": operation, "payload_digest": "0x1",
            "submission": "0x2", "action": route == "answer" ? "answered-item" : route, "status": status, "reason": reason,
            "effect": effect, "authority": "operator", "revision": receipts.count + 1, "observed_at": currentEpoch,
        ]
        if retireAfterCommand {
            retireAfterCommand = false
            retirements += 1
            currentEpoch = "~\(2026 + retirements).11.23..21.00.00"
            receipts.removeAll()
            occupiedReceiptSlots = 0
        }
        var reply = landingPage()
        reply.primary = primary
        if sendsTile { reply.tile = queue.count }
        return reply
    }

    private struct LibraryMutation {
        var status = "ok"
        var reason = "ok"
        var effect = "committed"
        var facts: [String] = []
        var updatesReview = false

        static func refused(_ reason: String, status: String = "invalid") -> Self {
            Self(status: status, reason: reason, effect: "none")
        }
    }

    private func queueKeys(_ name: String, in stack: [String: Any]?) -> [[String: String]] {
        guard let snapshots = stack?["review-items"] as? [String: [String: Any]] else { return [] }
        // sm2-reviews reads authors from review-items, not from items or the stack header.
        return snapshots.keys.sorted().map { id in
            let author = (snapshots[id]!["content"] as! [String: Any])["author"] as! String
            return ["who": author, "stack": name, "item": id]
        }
    }

    private func reconcileQueue(_ name: String, before: [String: Any]?, after: [String: Any]?) {
        let prior = queueKeys(name, in: before)
        let next = queueKeys(name, in: after)
        queue.removeAll { prior.contains($0) && !next.contains($0) }
        for key in next where !queue.contains(key) { queue.append(key) }
    }

    private func applyLibrary(_ route: String, _ fields: [String: String]) -> LibraryMutation {
        var pubs = root["pubs"] as? [String: [String: Any]] ?? [:]
        defer { root["pubs"] = pubs }
        if route == "new-stack", let name = fields["name"], let title = fields["title"] {
            guard pubs[name] == nil else { return .refused("stack-id-in-use", status: "conflict") }
            let stack = FakeSeerDeck(owner: our, name: name, title: title, cards: []).encoded()
            pubs[name] = stack
            return LibraryMutation(facts: [json(["add-stack": [our: [name: stack]]]).body])
        }
        guard let name = fields["stack"] else { return .refused("invalid-command") }
        if route == "import", let owner = fields["ship"] {
            requestedImports[owner, default: []].insert(name)
            return LibraryMutation(effect: "none")
        }
        if route == "copy-stack", let owner = fields["owner"] {
            guard var copy = deck(owner: owner, name: name), owner != our,
                  var info = copy["info"] as? [String: Any],
                  var items = copy["items"] as? [String: [String: Any]] else { return .refused("action-trapped") }
            info["owner"] = our
            for (id, item) in items {
                var content = item["content"] as! [String: Any]
                content["author"] = our
                items[id]?["content"] = content
            }
            copy["info"] = info
            copy["items"] = items
            // update-owner replaces an existing destination before add-stack reads it.
            let previous = pubs.updateValue(copy, forKey: name)
            reconcileQueue(name, before: previous, after: copy)
            let update = stackFact(owner: our, name: name, stack: copy)
            return LibraryMutation(facts: previous != nil ? [update, update] : [json(["add-stack": [our: [name: copy]]]).body])
        }
        guard var stack = pubs[name] else { return .refused("action-trapped") }
        if route == "delete-stack" {
            pubs[name] = nil
            reconcileQueue(name, before: stack, after: nil)
            return LibraryMutation(facts: [json(["delete-stack": ["who": our, "stack": name]]).body, reviewFact()], updatesReview: true)
        }
        var items = stack["items"] as! [String: [String: Any]]
        var due = stack["review-items"] as! [String: [String: Any]]
        var facts: [String] = []
        var changed = true
        switch route {
        case "new-item":
            guard let id = fields["name"], let title = fields["title"], let front = fields["front"], let back = fields["back"]
            else { return .refused("invalid-command") }
            guard items[id] == nil else { return .refused("card-id-in-use", status: "conflict") }
            let item = FakeSeerCard(id: id, title: title, front: front, back: back).encoded(owner: our)
            items[id] = item
            stack["items"] = items
            facts = [json(["add-item": [our: [name: item]]]).body, stackFact(owner: our, name: name, stack: stack)]
            due[id] = item
        case "raise-item":
            guard let id = fields["item"], let item = items[id] else { return .refused("action-trapped") }
            changed = due[id] == nil
            due[id] = item
        case "review-stack":
            changed = Set(due.keys) != Set(items.keys)
            due = items
        case "delete-item":
            guard let id = fields["item"] else { return .refused("invalid-command") }
            items[id] = nil
            due[id] = nil
            stack["items"] = items
            stack["review-items"] = due
            reconcileQueue(name, before: pubs.updateValue(stack, forKey: name), after: stack)
            // No update-review or tile accompanies delete-item.
            return LibraryMutation(facts: [json(["delete-item": ["who": our, "stack": name, "item": id]]).body,
                                            stackFact(owner: our, name: name, stack: stack)])
        default:
            return .refused("invalid-command")
        }
        stack["review-items"] = due
        reconcileQueue(name, before: pubs.updateValue(stack, forKey: name), after: stack)
        facts += [stackFact(owner: our, name: name, stack: stack), reviewFact()]
        return LibraryMutation(effect: changed ? "committed" : "none", facts: facts, updatesReview: true)
    }

    private func lookup(_ query: [String: String]) -> [String: Any] {
        let asked = query["idempotency-epoch"] ?? ""
        let operation = query["operation-id"] ?? ""
        if asked == currentEpoch, let receipt = receipts[asked + "|" + operation] { return receipt }
        let (status, reason, effect): (String, String, String)
        if asked != currentEpoch {
            (status, reason, effect) = ("replay-expired", "operation-epoch-expired", "unknown")
        } else if receipts.count + occupiedReceiptSlots >= 4_096 {
            (status, reason, effect) = ("budget-exhausted", "receipt-limit", "none")
        } else {
            (status, reason, effect) = ("outcome-unknown", "receipt-not-found", "unknown")
        }
        return [
            "idempotency_epoch": asked, "operation_id": operation, "action": "unknown", "status": status,
            "reason": reason, "effect": effect, "authority": "operator", "revision": 0,
        ]
    }

    private func json(_ value: Any) -> Reply {
        let data = (try? JSONSerialization.data(withJSONObject: value)) ?? Data("null".utf8)
        return Reply(status: 200, contentType: "application/json", body: String(decoding: data, as: UTF8.self))
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    static func form(_ text: String) -> [String: String] {
        var fields: [String: String] = [:]
        for pair in text.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let name = String(parts[0]).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? ""
            let value = parts.count > 1 ? (String(parts[1]).replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? "") : ""
            fields[name] = value
        }
        return fields
    }
}
