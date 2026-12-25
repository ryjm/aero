#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Foundation

public struct Subscription: Sendable {
    public let events: AsyncThrowingStream<ChannelEvent, Error>
    let token: UUID

    /// Names this subscription to a form that may be sent only while it is live (`ShipRequest.postOnce`).
    public var id: ID { ID(token: token) }

    public struct ID: Hashable, Sendable {
        let token: UUID
    }

    public init(events: AsyncThrowingStream<ChannelEvent, Error>) {
        self.init(events: events, token: UUID())
    }

    init(events: AsyncThrowingStream<ChannelEvent, Error>, token: UUID) {
        self.events = events
        self.token = token
    }
}

public struct Urbauth: Equatable, Sendable, CustomStringConvertible, CustomReflectable {
    public let name: String
    public let value: String

    init(name: String, value: String) {
        self.name = name
        self.value = value
    }

    public var description: String {
        "Urbauth(\(name))"
    }

    public var customMirror: Mirror {
        Mirror(self, children: ["name": name], displayStyle: .struct)
    }
}

protocol AckTimerClock: Sendable {
    var now: ContinuousClock.Instant { get }
    func sleep(until deadline: ContinuousClock.Instant) async throws
}

private struct ContinuousAckTimerClock: AckTimerClock {
    var now: ContinuousClock.Instant { ContinuousClock.now }

    func sleep(until deadline: ContinuousClock.Instant) async throws {
        try await Task.sleep(until: deadline, clock: .continuous)
    }
}

