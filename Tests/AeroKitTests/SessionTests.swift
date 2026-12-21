import Foundation
import Testing
@testable import AeroKit

@Test func scryBeforeLoginSendsNothing() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    await #expect(throws: AeroError.notAuthenticated) {
        try await session.scry(app: try Term("docket"), path: try ShipPath("/charges"))
    }
    #expect(fake.requests().isEmpty)
}

@Test func loginStoresCookieAndIgnoresLaterSetCookie() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: URL(string: fake.url.absoluteString + "/")!)
    try await session.login(code: "lidlut-tabwed-pillex-ridrup")
    #expect(await session.ship == Ship("~sampel-palnet"))
    let login = fake.requests()[0]
    #expect(login.method == "POST")
    #expect(login.path == "/~/login")
    #expect(login.body == "password=lidlut-tabwed-pillex-ridrup")
    #expect(login.headers["content-type"] == "application/x-www-form-urlencoded")
    #expect(login.headers["cookie"] == nil)

    fake.setExtraSetCookie("urbauth-~sampel-palnet=0vguest; Path=/; Max-Age=604800")
    let path = try ShipPath("/charges")
    let first = try await session.scry(app: try Term("docket"), path: path)
    let second = try await session.scry(app: try Term("docket"), path: path)
    #expect(first == .object(["initial": .object([:])]))
    #expect(second == first)
    let scries = fake.requests().filter { $0.path.hasPrefix("/~/scry/") }
    #expect(scries.count == 2)
    let cookie = "urbauth-~sampel-palnet=0vsession.1"
    #expect(scries.allSatisfy { $0.headers["cookie"] == cookie })
}

@Test func loginDoesNotForwardTheCodeOnRedirect() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    fake.failNextLogin(307, location: "/other")
    let session = AeroSession(shipURL: fake.url)
    do {
        try await fake.login(session)
        Issue.record("Expected a redirect error")
    } catch AeroError.http(let status, _) {
        #expect(status == 307)
    }
    #expect(fake.requests().map(\.path) == ["/~/login"])
    #expect(await session.ship == nil)
}

@Test func invalidLoginCookieDoesNotExposeTheSessionToken() async throws {
    let fake = FakeEyre(shipName: "~invalid")
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    do {
        try await fake.login(session)
        Issue.record("Expected an invalid ship error")
    } catch AeroError.invalidShip(let message) {
        #expect(!message.contains("0vsession"))
    }
    #expect(await session.urbauth() == nil)
}

@Test func serverErrorDuringLoginIsNotARejectedCode() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    fake.failNextLogin(502)
    let session = AeroSession(shipURL: fake.url)
    await #expect(throws: AeroError.http(status: 502, body: "no")) {
        try await session.login(code: "lidlut-tabwed-pillex-ridrup")
    }
    #expect(await session.ship == nil)
    #expect(AeroError.loginRejected(status: 502).isCredentialRejection == false)
    #expect(AeroError.loginRejected(status: 429).isCredentialRejection == false)
    #expect(AeroError.invalidShip("urbauth-~sampel-palnet=guest").isCredentialRejection == false)
}

@Test func rateLimitDuringLoginIsNotARejectedCode() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    fake.failNextLogin(429)
    let session = AeroSession(shipURL: fake.url)
    await #expect(throws: AeroError.http(status: 429, body: "no")) {
        try await session.login(code: "lidlut-tabwed-pillex-ridrup")
    }
    #expect(await session.ship == nil)
}

@Test func unauthorizedAndForbiddenLoginRejectTheCode() async throws {
    let unauthorized = FakeEyre()
    defer { unauthorized.stop() }
    unauthorized.failNextLogin(401)
    let first = AeroSession(shipURL: unauthorized.url)
    await #expect(throws: AeroError.loginRejected(status: 401)) {
        try await first.login(code: "lidlut-tabwed-pillex-ridrup")
    }
    #expect(AeroError.loginRejected(status: 401).isCredentialRejection)

    let forbidden = FakeEyre()
    defer { forbidden.stop() }
    forbidden.failNextLogin(403)
    let second = AeroSession(shipURL: forbidden.url)
    await #expect(throws: AeroError.loginRejected(status: 403)) {
        try await second.login(code: "lidlut-tabwed-pillex-ridrup")
    }
    #expect(AeroError.loginRejected(status: 403).isCredentialRejection)
}

