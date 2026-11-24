import Foundation
import Testing
@testable import Aero
@testable import AeroKit

private func groupsCharge(version: String) throws -> Charge {
    try #require(Charge(desk: Term("groups"), json: .object([
        "title": .string("Groups"),
        "version": .string(version),
        "href": .object(["glob": .object([
            "base": .string("groups"),
            "glob-reference": .object(["hash": .string("0v1"), "location": .object(["http": .string("https://example.com")])]),
        ])]),
        "chad": .object(["glob": .null]),
    ])))
}

@Test(.timeLimit(.minutes(1)))
func appRegistryOpensGroupsNativelyFromTheBuiltInBinding() throws {
    let resolved = try #require(try aeroRegistry().resolve(charge: try groupsCharge(version: "12.5.0"), manifest: nil))
    let module = try #require(resolved as? GroupsModule)
    #expect(module.id == (try ModuleID("groups")))
    #expect(module.title == "Groups")
    let ship = try #require(URL(string: "http://127.0.0.1:8080"))
    guard case let .native(screen) = Destination.choose(charge: try groupsCharge(version: "12.5.0"), module: resolved, ship: ship) else {
        Issue.record("Groups 12.5.0 must open the native screen")
        return
    }
    #expect(screen is GroupsModule)
}

@Test(.timeLimit(.minutes(1)))
func appRegistryLeavesOldGroupsOnTheWeb() throws {
    let charge = try groupsCharge(version: "11.4.0")
    let resolved = try aeroRegistry().resolve(charge: charge, manifest: nil)
    #expect(resolved == nil)
    let ship = try #require(URL(string: "http://127.0.0.1:8080"))
    guard case let .web(page) = Destination.choose(charge: charge, module: resolved, ship: ship) else {
        Issue.record("Groups 11.4.0 must open the web page")
        return
    }
    #expect(page.path == "/apps/groups")
}

@Test(.timeLimit(.minutes(1)))
func appRegistryStillResolvesManifestModules() throws {
    let registry = try aeroRegistry()
    let site = try #require(Charge(desk: Term("seer"), json: .object([
        "title": .string("Seer"),
        "href": .object(["site": .string("/apps/seer")]),
        "chad": .object(["site": .null]),
    ])))
    let manifest = try #require(NativeManifest.interpret(
        contentType: "application/json",
        body: Data(#"{"module":"seer","minVersion":"1.0.0"}"#.utf8)
    ))
    #expect(registry.resolve(charge: site, manifest: manifest) is SeerModule)
    #expect(registry.resolve(charge: site, manifest: nil) == nil)
}
