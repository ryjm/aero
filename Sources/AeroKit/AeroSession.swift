#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Foundation

public struct Subscription: Sendable {
    public let events: AsyncThrowingStream<ChannelEvent, Error>
    let watchAck: ChannelEvent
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
    private var authStrikes = 0
    private var recovering = false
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

    public var ship: Ship? {
        if case let .ready(auth) = phase { return auth.ship }
        return nil
    }

    public func login(code: String) async throws {
        if case .closed = phase { throw AeroError.closed }
        try await performLogin(code: code)
    }

    public func scry(app: String, path: ShipPath) async throws -> JSONValue {
        try Term.check(app)
        let wire = "/~/scry/\(app)\(path.wire).json"
        return try await withReauth {
            try await self.requestJSON(path: wire, method: "GET", body: nil)
        }
    }

    public func thread(
        desk: String,
        inputMark: String,
        name: String,
        outputMark: String,
        body: JSONValue
    ) async throws -> JSONValue {
        try Term.check(desk)
        try Term.check(inputMark)
        try Term.check(name)
        try Term.check(outputMark)
        let wire = "/spider/\(desk)/\(inputMark)/\(name)/\(outputMark)"
        return try await withReauth {
            try await self.requestJSON(path: wire, method: "POST", body: body)
        }
    }