@Test func wrongCodeIsRejected() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    await #expect(throws: AeroError.loginRejected(status: 400)) {
        try await session.login(code: "nope")
    }
    #expect(await session.ship == nil)
}

@Test func forbiddenScryLogsInOnce() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await session.login(code: "lidlut-tabwed-pillex-ridrup")
    fake.setScryForbiddenRemaining(1)
    let value = try await session.scry(app: try Term("docket"), path: try ShipPath("/charges"))
    #expect(value == .object(["initial": .object([:])]))
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 2)
    let scries = fake.requests().filter { $0.path.hasPrefix("/~/scry/") }
    #expect(scries.count == 2)
    #expect(scries[0].headers["cookie"] == "urbauth-~sampel-palnet=0vsession.1")
    #expect(scries[1].headers["cookie"] == "urbauth-~sampel-palnet=0vsession.2")
}

@Test func persistentForbiddenDoesNotLoop() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await session.login(code: "lidlut-tabwed-pillex-ridrup")
    fake.setScryForbiddenRemaining(5)
    await #expect(throws: AeroError.forbidden) {
        try await session.scry(app: try Term("docket"), path: try ShipPath("/charges"))
    }
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 2)
}

@Test func failedLoginKeepsTheOldCookie() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await session.login(code: "lidlut-tabwed-pillex-ridrup")
    fake.setCode("other-code")
    await #expect(throws: AeroError.loginRejected(status: 400)) {
        try await session.login(code: "lidlut-tabwed-pillex-ridrup")
    }
    let value = try await session.scry(app: try Term("docket"), path: try ShipPath("/charges"))
    #expect(value == .object(["initial": .object([:])]))
    let scry = fake.requests().last
    #expect(scry?.headers["cookie"] == "urbauth-~sampel-palnet=0vsession.1")
}

@Test func threadPostsSpider() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await session.login(code: "lidlut-tabwed-pillex-ridrup")
    let result = try await session.thread(
        desk: try Term("landscape"),
        inputMark: try Term("json"),
        name: try Term("hi"),
        outputMark: try Term("json"),
        body: .object(["n": .int(1)])
    )
    #expect(result == .object(["ran": .bool(true)]))
    let post = fake.requests().last
    #expect(post?.method == "POST")
    #expect(post?.path == "/spider/landscape/json/hi/json")
    #expect(post?.body == #"{"n":1}"#)
    #expect(post?.headers["cookie"] == "urbauth-~sampel-palnet=0vsession.1")
}

@Test func badAppNameDoesNotHitTheShip() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await session.login(code: "lidlut-tabwed-pillex-ridrup")
    await #expect(throws: AeroError.invalidTerm("Docket")) {
        let app = try Term("Docket")
        _ = try await session.scry(app: app, path: try ShipPath("/charges"))
    }
    #expect(fake.requests().filter { $0.path.hasPrefix("/~/scry/") }.isEmpty)
}

@Test(arguments: [URLError.Code.cannotConnectToHost, .cannotFindHost, .dnsLookupFailed])
func pokeConnectionSetupFailureIsDefinite(_ code: URLError.Code) {
    #expect(AeroSession.pokePUTError(URLError(code)) == .http(status: 0, body: ""))
}

@Test(arguments: [URLError.Code.timedOut, .networkConnectionLost, .cancelled, .cannotParseResponse])
func pokeUncertainTransportFailureHasUnknownOutcome(_ code: URLError.Code) {
    #expect(AeroSession.pokePUTError(URLError(code)) == .outcomeUnknown)
}

@Test func pokeTransportClassificationChecksErrorDomain() {
    let error = NSError(domain: "TestTransport", code: URLError.cannotConnectToHost.rawValue)
    #expect(AeroSession.pokePUTError(error) == .outcomeUnknown)
}
