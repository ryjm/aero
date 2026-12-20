import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

final class FakeSeerShip: @unchecked Sendable {
    struct ChannelAction: Sendable {
        let name: String
        let app: String?
        let path: String?
        let json: String
    }

    struct PredictionExchange {
        let form: Data
        let wasFormEncoded: Bool
        let fromWebKit: Bool
        let status: Int
        let receipt: Data
    }

    private struct Request {
        let method: String
        let path: String
        let headers: [String: String]
        let body: Data
    }

    private struct Event {
        let id: Int
        let body: String
    }

    private struct Channel {
        var events: [Event] = []
        var nextID = 0
        var actions: Set<Int> = []
        var deleted = false
        var seertileSubscriptions: Set<Int> = []
        var primarySubscriptions: Set<Int> = []
    }

    let url: URL
    let code = "lidlut-tabwed-pillex-ridrup"
    let shipName: String
    let reviewCount: Int
    private let minVersion: String
    private let stacksJSON: String
    private let chargesJSON: String
    private let workbenchRoutes: Bool
    private let urgitRoutes: Bool
    private var recordedManifests: [String: Int] = [:]
    private let condition = NSCondition()
    private var listener: Int32 = -1
    private var stopped = false
    private var acceptExited = false
    private var clients: Set<Int32> = []
    private var channels: [String: Channel] = [:]
    private var recordedActions: [ChannelAction] = []
    let seer: FakeSeerAgent
    private var recordedRequests: [String: Int] = [:]
    private var recordedPredictions: [PredictionExchange] = []
    private let cookie: String
    private var rejectsLogin = false
    private var pageBehaviors: [String: PageBehavior] = [:]
    private var heldRequests: [String: Int] = [:]

    func setRejectsLogins(_ rejected: Bool) {
        condition.lock()
        rejectsLogin = rejected
        condition.unlock()
    }