public actor AeroSession {
    private static let retryLimit = 5
    private let transport: EyreTransport
    private let ackClock: any AckTimerClock
    private let ackTimeout: Duration
    private let watchAckCap: Duration
    private let reconnectBaseMS: Int
    private let reconnectCapMS: Int
    private let ackEvery: Int
    private let idleLimit: Duration
    private let eventLimits: SSEParser.Limits
    private let watchdogs = WatchdogTasks()
    private let closeTimeout: Duration
    private let recoveryCompletion: (@Sendable () async -> Void)?
    private let recoveryStarting: (@Sendable () async -> Void)?
    /// Runs while a finished read of a stream is being torn down (tests hold it there).
    private let streamTeardown: (@Sendable () async -> Void)?
    private var phase: Phase = .signedOut
    private var live: Incarnation?
    private var watches: [UUID: Watch] = [:]
    private var pokes: [UUID: PokeOp] = [:]
    private(set) var timers: [UUID: Task<Void, Never>] = [:]
    private var recoveryTask: Task<Void, Never>?
    private var closeTask: Task<Void, Never>?
    private var closeAttempt: CloseAttempt?
    private var queuedFailure: (auth: Auth?, failure: AeroError)?
    private var loginJoins = 0
    private var refreshFlight: RefreshFlight?
    private var loginsInFlight = 0
    private var recoveryCount = 0
    private var pendingDeletes: [Incarnation] = []
    private var streamBytes = 0
    private var malformedRetriesRemaining = AeroSession.retryLimit
    private var awaitingReplacement: [CheckedContinuation<Void, Never>] = []

    public init(shipURL: URL) {
        self.init(shipURL: shipURL, ackTimeout: .seconds(30), reconnectBaseMS: 750, ackEvery: 20)
    }

    init(
        shipURL: URL,
        ackTimeout: Duration,
        firstAckCap: Duration? = nil,
        ackClock: any AckTimerClock = ContinuousAckTimerClock(),
        reconnectBaseMS: Int,
        reconnectCapMS: Int = 5000,
        ackEvery: Int,
        idleLimit: Duration = .seconds(45),
        eventLimits: SSEParser.Limits = SSEParser.Limits(),
        recoveryCompletion: (@Sendable () async -> Void)? = nil,
        closeTimeout: Duration = .seconds(30),
        recoveryStarting: (@Sendable () async -> Void)? = nil,
        streamTeardown: (@Sendable () async -> Void)? = nil
    ) {
        precondition(idleLimit > .zero)
        precondition(closeTimeout > .zero)
        transport = EyreTransport(shipURL: shipURL)
        self.ackClock = ackClock
        self.ackTimeout = ackTimeout
        watchAckCap = firstAckCap ?? ackTimeout * 3
        precondition(watchAckCap > .zero)
        self.reconnectBaseMS = reconnectBaseMS
        self.reconnectCapMS = reconnectCapMS
        self.ackEvery = ackEvery
        self.idleLimit = idleLimit
        self.eventLimits = eventLimits
        self.closeTimeout = closeTimeout
        self.recoveryCompletion = recoveryCompletion
        self.recoveryStarting = recoveryStarting
        self.streamTeardown = streamTeardown
    }

    var openEventSessions: Int { transport.sessions.open }
    var invalidatedEventSessions: Int { transport.sessions.invalidated }
    var recoveries: Int { recoveryCount }
    var sharedLogins: Int { loginJoins }
    var pendingCleanups: Int { pendingDeletes.count }
    var activeWatchdogs: Int { watchdogs.active }
    var receivedStreamBytes: Int { streamBytes }
    var malformedAllowance: Int { malformedRetriesRemaining }
    var parkedWork: Int { awaitingReplacement.count }
    var closeWaiterCount: Int { closeAttempt?.waiters.count ?? 0 }
    var queuedAuthRecovery: Bool { queuedFailure?.auth != nil }
    private(set) var pendingSubscribeAttempts = 0
    var deferredUnsubscribes: Int {
        watches.values.reduce(0) { $0 + $1.unsubscribeWaiters.count }
    }
    var acceptedPokeCount: Int {
        pokes.values.lazy.filter { !$0.finished && $0.attempt == .accepted }.count
    }

    public var ship: Ship? {
        if case let .ready(auth) = phase { return auth.ship }
        return nil
    }

    public func urbauth() -> Urbauth? {
        guard case let .ready(auth) = phase else { return nil }
        guard let split = auth.cookie.firstIndex(of: "=") else { return nil }
        let name = String(auth.cookie[..<split])
        let value = String(auth.cookie[auth.cookie.index(after: split)...])
        return Urbauth(name: name, value: value)
    }

    var isSettled: Bool { recoveryTask == nil && loginsInFlight == 0 }

    public func login(code: String) async throws {
        if case .closed = phase { throw AeroError.closed }
        if case .closing = phase { throw AeroError.closed }
        try await performLogin(code: code)
    }

    public func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse {
        let method: String
        let body: Data?
        let contentType: String?
        switch request {
        case .get:
            method = "GET"
            body = nil
            contentType = nil
        case let .postJSON(json):
            method = "POST"
            body = json.utf8()
            contentType = "application/json"
        case let .post(data, type), let .postOnce(data, type, _):
            method = "POST"
            body = data
            contentType = type
        case .delete:
            method = "DELETE"
            body = nil
            contentType = nil
        case let .deleteJSON(json):
            method = "DELETE"
            body = json.utf8()
            contentType = "application/json"
        }
        let target = route.target
        let once: Bool
        let requiredWatch: Subscription.ID?
        if case let .postOnce(_, _, watch) = request {
            once = true
            requiredWatch = watch
        } else {
            once = false
            requiredWatch = nil
        }
        return try await withReauth(preservingCancellation: true, sendingOnce: once) { auth, attempt in
            let response: HTTPResult
            do {
                response = try await self.sendAuthed(
                    path: target,
                    method: method,
                    body: body,
                    contentType: contentType,
                    redirects: false,
                    preserveNetworkError: true,
                    sendingOnce: once,
                    requiring: requiredWatch,
                    auth: auth
                )
            } catch let error as AeroError {
                throw error
            } catch let error as ShipRequestNotSent {
                throw error
            } catch {
                if Task.isCancelled || (error as? URLError)?.code == .cancelled {
                    throw CancellationError()
                }
                throw AeroError.http(status: 0, body: "")
            }
            if (300..<400).contains(response.status),
               let location = response.header("location"),
               await self.isLoginRedirect(location, from: target) {
                throw AeroError.unauthorized
            }
            if response.status == 401 { throw AeroError.unauthorized }
            if response.status == 403, attempt == .initial { throw AeroError.forbidden }
            return ShipResponse(status: response.status, contentType: response.header("content-type"), body: response.body)
        }
    }

    public func scry(app: Term, path: ShipPath) async throws -> JSONValue {
        let wire = "/~/scry/\(app.value)\(path.wire).json"
        return try await withReauth { auth in
            try await self.requestJSON(path: wire, method: "GET", body: nil, auth: auth)
        }
    }

    public func fetchJSON(path: ShipPath) async throws -> JSONValue {
        return try await withReauth { auth in
            try await self.requestJSON(path: path.wire, method: "GET", body: nil, redirects: false, auth: auth)
        }
    }

    public func charges() async throws -> [Charge] {
        try AeroKit.charges(in: try await scry(app: try Term("docket"), path: try ShipPath("/charges")))
    }

    public func nativeManifest(for charge: Charge) async throws -> NativeManifest? {
        guard let path = charge.manifestPath else { return nil }
        return try await withReauth { auth in
            try await self.readManifest(path: path, auth: auth)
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
        return try await withReauth { auth in
            try await self.requestJSON(path: wire, method: "POST", body: body, auth: auth)
        }
    }

    public func poke(app: Term, mark: Term, json: JSONValue, ship: Ship? = nil) async throws {
        try admit()
        let token = UUID()
        let poke = PokeOp(
            token: token,
            app: app.value,
            mark: mark.value,
            ship: try targetShip(ship),
            json: json,
            deadline: ackClock.now + ackTimeout
        )
        pokes[token] = poke
        armTimer(token, deadline: poke.deadline, poke: true)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    self.failPoke(poke, CancellationError())
                    continuation.resume(throwing: CancellationError())
                    return
                }
                poke.wait = continuation
                Task { await self.sendPoke(token) }
            }
        } onCancel: {
            Task { await self.cancelPoke(token) }
        }
    }

    public func subscribe(app: Term, path: ShipPath, ship: Ship? = nil) async throws -> Subscription {
        try admit()
        let token = UUID()
        let (stream, continuation) = AsyncThrowingStream<ChannelEvent, Error>.makeStream()
        continuation.onTermination = { [token] _ in
            Task { await self.subscriberEnded(token) }
        }
        let acceptedAt = ackClock.now
        let watch = Watch(
            token: token,
            app: app.value,
            path: path.wire,
            ship: try targetShip(ship),
            events: continuation,
            ackCapDeadline: acceptedAt + watchAckCap
        )
        watches[token] = watch
        armTimer(token, deadline: acceptedAt + min(ackTimeout, watchAckCap), poke: false)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    self.failWatch(watch, CancellationError())
                    continuation.resume(throwing: CancellationError())
                    return
                }
                watch.wait = continuation
                Task.detached { await self.sendSubscribe(token) }
            }
        } onCancel: {
            Task { await self.cancelWatch(token) }
        }
        return Subscription(events: stream, token: token)
    }

    public func unsubscribe(_ subscription: Subscription) async throws {
        let token = subscription.token
        guard let watch = watches[token], !watch.finished else { return }
        watch.dropping = true
        timers[token]?.cancel()
        timers[token] = nil
        guard let (channel, id) = watch.bound else {
            finishWatch(watch)
            return
        }
        if !watch.subscribeSettled && watch.awaiting {
            await withCheckedContinuation { continuation in
                watch.unsubscribeWaiters.append((channel, id, continuation))
            }
        }
        watch.unsubscribeSent = (channel, id)
        do {
            try await sendUnsubscribe(channel, subscription: id)
        } catch {
            if watch.unsubscribeSent?.0 === channel, watch.unsubscribeSent?.1 == id {
                watch.unsubscribeSent = nil
            }
            if channel.retired {
                if let current = watches[token], current.bound?.0 === channel {
                    finishWatch(current)
                }
                return
            }
            if let current = watches[token], !current.finished, current.bound?.0 === channel {
                current.dropping = false
                // An error does not prove the ship kept the subscription: Eyre may have applied the leave
                // before its reply was lost, and it drops later signs for that id. Only an ack of a
                // subscription made from now on restores the watch.
                current.madeAt = nil
                interrupt(current)
                // While the removal was pending the watch kept its outage state but reported none of it.
                report(current)
                renew(current, on: channel)
            }
            throw error
        }
        if let current = watches[token], current.bound?.0 === channel {
            finishWatch(current)
        }
    }

    public func close() async throws {
        if case .closed = phase { return }
        let attempt: CloseAttempt
        if let closeAttempt {
            attempt = closeAttempt
        } else {
            attempt = CloseAttempt(deadline: ContinuousClock.now + closeTimeout)
            closeAttempt = attempt
            attempt.timer = Task {
                do {
                    try await Task.sleep(until: attempt.deadline, clock: ContinuousClock())
                } catch {
                    return
                }
                self.finishCloseWait(attempt, result: .failure(AeroError.closeTimedOut))
            }
        }
        if closeTask == nil {
            phase = .closing
            closeTask = Task { await self.performClose() }
        }
        try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, Error>) in
            attempt.waiters.append(waiter)
        }
    }

    private func performClose() async {
        let result: Result<Void, Error>
        do {
            try await runClose()
            result = .success(())
        } catch {
            result = .failure(error)
        }
        closeTask = nil
        if let closeAttempt {
            finishCloseWait(closeAttempt, result: result)
        }
    }

    private func finishCloseWait(_ attempt: CloseAttempt, result: Result<Void, Error>) {
        guard closeAttempt === attempt else { return }
        closeAttempt = nil
        attempt.timer?.cancel()
        attempt.timer = nil
        let waiters = attempt.waiters
        attempt.waiters.removeAll()
        for waiter in waiters { waiter.resume(with: result) }
    }

    private func runClose() async throws {
        if let refreshFlight {
            finishRefresh(refreshFlight, result: .failure(AeroError.closed))
        }
        retireLive()
        for timer in timers.values { timer.cancel() }
        timers.removeAll()
        failEveryone(AeroError.closed)
        var failure: Error?
        let channels = pendingDeletes
        for channel in channels {
            do {
                try await awaitDelete(channel)
            } catch {
                if failure == nil { failure = error }
            }
        }
        if failure == nil {
            pendingDeletes.removeAll()
            phase = .closed
        }
        if let failure { throw failure }
    }

    @discardableResult
    private func admit() throws -> Auth {
        switch phase {
        case .closed, .closing:
            throw AeroError.closed
        case .signedOut:
            throw AeroError.notAuthenticated
        case let .ready(auth):
            return auth
        }
    }

    private func performLogin(code: String, refreshing previous: Auth? = nil) async throws {
        if case .closed = phase { throw AeroError.closed }
        if case .closing = phase { throw AeroError.closed }
        loginsInFlight += 1
        defer {
            loginsInFlight -= 1
        }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-")
        let encoded = code.addingPercentEncoding(withAllowedCharacters: allowed) ?? code
        let response = try await transport.send(
            path: "/~/login",
            method: "POST",
            cookie: nil,
            body: Data("password=\(encoded)".utf8),
            contentType: "application/x-www-form-urlencoded",
            redirects: false
        )
        guard (200..<300).contains(response.status) else {
            let rejected = AeroError.loginRejected(status: response.status)
            if rejected.isCredentialRejection {
                throw rejected
            }
            throw AeroError.http(status: response.status, body: Self.snippet(response.body))
        }
        guard let header = response.header("set-cookie"), let cookie = SessionCookie(setCookie: header) else {
            throw AeroError.invalidShip("missing or invalid urbauth cookie")
        }
        if case .closed = phase { throw AeroError.closed }
        if case .closing = phase { throw AeroError.closed }
        if let previous {
            guard case let .ready(current) = phase, current === previous else { return }
        }
        phase = .ready(Auth(
            ship: cookie.ship, cookie: cookie.headerValue, code: code,
            allowance: previous == nil ? .available : .spent
        ))
        if let refreshFlight {
            finishRefresh(refreshFlight, result: .success(()))
        }
    }

    private func requestJSON(path: String, method: String, body: JSONValue?, redirects: Bool = true, auth: Auth) async throws -> JSONValue {
        let response = try await authed(
            path: path,
            method: method,
            body: body?.utf8(),
            contentType: body == nil ? nil : "application/json",
            redirects: redirects,
            auth: auth
        )
        if response.body.isEmpty { return .null }
        return try JSONValue.parse(response.body)
    }

    private func readManifest(path: String, auth: Auth) async throws -> NativeManifest? {
        let response = try await sendAuthed(
            path: path,
            method: "GET",
            body: nil,
            contentType: nil,
            redirects: false,
            auth: auth
        )
        switch response.status {
        case 200..<300:
            return NativeManifest.interpret(contentType: response.header("content-type"), body: response.body)
        case 300..<400, 404:
            return nil
        case 401:
            throw AeroError.unauthorized
        case 403:
            throw AeroError.forbidden
        default:
            throw AeroError.http(status: response.status, body: Self.snippet(response.body))
        }
    }

    private func authed(
        path: String,
        method: String,
        body: Data?,
        contentType: String?,
        redirects: Bool = true,
        auth: Auth
    ) async throws -> HTTPResult {
        let response = try await sendAuthed(path: path, method: method, body: body, contentType: contentType, redirects: redirects, auth: auth)
        if !redirects, (300..<400).contains(response.status),
           let location = response.header("location"), isLoginRedirect(location, from: path) {
            throw AeroError.unauthorized
        }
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

    private func isLoginRedirect(_ location: String, from path: String) -> Bool {
        guard let origin = shipRequestURL(transport.shipURL, target: path),
              let destination = URL(string: location, relativeTo: origin)?.absoluteURL
        else { return false }
        let originPort = origin.port ?? (origin.scheme == "https" ? 443 : 80)
        let destinationPort = destination.port ?? (destination.scheme == "https" ? 443 : 80)
        return destination.scheme?.lowercased() == origin.scheme?.lowercased()
            && destination.host?.lowercased() == origin.host?.lowercased()
            && destinationPort == originPort
            && destination.user == nil && destination.password == nil
            && destination.path == "/~/login"
    }

    private func sendAuthed(
        path: String,
        method: String,
        body: Data?,
        contentType: String?,
        redirects: Bool = true,
        preserveNetworkError: Bool = false,
        sendingOnce: Bool = false,
        requiring watch: Subscription.ID? = nil,
        auth: Auth
    ) async throws -> HTTPResult {
        let request: URLRequest
        do {
            try admit()
            if sendingOnce { try Task.checkCancellation() }
            // Checked in the turn that sends: an interruption this session already knows of refuses the
            // form, however long its watcher takes to hear of it.
            if let watch, !isLive(watch) { throw ShipRequestNotSent(reason: .watchNotLive) }
            request = try transport.makeRequest(path: path, method: method, cookie: auth.cookie, body: body, contentType: contentType)
        } catch {
            throw sendingOnce ? Self.notSent(error) : error
        }
        return try await transport.send(request, redirects: redirects, preserveNetworkError: preserveNetworkError)
    }

    /// Whether `id`'s watch is live by everything this session has read: acknowledged by a subscription made
    /// since its channel's stream last ended, on the live channel whose stream is open, not interrupted and
    /// not being removed.
    private func isLive(_ id: Subscription.ID) -> Bool {
        guard let watch = watches[id.token], !watch.finished, !watch.dropping, watch.acknowledged, !watch.interrupted,
              let (channel, _) = watch.bound, live === channel, !channel.retired, !channel.lost, channel.streaming,
              isCurrent(watch, on: channel)
        else { return false }
        return true
    }

    /// Whether `watch`'s subscription was made since its channel's stream last ended, so that its ack proves
    /// it live (see `bind`).
    private func isCurrent(_ watch: Watch, on channel: Incarnation) -> Bool {
        watch.madeAt == channel.breaks
    }

    /// Installs `watch` as subscription `id` on `channel`. Its ack comes after everything the ship queued
    /// before it, but a replay can still hold that subscription's quit after the ack. So the ack proves the
    /// watch live only if the subscription was made since the stream last ended, and, once the stream has
    /// ended at all, while it was open: an ack read from a later stream's replay may be stale.
    /// Rebinds share the pending ack deadline. The first rebind after an ack starts a fresh window.
    private func bind(_ watch: Watch, on channel: Incarnation, id: Int) {
        beginAwaiting(watch)
        channel.wires[id] = watch.token
        watch.bound = (channel, id)
        watch.subscribeSettled = false
        watch.madeAt = channel.breaks > 0 && !channel.streaming ? nil : channel.breaks
    }

    /// Starts, or extends within its cap window, the wait for the ack of a subscription the watch is about
    /// to make again. Recovery calls it when it takes the watch, so a watch queued behind slow subscribes
    /// still times out.
    private func beginAwaiting(_ watch: Watch) {
        guard watch.bound != nil else { return }
        let now = ackClock.now
        if !watch.awaiting {
            watch.ackCapDeadline = now + watchAckCap
        }
        watch.awaiting = true
        armTimer(watch.token, deadline: min(now + ackTimeout, watch.ackCapDeadline), poke: false)
    }

    /// Marks a refusal raised before any URL request exists, so a once-only form is known to be unsent.
    private static func notSent(_ error: Error) -> Error {
        if let error = error as? AeroError { return ShipRequestNotSent(reason: .refused(error)) }
        if error is CancellationError { return ShipRequestNotSent(reason: .cancelled) }
        return error
    }

    private func withReauth<T: Sendable>(_ body: @Sendable (Auth) async throws -> T) async throws -> T {
        try await withReauth { auth, _ in try await body(auth) }
    }

    private enum RequestAttempt {
        case initial, retry
    }

    /// With `sendingOnce`, an expired sign-in is reported instead of resending, and a refusal before
    /// dispatch is `ShipRequestNotSent`.
    private func withReauth<T: Sendable>(
        preservingCancellation: Bool = false,
        sendingOnce: Bool = false,
        _ body: @Sendable (Auth, RequestAttempt) async throws -> T
    ) async throws -> T {
        let auth: Auth
        do {
            auth = try admit()
            if preservingCancellation { try Task.checkCancellation() }
        } catch {
            throw sendingOnce ? Self.notSent(error) : error
        }
        do {
            let value = try await body(auth, .initial)
            auth.allowance = .available
            if preservingCancellation { try Task.checkCancellation() }
            return value
        } catch let error as AeroError where error == .unauthorized || error == .forbidden {
            // A later request signs in again; this one is reported, not resent.
            guard !sendingOnce else { throw error }
            if preservingCancellation { try Task.checkCancellation() }
            try await refreshSession(failedAuth: auth, failure: error)
            if preservingCancellation { try Task.checkCancellation() }
            let retried = try admit()
            do {
                let value = try await body(retried, .retry)
                retried.allowance = .available
                if preservingCancellation { try Task.checkCancellation() }
                return value
            } catch let error as AeroError where error == .unauthorized || error == .forbidden {
                rejectUnprovenAuth(retried, failure: error)
                throw error
            }
        }
    }

    private func rejectUnprovenAuth(_ auth: Auth, failure: AeroError) {
        guard case let .ready(current) = phase, current === auth, auth.allowance == .spent else { return }
        failEveryone(failure, ambiguousPokes: true)
        retireLive()
    }

    private func refreshSession(failedAuth: Auth, failure: AeroError) async throws {
        let auth = try admit()
        if auth !== failedAuth { return }
        let flight: RefreshFlight
        let startsLogin: Bool
        if let refreshFlight {
            loginJoins += 1
            flight = refreshFlight
            startsLogin = false
        } else {
            if auth.allowance == .spent {
                rejectUnprovenAuth(auth, failure: failure)
                throw failure
            }
            auth.allowance = .spent
            flight = RefreshFlight(auth: auth)
            refreshFlight = flight
            startsLogin = true
        }
        try await withCheckedThrowingContinuation { (waiter: CheckedContinuation<Void, Error>) in
            flight.waiters.append(waiter)
            if startsLogin {
                Task { await self.runRefresh(flight) }
            }
        }
        try admit()
    }

    private func runRefresh(_ flight: RefreshFlight) async {
        do {
            try admit()
            try await performLogin(code: flight.auth.code, refreshing: flight.auth)
            finishRefresh(flight, result: .success(()))
        } catch {
            finishRefresh(flight, result: .failure(error))
        }
    }

    private func finishRefresh(_ flight: RefreshFlight, result: Result<Void, Error>) {
        guard refreshFlight === flight else { return }
        refreshFlight = nil
        let waiters = flight.waiters
        flight.waiters.removeAll()
        for waiter in waiters { waiter.resume(with: result) }
    }


    private func sendPoke(_ token: UUID) async {
        while let poke = pokes[token], !poke.finished {
            let channel: Incarnation
            do {
                channel = try await ensureLive()
            } catch {
                if let poke = pokes[token], !poke.finished { failPoke(poke, error) }
                return
            }
            guard let poke = pokes[token], !poke.finished else { return }
            if poke.bound?.0 === channel, poke.attempt != .rejectedAuth { return }
            poke.attempt = .inFlight
            let id = allocate(channel)
            channel.wires[id] = token
            poke.bound = (channel, id)
            let action: JSONValue = .object([
                "id": .int(Int64(id)),
                "action": .string("poke"),
                "ship": .string(poke.ship),
                "app": .string(poke.app),
                "mark": .string(poke.mark),
                "json": poke.json,
            ])
            do {
                try await put(channel, [action], isPoke: true)
                guard let poke = pokes[token], !poke.finished else { return }
                poke.attempt = .accepted
                if channel.retired || poke.bound?.0 !== channel {
                    // The ship accepted this attempt. Sending it again would run it twice.
                    failPokeOnChannelReset(poke)
                    return
                }
                channel.creation = .confirmed
                startStream(channel)
                return
            } catch let error as AeroError where error == .unauthorized || error == .forbidden {
                guard let poke = pokes[token], !poke.finished else { return }
                poke.attempt = .rejectedAuth
                if channel.retired {
                    if poke.triedAuth {
                        failPokeOnChannelReset(poke)
                        return
                    }
                    poke.triedAuth = true
                    continue
                }
                if poke.triedAuth {
                    failPoke(poke, error)
                    await recover(auth: channel.auth, failure: error)
                    return
                }
                poke.triedAuth = true
                await recover(auth: channel.auth, failure: error)
                guard pokes[token]?.finished == false else { return }
            } catch {
                guard let poke = pokes[token], !poke.finished else { return }
                failPoke(poke, Self.pokePUTError(error))
                return
            }
        }
    }

    private func sendSubscribe(_ token: UUID) async {
        guard let watch = watches[token], !watch.finished, !watch.dropping else { return }
        let channel: Incarnation
        do {
            channel = try await ensureLive()
        } catch {
            if let watch = watches[token], !watch.finished { failWatch(watch, error) }
            return
        }
        guard let watch = watches[token], !watch.finished, !watch.dropping else { return }
        if watch.bound?.0 === channel { return }
        let id = allocate(channel)
        bind(watch, on: channel, id: id)
        await putSubscribe(watch, on: channel, id: id, actions: [subscribeAction(watch, id: id)])
    }

    /// Sends the PUT that installs `watch` as subscription `id` on `channel` and settles that attempt.
    private func putSubscribe(_ watch: Watch, on channel: Incarnation, id: Int, actions: [JSONValue]) async {
        pendingSubscribeAttempts += 1
        defer {
            settleSubscribePUT(watch, channel: channel, id: id)
            pendingSubscribeAttempts -= 1
        }
        do {
            try await put(channel, actions)
            await finishSubscribeAttempt(watch, channel: channel, id: id)
        } catch let error as AeroError where error == .unauthorized || error == .forbidden {
            guard holds(watch, channel: channel, id: id) else { return }
            if channel.retired { return }
            await recover(auth: channel.auth, failure: error)
        } catch {
            guard holds(watch, channel: channel, id: id) else {
                if !channel.retired, !channel.deleteStarted,
                   !watch.hasPendingUnsubscribe(channel: channel, id: id),
                   !(watch.unsubscribeSent?.0 === channel && watch.unsubscribeSent?.1 == id) {
                    try? await sendUnsubscribe(channel, subscription: id)
                }
                return
            }
            if channel.retired { return }
            failWatch(watch, error)
        }
    }

    /// Whether `watch` is still kept and still installed as subscription `id` on `channel`.
    private func holds(_ watch: Watch, channel: Incarnation, id: Int) -> Bool {
        watches[watch.token] === watch && watch.bound?.0 === channel && watch.bound?.1 == id && !watch.finished
    }

    private func finishSubscribeAttempt(_ watch: Watch, channel: Incarnation, id: Int) async {
        channel.creation = .confirmed
        if watch.bound?.0 === channel, watch.bound?.1 == id {
            watch.subscribeSettled = true
        }
        let owns = watches[watch.token] === watch
            && watch.bound?.0 === channel
            && watch.bound?.1 == id
            && !watch.finished
            && !watch.dropping
        if owns {
            if !channel.retired { startStream(channel) }
            return
        }
        if !channel.retired, !channel.deleteStarted,
           !watch.hasPendingUnsubscribe(channel: channel, id: id),
           !(watch.unsubscribeSent?.0 === channel && watch.unsubscribeSent?.1 == id) {
            try? await sendUnsubscribe(channel, subscription: id)
        }
    }

    private func settleSubscribePUT(_ watch: Watch, channel: Incarnation, id: Int) {
        if watch.bound?.0 === channel, watch.bound?.1 == id {
            watch.subscribeSettled = true
        }
        watch.unsubscribeWaiters.removeAll { bound, wire, continuation in
            guard bound === channel, wire == id else { return false }
            continuation.resume()
            return true
        }
    }

    /// A lost channel stays `live` until its recovery retires it, and an unattributable malformed event
    /// waits out a backoff before that recovery starts. Work that arrives in between waits for the
    /// replacement: nothing new is sent on a channel whose events the session no longer reads.
    private func ensureLive() async throws -> Incarnation {
        while true {
            if let recoveryTask {
                await recoveryTask.value
                continue
            }
            let auth = try admit()
            if let live, !live.retired {
                guard live.lost else { return live }
                await withCheckedContinuation { awaitingReplacement.append($0) }
                continue
            }
            let channel = Incarnation(uid: makeUID(), auth: auth)
            live = channel
            return channel
        }
    }

    /// Wakes work parked behind a lost channel once a recovery starts or the channel retires.
    private func releaseParkedWork() {
        let parked = awaitingReplacement
        awaitingReplacement.removeAll()
        for waiter in parked { waiter.resume() }
    }

    private func cancelPoke(_ token: UUID) {
        guard let poke = pokes[token], !poke.finished else { return }
        failPoke(poke, CancellationError())
    }

    private func cancelWatch(_ token: UUID) async {
        guard let watch = watches[token], !watch.finished else { return }
        let bound = watch.bound
        let settled = watch.subscribeSettled
        failWatch(watch, CancellationError())
        if settled, let (channel, id) = bound {
            try? await sendUnsubscribe(channel, subscription: id)
        }
    }

    private func failPokeOnChannelReset(_ poke: PokeOp, preservingAuthRetry: Bool = false) {
        switch poke.attempt {
        case .unsent:
            return
        case .inFlight, .accepted:
            failPoke(poke, AeroError.outcomeUnknown)
        case .rejectedAuth:
            if preservingAuthRetry { return }
            failPoke(poke, AeroError.channelReset)
        }
    }

    private func failPoke(_ poke: PokeOp, _ error: Error) {
        guard !poke.finished else { return }
        poke.finished = true
        timers[poke.token]?.cancel()
        timers[poke.token] = nil
        pokes[poke.token] = nil
        if let (channel, id) = poke.bound, channel.wires[id] == poke.token {
            channel.wires[id] = nil
        }
        poke.wait?.resume(throwing: error)
        poke.wait = nil
    }

    private func failWatch(_ watch: Watch, _ error: Error) {
        guard !watch.finished else { return }
        watch.finished = true
        watch.awaiting = false
        timers[watch.token]?.cancel()
        timers[watch.token] = nil
        watches[watch.token] = nil
        if let (channel, id) = watch.bound, channel.wires[id] == watch.token {
            channel.wires[id] = nil
        }
        watch.wait?.resume(throwing: error)
        watch.wait = nil
        if let aero = error as? AeroError, aero == .closed {
            watch.events.finish()
        } else {
            watch.events.finish(throwing: error)
        }
    }

    private func finishWatch(_ watch: Watch) {
        guard !watch.finished else { return }
        watch.finished = true
        watch.awaiting = false
        timers[watch.token]?.cancel()
        timers[watch.token] = nil
        watches[watch.token] = nil
        if let (channel, id) = watch.bound, channel.wires[id] == watch.token {
            channel.wires[id] = nil
        }
        if let wait = watch.wait {
            watch.wait = nil
            wait.resume(throwing: CancellationError())
        }
        watch.events.finish()
    }

    /// Records channel loss once per outage for an established watch. The state changes even while the
    /// watch's removal is pending, so a failed removal restores a watch that is still owed its resume. What
    /// ends the outage is the ack of a subscription made since its channel's stream last ended (`bind`).
    private func interrupt(_ watch: Watch) {
        guard watch.acknowledged, !watch.finished, watch.bound != nil, !watch.interrupted else { return }
        watch.interrupted = true
        report(watch)
    }

    /// Tells the watcher what changed since it last heard: `.interrupted` once an outage starts, and
    /// `.watchAck(.ok)` once a subscription made after it is acknowledged. A watch whose removal is pending
    /// hears neither; if the removal fails, this reconciles it with whatever happened meanwhile.
    private func report(_ watch: Watch) {
        guard !watch.dropping, !watch.finished, let (_, id) = watch.bound else { return }
        if watch.interrupted, !watch.reportedInterruption {
            watch.reportedInterruption = true
            watch.events.yield(.interrupted(id: id))
        } else if !watch.interrupted, watch.reportedInterruption {
            watch.reportedInterruption = false
            watch.events.yield(.watchAck(id: id, result: .ok))
        }
    }

    /// The stream of a channel that stays in use stopped; it resumes on the same channel from `Last-Event-ID`.
    private func streamPaused(_ channel: Incarnation) {
        for watch in watches.values where watch.bound?.0 === channel {
            interrupt(watch)
        }
    }

    /// Only a replacement channel repairs this failure. Its watches hear it now, even when the replacement
    /// has to queue behind a recovery that is still running, and nothing read from it can end the outage.
    private func channelLost(_ channel: Incarnation) {
        channel.lost = true
        for watch in watches.values where watch.bound?.0 === channel {
            interrupt(watch)
        }
    }

    /// This read of the channel's stream is over, in the turn that decides so: from now on nothing read
    /// proves a watch live until a later read opens, and a subscription made before now is renewed then.
    private func streamEnded(_ channel: Incarnation) {
        channel.streaming = false
        channel.breaks += 1
    }

    /// An event of the channel's stream can't be read, so the channel is lost in this turn, not after the
    /// stream is torn down: work that starts meanwhile waits for the replacement instead of being sent where
    /// nothing reads its ack (see `ensureLive`).
    private func streamMalformed(_ channel: Incarnation, _ error: Error) -> StreamEnd {
        channel.lost = true
        streamEnded(channel)
        return .malformed(error)
    }

    /// The same channel's stream is open again. That status proves the channel exists, not that any one
    /// subscription on it does: while the stream was down the ship may have ended a watch, and the replay
    /// can still carry that subscription's ack, facts and quit. So every watch whose subscription predates
    /// the stream's last end (an established watch, one still awaiting its first ack, a renewal or rebind
    /// whose ack this stream did not read) is renewed. A watch whose removal is pending is not; a failed
    /// removal renews it (see `unsubscribe`).
    private func streamReopened(_ channel: Incarnation) {
        guard !channel.retired, !channel.lost, live === channel else { return }
        channel.streaming = true
        for watch in watches.values where watch.bound?.0 === channel && !isCurrent(watch, on: channel) {
            renew(watch, on: channel)
        }
    }

    /// Replaces the watch's subscription with a new one on the same open stream: one PUT leaves the old id
    /// and subscribes under a new id. From now on events for the old id are dropped, so its buffered ack,
    /// facts and quit never reach the watcher, and the watch stays interrupted (or its subscriber keeps
    /// waiting) until the new subscription's own ack.
    private func renew(_ watch: Watch, on channel: Incarnation) {
        guard !channel.retired, !channel.lost, live === channel, channel.streaming,
              let (bound, old) = watch.bound, bound === channel, !isCurrent(watch, on: channel),
              !watch.finished, !watch.dropping
        else { return }
        if channel.wires[old] == watch.token { channel.wires[old] = nil }
        let id = allocate(channel)
        bind(watch, on: channel, id: id)
        let leave: JSONValue = .object([
            "id": .int(Int64(allocate(channel))),
            "action": .string("unsubscribe"),
            "subscription": .int(Int64(old)),
        ])
        let actions = [leave, subscribeAction(watch, id: id)]
        Task { await self.putSubscribe(watch, on: channel, id: id, actions: actions) }
    }

    private func failEveryone(_ error: Error, ambiguousPokes: Bool = false) {
        for poke in Array(pokes.values) where !poke.finished {
            if ambiguousPokes, poke.attempt == .inFlight || poke.attempt == .accepted {
                failPoke(poke, AeroError.outcomeUnknown)
            } else {
                failPoke(poke, error)
            }
        }
        for watch in Array(watches.values) where !watch.finished {
            failWatch(watch, error)
        }
    }

    private func subscriberEnded(_ token: UUID) async {
        guard let watch = watches[token], !watch.finished else { return }
        let bound = watch.bound
        let settled = watch.subscribeSettled
        watch.dropping = true
        finishWatch(watch)
        if settled, let (channel, id) = bound {
            try? await sendUnsubscribe(channel, subscription: id)
        }
    }

    static func pokePUTError(_ error: Error) -> AeroError {
        if let error = error as? AeroError {
            guard case let .http(status, _) = error else { return error }
            if (400..<500).contains(status), status != 408 { return error }
            return .outcomeUnknown
        }
        let failure = error as NSError
        if failure.domain == NSURLErrorDomain {
            switch failure.code {
            case URLError.cannotConnectToHost.rawValue,
                 URLError.cannotFindHost.rawValue,
                 URLError.dnsLookupFailed.rawValue:
                return .http(status: 0, body: "")
            default:
                break
            }
        }
        return .outcomeUnknown
    }

    private func put(_ channel: Incarnation, _ actions: [JSONValue], isPoke: Bool = false) async throws {
        if channel.deleteStarted { throw AeroError.channelReset }
        if channel.creation == .unattempted { channel.creation = .attempted }
        channel.inflight += 1
        defer { finishInflight(channel) }
        let response = try await transport.send(
            path: "/~/channel/\(channel.uid)",
            method: "PUT",
            cookie: channel.auth.cookie,
            body: JSONValue.array(actions).utf8(),
            contentType: "application/json",
            preserveNetworkError: isPoke
        )
        switch response.status {
        case 200..<300:
            return
        case 401:
            throw AeroError.unauthorized
        case 403:
            throw AeroError.forbidden
        default:
            throw AeroError.http(status: response.status, body: Self.snippet(response.body))
        }
    }

    private func finishInflight(_ channel: Incarnation) {
        channel.inflight -= 1
        guard channel.inflight == 0 else { return }
        let waiters = channel.waiters
        channel.waiters.removeAll()
        for waiter in waiters { waiter.resume() }
    }

    private func sendUnsubscribe(_ channel: Incarnation, subscription: Int) async throws {
        if channel.retired || channel.deleteStarted { return }
        let id = allocate(channel)
        try await put(channel, [.object([
            "id": .int(Int64(id)),
            "action": .string("unsubscribe"),
            "subscription": .int(Int64(subscription)),
        ])])
    }

    private func subscribeAction(_ watch: Watch, id: Int) -> JSONValue {
        .object([
            "id": .int(Int64(id)),
            "action": .string("subscribe"),
            "ship": .string(watch.ship),
            "app": .string(watch.app),
            "path": .string(watch.path),
        ])
    }

    private func allocate(_ channel: Incarnation) -> Int {
        channel.nextID += 1
        return channel.nextID
    }

    private func startStream(_ channel: Incarnation) {
        // A GET before the first successful PUT is a 404, and that 404 looks like a reap.
        guard channel.creation == .confirmed, channel.streamTask == nil, !channel.retired, !channel.lost,
              live === channel
        else { return }
        guard case .ready = phase else { return }
        channel.streamTask = Task { await self.streamLoop(channel) }
    }

    private func streamLoop(_ channel: Incarnation) async {
        var attempt = 0
        var retriesRemaining = Self.retryLimit
        defer {
            if self.live === channel { channel.streamTask = nil }
        }
        while !channel.retired {
            let end = await readOnce(channel)
            channel.streaming = false
            if channel.retired { return }
            switch end {
            case let .dropped(received):
                attempt = received ? 1 : attempt + 1
                if received { retriesRemaining = Self.retryLimit }
                streamPaused(channel)
            case .idle:
                channelLost(channel)
                await recover(auth: nil, failure: .channelReset)
                return
            case let .malformed(error):
                guard malformedRetriesRemaining > 0 else {
                    for poke in Array(pokes.values) {
                        failPokeOnChannelReset(poke, preservingAuthRetry: true)
                    }
                    for watch in Array(watches.values) { failWatch(watch, error) }
                    retire(channel, cancelTask: false)
                    return
                }
                malformedRetriesRemaining -= 1
                attempt = Self.retryLimit - malformedRetriesRemaining
                // The recovery waits for the backoff, but the stream is already gone. Until it starts,
                // new work waits for the replacement (see `ensureLive`).
                channelLost(channel)
            case let .status(code) where code == 404 || code == 500:
                channelLost(channel)
                await recover(auth: nil, failure: .channelReset)
                return
            case let .status(code) where code == 401:
                channelLost(channel)
                await recover(auth: channel.auth, failure: .unauthorized)
                return
            case let .status(code) where code == 403:
                channelLost(channel)
                await recover(auth: channel.auth, failure: .forbidden)
                return
            case .cancelled:
                return
            case let .status(code) where Self.retriesOn(code):
                if retriesRemaining == 0 {
                    failEveryone(AeroError.http(status: code, body: ""), ambiguousPokes: true)
                    retire(channel, cancelTask: false)
                    return
                }
                retriesRemaining -= 1
                attempt += 1
                streamPaused(channel)
            case let .status(code):
                failEveryone(AeroError.http(status: code, body: ""))
                retire(channel, cancelTask: false)
                return
            }
            if channel.retired { return }
            do {
                try await Task.sleep(for: Self.backoff(attempt: attempt, baseMS: reconnectBaseMS, capMS: reconnectCapMS))
            } catch {
                return
            }
            if case .malformed = end {
                guard !channel.retired, live === channel else { return }
                await recover(auth: nil, failure: .channelReset)
                return
            }
        }
    }

    private func readOnce(_ channel: Incarnation) async -> StreamEnd {
        guard case .ready = phase else { return .cancelled }
        var extra: [String: String] = [:]
        if channel.lastHeard >= 0 {
            extra["Last-Event-ID"] = String(channel.lastHeard)
        }
        let request: URLRequest
        do {
            request = try transport.makeRequest(
                path: "/~/channel/\(channel.uid)",
                method: "GET",
                cookie: channel.auth.cookie,
                body: nil,
                contentType: nil,
                extra: extra
            )
        } catch {
            return .cancelled
        }
        let connection = transport.stream(request)
        channel.stream = connection
        let gate = IdleGate(limit: idleLimit, now: ContinuousClock.now, watchdogs: watchdogs)
        return await withTaskGroup(of: Void.self) { group in
            group.addTask {
                for await signal in connection.signals {
                    gate.deliver(signal, now: ContinuousClock.now)
                }
                gate.finish()
            }
            let end = await self.collect(gate, connection: connection, channel: channel)
            connection.cancel()
            group.cancelAll()
            await self.streamTeardown?()
            return end
        }
    }

    private func collect(_ gate: IdleGate, connection: SSEConnection, channel: Incarnation) async -> StreamEnd {
        var parser = SSEParser(limits: eventLimits)
        var status = 0
        var received = false
        while true {
            let event = await gate.next()
            if channel.retired || Task.isCancelled {
                return .cancelled
            }
            switch event {
            case .quiet:
                if channel.stream === connection { channel.stream = nil }
                streamEnded(channel)
                return .idle
            case .ended:
                if channel.stream === connection { channel.stream = nil }
                streamEnded(channel)
                return status == 200 || status == 0 ? .dropped(received: received) : .status(status)
            case let .signal(.status(code)):
                status = code
                if code != 200 {
                    streamEnded(channel)
                    return .status(code)
                }
                streamReopened(channel)
            case let .signal(.data(chunk)):
                streamBytes += chunk.count
                if !chunk.isEmpty { received = true }
                for frame in parser.append(chunk) {
                    if case let .resetChannel(error) = apply(frame, on: channel) { return streamMalformed(channel, error) }
                }
                if let error = parser.failure { return streamMalformed(channel, error) }
            case .signal(.done):
                if channel.stream === connection { channel.stream = nil }
                streamEnded(channel)
                return status == 200 || status == 0 ? .dropped(received: received) : .status(status)
            }
        }
    }

    private func apply(_ frame: (id: String, data: Data), on channel: Incarnation) -> FrameDisposition {
        guard !channel.retired, !channel.lost, live === channel else { return .consumed }
        guard let eventID = Int(frame.id), eventID > channel.lastHeard else { return .consumed }
        channel.lastHeard = eventID
        // tlon-apps acks when the gap since the last ack is more than 20.
        // Eyre clogs a subscription at 50 unacked facts once that ack is 30s old.
        // The ship chooses the id, so the gap can exceed `Int.max` (an id near it before any ack).
        var pendingAck: (eventID: Int, previous: Int)?
        let (gap, overflow) = eventID.subtractingReportingOverflow(channel.lastAcked)
        if overflow || gap > ackEvery {
            pendingAck = (eventID, channel.lastAcked)
            channel.lastAcked = eventID
        }
        switch ChannelEventDecoding(frame.data) {
        case let .event(event):
            channel.auth.allowance = .available
            deliver(event, on: channel)
        case let .operationFailure(id, error):
            let token = channel.wires[id]
            if let token, let watch = watches[token], watch.bound?.0 === channel {
                let settled = watch.subscribeSettled
                failWatch(watch, error)
                if settled {
                    Task { try? await self.sendUnsubscribe(channel, subscription: id) }
                }
            } else if let token, let poke = pokes[token], poke.bound?.0 === channel {
                failPoke(poke, error)
            }
        case let .invalid(error):
            return .resetChannel(error)
        }
        if let pendingAck {
            Task { await self.putAck(channel, eventID: pendingAck.eventID, previous: pendingAck.previous) }
        }
        return .consumed
    }

    private func deliver(_ event: ChannelEvent, on channel: Incarnation) {
        switch event {
        case let .pokeAck(id, result):
            guard let token = channel.wires[id],
                  let poke = pokes[token],
                  poke.bound?.0 === channel,
                  !poke.finished
            else { return }
            malformedRetriesRemaining = Self.retryLimit
            poke.finished = true
            timers[token]?.cancel()
            timers[token] = nil
            pokes[token] = nil
            channel.wires[id] = nil
            switch result {
            case .ok:
                poke.wait?.resume()
            case let .err(message):
                poke.wait?.resume(throwing: AeroError.pokeRejected(message))
            }
            poke.wait = nil
        case let .watchAck(id, result):
            // An ack of a subscription made before the stream last ended, or one a failed removal may have
            // ended, proves nothing now: that subscription's quit can follow it. Its renewal answers instead.
            guard let token = channel.wires[id],
                  let watch = watches[token],
                  watch.bound?.0 === channel,
                  isCurrent(watch, on: channel)
            else { return }
            if watch.wait != nil { malformedRetriesRemaining = Self.retryLimit }
            timers[token]?.cancel()
            timers[token] = nil
            watch.awaiting = false
            switch result {
            case .ok:
                // This ack ends an `.interrupted` only because it answers a subscription made since the
                // stream last ended: a rebind on a new channel or a renewal on a reopened one. The superseded
                // subscription's wire is gone, and an ack from a lost channel never gets here (see `apply`).
                watch.acknowledged = true
                watch.interrupted = false
                report(watch)
                watch.wait?.resume()
                watch.wait = nil
            case let .err(message):
                failWatch(watch, AeroError.subscribeRejected(message))
            }
        case let .fact(id, json, mark):
            guard let token = channel.wires[id],
                  let watch = watches[token],
                  watch.bound?.0 === channel,
                  !watch.finished
            else { return }
            malformedRetriesRemaining = Self.retryLimit
            // Until the ack that ends an interruption reaches the watcher, nothing proves this
            // subscription is live to it.
            guard !watch.interrupted, !watch.reportedInterruption else { return }
            watch.events.yield(.fact(id: id, json: json, mark: mark))
        case let .kick(id):
            guard let token = channel.wires[id],
                  let watch = watches[token],
                  watch.bound?.0 === channel,
                  !watch.finished
            else { return }
            watch.finished = true
            watch.awaiting = false
            timers[token]?.cancel()
            timers[token] = nil
            watches[token] = nil
            channel.wires[id] = nil
            if let wait = watch.wait {
                watch.wait = nil
                wait.resume(throwing: AeroError.channelReset)
            }
            watch.events.yield(.kick(id: id))
            watch.events.finish()
        case .interrupted:
            // The session reports an interruption itself; the wire never carries one.
            break
        }
    }

    private func putAck(_ channel: Incarnation, eventID: Int, previous: Int) async {
        if channel.retired { return }
        do {
            try await put(channel, [.object([
                "action": .string("ack"),
                "event-id": .int(Int64(eventID)),
            ])])
        } catch let error as AeroError where error == .unauthorized || error == .forbidden {
            if !channel.retired {
                await recover(auth: channel.auth, failure: error)
            }
        } catch {
            if !channel.retired, channel.lastAcked == eventID {
                channel.lastAcked = previous
            }
        }
    }

    private static func retriesOn(_ code: Int) -> Bool {
        switch code {
        case 408, 429, 502, 503, 504:
            return true
        default:
            return false
        }
    }

    private func armTimer(_ token: UUID, deadline: ContinuousClock.Instant, poke: Bool) {
        timers[token]?.cancel()
        timers[token] = Task {
            do {
                try await ackClock.sleep(until: deadline)
            } catch {
                return
            }
            await self.fireTimer(token, poke: poke)
        }
    }

    private func fireTimer(_ token: UUID, poke: Bool) async {
        guard !Task.isCancelled else { return }
        if poke {
            guard let poke = pokes[token], !poke.finished else { return }
            failPoke(poke, AeroError.pokeTimedOut)
            return
        }
        guard let watch = watches[token], !watch.finished, watch.awaiting else { return }
        let bound = watch.bound
        let settled = watch.subscribeSettled
        failWatch(watch, AeroError.subscribeTimedOut)
        if settled, let (channel, id) = bound {
            try? await sendUnsubscribe(channel, subscription: id)
        }
    }

    private func recover(auth: Auth?, failure: AeroError) async {
        if recoveryTask != nil {
            if queuedFailure == nil || auth != nil {
                queuedFailure = (auth: auth, failure: failure)
            }
            return
        }
        let task = Task {
            await self.recoveryStarting?()
            await self.recoverLoop(auth: auth, failure: failure)
        }
        recoveryTask = task
        releaseParkedWork()
        await task.value
        await recoveryCompletion?()
    }

    private func recoverLoop(auth: Auth?, failure: AeroError) async {
        defer {
            queuedFailure = nil
            recoveryTask = nil
            recoveryCount += 1
        }
        var step: (auth: Auth?, failure: AeroError) = (auth: auth, failure: failure)
        while !isClosed {
            await runRecover(auth: step.auth, failure: step.failure)
            guard let next = queuedFailure, !isClosed else { return }
            queuedFailure = nil
            step = next
        }
    }

    private var isClosed: Bool {
        if case .closed = phase { return true }
        if case .closing = phase { return true }
        return false
    }

    private func runRecover(auth: Auth?, failure: AeroError) async {
        // A lost live channel is retired even if the failure that reaches here names an older sign-in.
        if let auth, let live, live.auth !== auth, !live.lost { return }
        let old = live
        if let old {
            old.retired = true
            old.stream?.cancel()
            old.stream = nil
            old.streamTask?.cancel()
            old.streamTask = nil
            live = nil
            releaseParkedWork()
            // Facts sent from now until the replacement ack are lost: established watches hear it now.
            for watch in watches.values where watch.bound?.0 === old {
                interrupt(watch)
                beginAwaiting(watch)
            }
            if auth != nil {
                for poke in Array(pokes.values) where !poke.finished && poke.attempt == .accepted && poke.bound?.0 === old {
                    failPokeOnChannelReset(poke)
                }
            } else {
                for poke in Array(pokes.values) where !poke.finished && poke.bound?.0 === old {
                    failPokeOnChannelReset(poke, preservingAuthRetry: true)
                }
            }
            scheduleDelete(old)
        }
        guard !isClosed else {
            failEveryone(AeroError.closed)
            return
        }
        if let auth {
            do {
                try await refreshSession(failedAuth: auth, failure: failure)
            } catch {
                failEveryone(error, ambiguousPokes: !isClosed)
                return
            }
            guard !isClosed, case .ready = phase else {
                failEveryone(AeroError.closed)
                return
            }
        }
        guard case let .ready(authState) = phase else {
            failEveryone(AeroError.closed)
            return
        }
        let channel = Incarnation(uid: makeUID(), auth: authState)
        live = channel
        let plan = watches.values
            .filter { !$0.finished && !$0.dropping }
            .sorted { lhs, rhs in
                let left = lhs.bound?.1 ?? Int.max
                let right = rhs.bound?.1 ?? Int.max
                if left == right { return lhs.token.uuidString < rhs.token.uuidString }
                return left < right
            }
        for watch in plan {
            if queuedFailure != nil || isClosed || live !== channel { return }
            if watch.finished || watch.dropping { continue }
            let id = allocate(channel)
            bind(watch, on: channel, id: id)
            pendingSubscribeAttempts += 1
            defer {
                settleSubscribePUT(watch, channel: channel, id: id)
                pendingSubscribeAttempts -= 1
            }
            do {
                try await put(channel, [subscribeAction(watch, id: id)])
                await finishSubscribeAttempt(watch, channel: channel, id: id)
            } catch let error as AeroError where error == .unauthorized || error == .forbidden {
                queuedFailure = (auth: channel.auth, failure: error)
                return
            } catch {
                guard watch.bound?.0 === channel, !watch.finished else { continue }
                failWatch(watch, error)
            }
        }
    }

    private func retireLive() {
        guard let channel = live else { return }
        retire(channel, cancelTask: true)
    }

    private func retire(_ channel: Incarnation, cancelTask: Bool) {
        if live === channel { live = nil }
        channel.retired = true
        channel.stream?.cancel()
        channel.stream = nil
        if cancelTask {
            channel.streamTask?.cancel()
        }
        channel.streamTask = nil
        scheduleDelete(channel)
        releaseParkedWork()
    }

    private func scheduleDelete(_ channel: Incarnation) {
        if channel.cleanup != nil { return }
        if channel.creation == .unattempted { return }
        if !pendingDeletes.contains(where: { $0 === channel }) {
            pendingDeletes.append(channel)
        }
        channel.cleanup = Task { try await self.drainAndDelete(channel) }
    }

    private func awaitDelete(_ channel: Incarnation) async throws {
        if channel.cleanup == nil { scheduleDelete(channel) }
        guard let task = channel.cleanup else { return }
        do {
            try await task.value
        } catch {
            if channel.cleanup == task {
                channel.cleanup = nil
                channel.deleteStarted = false
            }
            throw error
        }
    }

    private func drainAndDelete(_ channel: Incarnation) async throws {
        while true {
            if channel.inflight > 0 {
                await withCheckedContinuation { (waiter: CheckedContinuation<Void, Never>) in
                    if channel.inflight == 0 {
                        waiter.resume()
                    } else {
                        channel.waiters.append(waiter)
                    }
                }
                continue
            }
            channel.deleteStarted = true
            if channel.inflight > 0 {
                channel.deleteStarted = false
                continue
            }
            break
        }
        try await deleteHTTP(channel)
        pendingDeletes.removeAll { $0 === channel }
    }

    private func deleteHTTP(_ channel: Incarnation) async throws {
        let body = JSONValue.array([.object(["action": .string("delete")])]).utf8()
        var last = AeroError.http(status: 0, body: "")
        for _ in 0..<2 {
            do {
                let response = try await transport.send(
                    path: "/~/channel/\(channel.uid)",
                    method: "PUT",
                    cookie: channel.auth.cookie,
                    body: body,
                    contentType: "application/json",
                    session: transport.cleanup
                )
                switch response.status {
                case 200..<300, 401, 403, 404:
                    return
                case 500..<600:
                    last = AeroError.http(status: response.status, body: Self.snippet(response.body))
                default:
                    throw AeroError.http(status: response.status, body: Self.snippet(response.body))
                }
            } catch let error as AeroError {
                if case let .http(status, _) = error, status != 0, !(500..<600).contains(status) {
                    throw error
                }
                last = error
            }
        }
        throw last
    }

    private func targetShip(_ ship: Ship?) throws -> String {
        if let ship { return ship.bare }
        return try admit().ship.bare
    }

    static func backoff(attempt: Int, baseMS: Int, capMS: Int) -> Duration {
        let shift = min(max(attempt - 1, 0), 6)
        return .milliseconds(min(capMS, baseMS * (1 << shift)))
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
    case closing
    case closed
}

private enum RefreshAllowance: Sendable {
    case available
    case spent
}

private final class Auth: @unchecked Sendable {
    let ship: Ship
    let cookie: String
    let code: String
    var allowance: RefreshAllowance

    init(ship: Ship, cookie: String, code: String, allowance: RefreshAllowance) {
        self.ship = ship
        self.cookie = cookie
        self.code = code
        self.allowance = allowance
    }
}

private final class RefreshFlight: @unchecked Sendable {
    let auth: Auth
    var waiters: [CheckedContinuation<Void, Error>] = []

    init(auth: Auth) {
        self.auth = auth
    }
}

private final class CloseAttempt: @unchecked Sendable {
    let deadline: ContinuousClock.Instant
    var waiters: [CheckedContinuation<Void, Error>] = []
    var timer: Task<Void, Never>?

    init(deadline: ContinuousClock.Instant) {
        self.deadline = deadline
    }
}

private enum ChannelCreation: Sendable {
    case unattempted
    case attempted
    case confirmed
}

private final class Incarnation: @unchecked Sendable {
    let uid: String
    let auth: Auth
    var nextID = 0
    var lastHeard = -1
    var lastAcked = -1
    var wires: [Int: UUID] = [:]
    var inflight = 0
    var waiters: [CheckedContinuation<Void, Never>] = []
    var stream: SSEConnection?
    var streamTask: Task<Void, Never>?
    var retired = false
    /// Its stream failed in a way only a replacement channel repairs; set before that replacement exists.
    var lost = false
    /// Its stream answered 200 and that read has not ended yet.
    var streaming = false
    /// How many reads of its stream have ended (`streamEnded`).
    var breaks = 0
    var creation = ChannelCreation.unattempted
    var deleteStarted = false
    var cleanup: Task<Void, Error>?

    init(uid: String, auth: Auth) {
        self.uid = uid
        self.auth = auth
    }
}

private final class Watch: @unchecked Sendable {
    let token: UUID
    let app: String
    let path: String
    let ship: String
    let events: AsyncThrowingStream<ChannelEvent, Error>.Continuation
    var ackCapDeadline: ContinuousClock.Instant
    var wait: CheckedContinuation<Void, Error>?
    var awaiting = true
    var dropping = false
    var finished = false
    var acknowledged = false
    /// Owed a resume: no subscription made since the last outage has been acknowledged yet.
    var interrupted = false
    /// The watcher last heard `.interrupted` and has not heard the ack that ends it.
    var reportedInterruption = false
    /// The channel's `breaks` when `bound` was subscribed, while its ack could still prove the watch live;
    /// nil once it can't: made while the stream was down after a break, or a removal may have ended it.
    var madeAt: Int?
    var subscribeSettled = false
    var bound: (Incarnation, Int)?
    var unsubscribeSent: (Incarnation, Int)?
    var unsubscribeWaiters: [(Incarnation, Int, CheckedContinuation<Void, Never>)] = []

    func hasPendingUnsubscribe(channel: Incarnation, id: Int) -> Bool {
        unsubscribeWaiters.contains { $0.0 === channel && $0.1 == id }
    }

    init(
        token: UUID,
        app: String,
        path: String,
        ship: String,
        events: AsyncThrowingStream<ChannelEvent, Error>.Continuation,
        ackCapDeadline: ContinuousClock.Instant
    ) {
        self.token = token
        self.app = app
        self.path = path
        self.ship = ship
        self.events = events
        self.ackCapDeadline = ackCapDeadline
    }
}

private enum PokeAttempt: Sendable {
    case unsent
    case inFlight
    case rejectedAuth
    case accepted
}

private final class PokeOp: @unchecked Sendable {
    let token: UUID
    let app: String
    let mark: String
    let ship: String
    let json: JSONValue
    var wait: CheckedContinuation<Void, Error>?
    var deadline: ContinuousClock.Instant
    var finished = false
    var attempt = PokeAttempt.unsent
    var triedAuth = false
    var bound: (Incarnation, Int)?

    init(token: UUID, app: String, mark: String, ship: String, json: JSONValue, deadline: ContinuousClock.Instant) {
        self.token = token
        self.app = app
        self.mark = mark
        self.ship = ship
        self.json = json
        self.deadline = deadline
    }
}

enum ChannelEventDecoding {
    case event(ChannelEvent)
    case operationFailure(id: Int, error: Error)
    case invalid(Error)

    init(_ data: Data) {
        let json: JSONValue
        do {
            json = try JSONValue.parse(data)
        } catch {
            self = .invalid(error)
            return
        }
        do {
            self = .event(try ChannelEvent(json))
        } catch {
            if let id = Self.operationID(in: json) {
                self = .operationFailure(id: id, error: error)
            } else {
                self = .invalid(error)
            }
        }
    }

    private static func operationID(in json: JSONValue) -> Int? {
        guard case let .object(fields) = json,
              case let .int(number) = fields["id"],
              let id = Int(exactly: number), id >= 0
        else { return nil }
        return id
    }
}

private enum FrameDisposition {
    case consumed
    case resetChannel(Error)
}

private enum StreamEnd {
    case dropped(received: Bool)
    case status(Int)
    case cancelled
    case idle
    case malformed(Error)
}

private struct IdleWindow: Sendable {
    let limit: Duration
    private(set) var deadline: ContinuousClock.Instant

    init(limit: Duration, now: ContinuousClock.Instant) {
        self.limit = limit
        deadline = now.advanced(by: limit)
    }

    mutating func sawBytes(at now: ContinuousClock.Instant) {
        deadline = now.advanced(by: limit)
    }
}

enum GateEvent: Sendable {
    case signal(SSESignal)
    case quiet
    case ended
}

final class WatchdogTasks: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var active: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func started() {
        lock.lock()
        count += 1
        lock.unlock()
    }

    func finished() {
        lock.lock()
        count -= 1
        lock.unlock()
    }
}

