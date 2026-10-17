import Foundation
import Testing
@testable import AeroKit

@Test func chargesSplitGlobAndSite() throws {
    let json = try JSONValue.parse(Data(#"""
    {"initial":{
      "seer":{"title":"Seer","info":"watch","color":"0x0","href":{"site":"/apps/seer"},"image":"/apps/seer/icon.svg","version":"0.1.0","license":"MIT","website":"https://example.com","chad":{"site":null},"extra":true},
      "groups":{"title":"Groups","info":"talk","color":"0xd9.7706","href":{"glob":{"base":"groups","glob-reference":{"hash":"0v1.jhttn","location":{"http":"https://example.com/groups"}}}},"image":null,"version":"11.4.0","license":"MIT","website":"https://tlon.io","chad":{"glob":null}}
    }}
    """#.utf8))
    let charges = try Charges(json)
    #expect(charges.apps.map(\.desk.value) == ["groups", "seer"])

    let groups = charges.apps[0]
    #expect(groups.title == "Groups")
    #expect(groups.info == "talk")
    #expect(groups.color.value == "0xd9.7706")
    #expect(groups.image == nil)
    #expect(groups.version.major == 11)
    #expect(groups.version.minor == 4)
    #expect(groups.version.patch == 0)
    #expect(groups.license == "MIT")
    #expect(groups.website == "https://tlon.io")
    #expect(groups.chad == .glob)
    guard case let .glob(base, reference) = groups.href else {
        Issue.record("groups is a glob app")
        return
    }
    #expect(base.value == "groups")
    #expect(reference.hash == "0v1.jhttn")
    guard case let .http(url) = reference.location else {
        Issue.record("groups glob is fetched over http")
        return
    }
    #expect(url == "https://example.com/groups")

    let seer = charges.apps[1]
    #expect(seer.chad == .site)
    #expect(seer.image == "/apps/seer/icon.svg")
    #expect(seer.version.major == 0)
    #expect(seer.version.minor == 1)
    #expect(seer.version.patch == 0)
    guard case let .site(path) = seer.href else {
        Issue.record("seer is a site app")
        return
    }
    #expect(path.wire == "/apps/seer")
}

@Test func chargesReadAnAmesGlob() throws {
    let json = try document(desk: "webterm", href: #"{"glob":{"base":"webterm","glob-reference":{"hash":"0v0","location":{"ames":"~zod"}}}}"#, chad: #"{"glob":null}"#)
    let charges = try Charges(json)
    guard case let .glob(base, reference) = charges.apps[0].href else {
        Issue.record("webterm is a glob app")
        return
    }
    #expect(base.value == "webterm")
    guard case let .ames(ship) = reference.location else {
        Issue.record("webterm glob is fetched over ames")
        return
    }
    #expect(ship.name == "~zod")
}

@Test func chargesAcceptAnEmptyInitialMap() throws {
    let charges = try Charges(.object(["initial": .object([:])]))
    #expect(charges.apps.isEmpty)
}

@Test func chargesRejectADocumentWithoutInitial() {
    #expect(throws: ChargesError.notInitial) {
        try Charges(.object([
            "groups": .object(["chad": .object(["glob": .null])]),
        ]))
    }
}

@Test func chargesRejectANonNullGlobChad() throws {
    let json = try document(desk: "groups", href: globHref("groups"), chad: #"{"glob":"0v1"}"#)
    #expect(throws: ChargesError.invalidCharge(desk: "groups")) {
        try Charges(json)
    }
}

@Test func chargesRejectAnUnknownChad() throws {
    let json = try document(desk: "groups", href: globHref("groups"), chad: #"{"kids":null}"#)
    #expect(throws: ChargesError.invalidCharge(desk: "groups")) {
        try Charges(json)
    }
}

@Test func chargesKeepInstallSuspendAndHung() throws {
    let install = try Charges(try document(desk: "base", href: globHref("base"), chad: #"{"install":null}"#))
    #expect(install.apps[0].chad == .install)
    let suspended = try Charges(try document(desk: "base", href: globHref("base"), chad: #"{"suspend":null}"#))
    #expect(suspended.apps[0].chad == .suspend)
    let hung = try Charges(try document(desk: "base", href: globHref("base"), chad: #"{"hung":"lost"}"#))
    #expect(hung.apps[0].chad == .hung("lost"))
}

@Test func chargesRejectAShortVersion() throws {
    let json = try document(desk: "groups", href: globHref("groups"), chad: #"{"glob":null}"#, version: "1.0")
    #expect(throws: ChargesError.invalidCharge(desk: "groups")) {
        try Charges(json)
    }
}

@Test func chargesRejectABadDeskName() throws {
    let json = try JSONValue.parse(Data(#"""
    {"initial":{"Groups":{"title":"G","info":"i","color":"0x0","href":{"site":"/apps/groups"},"image":null,"version":"1.0.0","license":"MIT","website":"https://example.com","chad":{"site":null}}}}
    """#.utf8))
    #expect(throws: ChargesError.invalidCharge(desk: "Groups")) {
        try Charges(json)
    }
}

@Test func chargesUseTheScryPath() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    fake.setScryBody(#"""
    {"initial":{"landscape":{"title":"Landscape","info":"home","color":"0xff","href":{"glob":{"base":"landscape","glob-reference":{"hash":"0v1","location":{"http":"https://example.com/l"}}}},"image":null,"version":"1.0.0","license":"MIT","website":"https://tlon.io","chad":{"glob":null}}}}
    """#)
    let session = AeroSession(shipURL: fake.url)
    try await session.login(code: "lidlut-tabwed-pillex-ridrup")
    let charges = try await session.charges()
    #expect(charges.apps.map(\.desk.value) == ["landscape"])
    let scries = fake.requests().filter { $0.path.hasPrefix("/~/scry/") }
    #expect(scries.map(\.path) == ["/~/scry/docket/charges.json"])
}

private func globHref(_ base: String) -> String {
    #"{"glob":{"base":"\#(base)","glob-reference":{"hash":"0v1","location":{"http":"https://example.com"}}}}"#
}

private func document(desk: String, href: String, chad: String, version: String = "1.0.0") throws -> JSONValue {
    let raw = """
    {"initial":{"\(desk)":{"title":"Title","info":"info","color":"0x0","href":\(href),"image":null,"version":"\(version)","license":"MIT","website":"https://example.com","chad":\(chad)}}}
    """
    return try JSONValue.parse(Data(raw.utf8))
}
