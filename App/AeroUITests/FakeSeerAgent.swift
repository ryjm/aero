import Foundation

/// The %seer agent behind `FakeSeerShip`: its JSON reads, the browser's form routes applied once per `[epoch operation]`, the receipts it keeps, and the review page render that stamps when the head card was shown.
final class FakeSeerAgent: @unchecked Sendable {
    struct Post: Equatable, Sendable {
        let route: String
        let fields: [String: String]
    }

    struct Reply {
        let status: Int
        let contentType: String
        let body: String
        var tile: Int?
        var changed = false
    }

    private let lock = NSLock()
    private var root: [String: Any]
    private var queue: [[String: String]]
    private var receipts: [String: [String: Any]] = [:]
    private var posts: [Post] = []
    private var renders = 0
    private var stacksReads = 0
    private var refusals: [String: (status: String, reason: String)] = [:]
    let epoch = "~2026.11.23..21.00.00"

    init(stacksJSON: String) {
        let parsed = (try? JSONSerialization.jsonObject(with: Data(stacksJSON.utf8))) as? [String: Any] ?? [:]
        root = parsed
        queue = (parsed["review"] as? [[String: String]]) ?? []
    }

    var formPosts: [Post] { locked { posts } }
    var reviewRenders: Int { locked { renders } }
    var stacksRequests: Int { locked { stacksReads } }
    var queueCount: Int { locked { queue.count } }

    func refuse(_ route: String, status: String, reason: String) {
        locked { refusals[route] = (status, reason) }
    }

    /// Answers a %seer route, or nil when the path is not one.
    func handle(method: String, target: String, body: Data) -> Reply? {
        let parts = target.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let path = String(parts[0])
        let query = parts.count > 1 ? Self.form(String(parts[1])) : [:]
        return locked {
            switch (method, path) {
            case ("GET", "/seer/stacks.json"):
                stacksReads += 1
                var library = root
                library["review"] = queue
                if library["subs"] == nil { library["subs"] = [String: Any]() }
                return json(library)
            case ("GET", "/seer/update-review.json"):
                return json(queue)
            case ("GET", "/apps/seer/review"):
                renders += 1
                return Reply(status: 200, contentType: "text/html; charset=utf-8", body: "<!doctype html><html><body><h1>Review</h1></body></html>")
            case ("GET", "/~/scry/seer/agent-context.json"):
                return json(["schema_version": 3, "status": "ok", "idempotency_epoch": epoch, "work": [Any]()])
            case ("GET", "/apps/seer/operation-result"):
                return json(lookup(query))
            case ("POST", _) where path.hasPrefix("/apps/seer/actions/"):
                return apply(String(path.dropFirst("/apps/seer/actions/".count)), fields: Self.form(String(decoding: body, as: UTF8.self)))
            default:
                return nil
            }
        }
    }

    private func apply(_ route: String, fields: [String: String]) -> Reply {
        posts.append(Post(route: route, fields: fields))
        let page = Reply(status: 200, contentType: "text/html; charset=utf-8", body: "<!doctype html><html><body>Seer</body></html>")
        guard let operation = fields["operation-id"], !operation.isEmpty, fields["idempotency-epoch"] == epoch else { return page }
        let key = epoch + "|" + operation
        guard receipts[key] == nil else { return page }
        var status = "ok"
        var reason = "ok"
        var effect = "committed"
        var reply = page
        if let refusal = refusals[route] {
            status = refusal.status
            reason = refusal.reason
            effect = "none"
        } else if route == "answer" {
            let before = queue.count
            queue.removeAll { $0["who"] == fields["owner"] && $0["stack"] == fields["stack"] && $0["item"] == fields["item"] }
            if queue.count != before {
                reply.tile = queue.count
                reply.changed = true
            }
            renders += 1
        }
        receipts[key] = [
            "schema_version": 3, "idempotency_epoch": epoch, "operation_id": operation, "payload_digest": "0x1",
            "submission": "0x2", "action": route == "answer" ? "answered-item" : route, "status": status, "reason": reason,
            "effect": effect, "authority": "operator", "revision": receipts.count + 1, "observed_at": epoch,
        ]
        return reply
    }

    private func lookup(_ query: [String: String]) -> [String: Any] {
        let asked = query["idempotency-epoch"] ?? ""
        let operation = query["operation-id"] ?? ""
        if asked == epoch, let receipt = receipts[asked + "|" + operation] { return receipt }
        let (status, reason) = asked == epoch ? ("outcome-unknown", "receipt-not-found") : ("replay-expired", "operation-epoch-expired")
        return [
            "idempotency_epoch": asked, "operation_id": operation, "action": "unknown", "status": status,
            "reason": reason, "effect": "unknown", "authority": "operator", "revision": 0,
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
