#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif
import Foundation
@testable import AeroKit

struct RecordedRequest: Equatable, Sendable {
    var method: String
    var path: String
    var headers: [String: String]
    var body: String
    var bodyData: Data = Data()
}

final class FakeEyre: @unchecked Sendable {
    let url: URL
    let shipName: String
    private let lock = NSCondition()
    private var listenFD: Int32 = -1
    private var stopped = false
    private var acceptLoopExited = false
    private var recorded: [RecordedRequest] = []
    private var serial = 0
    private var token = ""
    private var validSessions: [String: String] = [:]
    private var identityCodes: [String: String] = [:]
    private var clients: Set<Int32> = []
    private var streamHeadersToHold = 0
    private var heldStreamHeaders: Set<Int32> = []
    private var streamBodiesToHold = 0
    private var heldStreamBodies: Set<Int32> = []
    private var registrationsToHold = 0
    private var heldRegistrations: Set<Int32> = []
    private var channels: [String: Channel] = [:]
    private var uidOrder: [String] = []
    private var openStreams: [OpenStream] = []
    private var heldWatches: [(uid: String, id: Int)] = []
    private var code: String
    private var scryBody = #"{"initial":{}}"#
    private var scryForbiddenRemaining = 0
    private var scryStatuses: [Int] = []
    private var routes: [String: [FakeResponse]] = [:]
    private var droppedRoutes: Set<String> = []
    private var files: [String: FakeResponse] = [:]
    private var fileFailures: [FakeResponse] = []
    private var extraSetCookie: String?
    private var holdPokeAck = false
    private var holdWatchAck = false
    private var subscribeTrailingEvents: [String] = []
    private var nextPokeError: String?
    private var resendPrevious = false
    private var channelGetFailures: [Int] = []
    private var channelGetResponses: [FakeResponse] = []
    private var channelPutFailures: [Int] = []
    private var channelDeleteFailures: [Int] = []
    private var delayNextAcceptedChannelPut = false
    private var acceptedChannelPutFailure: Int?
    private var subscribeResponsesToHold = 0
    private var heldSubscribeResponses: Set<Int32> = []
    private var subscribeErrors = 0
    private var holdLogin = false
    private var loginFailures: [Int] = []
    private var putsToHold = 0
    private var deletesToHold = 0
    private var acceptPutsBeforeHold = 0
    private var heldPuts: [HeldExchange] = []
    private var heldLogins: [HeldExchange] = []
    private var scrysToHold = 0
    private var heldScrys: [HeldExchange] = []
    private var executedPokes: [String] = []

