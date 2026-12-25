import Foundation
import Testing
@testable import AeroKit

@Test func urbauthIsNilBeforeLogin() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    #expect(await session.urbauth() == nil)
    await #expect(throws: AeroError.loginRejected(status: 400)) {
        try await session.login(code: "nope")
    }
    #expect(await session.urbauth() == nil)
}

@Test func urbauthReadsTheReadyCookie() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url)
    try await session.login(code: "lidlut-tabwed-pillex-ridrup")
    let auth = try #require(await session.urbauth())
    #expect(auth.name == "urbauth-~sampel-palnet")
    #expect(auth.value == "0vsession.1")
    let rendered = String(describing: auth)
    #expect(rendered == "Urbauth(urbauth-~sampel-palnet)")
    #expect(!rendered.contains("0vsession.1"))
    #expect(!String(reflecting: auth).contains("0vsession.1"))
    var dumped = ""
    dump(auth, to: &dumped)
    #expect(!dumped.contains("0vsession.1"))
    let mirrored = Mirror(reflecting: auth).children.map { String(describing: $0.value) }
    #expect(mirrored.allSatisfy { !$0.contains("0vsession.1") })
}

@Test(arguments: ["; Path=/", ";\u{301} Path=/", ";\u{200D}; Path=/"])
func sessionCookieEndsAtTheFirstSemicolonByte(_ attributes: String) throws {
    let cookie = try #require(SessionCookie(setCookie: "urbauth-~zod=0v1.abcde" + attributes))
    #expect(cookie.headerValue == "urbauth-~zod=0v1.abcde")
}
