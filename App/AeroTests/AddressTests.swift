import Testing
@testable import Aero

@Test func shipAddressCanonicalizesTheURL() throws {
    let mixed = try #require(ShipAddress("https://Ship.Example/apps/groups?x=1#frag"))
    #expect(mixed.url.absoluteString == "https://ship.example")
    let httpsPort = try #require(ShipAddress("https://ship.example:443/x"))
    #expect(httpsPort.url.absoluteString == "https://ship.example")
    let httpPort = try #require(ShipAddress("http://ship.example:80/x"))
    #expect(httpPort.url.absoluteString == "http://ship.example")
    let custom = try #require(ShipAddress("http://127.0.0.1:8080/ignored?x=1#frag"))
    #expect(custom.url.absoluteString == "http://127.0.0.1:8080")
    let upper = try #require(ShipAddress("HTTP://Ship.Example/x"))
    #expect(upper.url.absoluteString == "http://ship.example")
    #expect(ShipAddress("https://user:pass@ship.example") == nil)
    #expect(ShipAddress("https://user@ship.example") == nil)
    #expect(ShipAddress("http://") == nil)
    #expect(ShipAddress("ftp://ship.example") == nil)
}

@Test func pastedSpacesAroundTheAddressAndCodeAreIgnored() {
    #expect(ShipAddress(" https://ship.example \n")?.url.absoluteString == "https://ship.example")
    #expect(AccessCode(" lidlut-tabwed-pillex-ridrup\n")?.text == "lidlut-tabwed-pillex-ridrup")
    #expect(AccessCode(" \n") == nil)
}

@Test func accessCodeRedactsItsDescription() throws {
    let code = try #require(AccessCode("lidlut-tabwed-pillex-ridrup"))
    let rendered = String(describing: code)
    #expect(rendered == "AccessCode(redacted)")
    #expect(!rendered.contains("lidlut-tabwed-pillex-ridrup"))
    #expect(AccessCode("") == nil)
}