    init(minVersion: String = "1.0.0", shipName: String = "~zod", reviewCount: Int = 3, stacksJSON: String = FakeSeerShip.stacks, chargesJSON: String = FakeSeerShip.charges, workbenchRoutes: Bool = false, urgitRoutes: Bool = false) throws {
        self.shipName = shipName
        self.cookie = "urbauth-\(shipName)=0vfake-seer"
        self.minVersion = minVersion
        self.reviewCount = reviewCount
        self.stacksJSON = stacksJSON
        self.chargesJSON = chargesJSON
        self.workbenchRoutes = workbenchRoutes
        self.urgitRoutes = urgitRoutes
        seer = FakeSeerAgent(stacksJSON: stacksJSON, our: shipName)
        #if canImport(Glibc)
        let fd = socket(AF_INET, Int32(SOCK_STREAM.rawValue), 0)
        #else
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        #endif
        guard fd >= 0 else { throw Self.socketError() }
        do {
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = 0
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            let bound = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
            guard bound == 0, listen(fd, 16) == 0,
                  fcntl(fd, F_SETFL, O_NONBLOCK) == 0 else { throw Self.socketError() }
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let named = withUnsafeMutablePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    getsockname(fd, $0, &length)
                }
            }
            guard named == 0 else { throw Self.socketError() }
            let port = UInt16(bigEndian: address.sin_port)
            guard let addressURL = URL(string: "http://127.0.0.1:\(port)") else {
                throw NSError(domain: "FakeSeerShip", code: 1)
            }
            url = addressURL
            listener = fd
        } catch {
            close(fd)
            throw error
        }
        Thread.detachNewThread { [self] in acceptLoop() }
    }

    var manifestRequestCounts: [String: Int] {
        condition.lock()
        defer { condition.unlock() }
        return recordedManifests
    }

    var channelActions: [ChannelAction] {
        condition.lock()
        defer { condition.unlock() }
        return recordedActions
    }

    var seertileSubscriptionCount: Int {
        condition.lock()
        defer { condition.unlock() }
        return channels.values.filter { !$0.deleted }.reduce(0) { $0 + $1.seertileSubscriptions.count }
    }

    var stacksRequestCount: Int { requestCount("/seer/stacks.json") }

    func requestCount(_ path: String) -> Int {
        condition.lock()
        defer { condition.unlock() }
        return recordedRequests[path, default: 0]
    }

    var predictions: [PredictionExchange] {
        condition.lock()
        defer { condition.unlock() }
        return recordedPredictions
    }

    var pokeCount: Int {
        channelActions.filter { $0.name == "poke" }.count
    }

    func emitReview(_ count: Int) {
        condition.lock()
        defer { condition.unlock() }
        for uid in Array(channels.keys) {
            guard var channel = channels[uid], !channel.deleted else { continue }
            for id in channel.seertileSubscriptions {
                enqueue(&channel, body: "{\"id\":\(id),\"response\":\"diff\",\"json\":{\"review\":\(count)}}")
            }
            channels[uid] = channel
        }
        condition.broadcast()
    }

    /// Delivers the local copy a followed grade poked; only an added copy publishes facts.
    func deliverRemoteCopy() -> FakeSeerAgent.CopyOutcome? {
        guard let copy = seer.deliverCopy() else { return nil }
        publish(copy.facts)
        return copy.outcome
    }

    /// Applies a direct %new-item copy of a followed card, not reached through a due head; see `FakeSeerAgent.copyFollowed`.
    func copyFollowedCard(owner: String, stack: String, item: String) -> FakeSeerAgent.CopyOutcome? {
        guard let copy = seer.copyFollowed(owner: owner, stack: stack, item: item) else { return nil }
        publish(copy.facts)
        return copy.outcome
    }

    /// Applies and publishes an edit of one of our cards' answers; see `FakeSeerAgent.editBack`.
    func editBack(stack: String, item: String, back: String) {
        publish(seer.editBack(stack: stack, item: item, back: back))
    }

    func makeDue(stack: String, item: String) {
        publish(seer.makeDue(stack: stack, item: item))
    }

    /// Applies and publishes another device's delete of one of our cards and a new card made under its ID; see
    /// `FakeSeerAgent.replaceCard`.
    func replaceCard(stack: String, with card: FakeSeerCard) {
        publish(seer.replaceCard(stack: stack, with: card))
    }

    private func publish(_ facts: [String]) {
        guard !facts.isEmpty else { return }
        emitPrimary(facts)
        emitReview(seer.queueCount)
    }

    func deliverPublication(_ deck: FakeSeerDeck) -> Bool {
        guard let fact = seer.receivePublication(deck) else { return false }
        emitPrimary(fact)
        return true
    }

    func deleteStack(named name: String) {
        emitPrimary(seer.deleteStack(named: name))
        emitReview(seer.queueCount)
    }

    /// Applies and publishes another device's delete of one of our stacks and a new stack made under its name; see
    /// `FakeSeerAgent.remakeStack`.
    func remakeStack(_ deck: FakeSeerDeck) {
        publish(seer.remakeStack(deck))
    }

    func emitPrimary(_ delta: String) { emitPrimary([delta]) }

    private func emitPrimary(_ facts: [String]) {
        condition.lock()
        defer { condition.unlock() }
        for uid in Array(channels.keys) {
            guard var channel = channels[uid], !channel.deleted else { continue }
            for id in channel.primarySubscriptions {
                for delta in facts {
                    enqueue(&channel, body: "{\"id\":\(id),\"response\":\"diff\",\"mark\":\"seer-primary-delta\",\"json\":\(delta)}")
                }
            }
            channels[uid] = channel
        }
        condition.broadcast()
    }

    var primarySubscriptionCount: Int {
        condition.lock()
        defer { condition.unlock() }
        return channels.values.filter { !$0.deleted }.reduce(0) { $0 + $1.primarySubscriptions.count }
    }

    enum PageBehavior: Sendable {
        case held, dropped, missing, serverError, malformedJSON
    }

    func setPage(_ path: String, _ behavior: PageBehavior?) {
        condition.lock()
        defer { condition.unlock() }
        pageBehaviors[path] = behavior
        condition.broadcast()
    }

    func isHolding(_ path: String) -> Bool {
        condition.lock()
        defer { condition.unlock() }
        return heldRequests[path, default: 0] > 0
    }

    private func gate(_ path: String) -> PageBehavior? {
        let page = path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
        condition.lock()
        defer { condition.unlock() }
        if !stopped, pageBehaviors[page] == .held {
            heldRequests[page, default: 0] += 1
            while !stopped, pageBehaviors[page] == .held { condition.wait() }
            heldRequests[page, default: 0] -= 1
        }
        return stopped ? .dropped : pageBehaviors[page]
    }

    func stop() {
        condition.lock()
        defer { condition.unlock() }
        if !stopped {
            stopped = true
            close(listener)
            listener = -1
            for fd in clients {
                #if canImport(Glibc)
                _ = shutdown(fd, Int32(SHUT_RDWR))
                #else
                _ = shutdown(fd, SHUT_RDWR)
                #endif
            }
            condition.broadcast()
        }
        while !acceptExited || !clients.isEmpty { condition.wait() }
    }

    private static func socketError() -> NSError {
        NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
    }

    private func acceptLoop() {
        condition.lock()
        while !stopped {
            let fd = accept(listener, nil, nil)
            if fd < 0 {
                _ = condition.wait(until: Date().addingTimeInterval(0.02))
                continue
            }
            let flags = fcntl(fd, F_GETFL, 0)
            guard flags >= 0, fcntl(fd, F_SETFL, flags & ~O_NONBLOCK) == 0 else {
                close(fd)
                continue
            }
            clients.insert(fd)
            Thread.detachNewThread { [self] in
                defer {
                    condition.lock()
                    clients.remove(fd)
                    close(fd)
                    condition.broadcast()
                    condition.unlock()
                }
                handle(fd)
            }
        }
        acceptExited = true
        condition.broadcast()
        condition.unlock()
    }

    private func handle(_ fd: Int32) {
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        #if canImport(Darwin)
        var noPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noPipe, socklen_t(MemoryLayout<Int32>.size))
        #endif
        guard let request = readRequest(fd) else { return }
        let requestPath = String(request.path.prefix { $0 != "?" })
        condition.lock()
        recordedRequests[requestPath, default: 0] += 1
        condition.unlock()
        if request.method == "POST", request.path == "/~/login" {
            condition.lock()
            let rejected = rejectsLogin
            condition.unlock()
            if rejected {
                respond(fd, status: 403)
                return
            }
            guard String(decoding: request.body, as: UTF8.self) == "password=\(code)" else {
                respond(fd, status: 403)
                return
            }
            respond(fd, headers: "Set-Cookie: \(cookie); Path=/; Max-Age=3600\r\n")
            return
        }
        let cookies = request.headers["cookie", default: ""].split(separator: ";")
        guard cookies.contains(where: { $0.trimmingCharacters(in: .whitespaces) == cookie }) else {
            respond(fd, status: 403)
            return
        }
        if request.path.hasPrefix("/~/channel/") {
            channelRequest(request, fd: fd)
            return
        }
        if request.method == "GET" || (request.method == "POST" && request.path.hasPrefix("/apps/seer/actions/")) {
            switch gate(requestPath) {
            case .dropped?: return
            case .missing?: respond(fd, status: 404); return
            case .serverError?: respond(fd, status: 500); return
            case .malformedJSON?: respond(fd, contentType: "application/json", body: "{"); return
            case .held?, nil: break
            }
        }
        if let reply = seer.handle(method: request.method, target: request.path, body: request.body) {
            if request.method == "POST", request.path == "/apps/seer/actions/rwkv-predictions" {
                let type = request.headers["content-type", default: ""].split(separator: ";").first
                let exchange = PredictionExchange(
                    form: request.body, wasFormEncoded: type == "application/x-www-form-urlencoded",
                    fromWebKit: request.headers["user-agent", default: ""].contains("AppleWebKit/"),
                    status: reply.status, receipt: reply.body
                )
                condition.lock()
                recordedPredictions.append(exchange)
                condition.unlock()
            }
            if !reply.primary.isEmpty { emitPrimary(reply.primary) }
            if let tile = reply.tile { emitReview(tile) }
            respond(fd, status: reply.status, contentType: reply.contentType, data: reply.body)
            return
        }
        if workbenchRoutes {
            if request.method == "GET", ["/apps/obelisk/aero.json", "/apps/graph-viz/aero.json", "/heathcliff/aero.json"].contains(request.path) {
                condition.lock()
                recordedManifests[request.path, default: 0] += 1
                condition.unlock()
                if request.path == "/heathcliff/aero.json" { respond(fd, status: 404) }
                else {
                    let module = request.path.contains("graph-viz") ? "graph-viz" : "obelisk"
                    respond(fd, body: "{\"module\":\"\(module)\",\"minVersion\":\"1.0.0\"}")
                }
                return
            }
            if request.method == "POST", request.path == "/apps/obelisk/api/schema" {
                respond(fd, body: #"{"type":"schema","value":{"defaultDatabase":"sys","databases":[{"name":"sys","default":true,"namespaces":[{"name":"public","relations":[]}]}]}}"#)
                return
            }
            if request.method == "POST", ["/apps/obelisk/files", "/apps/graph-viz/files"].contains(request.path),
               let body = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any], body["op"] as? String == "browse" {
                respond(fd, body: #"{"ok":true,"entries":[]}"#)
                return
            }
        }
        if urgitRoutes, request.method == "GET" {
            if request.path == "/apps/urgit/aero.json" {
                condition.lock()
                recordedManifests[request.path, default: 0] += 1
                condition.unlock()
                respond(fd, body: #"{"module":"urgit","minVersion":"1.0.0"}"#)
                return
            }
            if request.path == "/apps/urgit/api/repositories" {
                respond(fd, body: Self.urgitRepositories)
                return
            }
        }
        guard request.method == "GET" else {
            respond(fd, status: 404)
            return
        }
        switch request.path {
        case "/~/scry/docket/charges.json":
            respond(fd, body: chargesJSON)
        case "/apps/seer/aero.json":
            let manifest = ["module": "seer", "minVersion": minVersion]
            guard let data = try? JSONSerialization.data(withJSONObject: manifest) else { return }
            respond(fd, body: String(decoding: data, as: UTF8.self))
        case "/apps/talk", "/apps/talk/":
            respond(fd, contentType: "text/html; charset=utf-8", body: Self.talkPage)
        case "/apps/slow", "/apps/slow/":
            respond(fd, contentType: "text/html; charset=utf-8", body: Self.slowPage)
        case "/apps/bundle", "/apps/bundle/":
            respond(fd, contentType: "text/html; charset=utf-8", body: Self.bundlePage)
        case "/apps/bundle/app.js":
            respond(fd, contentType: "text/javascript", headers: "Cache-Control: public, max-age=31536000, immutable\r\n", body: Self.bundleScript)
        case "/apps/seer", "/apps/seer/":
            respond(fd, contentType: "text/html; charset=utf-8", body: "<!doctype html><html><head><meta name=viewport content='width=device-width'></head><body><h1>Fake Seer web</h1></body></html>")
        case "/apps/seer/settings":
            respond(fd, contentType: "text/html; charset=utf-8", body: "<!doctype html><html><body><h1>Seer settings</h1></body></html>")
        case "/apps/seer/activity":
            respond(fd, contentType: "text/html; charset=utf-8", body: "<!doctype html><html><body><h1>Seer activity</h1></body></html>")
        case "/apps/cover", "/apps/cover/":
            respond(fd, contentType: "text/html; charset=utf-8", body: Self.page("cover"))
        case "/apps/plain", "/apps/plain/":
            respond(fd, contentType: "text/html; charset=utf-8", body: Self.page("plain"))
        case "/apps/form", "/apps/form/":
            respond(fd, contentType: "text/html; charset=utf-8", body: Self.page("form"))
        case "/apps/weather", "/apps/weather/":
            respond(fd, contentType: "text/html; charset=utf-8", body: Self.weatherPage("Fake Weather", content: Self.weatherLinks))
        case "/apps/weather/forecast":
            respond(fd, contentType: "text/html; charset=utf-8", body: Self.weatherPage("Fake Forecast", content: ""))
        default:
            respond(fd, status: 404)
        }
    }

    private func channelRequest(_ request: Request, fd: Int32) {
        let uid = request.path
        if request.method == "GET" {
            stream(fd, uid: uid, cursor: Int(request.headers["last-event-id", default: ""]) ?? -1)
            return
        }
        guard request.method == "PUT",
              let actions = try? JSONSerialization.jsonObject(with: request.body) as? [[String: Any]] else {
            respond(fd, status: 400)
            return
        }
        condition.lock()
        var channel = channels[uid] ?? Channel()
        for action in actions {
            guard let name = action["action"] as? String,
                  let data = try? JSONSerialization.data(withJSONObject: action) else { continue }
            recordedActions.append(ChannelAction(
                name: name, app: action["app"] as? String, path: action["path"] as? String,
                json: String(decoding: data, as: UTF8.self)
            ))
            let id = action["id"] as? Int
            if let id, !channel.actions.insert(id).inserted { continue }
            switch name {
            case "subscribe":
                guard let id else { continue }
                if action["app"] as? String == "seer", action["path"] as? String == "/seertile" {
                    channel.seertileSubscriptions.insert(id)
                    enqueue(&channel, body: "{\"id\":\(id),\"response\":\"subscribe\",\"ok\":\"ok\"}")
                    enqueue(&channel, body: "{\"id\":\(id),\"response\":\"diff\",\"json\":{\"review\":\(reviewCount)}}")
                } else if action["app"] as? String == "seer", action["path"] as? String == "/seer-primary" {
                    channel.primarySubscriptions.insert(id)
                    enqueue(&channel, body: "{\"id\":\(id),\"response\":\"subscribe\",\"ok\":\"ok\"}")
                } else {
                    enqueue(&channel, body: "{\"id\":\(id),\"response\":\"subscribe\",\"err\":\"unknown watch\"}")
                }
            case "unsubscribe":
                if let subscription = action["subscription"] as? Int {
                    channel.seertileSubscriptions.remove(subscription)
                    channel.primarySubscriptions.remove(subscription)
                }
            case "poke":
                guard let id else { continue }
                enqueue(&channel, body: "{\"id\":\(id),\"response\":\"poke\",\"ok\":\"ok\"}")
            case "ack":
                if let eventID = action["event-id"] as? Int {
                    channel.events.removeAll { $0.id <= eventID }
                }
            case "delete":
                channel.deleted = true
            default:
                break
            }
        }
        channels[uid] = channel
        condition.broadcast()
        condition.unlock()
        respond(fd, status: 204)
    }

    private func enqueue(_ channel: inout Channel, body: String) {
        channel.events.append(Event(id: channel.nextID, body: body))
        channel.nextID += 1
    }

    private func stream(_ fd: Int32, uid: String, cursor initialCursor: Int) {
        condition.lock()
        let available = channels[uid]?.deleted == false && !stopped
        condition.unlock()
        guard available else {
            respond(fd, status: 404)
            return
        }
        guard sendAll(fd, "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-cache\r\nConnection: close\r\n\r\n: connected\n\n") else { return }
        var cursor = initialCursor
        while true {
            condition.lock()
            guard !stopped, let channel = channels[uid], !channel.deleted else {
                condition.unlock()
                return
            }
            let pending = channel.events.filter { $0.id > cursor }
            if pending.isEmpty {
                _ = condition.wait(until: Date().addingTimeInterval(1))
            }
            condition.unlock()
            if pending.isEmpty {
                guard sendAll(fd, ": keepalive\n\n") else { return }
            } else {
                for event in pending {
                    guard sendAll(fd, "id: \(event.id)\ndata: \(event.body)\n\n") else { return }
                    cursor = event.id
                }
            }
        }
    }

    private func readRequest(_ fd: Int32) -> Request? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        let separator = Data("\r\n\r\n".utf8)
        while data.range(of: separator) == nil {
            let count = buffer.withUnsafeMutableBytes { recv(fd, $0.baseAddress, $0.count, 0) }
            guard count > 0, data.count + count <= 1_048_576 else { return nil }
            data.append(buffer, count: count)
        }
        guard let split = data.range(of: separator) else { return nil }
        let lines = String(decoding: data[..<split.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        guard let start = lines.first else { return nil }
        let parts = start.split(separator: " ")
        guard parts.count == 3 else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[String(line[..<colon]).lowercased()] = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length", default: "0"]) ?? -1
        guard length >= 0, length <= 1_048_576, headers["transfer-encoding"] == nil else { return nil }
        var body = Data(data[split.upperBound...])
        while body.count < length {
            let count = buffer.withUnsafeMutableBytes { recv(fd, $0.baseAddress, $0.count, 0) }
            guard count > 0 else { return nil }
            body.append(buffer, count: count)
        }
        return Request(method: String(parts[0]), path: String(parts[1]), headers: headers, body: Data(body.prefix(length)))
    }

    private func respond(_ fd: Int32, status: Int = 200, contentType: String = "application/json", headers: String = "", body: String = "") {
        respond(fd, status: status, contentType: contentType, headers: headers, data: Data(body.utf8))
    }

    private func respond(_ fd: Int32, status: Int, contentType: String, headers: String = "", data: Data) {
        let reason: String
        switch status {
        case 200: reason = "OK"
        case 204: reason = "No Content"
        case 400: reason = "Bad Request"
        case 403: reason = "Forbidden"
        case 409: reason = "Conflict"
        case 500: reason = "Internal Server Error"
        default: reason = "Not Found"
        }
        let head = "HTTP/1.1 \(status) \(reason)\r\nContent-Type: \(contentType)\r\nContent-Length: \(data.count)\r\nConnection: close\r\n\(headers)\r\n"
        if sendAll(fd, head) { _ = sendAll(fd, data) }
    }

    private func sendAll(_ fd: Int32, _ text: String) -> Bool {
        sendAll(fd, Data(text.utf8))
    }

    private func sendAll(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return true }
            var offset = 0
            while offset < bytes.count {
                #if canImport(Glibc)
                let count = send(fd, base.advanced(by: offset), bytes.count - offset, Int32(MSG_NOSIGNAL))
                #else
                let count = send(fd, base.advanced(by: offset), bytes.count - offset, 0)
                #endif
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { return false }
                offset += count
            }
            return true
        }
    }

    private static func page(_ name: String) -> String {
        let bundle = Bundle(for: FakeSeerShip.self)
        let url = bundle.url(forResource: name, withExtension: "html", subdirectory: "Fixtures")
            ?? bundle.url(forResource: name, withExtension: "html")
        guard let url, let html = try? String(contentsOf: url, encoding: .utf8), html.contains("viewport") else {
            return "<!doctype html><html><body><p>Missing \(name) fixture</p></body></html>"
        }
        return html
    }

    static let talkPage: String = {
        let lines = (1...40).map { "<p>Message \($0) in the Aero channel.</p>" }.joined()
        return "<!doctype html><html><head><meta name=viewport content='width=device-width, initial-scale=1'>"
            + "<style>body{margin:0;font:17px -apple-system}header{padding:12px 16px;background:#0d4f5c;color:#fff}"
            + "header h1{margin:0;font-size:24px}main{padding:8px 16px}</style></head>"
            + "<body><header><h1>Fake Talk</h1></header><main>\(lines)</main></body></html>"
    }()

    static let weatherLinks = "<p><a href='/apps/weather/forecast'>Forecast</a></p>"
        + "<p><a href='/apps/weather/forecast' target='_blank'>Forecast in a new tab</a></p>"
        + "<p><a href='http://example.invalid/'>Elsewhere</a></p>"
        + "<p><button onclick=\"document.getElementById('answer').textContent = confirm('Clear the forecast?') ? 'Cleared' : 'Kept'\">Clear</button></p>"
        + "<p id='answer'></p>"

    static func weatherPage(_ title: String, content: String) -> String {
        "<!doctype html><html><head><title>\(title)</title><meta name=viewport content='width=device-width, initial-scale=1'>"
            + "<style>body{margin:0;padding:16px;font:17px -apple-system}a{font-size:22px}</style></head>"
            + "<body><h1>\(title)</h1><p>Calm seas.</p>\(content)</body></html>"
    }

    private static func simplePage(_ body: String) -> String {
        "<!doctype html><html><head><meta name=viewport content='width=device-width, initial-scale=1'>"
            + "<style>body{margin:0;padding:16px;font:20px -apple-system}button,a{font:22px -apple-system}button{padding:12px 24px}</style></head>"
            + "<body>\(body)</body></html>"
    }

    static let slowPage = simplePage("<h1>Fake Slow</h1><button onclick=\"this.textContent='Pressed'\">Press</button><img src='/apps/slow/tide.png' width=1 height=1 alt=''>")

    static let charges = #"{"initial":{"seer":{"title":"Seer","color":"0x35.5f.8a","href":{"site":"/apps/seer"},"chad":{"site":null}}}}"#

    static let bundlePage = "<!doctype html><html><head><meta name=viewport content='width=device-width, initial-scale=1'>"
        + "<script src='/apps/bundle/app.js'></script></head><body><h1 id=title>Loading</h1><p id=depth></p>"
        + "<script>document.getElementById('title').textContent = window.aeroBundle;"
        + "document.getElementById('depth').textContent = 'history ' + history.length;</script></body></html>"

    static let bundleScript = "window.aeroBundle = 'Fake Bundle';window.aeroBundlePadding = '" + String(repeating: "aero ", count: 300_000) + "';"

    static let workbenchCharges = #"{"initial":{"obelisk":{"title":"Obelisk","href":{"site":"/apps/obelisk"},"chad":{"site":null}},"graph-viz":{"title":"Graph Viz","href":{"site":"/apps/graph-viz"},"chad":{"site":null}},"heathcliff":{"title":"Heathcliff","href":{"site":"/heathcliff"},"chad":{"site":null}}}}"#

    static let urgitCharges = #"{"initial":{"urgit":{"title":"urgit","color":"0x1f.5a.64","href":{"site":"/apps/urgit"},"chad":{"site":null}}}}"#

    static let urgitRepositories = #"""
    {"repositories":[
      {"name":"aero","owner":"~zod","description":"Native Urbit client for iPhone","publicRead":true,"head":"refs/heads/main",
       "refs":[{"name":"refs/heads/main","oid":"a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1","targetOid":"a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1","clayRevision":1234}],
       "protectedRefs":["refs/heads/main"],"fileCount":16,"commitCount":412,"commitCountExact":true,"branchCount":1,"tagCount":0,
       "writeTokenSet":true,"writers":["~zod"],"readers":[],"pullRequests":[],"nativeIssues":[],"releases":[],
       "binding":{"bound":true,"desk":"aero","branch":"refs/heads/main","lastClay":"1.234","lastGit":"a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1"},
       "peerOrigin":null,"githubOrigin":null},
      {"name":"scratch","owner":"~zod","description":"","publicRead":false,"head":"refs/heads/main","refs":[],"protectedRefs":[],
       "fileCount":0,"commitCount":0,"commitCountExact":true,"branchCount":0,"tagCount":0,"writeTokenSet":false,"writers":["~zod"],"readers":[],
       "pullRequests":[],"nativeIssues":[],"releases":[],"binding":{"bound":false},"peerOrigin":null,"githubOrigin":null}
    ]}
    """#
}
