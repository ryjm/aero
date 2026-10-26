import Foundation
import Testing
@testable import Aero
@testable import AeroKit

@Test(.timeLimit(.minutes(1)))
func forgeModuleResolvesCompatibleSiteManifest() throws {
    let module = try ForgeModule()
    #expect(module.id == (try ModuleID("urgit")))
    #expect(module.version == (try ModuleVersion("1.0.0")))
    let registry = try NativeRegistry([try SeerModule(), module])
    let charge = try forgeCharge()
    let manifest = try #require(NativeManifest.interpret(
        contentType: "application/json",
        body: Data(#"{"module":"urgit","minVersion":"1.0.0"}"#.utf8)
    ))
    let resolved = try #require(registry.resolve(charge: charge, manifest: manifest))
    #expect(resolved is ForgeModule)
    let ship = try #require(URL(string: "http://127.0.0.1:8080"))
    guard case let .native(screen) = Destination.choose(charge: charge, module: resolved, ship: ship) else {
        Issue.record("Compatible urgit manifest must choose the native screen")
        return
    }
    #expect(screen is ForgeModule)
}

@Test(.timeLimit(.minutes(1)))
func forgeModuleRejectsNewerSiteManifest() throws {
    let registry = try NativeRegistry([try SeerModule(), try ForgeModule()])
    let charge = try forgeCharge()
    let manifest = try #require(NativeManifest.interpret(
        contentType: "application/json",
        body: Data(#"{"module":"urgit","minVersion":"2.0.0"}"#.utf8)
    ))
    let resolved = registry.resolve(charge: charge, manifest: manifest)
    #expect(resolved == nil)
    let ship = try #require(URL(string: "http://127.0.0.1:8080"))
    guard case let .web(page) = Destination.choose(charge: charge, module: resolved, ship: ship) else {
        Issue.record("Newer urgit manifest must choose the web page")
        return
    }
    #expect(page.path == "/apps/urgit")
}

@Test(.timeLimit(.minutes(1)))
func appRegistryCarriesForge() throws {
    let charge = try forgeCharge()
    let manifest = try #require(NativeManifest.interpret(
        contentType: "application/json",
        body: Data(#"{"module":"urgit","minVersion":"1.0.0"}"#.utf8)
    ))
    let resolved = try #require(try aeroRegistry().resolve(charge: charge, manifest: manifest))
    #expect(resolved is ForgeModule)
}

private func forgeCharge() throws -> Charge {
    try #require(Charge(desk: Term("urgit"), json: .object([
        "title": .string("Forge"),
        "href": .object(["site": .string("/apps/urgit")]),
        "chad": .object(["site": .null]),
    ])))
}