    init(code: String = "lidlut-tabwed-pillex-ridrup", shipName: String = "~sampel-palnet") {
        self.code = code
        self.shipName = shipName
        signal(SIGPIPE, SIG_IGN)
        let fd = socket(AF_INET, streamType, 0)
        precondition(fd >= 0)
        var reuse: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        precondition(bound == 0)
        precondition(listen(fd, 16) == 0)
        precondition(fcntl(fd, F_SETFL, O_NONBLOCK) == 0)
        var boundAddr = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let named = withUnsafeMutablePointer(to: &boundAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &length)
            }
        }
        precondition(named == 0)
        let port = UInt16(bigEndian: boundAddr.sin_port)
        listenFD = fd
        url = URL(string: "http://127.0.0.1:\(port)")!
        Thread.detachNewThread { [self] in
            self.acceptLoop()
        }
    }

    deinit {
        stop()
    }

    func stop() {
        lock.lock()
        defer { lock.unlock() }
        guard !stopped else { return }
        stopped = true
        if listenFD >= 0 {
            close(listenFD)
            listenFD = -1
        }
        for fd in clients { shutdownBoth(fd) }
        let held = heldPuts + heldScrys + heldLogins
        heldPuts.removeAll()
        heldScrys.removeAll()
        heldLogins.removeAll()
        for exchange in held {
            clients.remove(exchange.fd)
            close(exchange.fd)
        }
        heldStreamHeaders.removeAll()
        heldStreamBodies.removeAll()
        heldRegistrations.removeAll()
        lock.broadcast()
    }

    func login(_ session: AeroSession, as identity: String? = nil) async throws {
        let credential = loginCode(for: identity)
        try await session.login(code: credential)
    }

    private func loginCode(for identity: String?) -> String {
        lock.lock()
        defer { lock.unlock() }
        guard let identity, identity != shipName else { return code }
        if let existing = identityCodes[identity] { return existing }
        let generated = UUID().uuidString
        identityCodes[identity] = generated
        return generated
    }

    func holdNextStreamHeaders(_ count: Int) {
        lock.lock()
        streamHeadersToHold += count
        lock.unlock()
    }

    func heldStreamHeaderCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return heldStreamHeaders.count
    }

    func releaseStreamHeaders() {
        lock.lock()
        heldStreamHeaders.removeAll()
        lock.broadcast()
        lock.unlock()
    }

    /// The next streams send their 200 headers, then hold every event until released.
    func holdNextStreamBodies(_ count: Int) {
        lock.lock()
        streamBodiesToHold += count
        lock.unlock()
    }

    func heldStreamBodyCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return heldStreamBodies.count
    }

    func releaseStreamBodies() {
        lock.lock()
        heldStreamBodies.removeAll()
        lock.broadcast()
        lock.unlock()
    }

    func holdNextStreamRegistrations(_ count: Int) {
        lock.lock()
        registrationsToHold += count
        lock.unlock()
    }

    func heldStreamRegistrationCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return heldRegistrations.count
    }

    func releaseStreamRegistrations() {
        lock.lock()
        heldRegistrations.removeAll()
        lock.broadcast()
        lock.unlock()
    }

    func openConnectionCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return clients.count
    }

    func hasStoppedAccepting() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return stopped && listenFD < 0 && acceptLoopExited
    }

    private func closeOwnedSocket(_ fd: Int32) {
        lock.lock()
        defer { lock.unlock() }
        precondition(clients.remove(fd) != nil)
        close(fd)
        lock.broadcast()
    }

    func requests() -> [RecordedRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func setCode(_ value: String) {
        lock.lock()
        code = value
        lock.unlock()
    }

    func setScryBody(_ value: String) {
        lock.lock()
        scryBody = value
        lock.unlock()
    }

    func failNextScrys(_ statuses: [Int]) {
        lock.lock()
        scryStatuses.append(contentsOf: statuses)
        lock.unlock()
    }

    func holdNextScrys(_ count: Int) {
        lock.lock()
        scrysToHold += count
        lock.unlock()
    }

    func heldScryCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return heldScrys.count
    }

    func releaseHeldScrys(status: Int, body: String = "no") {
        lock.lock()
        let held = heldScrys
        heldScrys.removeAll()
        lock.unlock()
        for item in held {
            writeResponse(item.fd, FakeResponse(status: status, headers: [], body: body))
            closeOwnedSocket(item.fd)
        }
    }

    func setScryForbiddenRemaining(_ value: Int) {
        lock.lock()
        scryForbiddenRemaining = value
        lock.unlock()
    }

    func dropRoute(_ path: String, method: String) {
        lock.lock()
        droppedRoutes.insert("\(method) \(path)")
        lock.unlock()
    }

    func scriptRoute(_ path: String, method: String, responses: [ShipResponse], location: String? = nil, append: Bool = false) {
        lock.lock()
        defer { lock.unlock() }
        let key = "\(method) \(path)"
        if !append { routes[key] = [] }
        routes[key, default: []] += responses.map { response in
            var headers: [(String, String)] = []
            if let contentType = response.contentType { headers.append(("Content-Type", contentType)) }
            if let location { headers.append(("Location", location)) }
            return FakeResponse(status: response.status, headers: headers, body: "", bodyData: response.body)
        }
    }

    func setFile(
        _ path: String,
        status: Int = 200,
        contentType: String? = nil,
        location: String? = nil,
        body: String
    ) {
        lock.lock()
        var headers: [(String, String)] = []
        if let contentType {
            headers.append(("Content-Type", contentType))
        }
        if let location {
            headers.append(("Location", location))
        }
        files[path] = FakeResponse(status: status, headers: headers, body: body)
        lock.unlock()
    }

    func failNextFiles(_ count: Int, status: Int = 401, location: String? = nil) {
        lock.lock()
        let headers = location.map { [("Location", $0)] } ?? []
        let response = FakeResponse(status: status, headers: headers, body: "no")
        fileFailures.append(contentsOf: Array(repeating: response, count: count))
        lock.unlock()
    }

    func setExtraSetCookie(_ value: String?) {
        lock.lock()
        extraSetCookie = value
        lock.unlock()
    }

    func setHoldPokeAck(_ value: Bool) {
        lock.lock()
        holdPokeAck = value
        lock.unlock()
    }

    func setHoldWatchAck(_ value: Bool) {
        lock.lock()
        holdWatchAck = value
        lock.unlock()
    }

    func setSubscribeTrailingEvents(_ events: [String]) {
        lock.lock()
        subscribeTrailingEvents = events
        lock.unlock()
    }

    func setNextPokeError(_ value: String?) {
        lock.lock()
        nextPokeError = value
        lock.unlock()
    }

    func setResendPrevious(_ value: Bool) {
        lock.lock()
        resendPrevious = value
        lock.unlock()
    }

    func setDelayNextAcceptedChannelPut(_ value: Bool) {
        lock.lock()
        delayNextAcceptedChannelPut = value
        lock.unlock()
    }

    func failNextAcceptedChannelPutResponse(status: Int = 502) {
        lock.lock()
        acceptedChannelPutFailure = status
        lock.unlock()
    }

    func holdNextSubscribeResponse() {
        lock.lock()
        subscribeResponsesToHold += 1
        lock.unlock()
    }

    func heldSubscribeResponseCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return heldSubscribeResponses.count
    }

    func releaseSubscribeResponses() {
        lock.lock()
        heldSubscribeResponses.removeAll()
        lock.broadcast()
        lock.unlock()
    }

    func setSubscribeErrors(_ value: Int) {
        lock.lock()
        subscribeErrors = value
        lock.unlock()
    }

    func setHoldLogin(_ value: Bool) {
        lock.lock()
        holdLogin = value
        lock.unlock()
    }

    func failNextLogin(_ status: Int) {
        lock.lock()
        loginFailures.append(status)
        lock.unlock()
    }

    func expireSessions() {
        lock.lock()
        validSessions.removeAll()
        lock.unlock()
    }

    func failNextChannelGets(_ statuses: [Int]) {
        lock.lock()
        channelGetFailures.append(contentsOf: statuses)
        lock.unlock()
    }

    func respondToNextChannelGets(_ responses: [(status: Int, body: String)]) {
        lock.lock()
        channelGetResponses.append(contentsOf: responses.map {
            FakeResponse(status: $0.status, headers: [("Content-Type", "text/event-stream")], body: $0.body)
        })
        lock.unlock()
    }

    func failNextChannelPuts(_ statuses: [Int]) {
        lock.lock()
        channelPutFailures.append(contentsOf: statuses)
        lock.unlock()
    }

    func failNextChannelDeletes(_ statuses: [Int]) {
        lock.lock()
        channelDeleteFailures.append(contentsOf: statuses)
        lock.unlock()
    }

    func holdNextPuts(_ count: Int) {
        lock.lock()
        putsToHold += count
        lock.unlock()
    }

    func holdNextDeletes(_ count: Int) {
        lock.lock()
        deletesToHold += count
        lock.unlock()
    }

    func holdThePutAfterNextAccepted() {
        lock.lock()
        acceptPutsBeforeHold += 1
        putsToHold += 1
        lock.unlock()
    }

    func heldPutCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return heldPuts.count
    }

    func hasStream(_ uid: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return openStreams.contains { $0.uid == uid && !$0.silent }
    }

    func channelLive(_ uid: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return channels[uid]?.deleted == false
    }

    func releaseHeldPutsAsAccepted() {
        lock.lock()
        let held = heldPuts
        heldPuts.removeAll()
        var responses: [(Int32, FakeResponse)] = []
        for item in held {
            guard let identity = item.identity else {
                responses.append((item.fd, FakeResponse(status: 401, headers: [], body: "no")))
                continue
            }
            if let uid = channelUID(item.request.path) {
                if let channel = channels[uid], !channel.deleted, channel.identity != identity {
                    responses.append((item.fd, FakeResponse(status: 403, headers: [], body: "no")))
                    continue
                }
                if channels[uid] == nil || channels[uid]?.deleted == true {
                    channels[uid] = Channel(identity: identity)
                    if !uidOrder.contains(uid) { uidOrder.append(uid) }
                }
                applyActions(item.request.body, uid: uid)
            }
            responses.append((item.fd, FakeResponse(status: 204, headers: [], body: "")))
        }
        lock.broadcast()
        lock.unlock()
        for (fd, response) in responses {
            writeResponse(fd, response)
            closeOwnedSocket(fd)
        }
    }

    /// Applies the held PUTs as the ship would, then answers each with `status`: the reply was lost.
    func releaseHeldPutsApplied(respondingWith status: Int) {
        lock.lock()
        let held = heldPuts
        heldPuts.removeAll()
        for item in held { _ = route(item.request) }
        lock.broadcast()
        lock.unlock()
        for item in held {
            writeResponse(item.fd, FakeResponse(status: status, headers: [], body: "upstream response lost"))
            closeOwnedSocket(item.fd)
        }
    }

    func releaseNewestHeldPut() {
        lock.lock()
        guard !heldPuts.isEmpty else {
            lock.unlock()
            return
        }
        let item = heldPuts.removeLast()
        let response: FakeResponse?
        if case let .http(routed) = route(item.request) {
            response = routed
        } else {
            response = nil
        }
        lock.unlock()
        if let response { writeResponse(item.fd, response) }
        closeOwnedSocket(item.fd)
    }

    func releaseHeldPuts(status: Int? = nil) {
        lock.lock()
        let held = heldPuts
        heldPuts.removeAll()
        var responses: [(Int32, FakeResponse)] = []
        for item in held {
            if let status {
                responses.append((item.fd, FakeResponse(status: status, headers: [], body: "no")))
            } else if case let .http(response) = route(item.request) {
                responses.append((item.fd, response))
            }
        }
        lock.unlock()
        for (fd, response) in responses {
            writeResponse(fd, response)
            closeOwnedSocket(fd)
        }
    }

    func releaseLogin() {
        lock.lock()
        let held = heldLogins
        heldLogins.removeAll()
        let responses = held.map { item -> FakeResponse in
            guard case let .http(response) = route(item.request) else {
                preconditionFailure("Login must return HTTP")
            }
            return response
        }
        lock.unlock()
        for (item, response) in zip(held, responses) {
            writeResponse(item.fd, response)
            closeOwnedSocket(item.fd)
        }
    }

    func subscriptionIDs() -> [Int] {
        lock.lock()
        defer { lock.unlock() }
        guard let uid = liveUID(), let channel = channels[uid] else { return [] }
        return channel.subscriptions.sorted()
    }

    func ackedEvent() -> Int {
        lock.lock()
        defer { lock.unlock() }
        guard let uid = liveUID(), let channel = channels[uid] else { return -1 }
        return channel.acked
    }

    func pokeExecutions() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return executedPokes
    }

    func liveChannelCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return channels.values.filter { !$0.deleted }.count
    }

    func reap() {
        lock.lock()
        for uid in channels.keys {
            channels[uid]?.deleted = true
            silence(uid)
        }
        lock.broadcast()
        lock.unlock()
    }

    func writeHeartbeat() {
        lock.lock()
        for index in openStreams.indices where !openStreams[index].silent {
            openStreams[index].heartbeat = true
        }
        lock.broadcast()
        lock.unlock()
    }

    func releaseWatchAcks() {
        lock.lock()
        holdWatchAck = false
        let held = heldWatches
        heldWatches.removeAll()
        for item in held {
            enqueue(item.uid, "{\"id\":\(item.id),\"ok\":\"ok\",\"response\":\"subscribe\"}")
        }
        lock.broadcast()
        lock.unlock()
    }

    func dropStreams() {
        lock.lock()
        for stream in openStreams { shutdownBoth(stream.fd) }
        openStreams.removeAll()
        lock.broadcast()
        lock.unlock()
    }

    func pushFact(_ json: JSONValue) {
        lock.lock()
        defer { lock.unlock() }
        guard let uid = liveUID(), let subscription = channels[uid]?.latestSubscription else { return }
        let payload = "{\"id\":\(subscription),\"json\":\(json.jsonText()),\"response\":\"diff\"}"
        enqueue(uid, payload)
        lock.broadcast()
    }

    func pushFact(_ json: JSONValue, uid: String, subscription: Int) {
        lock.lock()
        defer { lock.unlock() }
        guard let channel = channels[uid], !channel.deleted,
              channel.subscriptions.contains(subscription) else { return }
        enqueue(uid, "{\"id\":\(subscription),\"json\":\(json.jsonText()),\"response\":\"diff\"}")
        lock.broadcast()
    }

    func pushRaw(_ body: String) {
        lock.lock()
        defer { lock.unlock() }
        guard let uid = liveUID() else { return }
        enqueue(uid, body)
        lock.broadcast()
    }

    func pushKick() {
        lock.lock()
        defer { lock.unlock() }
        guard let uid = liveUID(), let subscription = channels[uid]?.latestSubscription else { return }
        enqueue(uid, "{\"id\":\(subscription),\"response\":\"quit\"}")
        lock.broadcast()
    }

    private func acceptLoop() {
        defer {
            lock.lock()
            acceptLoopExited = true
            lock.broadcast()
            lock.unlock()
        }
        while true {
            lock.lock()
            guard !stopped else {
                lock.unlock()
                return
            }
            let fd = listenFD
            lock.unlock()

            var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&descriptor, 1, 20)

            lock.lock()
            guard !stopped else {
                lock.unlock()
                return
            }
            guard ready > 0, descriptor.revents & Int16(POLLIN) != 0 else {
                lock.unlock()
                continue
            }
            let client = accept(listenFD, nil, nil)
            if client >= 0 { clients.insert(client) }
            lock.unlock()
            guard client >= 0 else { continue }
            precondition(fcntl(client, F_SETFL, 0) == 0)
            Thread.detachNewThread { [self] in
                self.handle(client)
            }
        }
    }

    private func handle(_ fd: Int32) {
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        guard let request = readRequest(fd) else {
            closeOwnedSocket(fd)
            return
        }
        lock.lock()
        if stopped {
            lock.unlock()
            closeOwnedSocket(fd)
            return
        }
        recorded.append(request)
        if droppedRoutes.contains("\(request.method) \(request.path)") {
            lock.unlock()
            closeOwnedSocket(fd)
            return
        }
        if deletesToHold > 0, request.method == "PUT", channelUID(request.path) != nil,
           request.body.contains("\"delete\"")
        {
            deletesToHold -= 1
            heldPuts.append(HeldExchange(fd: fd, request: request, identity: sessionIdentity(request.headers["cookie"])))
            lock.unlock()
            return
        }
        if scrysToHold > 0, request.method == "GET", request.path.hasPrefix("/~/scry/") {
            scrysToHold -= 1
            heldScrys.append(HeldExchange(fd: fd, request: request))
            lock.unlock()
            return
        }
        if holdLogin, request.method == "POST", request.path == "/~/login" {
            heldLogins.append(HeldExchange(fd: fd, request: request))
            lock.unlock()
            return
        }
        if acceptPutsBeforeHold > 0, request.method == "PUT", channelUID(request.path) != nil,
           channelPutFailures.isEmpty, !request.body.contains("\"delete\"")
        {
            acceptPutsBeforeHold -= 1
        } else if putsToHold > 0, request.method == "PUT", channelUID(request.path) != nil,
           !request.body.contains("\"delete\"")
        {
            putsToHold -= 1
            heldPuts.append(HeldExchange(fd: fd, request: request, identity: sessionIdentity(request.headers["cookie"])))
            lock.unlock()
            return
        }
        if delayNextAcceptedChannelPut, request.method == "PUT", channelUID(request.path) != nil,
           channelPutFailures.isEmpty, request.body.contains("\"poke\"")
        {
            delayNextAcceptedChannelPut = false
            heldPuts.append(HeldExchange(fd: fd, request: request, identity: sessionIdentity(request.headers["cookie"])))
            lock.unlock()
            Thread.detachNewThread { [self] in
                Thread.sleep(forTimeInterval: 0.2)
                self.releaseHeldPuts()
            }
            return
        }
        let routed = route(request)
        if subscribeResponsesToHold > 0, request.method == "PUT",
           request.body.contains("\"action\":\"subscribe\""),
           case let .http(response) = routed, response.status == 204 {
            subscribeResponsesToHold -= 1
            heldSubscribeResponses.insert(fd)
            while !stopped && heldSubscribeResponses.contains(fd) { lock.wait() }
            heldSubscribeResponses.remove(fd)
        }
        if let status = acceptedChannelPutFailure, request.method == "PUT",
           channelUID(request.path) != nil, case let .http(response) = routed,
           response.status == 204
        {
            acceptedChannelPutFailure = nil
            lock.unlock()
            writeResponse(fd, FakeResponse(status: status, headers: [], body: "upstream response lost"))
            closeOwnedSocket(fd)
            return
        }
        lock.unlock()
        switch routed {
        case let .http(response):
            writeResponse(fd, response)
            closeOwnedSocket(fd)
        case let .stream(plan):
            streamChannel(fd, plan)
        }
    }

    private func route(_ request: RecordedRequest) -> Route {
        if request.method == "POST", request.path == "/~/login" {
            serial += 1
            let identity: String?
            if request.body == "password=\(code)" {
                identity = shipName
            } else {
                identity = identityCodes.first { request.body == "password=\($0.value)" }?.key
            }
            guard let identity else {
                return .http(FakeResponse(status: 400, headers: [], body: "no"))
            }
            if !loginFailures.isEmpty {
                let status = loginFailures.removeFirst()
                return .http(FakeResponse(status: status, headers: [], body: "no"))
            }
            token = "0vsession.\(serial)"
            validSessions[token] = identity
            let cookie = "urbauth-\(shipName)=\(token); Path=/; Max-Age=2592000"
            return .http(FakeResponse(status: 200, headers: [("Set-Cookie", cookie)], body: token))
        }
        if let uid = channelUID(request.path) {
            return routeChannel(request, uid: uid)
        }
        let authed = sessionToken(request.headers["cookie"]) != nil
        if !authed {
            let guest = "urbauth-\(shipName)=0vguest; Path=/; Max-Age=604800"
            return .http(FakeResponse(status: 200, headers: [("Set-Cookie", guest)], body: #"{"guest":true}"#))
        }
        let key = "\(request.method) \(request.path)"
        if var responses = routes[key], !responses.isEmpty {
            let response = responses.removeFirst()
            routes[key] = responses
            return .http(response)
        }
        if request.method == "GET", request.path.hasPrefix("/~/scry/") {
            if !scryStatuses.isEmpty {
                let status = scryStatuses.removeFirst()
                return .http(FakeResponse(status: status, headers: [], body: "no"))
            }
            if scryForbiddenRemaining > 0 {
                scryForbiddenRemaining -= 1
                return .http(FakeResponse(status: 403, headers: [], body: "no"))
            }
            var headers: [(String, String)] = []
            if let extraSetCookie {
                headers.append(("Set-Cookie", extraSetCookie))
            }
            return .http(FakeResponse(status: 200, headers: headers, body: scryBody))
        }
        if request.method == "POST", request.path.hasPrefix("/spider/") {
            return .http(FakeResponse(status: 200, headers: [], body: #"{"ran":true}"#))
        }
        if request.method == "GET", let file = files[request.path] {
            if !fileFailures.isEmpty {
                return .http(fileFailures.removeFirst())
            }
            return .http(file)
        }
        return .http(FakeResponse(status: 404, headers: [], body: "missing"))
    }

    private func routeChannel(_ request: RecordedRequest, uid: String) -> Route {
        if request.method == "PUT" {
            if request.body.contains("\"delete\""), !channelDeleteFailures.isEmpty {
                let status = channelDeleteFailures.removeFirst()
                return .http(FakeResponse(status: status, headers: [], body: "no"))
            }
            if !channelPutFailures.isEmpty {
                let status = channelPutFailures.removeFirst()
                return .http(FakeResponse(status: status, headers: [], body: "no"))
            }
            guard let identity = sessionIdentity(request.headers["cookie"]) else {
                return .http(FakeResponse(status: 401, headers: [], body: "no"))
            }
            if let existing = channels[uid], !existing.deleted, existing.identity != identity {
                return .http(FakeResponse(status: 403, headers: [], body: "no"))
            }
            if channels[uid] == nil || channels[uid]?.deleted == true {
                channels[uid] = Channel(identity: identity)
                if !uidOrder.contains(uid) { uidOrder.append(uid) }
            }
            applyActions(request.body, uid: uid)
            lock.broadcast()
            return .http(FakeResponse(status: 204, headers: [], body: ""))
        }
        if request.method == "GET" {
            if !channelGetResponses.isEmpty {
                return .http(channelGetResponses.removeFirst())
            }
            if !channelGetFailures.isEmpty {
                let status = channelGetFailures.removeFirst()
                return .http(FakeResponse(status: status, headers: [], body: "no"))
            }
            guard let identity = sessionIdentity(request.headers["cookie"]) else {
                return .http(FakeResponse(status: 401, headers: [], body: "no"))
            }
            guard let channel = channels[uid], !channel.deleted else {
                return .http(FakeResponse(status: 404, headers: [], body: "no"))
            }
            if channel.identity != identity {
                return .http(FakeResponse(status: 403, headers: [], body: "no"))
            }
            let cursor = Int(request.headers["last-event-id"] ?? "") ?? -1
            let resend = resendPrevious
            resendPrevious = false
            return .stream(StreamPlan(uid: uid, cursor: cursor, resend: resend))
        }
        return .http(FakeResponse(status: 404, headers: [], body: "missing"))
    }

    private func applyActions(_ body: String, uid: String) {
        guard let data = body.data(using: .utf8),
              let actions = try? JSONSerialization.jsonObject(with: data) as? [Any]
        else { return }
        for item in actions {
            guard let action = item as? [String: Any], let name = action["action"] as? String else { continue }
            let id = intValue(action["id"])
            switch name {
            case "poke":
                executedPokes.append(pokeMarker(action["json"]))
                guard !holdPokeAck else { continue }
                if let err = nextPokeError {
                    nextPokeError = nil
                    let escaped = err.replacingOccurrences(of: "\"", with: "\\\"")
                    enqueue(uid, "{\"err\":\"\(escaped)\",\"id\":\(id),\"response\":\"poke\"}")
                } else {
                    enqueue(uid, "{\"id\":\(id),\"ok\":\"ok\",\"response\":\"poke\"}")
                }
            case "subscribe":
                channels[uid]?.latestSubscription = id
                channels[uid]?.subscriptions.insert(id)
                if subscribeErrors > 0 {
                    subscribeErrors -= 1
                    enqueue(uid, "{\"err\":\"no\",\"id\":\(id),\"response\":\"subscribe\"}")
                    continue
                }
                if holdWatchAck {
                    heldWatches.append((uid, id))
                } else {
                    enqueue(uid, "{\"id\":\(id),\"ok\":\"ok\",\"response\":\"subscribe\"}")
                }
                for event in subscribeTrailingEvents { enqueue(uid, event) }
            case "unsubscribe":
                channels[uid]?.subscriptions.remove(intValue(action["subscription"]))
            case "ack":
                let event = intValue(action["event-id"])
                if var channel = channels[uid], event > channel.acked {
                    channel.acked = event
                    channel.events.removeAll { $0.id <= event }
                    channels[uid] = channel
                }
            case "delete":
                channels[uid]?.deleted = true
                channels[uid]?.subscriptions.removeAll()
                silence(uid)
            default:
                break
            }
        }
    }

    private func enqueue(_ uid: String, _ body: String) {
        guard var channel = channels[uid] else { return }
        channel.events.append(ChanEvent(id: channel.next, body: body))
        channel.next += 1
        channels[uid] = channel
    }

    private func liveUID() -> String? {
        uidOrder.last { uid in
            channels[uid]?.deleted == false
        }
    }

    private func silence(_ uid: String) {
        for index in openStreams.indices where openStreams[index].uid == uid {
            openStreams[index].silent = true
        }
    }

    private func streamChannel(_ fd: Int32, _ plan: StreamPlan) {
        lock.lock()
        if registrationsToHold > 0 {
            registrationsToHold -= 1
            heldRegistrations.insert(fd)
            while !stopped && heldRegistrations.contains(fd) { lock.wait() }
        }
        if stopped {
            lock.unlock()
            closeOwnedSocket(fd)
            return
        }
        openStreams.append(OpenStream(
            fd: fd, uid: plan.uid,
            silent: channels[plan.uid]?.deleted != false, heartbeat: false
        ))
        if streamHeadersToHold > 0 {
            streamHeadersToHold -= 1
            heldStreamHeaders.insert(fd)
            while !stopped && heldStreamHeaders.contains(fd),
                  openStreams.contains(where: { $0.fd == fd }) { lock.wait() }
            heldStreamHeaders.remove(fd)
        }
        let canWrite = !stopped && openStreams.contains { $0.fd == fd }
        lock.unlock()
        defer {
            lock.lock()
            openStreams.removeAll { $0.fd == fd }
            lock.unlock()
            closeOwnedSocket(fd)
        }
        guard canWrite else { return }
        let header = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-cache\r\nConnection: keep-alive\r\n\r\n:\n"
        if !writeAll(fd, Data(header.utf8)) { return }
        lock.lock()
        if streamBodiesToHold > 0 {
            streamBodiesToHold -= 1
            heldStreamBodies.insert(fd)
            while !stopped && heldStreamBodies.contains(fd),
                  openStreams.contains(where: { $0.fd == fd }) { lock.wait() }
            heldStreamBodies.remove(fd)
        }
        lock.unlock()
        var cursor = plan.cursor
        var needResend = plan.resend && plan.cursor >= 0
        while true {
            lock.lock()
            if stopped {
                lock.unlock()
                return
            }
            guard let index = openStreams.firstIndex(where: { $0.fd == fd }) else {
                lock.unlock()
                return
            }
            if openStreams[index].silent {
                openStreams[index].heartbeat = false
                _ = lock.wait(until: Date().addingTimeInterval(0.2))
                lock.unlock()
                continue
            }
            let beat = openStreams[index].heartbeat
            openStreams[index].heartbeat = false
            let channel = channels[plan.uid]
            var outgoing: [String] = []
            if let channel {
                if needResend, let event = channel.events.first(where: { $0.id == cursor }) {
                    outgoing.append(frame(event))
                }
                needResend = false
                for event in channel.events where event.id > cursor {
                    outgoing.append(frame(event))
                    cursor = event.id
                }
            } else {
                needResend = false
            }
            if outgoing.isEmpty, !beat {
                _ = lock.wait(until: Date().addingTimeInterval(0.2))
                lock.unlock()
                continue
            }
            lock.unlock()
            if beat, !writeAll(fd, Data(":\n".utf8)) { return }
            for text in outgoing {
                if !writeAll(fd, Data(text.utf8)) { return }
            }
        }
    }

    private func frame(_ event: ChanEvent) -> String {
        "id: \(event.id)\ndata: \(event.body)\n\n"
    }

    private func sessionToken(_ cookie: String?) -> String? {
        guard let cookie else { return nil }
        let prefix = "urbauth-\(shipName)="
        guard cookie.hasPrefix(prefix) else { return nil }
        let value = String(cookie.dropFirst(prefix.count))
        guard validSessions[value] != nil else { return nil }
        return value
    }

    private func sessionIdentity(_ cookie: String?) -> String? {
        guard let token = sessionToken(cookie) else { return nil }
        return validSessions[token]
    }

    private func channelUID(_ path: String) -> String? {
        let prefix = "/~/channel/"
        guard path.hasPrefix(prefix) else { return nil }
        let uid = String(path.dropFirst(prefix.count))
        guard !uid.isEmpty, !uid.contains("/") else { return nil }
        return uid
    }

    private func pokeMarker(_ value: Any?) -> String {
        if let text = value as? String { return text }
        if let number = value as? NSNumber { return number.stringValue }
        guard let value, JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value),
              let text = String(data: data, encoding: .utf8)
        else { return "" }
        return text
    }

    private func intValue(_ value: Any?) -> Int {
        if let number = value as? Int { return number }
        if let number = value as? NSNumber { return number.intValue }
        return 0
    }

    private func readRequest(_ fd: Int32) -> RecordedRequest? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while data.range(of: Data("\r\n\r\n".utf8)) == nil {
            let count = buffer.withUnsafeMutableBytes { raw in
                read(fd, raw.baseAddress, raw.count)
            }
            if count <= 0 { return nil }
            data.append(buffer, count: count)
            if data.count > 1_000_000 { return nil }
        }
        guard let split = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: data[..<split.lowerBound], as: UTF8.self)
        let lines = head.split(separator: "\r\n", omittingEmptySubsequences: false)
        guard let start = lines.first else { return nil }
        let parts = start.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = String(line[..<colon]).lowercased()
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }
        let length = Int(headers["content-length"] ?? "") ?? 0
        var body = Data(data[split.upperBound...])
        while body.count < length {
            let count = buffer.withUnsafeMutableBytes { raw in
                read(fd, raw.baseAddress, raw.count)
            }
            if count <= 0 { break }
            body.append(buffer, count: count)
        }
        if body.count > length { body = body.prefix(length) }
        return RecordedRequest(
            method: String(parts[0]),
            path: String(parts[1]),
            headers: headers,
            body: String(decoding: body, as: UTF8.self),
            bodyData: body
        )
    }

    private func writeResponse(_ fd: Int32, _ response: FakeResponse) {
        let body = response.bodyData ?? Data(response.body.utf8)
        let reason = response.status == 204 ? "No Content" : "OK"
        var text = "HTTP/1.1 \(response.status) \(reason)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n"
        for (name, value) in response.headers {
            text += "\(name): \(value)\r\n"
        }
        text += "\r\n"
        _ = writeAll(fd, Data(text.utf8) + body)
    }

    private func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        var offset = 0
        let bytes = [UInt8](data)
        while offset < bytes.count {
            let wrote = bytes.withUnsafeBytes { raw in
                write(fd, raw.baseAddress! + offset, bytes.count - offset)
            }
            if wrote <= 0 { return false }
            offset += wrote
        }
        return true
    }
}

private struct OpenStream {
    var fd: Int32
    var uid: String
    var silent: Bool
    var heartbeat: Bool
}

private struct Channel {
    var identity: String
    var events: [ChanEvent] = []
    var next = 0
    var deleted = false
    var subscriptions: Set<Int> = []
    var latestSubscription: Int?
    var acked = -1
}

private struct HeldExchange {
    var fd: Int32
    var request: RecordedRequest
    var identity: String? = nil
}

private struct ChanEvent {
    var id: Int
    var body: String
}

private struct StreamPlan {
    var uid: String
    var cursor: Int
    var resend: Bool
}

private enum Route {
    case http(FakeResponse)
    case stream(StreamPlan)
}

private struct FakeResponse {
    var status: Int
    var headers: [(String, String)]
    var body: String
    var bodyData: Data? = nil
}

private let streamType: Int32 = {
    #if os(Linux)
    Int32(SOCK_STREAM.rawValue)
    #else
    SOCK_STREAM
    #endif
}()

private func shutdownBoth(_ fd: Int32) {
    #if os(Linux)
    _ = shutdown(fd, Int32(SHUT_RDWR))
    #else
    _ = shutdown(fd, SHUT_RDWR)
    #endif
}
