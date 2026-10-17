#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Foundation

public struct Subscription: Sendable {
    public let events: AsyncThrowingStream<ChannelEvent, Error>
    fileprivate let token: UUID
}

public actor AeroSession {
    private let transport: EyreTransport
    private let ackTimeout: Duration
    private let reconnectBaseMS: Int
    private let ackEvery: Int
    private var phase: Phase = .signedOut
    private var channel: ChannelState?
    private var lanes = LaneBook()
    private var generation = 0
    private var epoch = 0
    private var putsInFlight = 0
    private var putWaiters: [CheckedContinuation<Void, Never>] = []
    private var authStrikes = 0
    private var recovering = false
    private var recoveryCount = 0
    private var sseTask: Task<Void, Never>?
    private var activeStream: SSEConnection?

    public init(shipURL: URL) {
        self.init(shipURL: shipURL, ackTimeout: .seconds(30), reconnectBaseMS: 750, ackEvery: 20)
    }

    init(shipURL: URL, ackTimeout: Duration, reconnectBaseMS: Int, ackEvery: Int) {
        transport = EyreTransport(shipURL: shipURL)
        self.ackTimeout = ackTimeout
        self.reconnectBaseMS = reconnectBaseMS
        self.ackEvery = ackEvery
    }

    var openEventSessions: Int { transport.sessions.open }
    var recoveries: Int { recoveryCount }

    public var ship: Ship? {
        if case let .ready(auth) = phase { return auth.ship }
        return nil
    }

    public func login(code: String) async throws {
        if case .closed = phase { throw AeroError.closed }
        try await performLogin(code: code)
    }

    public func scry(app: Term, path: ShipPath) async throws -> JSONValue {
        let wire = "/~/scry/\(app.value)\(path.wire).json"
        return try await withReauth {
            try await self.requestJSON(path: wire, method: "GET", body: nil)
        }
    }

    public func thread(
        desk: Term,
        inputMark: Term,
        name: Term,
        outputMark: Term,
        body: JSONValue
    ) async throws -> JSONValue {
        let wire = "/spider/\(desk.value)/\(inputMark.value)/\(name.value)/\(outputMark.value)"
        return try await withReauth {
            try await self.requestJSON(path: wire, method: "POST", body: body)
        }
    }

    public func poke(app: Term, mark: Term, json: JSONValue, ship: Ship? = nil) async throws {
        let id = try beginChannelAction()
        let target = try targetShip(ship)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                self.lanes.pokes[id] = continuation
                self.armPoke(id)
                Task {
                    await self.dispatchPoke(id: id, app: app.value, mark: mark.value, json: json, ship: target)
                }
            }
        } onCancel: {
            Task { await self.abandonPoke(id, CancellationError()) }
        }
    }

    public func subscribe(app: Term, path: ShipPath, ship: Ship? = nil) async throws -> Subscription {
        let token = UUID()
        let (stream, continuation) = AsyncThrowingStream<ChannelEvent, Error>.makeStream()
        continuation.onTermination = { [token] _ in
            Task { await self.subscriberEnded(token) }
        }
        let id: Int
        let target: String
        do {
            id = try beginChannelAction()
            target = try targetShip(ship)
        } catch {
            continuation.finish(throwing: error)
            throw error
        }
        lanes.open[id] = OpenSub(token: token, app: app.value, path: path.wire, ship: target, stream: continuation)
        lanes.tokens[token] = id
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (wait: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    wait.resume(throwing: CancellationError())
                    continuation.finish(throwing: CancellationError())
                    return
                }
                self.lanes.watches[id] = wait
                self.lanes.awaitingAck.insert(id)
                let deadline = ContinuousClock.now + self.ackTimeout
                self.lanes.deadlines[id] = deadline
                self.armWatch(id, deadline: deadline)
                Task { await self.dispatchSubscribe(id: id, app: app.value, path: path.wire, ship: target) }
            }
        } onCancel: {
            Task { await self.abandonWatch(id, CancellationError()) }
        }
        return Subscription(events: stream, token: token)
    }

    public func unsubscribe(_ subscription: Subscription) async throws {
        try await removeSubscription(subscription.token, tellShip: true, strict: true)
    }

    public func close() async {
        if case .closed = phase { return }
        let uid = channel?.uid
        let cookie = readyCookie
        epoch += 1
        generation += 1
        activeStream?.cancel()
        activeStream = nil
        sseTask?.cancel()
        sseTask = nil
        failLanes(AeroError.closed)
        channel = nil
        phase = .closed
        while putsInFlight > 0 {
            await withCheckedContinuation { (wait: CheckedContinuation<Void, Never>) in
                self.putWaiters.append(wait)
            }
        }
        guard let uid, let cookie else { return }
        await deleteChannel(uid: uid, cookie: cookie)
    }

    private func deleteChannel(uid: String, cookie: String) async {
        let body = JSONValue.array([.object(["action": .string("delete")])]).utf8()
        for _ in 0..<2 {
            do {
                _ = try await transport.send(
                    path: "/~/channel/\(uid)",
                    method: "PUT",
                    cookie: cookie,
                    body: body,
                    contentType: "application/json"
                )
                return
            } catch {
                continue
            }
        }
    }

    private var readyCookie: String? {
        if case let .ready(auth) = phase { return auth.cookie }
        return nil
    }

    private func performLogin(code: String) async throws {
        if case .closed = phase { throw AeroError.closed }
        let epoch = self.epoch
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-")
        let encoded = code.addingPercentEncoding(withAllowedCharacters: allowed) ?? code
        let response = try await transport.send(
            path: "/~/login",
            method: "POST",
            cookie: nil,
            body: Data("password=\(encoded)".utf8),
            contentType: "application/x-www-form-urlencoded"
        )
        guard (200..<300).contains(response.status) else {
            throw AeroError.loginRejected(status: response.status)
        }
        guard let header = response.header("set-cookie"), let cookie = SessionCookie(setCookie: header) else {
            throw AeroError.invalidShip(response.header("set-cookie") ?? "")
        }
        guard self.epoch == epoch else { throw AeroError.closed }
        phase = .ready(Auth(ship: cookie.ship, cookie: cookie.headerValue, code: code))
    }

    private func requestJSON(path: String, method: String, body: JSONValue?) async throws -> JSONValue {
        let response = try await authed(
            path: path,
            method: method,
            body: body?.utf8(),
            contentType: body == nil ? nil : "application/json"
        )
        if response.body.isEmpty { return .null }
        return try JSONValue.parse(response.body)
    }

    private func authed(
        path: String,
        method: String,
        body: Data?,
        contentType: String?,
        extra: [String: String] = [:]
    ) async throws -> HTTPResult {
        guard case let .ready(auth) = phase else {
            throw AeroError.notAuthenticated
        }
        let response = try await transport.send(
            path: path,
            method: method,
            cookie: auth.cookie,
            body: body,
            contentType: contentType,
            extra: extra
        )
        switch response.status {
        case 200..<300:
            return response
        case 401:
            throw AeroError.unauthorized
        case 403:
            throw AeroError.forbidden
        default:
            throw AeroError.http(status: response.status, body: Self.snippet(response.body))
        }
    }

    private func withReauth<T: Sendable>(_ body: @Sendable () async throws -> T) async throws -> T {
        do {
            return try await body()
        } catch AeroError.forbidden {
            guard case let .ready(auth) = phase else { throw AeroError.notAuthenticated }
            try await performLogin(code: auth.code)
            return try await body()
        }
    }

    private func dispatchPoke(
        id: Int,
        app: String,
        mark: String,
        json: JSONValue,
        ship: String,
        retried: Bool = false
    ) async {
        let generation = self.generation
        let uid = channel?.uid ?? ""
        guard lanes.pokes[id] != nil else { return }
        do {
            let action: JSONValue = .object([
                "id": .int(Int64(id)),
                "action": .string("poke"),
                "ship": .string(ship),
                "app": .string(app),
                "mark": .string(mark),
                "json": json,
            ])
            try await put(uid, [action])
            guard self.generation == generation, channel?.uid == uid else { return }
            startStreamIfNeeded()
        } catch AeroError.forbidden {
            guard self.generation == generation, channel?.uid == uid else { return }
            if retried {
                abandonPoke(id, AeroError.forbidden)
                return
            }
            let outcome = await recover(forbidden: true, keepPoke: id)
            guard let pokeID = outcome.pokeID else { return }
            await dispatchPoke(id: pokeID, app: app, mark: mark, json: json, ship: ship, retried: true)
        } catch {
            guard self.generation == generation, channel?.uid == uid else { return }
            abandonPoke(id, error)
        }
    }

    private func dispatchSubscribe(id: Int, app: String, path: String, ship: String) async {
        let generation = self.generation
        let uid = channel?.uid ?? ""
        guard lanes.watches[id] != nil || lanes.open[id] != nil else { return }
        do {
            let action: JSONValue = .object([
                "id": .int(Int64(id)),
                "action": .string("subscribe"),
                "ship": .string(ship),
                "app": .string(app),
                "path": .string(path),
            ])
            try await put(uid, [action])
            guard self.generation == generation, channel?.uid == uid else { return }
            startStreamIfNeeded()
        } catch AeroError.forbidden {
            guard self.generation == generation, channel?.uid == uid else { return }
            if recovering {
                abandonWatch(id, AeroError.forbidden)
                return
            }
            _ = await recover(forbidden: true)
        } catch {
            guard self.generation == generation, channel?.uid == uid else { return }
            abandonWatch(id, error)
        }
    }

    private func abandonPoke(_ id: Int, _ error: Error) {
        guard let continuation = lanes.pokes.removeValue(forKey: id) else { return }
        lanes.timeouts[id]?.cancel()
        lanes.timeouts[id] = nil
        continuation.resume(throwing: error)
    }

    private func abandonWatch(_ id: Int, _ error: Error) {
        lanes.timeouts[id]?.cancel()
        lanes.timeouts[id] = nil
        lanes.awaitingAck.remove(id)
        let sub = lanes.open.removeValue(forKey: id)
        if let token = sub?.token { lanes.tokens[token] = nil }
        sub?.stream.finish(throwing: error)
        guard let wait = lanes.watches.removeValue(forKey: id) else { return }
        wait.resume(throwing: error)
    }

    private func beginChannelAction() throws -> Int {
        if case .closed = phase { throw AeroError.closed }
        guard case .ready = phase else { throw AeroError.notAuthenticated }
        if channel == nil {
            generation += 1
            channel = ChannelState(uid: makeUID(), lastHeard: -1, lastAcked: -1, nextID: 0)
        }
        channel?.nextID += 1
        return channel?.nextID ?? 1
    }

    private func targetShip(_ ship: Ship?) throws -> String {
        if let ship { return ship.bare }
        guard case let .ready(auth) = phase else { throw AeroError.notAuthenticated }
        return auth.bare
    }

    private func put(_ uid: String, _ actions: [JSONValue]) async throws {
        guard !uid.isEmpty else { throw AeroError.channelReset }
        guard case .ready = phase else { throw AeroError.closed }
        putsInFlight += 1
        defer { finishPut() }
        _ = try await authed(
            path: "/~/channel/\(uid)",
            method: "PUT",
            body: JSONValue.array(actions).utf8(),
            contentType: "application/json"
        )
    }

    private func finishPut() {
        putsInFlight -= 1
        guard putsInFlight == 0 else { return }
        let waiters = putWaiters
        putWaiters.removeAll()
        for waiter in waiters {
            waiter.resume()
        }
    }

    private func startStreamIfNeeded() {
        guard sseTask == nil, let uid = channel?.uid else { return }
        guard case .ready = phase else { return }
        let generation = self.generation
        sseTask = Task { await self.streamLoop(uid: uid, generation: generation) }
    }

    private func streamLoop(uid: String, generation: Int) async {
        var attempt = 0
        defer {
            if self.generation == generation {
                sseTask = nil
            }
        }
        while self.generation == generation {
            let end = await readOnce(uid: uid, generation: generation)
            if self.generation != generation { return }
            switch end {
            case let .dropped(received):
                attempt = received ? 1 : attempt + 1
            case let .status(code) where code == 404 || code == 500:
                _ = await recover(forbidden: false)
                return
            case let .status(code) where code == 403:
                _ = await recover(forbidden: true)
                return
            case .cancelled:
                return
            case .status:
                attempt += 1
            }
            do {
                try await Task.sleep(for: backoff(attempt))
            } catch {
                return
            }
        }
    }

    private func readOnce(uid: String, generation: Int) async -> StreamEnd {
        guard case let .ready(auth) = phase, let channel else { return .cancelled }
        var extra: [String: String] = [:]
        if channel.lastHeard >= 0 {
            extra["Last-Event-ID"] = String(channel.lastHeard)
        }
        let request: URLRequest
        do {
            request = try transport.makeRequest(
                path: "/~/channel/\(uid)",
                method: "GET",
                cookie: auth.cookie,
                body: nil,
                contentType: nil,
                extra: extra
            )
        } catch {
            return .cancelled
        }
        let connection = transport.stream(request)
        activeStream = connection
        var parser = SSEParser()
        var status = 0
        var received = false
        for await signal in connection.signals {
            if self.generation != generation {
                connection.cancel()
                return .cancelled
            }
            switch signal {
            case let .status(code):
                status = code
                if code != 200 {
                    connection.cancel()
                    return .status(code)
                }
            case let .data(chunk):
                if self.generation != generation {
                    connection.cancel()
                    return .cancelled
                }
                for frame in parser.append(chunk) {
                    received = true
                    apply(frame)
                }
            case .done:
                if activeStream === connection { activeStream = nil }
                return status == 200 || status == 0 ? .dropped(received: received) : .status(status)
            }
        }
        return .dropped(received: received)
    }

    private func apply(_ frame: (id: String, data: Data)) {
        guard let eventID = Int(frame.id), var channel, eventID > channel.lastHeard else { return }
        channel.lastHeard = eventID
        authStrikes = 0
        // tlon-apps acks when the gap since the last ack is more than 20.
        // Eyre clogs a subscription at 50 unacked facts once that ack is 30s old.
        let uid = channel.uid
        var pendingAck: (eventID: Int, previous: Int)?
        if eventID - channel.lastAcked > ackEvery {
            pendingAck = (eventID, channel.lastAcked)
            channel.lastAcked = eventID
        }
        self.channel = channel
        do {
            let json = try JSONValue.parse(frame.data)
            let event = try ChannelEvent(json)
            deliver(event)
        } catch {
            for id in Array(lanes.open.keys) {
                lanes.awaitingAck.remove(id)
                let sub = lanes.open.removeValue(forKey: id)
                if let token = sub?.token { lanes.tokens[token] = nil }
                sub?.stream.finish(throwing: error)
            }
            for (id, wait) in lanes.watches {
                lanes.timeouts[id]?.cancel()
                lanes.timeouts[id] = nil
                wait.resume(throwing: error)
            }
            lanes.watches.removeAll()
        }
        if let pendingAck {
            Task { await self.putAck(uid: uid, eventID: pendingAck.eventID, previous: pendingAck.previous) }
        }
    }

    private func deliver(_ event: ChannelEvent) {
        switch event {
        case let .pokeAck(id, result):
            finishPoke(id, result: result)
        case let .watchAck(id, result):
            finishWatch(id, result: result)
        case let .fact(id, json, mark):
            lanes.open[id]?.stream.yield(.fact(id: id, json: json, mark: mark))
        case let .kick(id):
            let sub = lanes.open.removeValue(forKey: id)
            if let token = sub?.token { lanes.tokens[token] = nil }
            lanes.watches[id] = nil
            sub?.stream.yield(.kick(id: id))
            sub?.stream.finish()
        }
    }

    private func finishPoke(_ id: Int, result: ChannelEvent.Ack) {
        guard let continuation = lanes.pokes.removeValue(forKey: id) else { return }
        lanes.timeouts[id]?.cancel()
        lanes.timeouts[id] = nil
        switch result {
        case .ok:
            continuation.resume()
        case let .err(message):
            continuation.resume(throwing: AeroError.pokeRejected(message))
        }
    }

    private func finishWatch(_ id: Int, result: ChannelEvent.Ack) {
        lanes.timeouts[id]?.cancel()
        lanes.timeouts[id] = nil
        lanes.deadlines[id] = nil
        lanes.awaitingAck.remove(id)
        let continuation = lanes.watches.removeValue(forKey: id)
        switch result {
        case .ok:
            continuation?.resume()
        case let .err(message):
            let sub = lanes.open.removeValue(forKey: id)
            if let token = sub?.token { lanes.tokens[token] = nil }
            let error = AeroError.subscribeRejected(message)
            continuation?.resume(throwing: error)
            sub?.stream.finish(throwing: error)
        }
    }

    private func armPoke(_ id: Int) {
        let generation = self.generation
        let limit = ackTimeout
        lanes.timeouts[id] = Task {
            do {
                try await Task.sleep(for: limit)
            } catch {
                return
            }
            await self.timeoutPoke(generation: generation, id: id)
        }
    }

    private func armWatch(_ id: Int, deadline: ContinuousClock.Instant) {
        let generation = self.generation
        let remaining = deadline - ContinuousClock.now
        lanes.timeouts[id] = Task {
            if remaining > .zero {
                do {
                    try await Task.sleep(for: remaining)
                } catch {
                    return
                }
            }
            await self.timeoutWatch(generation: generation, id: id)
        }
    }

    private func timeoutPoke(generation: Int, id: Int) {
        guard self.generation == generation else { return }
        guard let continuation = lanes.pokes.removeValue(forKey: id) else { return }
        lanes.timeouts[id] = nil
        lanes.deadlines[id] = nil
        continuation.resume(throwing: AeroError.pokeTimedOut)
    }

    private func timeoutWatch(generation: Int, id: Int) {
        guard self.generation == generation else { return }
        let wait = lanes.watches.removeValue(forKey: id)
        let waiting = lanes.awaitingAck.remove(id) != nil
        guard wait != nil || waiting else { return }
        lanes.timeouts[id] = nil
        lanes.deadlines[id] = nil
        let sub = lanes.open.removeValue(forKey: id)
        if let token = sub?.token { lanes.tokens[token] = nil }
        wait?.resume(throwing: AeroError.subscribeTimedOut)
        sub?.stream.finish(throwing: AeroError.subscribeTimedOut)
    }

    private func putAck(uid: String, eventID: Int, previous: Int) async {
        guard channel?.uid == uid else { return }
        do {
            try await put(uid, [.object([
                "action": .string("ack"),
                "event-id": .int(Int64(eventID)),
            ])])
        } catch {
            if self.channel?.uid == uid, self.channel?.lastAcked == eventID {
                self.channel?.lastAcked = previous
            }
        }
    }

    private struct ChannelReplacement {
        var pokeID: Int?
        var planted: Bool
    }

    private func recover(forbidden: Bool, keepPoke: Int? = nil) async -> ChannelReplacement {
        if recovering { return ChannelReplacement(pokeID: nil, planted: false) }
        recovering = true
        let outcome = await replaceChannel(forbidden: forbidden, keepPoke: keepPoke)
        recovering = false
        recoveryCount += 1
        // A channel GET before the first successful PUT is a 404, and that 404
        // would tear down the replacement the PUT is about to join.
        if outcome.planted, channel != nil, case .ready = phase {
            startStreamIfNeeded()
        }
        return outcome
    }

    private func replaceChannel(forbidden: Bool, keepPoke: Int?) async -> ChannelReplacement {
        let kept = keepPoke.flatMap { lanes.pokes.removeValue(forKey: $0) }
        if let keepPoke {
            lanes.timeouts[keepPoke]?.cancel()
            lanes.timeouts[keepPoke] = nil
        }
        let retiring = channel?.uid
        let retiringCookie = readyCookie
        if let retiring, let retiringCookie {
            await deleteChannel(uid: retiring, cookie: retiringCookie)
        }
        if forbidden {
            if authStrikes >= 1 {
                kept?.resume(throwing: AeroError.forbidden)
                failLanes(AeroError.forbidden)
                clearChannel()
                return ChannelReplacement(pokeID: nil, planted: false)
            }
            authStrikes = 1
            guard case let .ready(auth) = phase else {
                kept?.resume(throwing: AeroError.notAuthenticated)
                failLanes(AeroError.notAuthenticated)
                return ChannelReplacement(pokeID: nil, planted: false)
            }
            do {
                try await performLogin(code: auth.code)
            } catch {
                kept?.resume(throwing: error)
                failLanes(error)
                return ChannelReplacement(pokeID: nil, planted: false)
            }
        }
        guard case .ready = phase else {
            kept?.resume(throwing: AeroError.closed)
            failLanes(AeroError.closed)
            return ChannelReplacement(pokeID: nil, planted: false)
        }
        let previous = lanes.open
        let pending = lanes.watches
        let deadlines = lanes.deadlines
        for (_, continuation) in lanes.pokes {
            continuation.resume(throwing: AeroError.channelReset)
        }
        for (_, timeout) in lanes.timeouts {
            timeout.cancel()
        }
        lanes.pokes.removeAll()
        lanes.timeouts.removeAll()
        lanes.deadlines.removeAll()
        lanes.watches.removeAll()
        lanes.open.removeAll()
        lanes.tokens.removeAll()
        lanes.awaitingAck.removeAll()
        generation += 1
        activeStream?.cancel()
        activeStream = nil
        sseTask = nil
        let uid = makeUID()
        channel = ChannelState(uid: uid, lastHeard: -1, lastAcked: -1, nextID: 0)
        var plan: [(id: Int, sub: OpenSub)] = []
        for (oldID, sub) in previous.sorted(by: { $0.key < $1.key }) {
            channel?.nextID += 1
            let id = channel?.nextID ?? 1
            lanes.open[id] = sub
            lanes.tokens[sub.token] = id
            lanes.awaitingAck.insert(id)
            let deadline = deadlines[oldID] ?? (ContinuousClock.now + ackTimeout)
            lanes.deadlines[id] = deadline
            if let wait = pending[oldID] {
                lanes.watches[id] = wait
            }
            armWatch(id, deadline: deadline)
            plan.append((id, sub))
        }
        var pokeID: Int?
        if let kept {
            channel?.nextID += 1
            let id = channel?.nextID ?? 1
            lanes.pokes[id] = kept
            armPoke(id)
            pokeID = id
        }
        let generation = self.generation
        var planted = false
        for item in plan {
            guard lanes.tokens[item.sub.token] == item.id else { continue }
            guard self.generation == generation, channel?.uid == uid else {
                return ChannelReplacement(pokeID: pokeID, planted: planted)
            }
            let action: JSONValue = .object([
                "id": .int(Int64(item.id)),
                "action": .string("subscribe"),
                "ship": .string(item.sub.ship),
                "app": .string(item.sub.app),
                "path": .string(item.sub.path),
            ])
            do {
                try await put(uid, [action])
                planted = true
                if lanes.tokens[item.sub.token] != item.id, channel?.uid == uid {
                    try? await sendUnsubscribe(uid: uid, subscription: item.id)
                }
            } catch {
                guard lanes.tokens[item.sub.token] == item.id else { continue }
                lanes.awaitingAck.remove(item.id)
                lanes.timeouts[item.id]?.cancel()
                lanes.timeouts[item.id] = nil
                if let wait = lanes.watches.removeValue(forKey: item.id) {
                    wait.resume(throwing: error)
                }
                lanes.open[item.id] = nil
                lanes.tokens[item.sub.token] = nil
                item.sub.stream.finish(throwing: error)
            }
        }
        return ChannelReplacement(pokeID: pokeID, planted: planted)
    }

    private func sendUnsubscribe(uid: String, subscription: Int) async throws {
        channel?.nextID += 1
        let actionID = channel?.nextID ?? subscription
        try await put(uid, [.object([
            "id": .int(Int64(actionID)),
            "action": .string("unsubscribe"),
            "subscription": .int(Int64(subscription)),
        ])])
    }

    private func clearChannel() {
        generation += 1
        activeStream?.cancel()
        activeStream = nil
        sseTask = nil
        channel = nil
    }

    private func failLanes(_ error: Error) {
        for timeout in lanes.timeouts.values {
            timeout.cancel()
        }
        lanes.timeouts.removeAll()
        lanes.deadlines.removeAll()
        lanes.awaitingAck.removeAll()
        for (_, continuation) in lanes.pokes {
            continuation.resume(throwing: error)
        }
        lanes.pokes.removeAll()
        for (_, continuation) in lanes.watches {
            continuation.resume(throwing: error)
        }
        lanes.watches.removeAll()
        for (_, sub) in lanes.open {
            sub.stream.finish(throwing: error)
        }
        lanes.open.removeAll()
        lanes.tokens.removeAll()
    }

    private func removeSubscription(_ token: UUID, tellShip: Bool, strict: Bool) async throws {
        guard let id = lanes.tokens[token] else { return }
        if strict {
            guard let uid = channel?.uid else { throw AeroError.closed }
            try await sendUnsubscribe(uid: uid, subscription: id)
            guard lanes.tokens[token] == id else { return }
        }
        lanes.tokens[token] = nil
        lanes.awaitingAck.remove(id)
        let sub = lanes.open.removeValue(forKey: id)
        lanes.timeouts[id]?.cancel()
        lanes.timeouts[id] = nil
        lanes.watches[id]?.resume(throwing: CancellationError())
        lanes.watches[id] = nil
        sub?.stream.finish()
        guard !strict, tellShip, let uid = channel?.uid else { return }
        try? await sendUnsubscribe(uid: uid, subscription: id)
    }

    private func subscriberEnded(_ token: UUID) async {
        try? await removeSubscription(token, tellShip: true, strict: false)
    }

    private func backoff(_ attempt: Int) -> Duration {
        let shift = min(max(attempt - 1, 0), 6)
        let delay = min(5000, reconnectBaseMS * (1 << shift))
        return .milliseconds(delay)
    }

    private func makeUID() -> String {
        let seconds = Int(Date().timeIntervalSince1970)
        let hex = (0..<6).map { _ in String(Int.random(in: 0...15), radix: 16) }.joined()
        return "\(seconds)-\(hex)"
    }

    private static func snippet(_ data: Data) -> String {
        String(decoding: data.prefix(180), as: UTF8.self)
    }
}

