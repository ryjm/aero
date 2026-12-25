#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif
import Foundation
import Testing
@testable import AeroKit

@Test func fakeAckPrunesReplayWithoutRegressingOnOlderAcknowledgements() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let cookie = try await fakeCookie(fake)
    let uid = UUID().uuidString
    try fakePut(fake, cookie, uid, #"[{"action":"subscribe","id":7}]"#)
    fake.pushFact(.string("acknowledged"), uid: uid, subscription: 7)
    fake.pushFact(.string("retained"), uid: uid, subscription: 7)
    try fakePut(fake, cookie, uid, #"[{"action":"ack","event-id":1}]"#)
    try fakePut(fake, cookie, uid, #"[{"action":"ack","event-id":0}]"#)

    let replay = try IndependentEyreWireClient(fake.url)
    defer { replay.disconnect() }
    try replay.request("GET", path: "/~/channel/\(uid)", cookie: cookie)
    #expect(try replay.status() == 200)
    #expect(try replay.event() == FakeWireEvent(id: 2, subscription: 7, response: "diff", json: "retained"))
    #expect(try replay.isQuiet())

    try fakePut(fake, cookie, uid, #"[{"action":"ack","event-id":2}]"#)
    fake.pushFact(.string("next"), uid: uid, subscription: 7)
    let next = try IndependentEyreWireClient(fake.url)
    defer { next.disconnect() }
    try next.request("GET", path: "/~/channel/\(uid)", cookie: cookie)
    #expect(try next.status() == 200)
    #expect(try next.event() == FakeWireEvent(id: 3, subscription: 7, response: "diff", json: "next"))
}

@Test func fakeFactsPreserveExplicitTargetsAndNewestChannelDefault() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let cookie = try await fakeCookie(fake)
    let firstUID = UUID().uuidString
    let secondUID = UUID().uuidString
    try fakePut(fake, cookie, firstUID, #"[{"action":"subscribe","id":7},{"action":"subscribe","id":8}]"#)
    try fakePut(fake, cookie, secondUID, #"[{"action":"subscribe","id":7}]"#)
    try fakePut(fake, cookie, firstUID, #"[{"action":"ack","event-id":1}]"#)
    try fakePut(fake, cookie, secondUID, #"[{"action":"ack","event-id":0}]"#)
    fake.pushFact(.string("first-seven"), uid: firstUID, subscription: 7)
    fake.pushFact(.string("second-seven"), uid: secondUID, subscription: 7)
    fake.pushFact(.string("first-eight"), uid: firstUID, subscription: 8)
    fake.pushFact(.string("not-subscribed"), uid: secondUID, subscription: 8)

    let first = try IndependentEyreWireClient(fake.url)
    defer { first.disconnect() }
    try first.request("GET", path: "/~/channel/\(firstUID)", cookie: cookie)
    #expect(try first.status() == 200)
    #expect(try first.event() == FakeWireEvent(id: 2, subscription: 7, response: "diff", json: "first-seven"))
    #expect(try first.event() == FakeWireEvent(id: 3, subscription: 8, response: "diff", json: "first-eight"))
    #expect(try first.isQuiet())
    let second = try IndependentEyreWireClient(fake.url)
    defer { second.disconnect() }
    try second.request("GET", path: "/~/channel/\(secondUID)", cookie: cookie)
    #expect(try second.status() == 200)
    #expect(try second.event() == FakeWireEvent(id: 1, subscription: 7, response: "diff", json: "second-seven"))
    #expect(try second.isQuiet())
    try fakePut(fake, cookie, firstUID, #"[{"action":"subscribe","id":9}]"#)
    #expect(try first.event().subscription == 9)
    fake.pushFact(.string("convenience"))
    #expect(try second.event() == FakeWireEvent(id: 2, subscription: 7, response: "diff", json: "convenience"))
}

@Test func fakeFactsGoToTheNewestSubscriptionStillHeld() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let cookie = try await fakeCookie(fake)
    let uid = UUID().uuidString
    try fakePut(fake, cookie, uid, #"[{"action":"unsubscribe","id":5,"subscription":3},{"action":"subscribe","id":6}]"#)
    try fakePut(fake, cookie, uid, #"[{"action":"unsubscribe","id":2,"subscription":1},{"action":"subscribe","id":3}]"#)
    try fakePut(fake, cookie, uid, #"[{"action":"ack","event-id":1}]"#)
    fake.pushFact(.string("newest"))
    try fakePut(fake, cookie, uid, #"[{"action":"unsubscribe","id":7,"subscription":6}]"#)
    fake.pushFact(.string("older"))
    try fakePut(fake, cookie, uid, #"[{"action":"unsubscribe","id":8,"subscription":3}]"#)
    fake.pushFact(.string("none-held"))

    let stream = try IndependentEyreWireClient(fake.url)
    defer { stream.disconnect() }
    try stream.request("GET", path: "/~/channel/\(uid)", cookie: cookie)
    #expect(try stream.status() == 200)
    #expect(try stream.event() == FakeWireEvent(id: 2, subscription: 6, response: "diff", json: "newest"))
    #expect(try stream.event() == FakeWireEvent(id: 3, subscription: 3, response: "diff", json: "older"))
    #expect(try stream.isQuiet())
}

@Test func fakeLiveChannelEnforcesOwnershipBetweenAuthenticatedIdentities() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let owner = try await fakeCookie(fake)
    let other = try await fakeCookie(fake, identity: "other-owner")
    let uid = UUID().uuidString
    try fakePut(fake, owner, uid, "[]")
    let getStatus = try fakeStatus(fake, other, "GET", uid)
    let deleteStatus = try fakeStatus(fake, other, "PUT", uid, body: #"[{"action":"delete","id":1}]"#)
    #expect(getStatus == 403)
    #expect(deleteStatus == 403)
    #expect(fake.channelLive(uid))
    let owned = try IndependentEyreWireClient(fake.url)
    defer { owned.disconnect() }
    try owned.request("GET", path: "/~/channel/\(uid)", cookie: owner)
    #expect(try owned.status() == 200)
    let otherUID = UUID().uuidString
    try fakePut(fake, other, otherUID, "[]")
    let reverseStatus = try fakeStatus(fake, owner, "GET", otherUID)
    #expect(reverseStatus == 403)
}

@Test(arguments: [false, true])
func fakeDeleteKeepsStreamsOpenAndSilencesAcksAcrossRegistration(deleteBeforeRegistration: Bool) async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let cookie = try await fakeCookie(fake)
    let uid = UUID().uuidString
    try fakePut(fake, cookie, uid, #"[{"action":"subscribe","id":7}]"#)
    let stream = try IndependentEyreWireClient(fake.url)
    defer { stream.disconnect() }
    if deleteBeforeRegistration { fake.holdNextStreamRegistrations(1) }
    try stream.request("GET", path: "/~/channel/\(uid)", cookie: cookie)
    if deleteBeforeRegistration {
        try await fakeEventually { fake.heldStreamRegistrationCount() == 1 }
    } else {
        #expect(try stream.status() == 200)
        #expect(try stream.event().response == "subscribe")
    }
    try fakePut(fake, cookie, uid, #"[{"action":"delete","id":8}]"#)
    if deleteBeforeRegistration {
        fake.releaseStreamRegistrations()
        #expect(try stream.status() == 200)
        try stream.consumeInitialComment()
    }
    fake.writeHeartbeat()
    fake.pushFact(.string("deleted"), uid: uid, subscription: 7)
    #expect(try stream.isQuiet())
    #expect(!fake.hasStream(uid))
    fake.dropStreams()
    #expect(try stream.isClosed())
}

@Test func fakeHeaderGateWithholdsAllBytesAndCanRelease() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let cookie = try await fakeCookie(fake)
    let uid = UUID().uuidString
    try fakePut(fake, cookie, uid, "[]")
    fake.holdNextStreamHeaders(1)
    let stream = try IndependentEyreWireClient(fake.url)
    defer { stream.disconnect() }
    try stream.request("GET", path: "/~/channel/\(uid)", cookie: cookie)
    try await fakeEventually { fake.heldStreamHeaderCount() == 1 }
    #expect(try stream.isQuiet())
    fake.releaseStreamHeaders()
    #expect(try stream.status() == 200)
    try stream.consumeInitialComment()
    #expect(fake.heldStreamHeaderCount() == 0)
    fake.dropStreams()
    #expect(try stream.isClosed())
}

@Test func fakeBodyGateSendsHeadersThenWithholdsEventsUntilReleased() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let cookie = try await fakeCookie(fake)
    let uid = UUID().uuidString
    try fakePut(fake, cookie, uid, #"[{"action":"subscribe","id":7}]"#)
    fake.holdNextStreamBodies(1)
    let stream = try IndependentEyreWireClient(fake.url)
    defer { stream.disconnect() }
    try stream.request("GET", path: "/~/channel/\(uid)", cookie: cookie)
    #expect(try stream.status() == 200)
    try stream.consumeInitialComment()
    try await fakeEventually { fake.heldStreamBodyCount() == 1 }
    #expect(try stream.isQuiet())
    fake.releaseStreamBodies()
    #expect(try stream.event().response == "subscribe")
    #expect(fake.heldStreamBodyCount() == 0)
    fake.dropStreams()
    #expect(try stream.isClosed())
}

@Test func fakeStopUnblocksSocketOwnersAndMakesLateReleasesSafe() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let cookie = try await fakeCookie(fake)
    let uid = UUID().uuidString
    try fakePut(fake, cookie, uid, "[]")
    fake.holdNextStreamHeaders(1)
    let headers = try IndependentEyreWireClient(fake.url)
    defer { headers.disconnect() }
    try headers.request("GET", path: "/~/channel/\(uid)", cookie: cookie)
    try await fakeEventually { fake.heldStreamHeaderCount() == 1 }
    fake.holdNextStreamRegistrations(1)
    let registration = try IndependentEyreWireClient(fake.url)
    defer { registration.disconnect() }
    try registration.request("GET", path: "/~/channel/\(uid)", cookie: cookie)
    try await fakeEventually { fake.heldStreamRegistrationCount() == 1 }
    fake.holdNextPuts(1)
    let put = try IndependentEyreWireClient(fake.url)
    defer { put.disconnect() }
    try put.request("PUT", path: "/~/channel/\(uid)", cookie: cookie, body: "[]")
    try await fakeEventually { fake.heldPutCount() == 1 }
    fake.holdNextScrys(1)
    let scry = try IndependentEyreWireClient(fake.url)
    defer { scry.disconnect() }
    try scry.request("GET", path: "/~/scry/test/state.json", cookie: cookie)
    try await fakeEventually { fake.heldScryCount() == 1 }
    fake.setHoldLogin(true)
    let firstLogin = Task { try await fake.login(AeroSession(shipURL: fake.url)) }
    let secondLogin = Task { try await fake.login(AeroSession(shipURL: fake.url)) }
    try await fakeEventually { fake.requests().filter { $0.path == "/~/login" }.count == 3 }
    let partial = try IndependentEyreWireClient(fake.url)
    defer { partial.disconnect() }
    try partial.send("GET / HTTP/1.1\r\n")
    try await fakeEventually { fake.openConnectionCount() == 7 }
    fake.stop()
    fake.stop()
    try await fakeEventually { fake.openConnectionCount() == 0 }
    #expect(fake.heldStreamHeaderCount() == 0)
    #expect(fake.heldStreamRegistrationCount() == 0)
    #expect(fake.heldPutCount() == 0)
    #expect(fake.heldScryCount() == 0)
    for socket in [headers, registration, put, scry, partial] {
        #expect(try socket.isClosed())
    }
    if case .success = await firstLogin.result { Issue.record("Stopped login unexpectedly succeeded") }
    if case .success = await secondLogin.result { Issue.record("Stopped login unexpectedly succeeded") }
    fake.releaseStreamHeaders()
    fake.releaseStreamRegistrations()
    fake.releaseHeldPuts()
    fake.releaseHeldScrys(status: 200)
    fake.releaseLogin()
    try await fakeEventually { fake.hasStoppedAccepting() }
}

@Test func fakeDroppedStreamDescriptorsDoNotDamageNewRequests() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let cookie = try await fakeCookie(fake)
    let uid = UUID().uuidString
    try fakePut(fake, cookie, uid, "[]")
    for _ in 0..<32 {
        let stream = try IndependentEyreWireClient(fake.url)
        defer { stream.disconnect() }
        try stream.request("GET", path: "/~/channel/\(uid)", cookie: cookie)
        #expect(try stream.status() == 200)
        try stream.consumeInitialComment()
        fake.dropStreams()
        try fakePut(fake, cookie, uid, "[]")
        #expect(try stream.isClosed())
    }
    fake.stop()
    try await fakeEventually { fake.openConnectionCount() == 0 }
}

private func fakeCookie(_ fake: FakeEyre, identity: String? = nil) async throws -> String {
    let session = AeroSession(shipURL: fake.url)
    try await fake.login(session, as: identity)
    guard let auth = await session.urbauth() else { throw FakeWireError.malformed }
    return "\(auth.name)=\(auth.value)"
}

private func fakePut(_ fake: FakeEyre, _ cookie: String, _ uid: String, _ body: String) throws {
    let status = try fakeStatus(fake, cookie, "PUT", uid, body: body)
    #expect(status == 204)
}

private func fakeStatus(
    _ fake: FakeEyre, _ cookie: String, _ method: String, _ uid: String, body: String = ""
) throws -> Int {
    let socket = try IndependentEyreWireClient(fake.url)
    defer { socket.disconnect() }
    try socket.request(method, path: "/~/channel/\(uid)", cookie: cookie, body: body)
    return try socket.status()
}

private func fakeEventually(_ predicate: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(2)
    while !predicate() {
        guard ContinuousClock.now < deadline else { throw FakeWireError.timeout }
        try await Task.sleep(for: .milliseconds(5))
    }
}

private struct FakeWireEvent: Equatable {
    var id: Int
    var subscription: Int
    var response: String
    var json: String?
}

private enum FakeWireError: Error {
    case system(Int32)
    case timeout
    case closed
    case malformed
}

private final class IndependentEyreWireClient {
    private var fd: Int32
    private var buffered = Data()

    init(_ url: URL) throws {
        #if os(Linux)
        let kind = Int32(SOCK_STREAM.rawValue)
        #else
        let kind = SOCK_STREAM
        #endif
        let socketFD = socket(AF_INET, kind, 0)
        guard socketFD >= 0 else { throw FakeWireError.system(errno) }
        fd = socketFD
        var timeout = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = UInt16(url.port!).bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(socketFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if result != 0 {
            let error = errno
            disconnect()
            throw FakeWireError.system(error)
        }
    }

    deinit { disconnect() }

    func disconnect() {
        guard fd >= 0 else { return }
        close(fd)
        fd = -1
    }

    func send(_ text: String) throws {
        let bytes = Array(text.utf8)
        var offset = 0
        while offset < bytes.count {
            let count = bytes.withUnsafeBytes { raw in
                write(fd, raw.baseAddress! + offset, bytes.count - offset)
            }
            guard count > 0 else { throw FakeWireError.system(errno) }
            offset += count
        }
    }

    func request(_ method: String, path: String, cookie: String, body: String = "") throws {
        try send("\(method) \(path) HTTP/1.1\r\nHost: localhost\r\nCookie: \(cookie)\r\nContent-Length: \(body.utf8.count)\r\n\r\n\(body)")
    }

    func status() throws -> Int {
        let header = try through("\r\n\r\n")
        guard let line = header.components(separatedBy: "\r\n").first,
              let status = line.split(separator: " ").dropFirst().first.flatMap({ Int($0) })
        else { throw FakeWireError.malformed }
        return status
    }

    func consumeInitialComment() throws {
        guard try through("\n") == ":\n" else { throw FakeWireError.malformed }
    }

    func event() throws -> FakeWireEvent {
        let frame = try through("\n\n")
        let lines = frame.components(separatedBy: "\n")
        guard let idLine = lines.first(where: { $0.hasPrefix("id: ") }),
              let id = Int(idLine.dropFirst(4)),
              let payload = lines.first(where: { $0.hasPrefix("data: ") }),
              let json = try JSONSerialization.jsonObject(with: Data(payload.dropFirst(6).utf8)) as? [String: Any],
              let subscription = json["id"] as? Int,
              let response = json["response"] as? String
        else { throw FakeWireError.malformed }
        return FakeWireEvent(id: id, subscription: subscription, response: response, json: json["json"] as? String)
    }

    func isQuiet() throws -> Bool {
        guard buffered.isEmpty else { return false }
        return try receive(timeoutMS: 150) == .timeout
    }

    func isClosed() throws -> Bool {
        guard buffered.isEmpty else { return false }
        return try receive(timeoutMS: 2_000) == .closed
    }

    private func through(_ delimiter: String) throws -> String {
        let separator = Data(delimiter.utf8)
        let deadline = ContinuousClock.now + .seconds(2)
        while true {
            if let range = buffered.range(of: separator) {
                let text = String(decoding: buffered[..<range.upperBound], as: UTF8.self)
                buffered.removeSubrange(..<range.upperBound)
                return text
            }
            guard ContinuousClock.now < deadline else { throw FakeWireError.timeout }
            switch try receive(timeoutMS: 100) {
            case .bytes: break
            case .timeout: continue
            case .closed: throw FakeWireError.closed
            }
        }
    }

    private enum ReadResult: Equatable { case bytes, timeout, closed }

    private func receive(timeoutMS: Int32) throws -> ReadResult {
        var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let ready = poll(&descriptor, 1, timeoutMS)
        if ready == 0 { return .timeout }
        guard ready > 0 else { throw FakeWireError.system(errno) }
        var bytes = [UInt8](repeating: 0, count: 4096)
        let count = bytes.withUnsafeMutableBytes { raw in
            read(fd, raw.baseAddress, raw.count)
        }
        if count == 0 || (count < 0 && errno == ECONNRESET) { return .closed }
        guard count > 0 else { throw FakeWireError.system(errno) }
        buffered.append(bytes, count: count)
        return .bytes
    }
}