    public func poke(app: String, mark: String, json: JSONValue, ship: Ship? = nil) async throws {
        try Term.check(app)
        try Term.check(mark)
        let id = try beginChannelAction()
        let target = try targetShip(ship)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            self.lanes.pokes[id] = continuation
            self.armPoke(id)
            Task {
                await self.dispatchPoke(id: id, app: app, mark: mark, json: json, ship: target)
            }
        }
    }

    public func subscribe(app: String, path: ShipPath, ship: Ship? = nil) async throws -> Subscription {
        try Term.check(app)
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
        lanes.open[id] = OpenSub(token: token, app: app, path: path.wire, ship: target, stream: continuation)
        lanes.tokens[token] = id
        let watchAck = try await withCheckedThrowingContinuation { (wait: CheckedContinuation<ChannelEvent, Error>) in
            self.lanes.watches[id] = wait
            let deadline = ContinuousClock.now + self.ackTimeout
            self.lanes.deadlines[id] = deadline
            self.armWatch(id, deadline: deadline)
            Task { await self.dispatchSubscribe(id: id, app: app, path: path.wire, ship: target) }
        }
        return Subscription(events: stream, watchAck: watchAck, token: token)
    }

    public func unsubscribe(_ subscription: Subscription) async throws {
        await removeSubscription(subscription.token, tellShip: true)
    }

    public func close() async {
        if case .closed = phase { return }
        let uid = channel?.uid
        let cookie = readyCookie
        generation += 1
        activeStream?.cancel()
        activeStream = nil
        sseTask?.cancel()
        sseTask = nil
        failLanes(AeroError.closed)
        channel = nil
        phase = .closed
        guard let uid, let cookie else { return }
        _ = try? await transport.send(
            path: "/~/channel/\(uid)",
            method: "PUT",
            cookie: cookie,
            body: JSONValue.array([.object(["action": .string("delete")])]).utf8(),
            contentType: "application/json"
        )
    }

    private var readyCookie: String? {
        if case let .ready(auth) = phase { return auth.cookie }
        return nil
    }

    private func performLogin(code: String) async throws {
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

    private func dispatchPoke(id: Int, app: String, mark: String, json: JSONValue, ship: String) async {
        do {
            let action: JSONValue = .object([
                "id": .int(Int64(id)),
                "action": .string("poke"),
                "ship": .string(ship),
                "app": .string(app),
                "mark": .string(mark),
                "json": json,
            ])
            try await put(channel?.uid ?? "", [action])
            startStreamIfNeeded()
        } catch AeroError.forbidden {
            let handled = await recover(forbidden: true)
            if !handled { abandonPoke(id, AeroError.forbidden) }
        } catch {
            abandonPoke(id, error)
        }
    }

    private func dispatchSubscribe(id: Int, app: String, path: String, ship: String) async {
        do {
            let action: JSONValue = .object([
                "id": .int(Int64(id)),
                "action": .string("subscribe"),
                "ship": .string(ship),
                "app": .string(app),
                "path": .string(path),
            ])
            try await put(channel?.uid ?? "", [action])
            startStreamIfNeeded()
        } catch AeroError.forbidden {
            let handled = await recover(forbidden: true)
            if !handled { abandonWatch(id, AeroError.forbidden) }
        } catch {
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
        _ = try await authed(
            path: "/~/channel/\(uid)",
            method: "PUT",
            body: JSONValue.array(actions).utf8(),
            contentType: "application/json"
        )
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
        guard let json = try? JSONValue.parse(frame.data), let event = try? ChannelEvent(json) else {
            if let pendingAck {
                Task { await self.putAck(uid: uid, eventID: pendingAck.eventID, previous: pendingAck.previous) }
            }
            return
        }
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
        if let pendingAck {
            Task { await self.putAck(uid: uid, eventID: pendingAck.eventID, previous: pendingAck.previous) }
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
        guard let continuation = lanes.watches.removeValue(forKey: id) else { return }
        lanes.timeouts[id]?.cancel()
        lanes.timeouts[id] = nil
        switch result {
        case .ok:
            continuation.resume(returning: .watchAck(id: id, result: .ok))
        case let .err(message):
            let sub = lanes.open.removeValue(forKey: id)
            if let token = sub?.token { lanes.tokens[token] = nil }
            continuation.resume(throwing: AeroError.subscribeRejected(message))
            sub?.stream.finish(throwing: AeroError.subscribeRejected(message))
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
        guard let wait = lanes.watches.removeValue(forKey: id) else { return }
        lanes.timeouts[id] = nil
        lanes.deadlines[id] = nil
        wait.resume(throwing: AeroError.subscribeTimedOut)
        lanes.open[id]?.stream.finish(throwing: AeroError.subscribeTimedOut)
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

    private func recover(forbidden: Bool) async -> Bool {
        if recovering { return false }
        recovering = true
        let resume = await replaceChannel(forbidden: forbidden)
        recovering = false
        if resume { startStreamIfNeeded() }
        return true
    }

    private func replaceChannel(forbidden: Bool) async -> Bool {
        if forbidden {
            if authStrikes >= 1 {
                failLanes(AeroError.forbidden)
                clearChannel()
                return false
            }
            authStrikes = 1
            guard case let .ready(auth) = phase else {
                failLanes(AeroError.notAuthenticated)
                return false
            }
            do {
                try await performLogin(code: auth.code)
            } catch {
                failLanes(error)
                return false
            }
        }
        guard case .ready = phase else {
            failLanes(AeroError.closed)
            return false
        }
        let previous = lanes.open
        let pending = lanes.watches
        let deadlines = lanes.deadlines
        for (id, continuation) in lanes.pokes {
            lanes.timeouts[id]?.cancel()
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
        generation += 1
        activeStream?.cancel()
        activeStream = nil
        sseTask = nil
        let uid = makeUID()
        channel = ChannelState(uid: uid, lastHeard: -1, lastAcked: -1, nextID: 0)
        for (oldID, sub) in previous.sorted(by: { $0.key < $1.key }) {
            channel?.nextID += 1
            let id = channel?.nextID ?? 1
            lanes.open[id] = sub
            lanes.tokens[sub.token] = id
            if let wait = pending[oldID] {
                lanes.watches[id] = wait
                let deadline = deadlines[oldID] ?? (ContinuousClock.now + ackTimeout)
                lanes.deadlines[id] = deadline
                armWatch(id, deadline: deadline)
            }
            let action: JSONValue = .object([
                "id": .int(Int64(id)),
                "action": .string("subscribe"),
                "ship": .string(sub.ship),
                "app": .string(sub.app),
                "path": .string(sub.path),
            ])
            do {
                try await put(uid, [action])
            } catch {
                if let wait = lanes.watches.removeValue(forKey: id) {
                    wait.resume(throwing: error)
                }
                lanes.open[id] = nil
                lanes.tokens[sub.token] = nil
                sub.stream.finish(throwing: error)
            }
        }
        return !lanes.open.isEmpty || !lanes.watches.isEmpty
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

    private func removeSubscription(_ token: UUID, tellShip: Bool) async {
        guard let id = lanes.tokens.removeValue(forKey: token) else { return }
        let sub = lanes.open.removeValue(forKey: id)
        lanes.watches[id]?.resume(throwing: CancellationError())
        lanes.watches[id] = nil
        sub?.stream.finish()
        guard tellShip, let uid = channel?.uid else { return }
        channel?.nextID += 1
        let actionID = channel?.nextID ?? id
        try? await put(uid, [.object([
            "id": .int(Int64(actionID)),
            "action": .string("unsubscribe"),
            "subscription": .int(Int64(id)),
        ])])
    }

    private func subscriberEnded(_ token: UUID) async {
        await removeSubscription(token, tellShip: true)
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
    var watches: [Int: CheckedContinuation<ChannelEvent, Error>] = [:]
    var timeouts: [Int: Task<Void, Never>] = [:]
    var open: [Int: OpenSub] = [:]
    var tokens: [UUID: Int] = [:]
    var deadlines: [Int: ContinuousClock.Instant] = [:]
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