private enum Phase: Sendable {
    case signedOut
    case ready(Auth)
    case closed
}

private struct Auth: Sendable {
    var ship: Ship
    var cookie: String
    var code: String

    var bare: String { ship.bare }
}

private struct ChannelState: Sendable {
    var uid: String
    var lastHeard: Int
    var lastAcked: Int
    var nextID: Int
}

private struct OpenSub {
    var token: UUID
    var app: String
    var path: String
    var ship: String
    var stream: AsyncThrowingStream<ChannelEvent, Error>.Continuation
}

private final class LaneBook {
    var pokes: [Int: CheckedContinuation<Void, Error>] = [:]
    var watches: [Int: CheckedContinuation<Void, Error>] = [:]
    var timeouts: [Int: Task<Void, Never>] = [:]
    var open: [Int: OpenSub] = [:]
    var tokens: [UUID: Int] = [:]
    var deadlines: [Int: ContinuousClock.Instant] = [:]
    var awaitingAck: Set<Int> = []
}

private enum StreamEnd {
    case dropped(received: Bool)
    case status(Int)
    case cancelled
}

private struct SSEParser {
    private var buffer = Data()
    private var eventID: String?
    private var payload = Data()

    mutating func append(_ chunk: Data) -> [(id: String, data: Data)] {
        buffer.append(chunk)
        var frames: [(id: String, data: Data)] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            var line = Data(buffer[..<newline])
            buffer.removeSubrange(...newline)
            if line.last == 0x0D { line.removeLast() }
            if line.isEmpty {
                if let eventID, !payload.isEmpty {
                    frames.append((eventID, payload))
                }
                eventID = nil
                payload.removeAll(keepingCapacity: true)
                continue
            }
            if line.first == UInt8(ascii: ":") { continue }
            if line.starts(with: Data("id:".utf8)) {
                eventID = text(line.dropFirst(3))
            } else if line.starts(with: Data("data:".utf8)) {
                var body = line.dropFirst(5)
                if body.first == UInt8(ascii: " ") { body = body.dropFirst() }
                if !payload.isEmpty { payload.append(0x0A) }
                payload.append(contentsOf: body)
            }
        }
        return frames
    }

    private func text(_ bytes: Data.SubSequence) -> String {
        String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespaces)
    }
}