final class IdleGate: @unchecked Sendable {
    private let lock = NSLock()
    private let watchdogs: WatchdogTasks
    private var window: IdleWindow
    private var buffer: [SSESignal] = []
    private var head = 0
    private var finished = false
    private var wake: CheckedContinuation<Void, Never>?
    private var held: GateEvent?
    // onCancel can run before install stores the waiter.
    private var abandoned = false

    init(limit: Duration, now: ContinuousClock.Instant, watchdogs: WatchdogTasks) {
        window = IdleWindow(limit: limit, now: now)
        self.watchdogs = watchdogs
    }

    func deliver(_ signal: SSESignal, now: ContinuousClock.Instant) {
        lock.lock()
        if case let .data(chunk) = signal, !chunk.isEmpty {
            window.sawBytes(at: now)
        }
        buffer.append(signal)
        let waiter = wake
        wake = nil
        lock.unlock()
        waiter?.resume()
    }

    func finish() {
        lock.lock()
        finished = true
        let waiter = wake
        wake = nil
        lock.unlock()
        waiter?.resume()
    }

    func next() async -> GateEvent {
        while !Task.isCancelled {
            if let event = take() { return event }
            let deadline = snapshotDeadline()
            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    self.watchdogs.started()
                    defer { self.watchdogs.finished() }
                    do {
                        try await Task.sleep(until: deadline, clock: ContinuousClock())
                    } catch {
                        return
                    }
                    self.resumeWaiter()
                }
                await withTaskCancellationHandler {
                    await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                        self.install(cont)
                    }
                } onCancel: {
                    self.abandon()
                }
                group.cancelAll()
            }
        }
        return .ended
    }

    private func take() -> GateEvent? {
        lock.lock()
        if let event = held {
            held = nil
            lock.unlock()
            return event
        }
        let event = decide(now: ContinuousClock.now)
        lock.unlock()
        return event
    }

    private func snapshotDeadline() -> ContinuousClock.Instant {
        lock.lock()
        let deadline = window.deadline
        lock.unlock()
        return deadline
    }

    private func install(_ cont: CheckedContinuation<Void, Never>) {
        lock.lock()
        if held == nil, let event = decide(now: ContinuousClock.now) {
            held = event
            lock.unlock()
            cont.resume()
            return
        }
        if held != nil || abandoned {
            lock.unlock()
            cont.resume()
            return
        }
        wake = cont
        lock.unlock()
    }

    private func resumeWaiter() {
        lock.lock()
        let waiter = wake
        wake = nil
        lock.unlock()
        waiter?.resume()
    }

    private func abandon() {
        lock.lock()
        abandoned = true
        let waiter = wake
        wake = nil
        lock.unlock()
        waiter?.resume()
    }

    private func decide(now: ContinuousClock.Instant) -> GateEvent? {
        if head < buffer.count {
            let signal = buffer[head]
            head += 1
            if head >= buffer.count - head {
                buffer.removeFirst(head)
                head = 0
            }
            return .signal(signal)
        }
        if finished {
            return .ended
        }
        if now >= window.deadline {
            return .quiet
        }
        return nil
    }
}

