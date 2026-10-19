import Foundation
import Testing
@testable import Aero
@testable import AeroKit

@Test(.timeLimit(.minutes(1)))
func seerModuleResolvesCompatibleSiteManifest() throws {
    let module = try SeerModule()
    #expect(module.id == (try ModuleID("seer")))
    #expect(module.version == (try ModuleVersion("1.0.0")))
    let registry = try NativeRegistry([module])
    let charge = try #require(Charge(desk: Term("seer"), json: .object([
        "title": .string("Seer"),
        "href": .object(["site": .string("/apps/seer")]),
        "chad": .object(["site": .null]),
    ])))
    let manifest = try #require(NativeManifest.interpret(
        contentType: "application/json",
        body: Data(#"{"module":"seer","minVersion":"1.0.0"}"#.utf8)
    ))
    let resolved = try #require(registry.resolve(charge: charge, manifest: manifest))
    #expect(resolved is SeerModule)
    let ship = try #require(URL(string: "http://127.0.0.1:8080"))
    guard case let .native(screen) = Destination.choose(charge: charge, module: resolved, ship: ship) else {
        Issue.record("Compatible Seer manifest must choose the native screen")
        return
    }
    #expect(screen is SeerModule)
}

@Test(.timeLimit(.minutes(1)))
func seerModuleRejectsNewerSiteManifest() throws {
    let registry = try NativeRegistry([try SeerModule()])
    let charge = try #require(Charge(desk: Term("seer"), json: .object([
        "title": .string("Seer"),
        "href": .object(["site": .string("/apps/seer")]),
        "chad": .object(["site": .null]),
    ])))
    let manifest = try #require(NativeManifest.interpret(
        contentType: "application/json",
        body: Data(#"{"module":"seer","minVersion":"2.0.0"}"#.utf8)
    ))
    let resolved = registry.resolve(charge: charge, manifest: manifest)
    #expect(resolved == nil)
    let ship = try #require(URL(string: "http://127.0.0.1:8080"))
    guard case let .web(page) = Destination.choose(charge: charge, module: resolved, ship: ship) else {
        Issue.record("Newer Seer manifest must choose the web page")
        return
    }
    #expect(page.path == "/apps/seer")
}
