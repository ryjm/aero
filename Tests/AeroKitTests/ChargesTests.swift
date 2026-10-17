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
    let parsed = try charges(in: json)
    #expect(parsed.map(\.desk.value) == ["groups", "seer"])

    let groups = parsed[0]
    #expect(groups.title == "Groups")
    #expect(groups.color == "0xd9.7706")
    #expect(groups.image == nil)
    #expect(groups.version?.text == "11.4.0")
    #expect(groups.chad == .glob)
    guard case let .glob(base) = groups.href else {
        Issue.record("groups is a glob app")
        return
    }
    #expect(base.value == "groups")

    let seer = parsed[1]
    #expect(seer.chad == .site)
    #expect(seer.image == "/apps/seer/icon.svg")
    #expect(seer.version?.text == "0.1.0")
    guard case let .site(path) = seer.href else {
        Issue.record("seer is a site app")
        return
    }
    #expect(path.wire == "/apps/seer")
}

@Test func chargesReadAnAmesGlob() throws {
    let json = try document(desk: "webterm", href: #"{"glob":{"base":"webterm","glob-reference":{"hash":"0v0","location":{"ames":"~zod"}}}}"#, chad: #"{"glob":null}"#)
    let parsed = try charges(in: json)
    guard case let .glob(base) = parsed[0].href else {
        Issue.record("webterm is a glob app")
        return
    }
    #expect(base.value == "webterm")
    #expect(parsed[0].manifestPath == "/apps/webterm/aero.json")
}

@Test func chargesIgnoreABrokenGlobReference() throws {
    let json = try document(desk: "groups", href: #"{"glob":{"base":"groups"}}"#, chad: #"{"glob":null}"#)
    let parsed = try charges(in: json)
    guard case let .glob(base) = parsed[0].href else {
        Issue.record("groups is a glob app")
        return
    }
    #expect(base.value == "groups")
    #expect(parsed[0].manifestPath == "/apps/groups/aero.json")
}

@Test func chargesAcceptAnEmptyInitialMap() throws {
    let parsed = try charges(in: .object(["initial": .object([:])]))
    #expect(parsed.isEmpty)
}

@Test func chargesRejectADocumentWithoutInitial() {
    #expect(throws: ChargesError.notInitial) {
        try charges(in: .object([
            "groups": .object(["chad": .object(["glob": .null])]),
        ]))
    }
}

@Test func chargesMarkANonNullGlobChadUnknown() throws {
    let json = try JSONValue.parse(Data(#"""
    {"initial":{
      "groups":{"title":"Groups","info":"talk","color":"0x0","href":{"glob":{"base":"groups","glob-reference":{"hash":"0v1","location":{"http":"https://example.com"}}}},"image":null,"version":"1.0.0","license":"MIT","website":"https://example.com","chad":{"glob":"0v1"}},
      "seer":{"title":"Seer","info":"watch","color":"0x0","href":{"site":"/apps/seer"},"image":null,"version":"1.0.0","license":"MIT","website":"https://example.com","chad":{"site":null}}
    }}
    """#.utf8))
    let parsed = try charges(in: json)
    #expect(parsed.map(\.desk.value) == ["groups", "seer"])
    #expect(parsed[0].chad == .unknown)
    #expect(parsed[0].manifestPath == nil)
    #expect(parsed[1].chad == .site)
}

@Test func chargesKeepASiblingWhenOneChadIsNew() throws {
    let json = try JSONValue.parse(Data(#"""
    {"initial":{
      "groups":{"title":"Groups","info":"talk","color":"0x0","href":{"glob":{"base":"groups","glob-reference":{"hash":"0v1","location":{"http":"https://example.com"}}}},"image":null,"version":"1.0.0","license":"MIT","website":"https://example.com","chad":{"kids":null}},
      "seer":{"title":"Seer","info":"watch","color":"0x0","href":{"site":"/apps/seer"},"image":null,"version":"1.0.0","license":"MIT","website":"https://example.com","chad":{"site":null}}
    }}
    """#.utf8))
    let parsed = try charges(in: json)
    #expect(parsed.map(\.desk.value) == ["groups", "seer"])
    #expect(parsed[0].chad == .unknown)
    #expect(parsed[0].manifestPath == nil)
    guard case let .glob(base) = parsed[0].href else {
        Issue.record("groups keeps its glob href")
        return
    }
    #expect(base.value == "groups")
    #expect(parsed[1].chad == .site)
}

@Test func chargesKeepInstallSuspendAndHung() throws {
    let install = try charges(in: try document(desk: "base", href: globHref("base"), chad: #"{"install":null}"#))
    #expect(install[0].chad == .install)
    #expect(install[0].manifestPath == nil)
    let suspended = try charges(in: try document(desk: "base", href: globHref("base"), chad: #"{"suspend":null}"#))
    #expect(suspended[0].chad == .suspend)
    let hung = try charges(in: try document(desk: "base", href: globHref("base"), chad: #"{"hung":"lost"}"#))
    #expect(hung[0].chad == .hung("lost"))
}

@Test func chargesKeepAShortVersion() throws {
    let json = try document(desk: "groups", href: globHref("groups"), chad: #"{"glob":null}"#, version: "1.0")
    let parsed = try charges(in: json)
    #expect(parsed.map(\.desk.value) == ["groups"])
    #expect(parsed[0].version == nil)
    #expect(parsed[0].chad == .glob)
    #expect(parsed[0].manifestPath == "/apps/groups/aero.json")
}

@Test func chargesKeepAnOddSitePath() throws {
    let json = try document(desk: "seer", href: #"{"site":"/Apps/Seer"}"#, chad: #"{"site":null}"#)
    let parsed = try charges(in: json)
    #expect(parsed.map(\.desk.value) == ["seer"])
    #expect(parsed[0].href == .unknown)
    #expect(parsed[0].manifestPath == nil)
}

@Test func chargesKeepAnOversizedDocketVersion() throws {
    let json = try document(
        desk: "groups",
        href: globHref("groups"),
        chad: #"{"glob":null}"#,
        version: "9223372036854775808.0.0"
    )
    let parsed = try charges(in: json)
    #expect(parsed.map(\.desk.value) == ["groups"])
    #expect(parsed[0].chad == .glob)
    #expect(parsed[0].version?.text == "9223372036854775808.0.0")
    #expect(parsed[0].manifestPath == "/apps/groups/aero.json")
}

@Test func chargesSkipABadDeskName() throws {
    let json = try JSONValue.parse(Data(#"""
    {"initial":{
      "Groups":{"title":"G","info":"i","color":"0x0","href":{"site":"/apps/groups"},"image":null,"version":"1.0.0","license":"MIT","website":"https://example.com","chad":{"site":null}},
      "seer":{"title":"Seer","info":"watch","color":"0x0","href":{"site":"/apps/seer"},"image":null,"version":"1.0.0","license":"MIT","website":"https://example.com","chad":{"site":null}}
    }}
    """#.utf8))
    let parsed = try charges(in: json)
    #expect(parsed.map(\.desk.value) == ["seer"])
    let onlyBad = try JSONValue.parse(Data(#"""
    {"initial":{"Groups":{"title":"G","info":"i","color":"0x0","href":{"site":"/apps/groups"},"image":null,"version":"1.0.0","license":"MIT","website":"https://example.com","chad":{"site":null}}}}
    """#.utf8))
    #expect(try charges(in: onlyBad).isEmpty)
}

@Test func chargesUseTheScryPath() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    fake.setScryBody(#"""
    {"initial":{"landscape":{"title":"Landscape","info":"home","color":"0xff","href":{"glob":{"base":"landscape","glob-reference":{"hash":"0v1","location":{"http":"https://example.com/l"}}}},"image":null,"version":"1.0.0","license":"MIT","website":"https://tlon.io","chad":{"glob":null}}}}
    """#)
    let session = AeroSession(shipURL: fake.url)
    try await session.login(code: "lidlut-tabwed-pillex-ridrup")
    let parsed = try await session.charges()
    #expect(parsed.map(\.desk.value) == ["landscape"])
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