struct SSEParser {
    /// Far more than any fact an app reads, and little enough for a phone to hold.
    struct Limits {
        /// The most bytes in a line, not counting its newline.
        var line = 64 * 1_048_576
        /// The most bytes of data in an event, counting the newlines between its lines.
        var event = 64 * 1_048_576
    }

    private typealias Bytes = UnsafeRawBufferPointer.SubSequence
    /// A line buffer that grew past this is freed instead of kept for the next line.
    private static let keptLine = 1_048_576
    private let limits: Limits
    private var partialLine: [UInt8] = []
    private var eventID: String?
    private var payload = Data()
    /// Set when a line or an event passes its limit. The parser has let go of what it held and reads nothing more.
    private(set) var failure: AeroError?

    init(limits: Limits = Limits()) {
        self.limits = limits
    }

    mutating func append(_ chunk: Data) -> [(id: String, data: Data)] {
        var frames: [(id: String, data: Data)] = []
        chunk.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            var remaining = bytes[...]
            while failure == nil, let newline = remaining.firstIndex(of: 0x0A) {
                let line = remaining[..<newline]
                if partialLine.isEmpty {
                    consumeLine(line, frames: &frames)
                } else {
                    partialLine.append(contentsOf: line)
                    partialLine.withUnsafeBytes { consumeLine($0[...], frames: &frames) }
                    partialLine.removeAll(keepingCapacity: partialLine.count <= Self.keptLine)
                }
                remaining = remaining[(newline + 1)...]
            }
            guard failure == nil else { return }
            partialLine.append(contentsOf: remaining)
            if partialLine.count > limits.line { fail() }
        }
        return frames
    }

    private mutating func fail() {
        failure = .malformedEvent("size")
        partialLine = []
        eventID = nil
        payload = Data()
    }

    private mutating func consumeLine(_ bytes: Bytes, frames: inout [(id: String, data: Data)]) {
        guard bytes.count <= limits.line else { return fail() }
        let line = bytes.last == 0x0D ? bytes.dropLast() : bytes
        if line.isEmpty {
            if let eventID, !payload.isEmpty {
                frames.append((eventID, payload))
            }
            eventID = nil
            payload = Data()
        } else if line.starts(with: "id:".utf8) {
            eventID = String(decoding: line.dropFirst(3), as: UTF8.self).trimmingCharacters(in: .whitespaces)
        } else if line.starts(with: "data:".utf8) {
            var body = line.dropFirst(5)
            if body.first == UInt8(ascii: " ") { body = body.dropFirst() }
            if !payload.isEmpty { payload.append(0x0A) }
            guard payload.count + body.count <= limits.event else { return fail() }
            payload.append(contentsOf: body)
        }
    }
}
