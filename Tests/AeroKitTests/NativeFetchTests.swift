import Foundation
import Testing
@testable import AeroKit

@Test func globManifestUsesTheBase() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = try await loggedIn(fake)
    fake.setScryBody(chargesBody(
        desk: "landscape",
        href: #"{"glob":{"base":"groups","glob-reference":{"hash":"0v1","location":{"http":"https://example.com"}}}}"#,
        chad: #"{"glob":null}"#
    ))
    fake.setFile(
        "/apps/groups/aero.json",
        contentType: "application/json",
        body: #"{"module":"groups","minVersion":"1.0.0"}"#
    )
    let charge = try await onlyCharge(session)
    let manifest = try await session.nativeManifest(for: charge)
    let minimum = try ModuleVersion("1.0.0")
    #expect(manifest?.module.value == "groups")
    #expect(manifest?.minVersion == minimum)
    let gets = fake.requests().filter { $0.path == "/apps/groups/aero.json" }
    #expect(gets.map(\.method) == ["GET"])
    #expect(gets.first?.headers["cookie"] == "urbauth-~sampel-palnet=0vsession.1")
}

@Test func siteManifestUsesTheHrefPath() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = try await loggedIn(fake)
    fake.setScryBody(chargesBody(
        desk: "seer",
        href: #"{"site":"/apps/omart"}"#,
        chad: #"{"site":null}"#
    ))
    fake.setFile(
        "/apps/omart/aero.json",
        contentType: "application/json; charset=utf-8",
        body: #"{"module":"seer","minVersion":"2.0.0"}"#
    )
    let charge = try await onlyCharge(session)
    let manifest = try await session.nativeManifest(for: charge)
    #expect(manifest?.module.value == "seer")
    #expect(fake.requests().contains { $0.path == "/apps/omart/aero.json" })
    #expect(!fake.requests().contains { $0.path == "/apps/seer/aero.json" })
}

