import Foundation
import Testing
@testable import AeroKit

@Test func routeTargetEncodesSegmentsAndQuery() throws {
    let route = try ShipRoute(try ShipPath("/apps/urgit/api"))
        .appending(contentsOf: ["repository", "My Repo", "file", "docs", "Read Me.md"])
        .adding(query: "ref", "refs/heads/feat/x")
    #expect(route.target == "/apps/urgit/api/repository/My%20Repo/file/docs/Read%20Me.md?ref=refs%2Fheads%2Ffeat%2Fx")
    #expect(route.segments == ["apps", "urgit", "api", "repository", "My Repo", "file", "docs", "Read Me.md"])
    #expect(route.query == [ShipRoute.QueryItem(name: "ref", value: "refs/heads/feat/x")])
}

@Test func routeTargetEncodesUTF8Bytes() throws {
    let route = try ShipRoute(try ShipPath("/")).appending("é").adding(query: "é", "é")
    #expect(route.target == "/%C3%A9?%C3%A9=%C3%A9")
}

@Test(arguments: [
    ("+", "%2B"), ("&", "%26"), ("=", "%3D"), ("?", "%3F"), ("#", "%23"), ("%", "%25"), (" ", "%20"),
])
func routeTargetEncodesReservedCharactersEverywhere(_ raw: String, _ encoded: String) throws {
    let route = try ShipRoute(try ShipPath("/")).appending("a\(raw)b").adding(query: "n\(raw)", "v\(raw)")
    #expect(route.target == "/a\(encoded)b?n\(encoded)=v\(encoded)")
}

@Test func routeTargetKeepsUnreservedCharactersLiteral() throws {
    let route = try ShipRoute(try ShipPath("/")).appending("~a-b.c_D9").adding(query: "n~-._Z", "v~-._Z")
    #expect(route.target == "/~a-b.c_D9?n~-._Z=v~-._Z")
}

@Test func routeQueryAllowsEmptyValuesAndKeepsOrder() throws {
    let route = try ShipRoute(try ShipPath("/x")).adding(query: "b", "").adding(query: "a", "1").adding(query: "b", "2")
    #expect(route.target == "/x?b=&a=1&b=2")
    #expect(route.query.map(\.name) == ["b", "a", "b"])
    let extended = try route.appending("y")
    #expect(extended.target == "/x/y?b=&a=1&b=2")
    #expect(extended.query == route.query)
}

@Test func routeTargetOfRootPathIsSlash() throws {
    #expect(ShipRoute(try ShipPath("/")).target == "/")
    #expect(try ShipRoute(try ShipPath("/")).adding(query: "k", "v").target == "/?k=v")
}

@Test(arguments: ["", ".", "..", "a/b", "/a", "a\u{0}", "\u{0}"])
func routeRejectsInvalidSegments(_ segment: String) throws {
    let base = ShipRoute(try ShipPath("/apps"))
    #expect(throws: AeroError.invalidPath(segment)) { try base.appending(segment) }
    #expect(throws: AeroError.invalidPath(segment)) { try base.appending(contentsOf: ["ok", segment]) }
}

@Test func routeRejectsEmptyQueryName() throws {
    let base = ShipRoute(try ShipPath("/apps"))
    #expect(throws: AeroError.invalidPath("")) { try base.adding(query: "", "value") }
}

@Test func routeAppendingLeavesTheOriginalUnchanged() throws {
    let base = ShipRoute(try ShipPath("/apps"))
    _ = try base.appending("more").adding(query: "k", "v")
    #expect(base.target == "/apps")
    #expect(base.query.isEmpty)
}

@Test func routeEqualityIsOnDecodedSegmentsAndQuery() throws {
    let fromPath = ShipRoute(try ShipPath("/a/b"))
    let appended = try ShipRoute(try ShipPath("/a")).appending("b")
    let appendedAll = try ShipRoute(try ShipPath("/")).appending(contentsOf: ["a", "b"])
    #expect(fromPath == appended)
    #expect(fromPath == appendedAll)
    #expect(fromPath.hashValue == appended.hashValue)
    #expect(try fromPath.adding(query: "k", "v") != fromPath)
    #expect(try fromPath.adding(query: "k", "v") == fromPath.adding(query: "k", "v"))
    #expect(try fromPath.adding(query: "k", "v").adding(query: "j", "w") != fromPath.adding(query: "j", "w").adding(query: "k", "v"))
}

@Test func routeShipPathRoundTrips() throws {
    let path = try ShipPath("/apps/urgit/api")
    #expect(ShipRoute(path).shipPath == path)
    #expect(ShipRoute(try ShipPath("/")).shipPath == (try ShipPath("/")))
    #expect(try ShipRoute(try ShipPath("/")).appending("a").appending("b").shipPath == (try ShipPath("/a/b")))
    #expect(try ShipRoute(path).appending("My Repo").shipPath == nil)
    #expect(try ShipRoute(path).appending("Caps").shipPath == nil)
    #expect(try ShipRoute(path).adding(query: "ref", "x").shipPath == nil)
}

@Test func shipRequestURLSetsEncodedPathAndQuery() throws {
    let ship = try #require(URL(string: "http://127.0.0.1:8080/ignored?x=1#frag"))
    let url = try #require(shipRequestURL(ship, target: "/a%20b/c?ref=refs%2Fx&empty="))
    let parts = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
    #expect(parts.percentEncodedPath == "/a%20b/c")
    #expect(parts.percentEncodedQuery == "ref=refs%2Fx&empty=")
    #expect(parts.fragment == nil)
    #expect(url.absoluteString == "http://127.0.0.1:8080/a%20b/c?ref=refs%2Fx&empty=")
    let plain = try #require(shipRequestURL(ship, target: "/~/scry/docket/charges.json"))
    #expect(plain.absoluteString == "http://127.0.0.1:8080/~/scry/docket/charges.json")
    let bare = try #require(shipRequestURL(ship, target: "/"))
    #expect(bare.absoluteString == "http://127.0.0.1:8080/")
    let lowercaseHex = try #require(shipRequestURL(ship, target: "/a%2fb"))
    #expect(lowercaseHex.absoluteString == "http://127.0.0.1:8080/a%2fb")
}

@Test(arguments: ["/a b", "/a%2", "/a%zz", "/a?b c", "/a?b=c#d", "relative", "", "/a?b?c", "/a?c=%", "/a?"])
func shipRequestURLRejectsUnencodedTargets(_ target: String) throws {
    let ship = try #require(URL(string: "http://127.0.0.1:8080"))
    #expect(shipRequestURL(ship, target: target) == nil)
}
