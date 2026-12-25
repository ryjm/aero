import Foundation
import Testing
@testable import AeroKit

@Test func pageURLOpensTheGlobBaseAndTheSitePath() throws {
    let ship = try #require(URL(string: "http://127.0.0.1:8080/ignored?x=1#frag"))
    let landscape = try charge(desk: "landscape", href: globHref("groups"), chad: #"{"glob":null}"#)
    let globPage = try #require(landscape.pageURL(on: ship))
    let globParts = try #require(URLComponents(url: globPage, resolvingAgainstBaseURL: false))
    #expect(globParts.path == "/apps/groups/")
    #expect(globParts.query == nil)
    #expect(globParts.fragment == nil)

    let siteShip = try #require(URL(string: "https://ship.example/ignored?x=1#frag"))
    let omart = try charge(desk: "omart", href: #"{"site":"/apps/omart"}"#, chad: #"{"site":null}"#)
    let sitePage = try #require(omart.pageURL(on: siteShip))
    let siteParts = try #require(URLComponents(url: sitePage, resolvingAgainstBaseURL: false))
    #expect(siteParts.path == "/apps/omart")
    #expect(siteParts.query == nil)
    #expect(siteParts.fragment == nil)
}

@Test func pageURLIsNilWhenTheChargeIsNotServed() throws {
    let ship = try #require(URL(string: "https://ship.example"))
    let rows: [(String, String)] = [
        (globHref("groups"), #"{"hung":"lost"}"#),
        (globHref("groups"), #"{"install":null}"#),
        (globHref("groups"), #"{"suspend":null}"#),
        (globHref("groups"), #"{"kids":null}"#),
        (globHref("groups"), #"{"site":null}"#),
        (#"{"site":"/apps/omart"}"#, #"{"glob":null}"#),
        (#"{"site":"/Apps/omart"}"#, #"{"site":null}"#),
        (#"{"site":"/apps/../omart"}"#, #"{"site":null}"#),
    ]
    for (href, chad) in rows {
        let row = try charge(desk: "landscape", href: href, chad: chad)
        #expect(row.pageURL(on: ship) == nil)
    }
}

@Test func pageURLIsNilWithoutAHost() throws {
    let row = try charge(desk: "landscape", href: globHref("groups"), chad: #"{"glob":null}"#)
    let empty = try #require(URL(string: "http://"))
    #expect(row.pageURL(on: empty) == nil)
    let missing = try #require(URL(string: "http:/no-host"))
    #expect(row.pageURL(on: missing) == nil)
}

private func globHref(_ base: String) -> String {
    #"{"glob":{"base":"\#(base)","glob-reference":{"hash":"0v1","location":{"http":"https://example.com"}}}}"#
}

private func charge(desk: String, href: String, chad: String) throws -> Charge {
    let raw = """
    {"initial":{"\(desk)":{"title":"Title","info":"info","color":"0x0","href":\(href),"image":null,"version":"1.0.0","license":"MIT","website":"https://example.com","chad":\(chad)}}}
    """
    let parsed = try charges(in: try JSONValue.parse(Data(raw.utf8)))
    return try #require(parsed.first)
}