@Test func missingGlobFileIsIndexHTMLAndMeansWeb() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = try await loggedIn(fake)
    fake.setScryBody(chargesBody(desk: "groups", href: globHref("groups"), chad: #"{"glob":null}"#))
    fake.setFile(
        "/apps/groups/aero.json",
        status: 200,
        contentType: "text/html",
        body: "<!doctype html><html><body>index</body></html>"
    )
    let charge = try await onlyCharge(session)
    let manifest = try await session.nativeManifest(for: charge)
    #expect(manifest == nil)
    let registry = try NativeRegistry([
        StubFetchModule(id: try ModuleID("groups"), version: try ModuleVersion("9.0.0")),
    ])
    guard case .web = registry.resolve(charge: charge, manifest: manifest) else {
        Issue.record("index.html resolves to web")
        return
    }
}

@Test func missingSiteFileIsNotAnError() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = try await loggedIn(fake)
    fake.setScryBody(chargesBody(desk: "seer", href: #"{"site":"/apps/seer"}"#, chad: #"{"site":null}"#))
    let charge = try await onlyCharge(session)
    let manifest = try await session.nativeManifest(for: charge)
    #expect(manifest == nil)
    #expect(fake.requests().contains { $0.method == "GET" && $0.path == "/apps/seer/aero.json" })
}

@Test func badManifestJSONMeansWeb() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = try await loggedIn(fake)
    fake.setScryBody(chargesBody(desk: "groups", href: globHref("groups"), chad: #"{"glob":null}"#))
    fake.setFile("/apps/groups/aero.json", contentType: "application/json", body: "{")
    let charge = try await onlyCharge(session)
    #expect(try await session.nativeManifest(for: charge) == nil)
}

@Test func manifestServerErrorThrows() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = try await loggedIn(fake)
    fake.setScryBody(chargesBody(desk: "groups", href: globHref("groups"), chad: #"{"glob":null}"#))
    fake.setFile("/apps/groups/aero.json", status: 500, body: "no")
    let charge = try await onlyCharge(session)
    await #expect(throws: AeroError.http(status: 500, body: "no")) {
        try await session.nativeManifest(for: charge)
    }
}

@Test func installAndMismatchDoNotFetch() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = try await loggedIn(fake)
    fake.setScryBody(#"""
    {"initial":{
      "base":{"title":"Base","info":"i","color":"0x0","href":{"glob":{"base":"base","glob-reference":{"hash":"0v1","location":{"http":"https://example.com"}}}},"image":null,"version":"1.0.0","license":"MIT","website":"https://example.com","chad":{"install":null}},
      "odd":{"title":"Odd","info":"i","color":"0x0","href":{"site":"/apps/odd"},"image":null,"version":"1.0.0","license":"MIT","website":"https://example.com","chad":{"glob":null}}
    }}
    """#)
    let charges = try await session.charges()
    for charge in charges.apps {
        #expect(try await session.nativeManifest(for: charge) == nil)
    }
    #expect(!fake.requests().contains { $0.path.hasSuffix("/aero.json") })
}

@Test func manifestRedirectIsWeb() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = try await loggedIn(fake)
    fake.setScryBody(chargesBody(desk: "groups", href: globHref("groups"), chad: #"{"glob":null}"#))
    fake.setFile(
        "/apps/groups/aero.json",
        status: 307,
        location: "/apps/groups/followed.json",
        body: ""
    )
    fake.setFile(
        "/apps/groups/followed.json",
        contentType: "application/json",
        body: #"{"module":"groups","minVersion":"1.0.0"}"#
    )
    let charge = try await onlyCharge(session)
    let manifest = try await session.nativeManifest(for: charge)
    #expect(manifest == nil)
    #expect(!fake.requests().contains { $0.path == "/apps/groups/followed.json" })
}

@Test func manifestHTMLServerErrorThrows() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = try await loggedIn(fake)
    fake.setScryBody(chargesBody(desk: "groups", href: globHref("groups"), chad: #"{"glob":null}"#))
    fake.setFile(
        "/apps/groups/aero.json",
        status: 500,
        contentType: "text/html",
        body: "<html>no</html>"
    )
    let charge = try await onlyCharge(session)
    await #expect(throws: AeroError.http(status: 500, body: "<html>no</html>")) {
        try await session.nativeManifest(for: charge)
    }
}

@Test func manifestStaysUnauthorizedAfterOneRetry() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = try await loggedIn(fake)
    fake.setScryBody(chargesBody(desk: "groups", href: globHref("groups"), chad: #"{"glob":null}"#))
    fake.setFile(
        "/apps/groups/aero.json",
        contentType: "application/json",
        body: #"{"module":"groups","minVersion":"1.0.0"}"#
    )
    fake.failNextFiles(2)
    let charge = try await onlyCharge(session)
    await #expect(throws: AeroError.unauthorized) {
        try await session.nativeManifest(for: charge)
    }
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 2)
    #expect(fake.requests().filter { $0.path == "/apps/groups/aero.json" }.count == 2)
}

@Test func manifestStaysForbiddenAfterOneRetry() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = try await loggedIn(fake)
    fake.setScryBody(chargesBody(desk: "groups", href: globHref("groups"), chad: #"{"glob":null}"#))
    fake.setFile(
        "/apps/groups/aero.json",
        contentType: "application/json",
        body: #"{"module":"groups","minVersion":"1.0.0"}"#
    )
    fake.failNextFiles(2, status: 403)
    let charge = try await onlyCharge(session)
    await #expect(throws: AeroError.forbidden) {
        try await session.nativeManifest(for: charge)
    }
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 2)
    #expect(fake.requests().filter { $0.path == "/apps/groups/aero.json" }.count == 2)
}

@Test func expiredManifestCookieLogsInOnce() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = try await loggedIn(fake)
    fake.setScryBody(chargesBody(desk: "groups", href: globHref("groups"), chad: #"{"glob":null}"#))
    fake.setFile(
        "/apps/groups/aero.json",
        contentType: "application/json",
        body: #"{"module":"groups","minVersion":"1.0.0"}"#
    )
    fake.failNextFiles(1)
    let charge = try await onlyCharge(session)
    let manifest = try await session.nativeManifest(for: charge)
    #expect(manifest?.module.value == "groups")
    #expect(fake.requests().filter { $0.path == "/~/login" }.count == 2)
    let gets = fake.requests().filter { $0.path == "/apps/groups/aero.json" }
    #expect(gets.count == 2)
    #expect(gets[1].headers["cookie"] == "urbauth-~sampel-palnet=0vsession.2")
}

private struct StubFetchModule: NativeModule {
    var id: ModuleID
    var version: ModuleVersion
}

private func loggedIn(_ fake: FakeEyre) async throws -> AeroSession {
    let session = AeroSession(shipURL: fake.url)
    try await session.login(code: "lidlut-tabwed-pillex-ridrup")
    return session
}

private func onlyCharge(_ session: AeroSession) async throws -> Charge {
    let charges = try await session.charges()
    return try #require(charges.apps.first)
}

private func globHref(_ base: String) -> String {
    #"{"glob":{"base":"\#(base)","glob-reference":{"hash":"0v1","location":{"http":"https://example.com"}}}}"#
}

private func chargesBody(desk: String, href: String, chad: String) -> String {
    """
    {"initial":{"\(desk)":{"title":"Title","info":"info","color":"0x0","href":\(href),"image":null,"version":"1.0.0","license":"MIT","website":"https://example.com","chad":\(chad)}}}
    """
}
