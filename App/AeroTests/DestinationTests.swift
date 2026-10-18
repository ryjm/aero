import AeroKit
import Foundation
import Testing
@testable import Aero
@testable import AeroKit

@Test func chooseOpensNativeOrTheGlobPage() throws {
    let ship = try #require(URL(string: "https://ship.example"))
    let charge = try glob(desk: "landscape", base: "groups")
    let probe = ProbeScreen(id: try ModuleID("example"), version: try ModuleVersion("1.0.0"))
    let body = Data(#"{"module":"example","minVersion":"1.0.0"}"#.utf8)
    let manifest = NativeManifest.interpret(contentType: "application/json", body: body)
    let registry = try NativeRegistry([probe])
    let resolved = registry.resolve(charge: charge, manifest: manifest)
    guard case let .native(screen) = Destination.choose(charge: charge, module: resolved, ship: ship) else {
        Issue.record("groups opens the native screen")
        return
    }
    #expect(screen.id == probe.id)

    guard case let .web(page) = Destination.choose(charge: charge, module: nil, ship: ship) else {
        Issue.record("groups opens the web page")
        return
    }
    #expect(page.absoluteString == "https://ship.example/apps/groups/")

    let hung = try glob(desk: "landscape", base: "groups", chad: #"{"hung":"lost"}"#)
    #expect(Destination.choose(charge: hung, module: nil, ship: ship) == nil)
    #expect(Destination.choose(charge: hung, module: probe, ship: ship) == nil)
}

private func glob(desk: String, base: String, chad: String = #"{"glob":null}"#) throws -> Charge {
    let href = #"{"glob":{"base":"\#(base)","glob-reference":{"hash":"0v1","location":{"http":"https://example.com"}}}}"#
    let raw = """
    {"initial":{"\(desk)":{"title":"Title","info":"info","color":"0x0","href":\(href),"image":null,"version":"1.0.0","license":"MIT","website":"https://example.com","chad":\(chad)}}}
    """
    let parsed = try charges(in: try JSONValue.parse(Data(raw.utf8)))
    return try #require(parsed.first)
}
