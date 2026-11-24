import Foundation
import Testing
@testable import AeroKit

private struct StubModule: NativeModule {
    var id: ModuleID
    var version: ModuleVersion
}

private struct NamedModule: NativeModule {
    var id: ModuleID
    var version: ModuleVersion
    var title: String?
}

@Test func manifestTreatsHtmlAndBadJSONAsWeb() throws {
    let html = Data("<!doctype html><html><body>index</body></html>".utf8)
    #expect(NativeManifest.interpret(contentType: "text/html", body: html) == nil)
    #expect(NativeManifest.interpret(contentType: "text/html; charset=utf-8", body: html) == nil)
    let hinted = Data(#"{"module":"seer","minVersion":"1.0.0"}"#.utf8)
    #expect(NativeManifest.interpret(contentType: "text/html", body: hinted) == nil)
    #expect(NativeManifest.interpret(contentType: "application/json", body: Data("{".utf8)) == nil)
    #expect(NativeManifest.interpret(contentType: "application/json", body: Data(#"{"module":"seer"}"#.utf8)) == nil)
    #expect(NativeManifest.interpret(contentType: "application/json", body: Data(#"{"module":"Seer","minVersion":"1.0.0"}"#.utf8)) == nil)
    #expect(NativeManifest.interpret(contentType: "application/json", body: Data(#"{"module":"seer","minVersion":"1.0"}"#.utf8)) == nil)
}

@Test func manifestAcceptsAnEmptyContentType() throws {
    let body = Data(#"{"module":"seer","minVersion":"1.0.0"}"#.utf8)
    let seer = try ModuleID("seer")
    #expect(NativeManifest.interpret(contentType: "", body: body)?.module == seer)
    #expect(NativeManifest.interpret(contentType: ";", body: body)?.module == seer)
}

@Test func manifestReadsModuleAndMinimumVersion() throws {
    let body = Data(#"{"module":"seer","minVersion":"1.0.0","note":"later"}"#.utf8)
    let manifest = NativeManifest.interpret(contentType: "application/json; charset=utf-8", body: body)
    let seer = try ModuleID("seer")
    let minimum = try ModuleVersion("1.0.0")
    #expect(manifest?.module == seer)
    #expect(manifest?.minVersion == minimum)
    let untyped = NativeManifest.interpret(contentType: nil, body: body)
    #expect(untyped == manifest)
}

@Test func registryFallsBackWhenTheModuleIsMissingOrOld() throws {
    let registry = try NativeRegistry([
        StubModule(id: try ModuleID("seer"), version: try ModuleVersion("1.2.0")),
    ])
    let glob = try servedGlob(desk: "groups", base: "groups")
    let site = try servedSite(desk: "seer", path: "/apps/seer")
    let hint = try manifest("seer", "1.2.0")
    #expect(moduleID(registry.resolve(charge: glob, manifest: hint)) == "seer")
    #expect(moduleID(registry.resolve(charge: site, manifest: hint)) == "seer")
    #expect(registry.resolve(charge: glob, manifest: nil) == nil)
    #expect(registry.resolve(charge: site, manifest: try manifest("missing", "1.0.0")) == nil)
    #expect(registry.resolve(charge: site, manifest: try manifest("seer", "1.3.0")) == nil)
    #expect(moduleID(registry.resolve(charge: site, manifest: try manifest("seer", "1.2.0"))) == "seer")
    #expect(moduleID(registry.resolve(charge: site, manifest: try manifest("seer", "1.1.9"))) == "seer")
    let installing = try servedGlob(desk: "groups", base: "groups", chad: #"{"install":null}"#)
    #expect(registry.resolve(charge: installing, manifest: hint) == nil)
    let unknown = try oneCharge(desk: "groups", href: globBody("groups"), chad: #"{"kids":null}"#)
    #expect(registry.resolve(charge: unknown, manifest: hint) == nil)
}

@Test func registryComparesEachVersionComponent() throws {
    let site = try servedSite(desk: "seer", path: "/apps/seer")
    let newerMajor = try NativeRegistry([
        StubModule(id: try ModuleID("seer"), version: try ModuleVersion("2.0.0")),
    ])
    #expect(moduleID(newerMajor.resolve(charge: site, manifest: try manifest("seer", "1.99.99"))) == "seer")
    let patchBehind = try NativeRegistry([
        StubModule(id: try ModuleID("seer"), version: try ModuleVersion("1.2.0")),
    ])
    #expect(patchBehind.resolve(charge: site, manifest: try manifest("seer", "1.2.1")) == nil)
    let higherMinor = try NativeRegistry([
        StubModule(id: try ModuleID("seer"), version: try ModuleVersion("1.10.0")),
    ])
    #expect(moduleID(higherMinor.resolve(charge: site, manifest: try manifest("seer", "1.9.0"))) == "seer")
}

@Test func moduleVersionRejectsUnsafeText() {
    #expect(throws: NativeModuleError.invalidVersion("01.0.0")) {
        try ModuleVersion("01.0.0")
    }
    #expect(throws: NativeModuleError.invalidVersion("1.-1.0")) {
        try ModuleVersion("1.-1.0")
    }
    #expect(throws: NativeModuleError.invalidVersion("9223372036854775808.0.0")) {
        try ModuleVersion("9223372036854775808.0.0")
    }
    #expect(throws: NativeModuleError.invalidVersion("1.0.0-beta")) {
        try ModuleVersion("1.0.0-beta")
    }
    let overflow = Data(#"{"module":"seer","minVersion":"9223372036854775808.0.0"}"#.utf8)
    #expect(NativeManifest.interpret(contentType: "application/json", body: overflow) == nil)
    let zeros = Data(#"{"module":"seer","minVersion":"01.0.0"}"#.utf8)
    #expect(NativeManifest.interpret(contentType: "application/json", body: zeros) == nil)
    let negative = Data(#"{"module":"seer","minVersion":"1.-1.0"}"#.utf8)
    #expect(NativeManifest.interpret(contentType: "application/json", body: negative) == nil)
    let beta = Data(#"{"module":"seer","minVersion":"1.0.0-beta"}"#.utf8)
    #expect(NativeManifest.interpret(contentType: "application/json", body: beta) == nil)
}

@Test func registryRejectsADuplicateModule() throws {
    let module = StubModule(id: try ModuleID("seer"), version: try ModuleVersion("1.0.0"))
    #expect(throws: NativeModuleError.duplicate(try ModuleID("seer"))) {
        try NativeRegistry([module, module])
    }
}

@Test func registryLabelsAChargeWithTheNameOfTheScreenWhoseIDIsItsDesk() throws {
    let registry = try NativeRegistry([
        NamedModule(id: try ModuleID("urgit"), version: try ModuleVersion("1.0.0"), title: "Forge"),
        StubModule(id: try ModuleID("seer"), version: try ModuleVersion("1.0.0")),
    ])
    let raw = #"""
    {"initial":{
      "urgit":{"title":"urgit","color":"0x1f.5a.64","href":{"site":"/apps/urgit"},"chad":{"site":null}},
      "seer":{"title":"Seer","color":"0x35.5f.8a","href":{"site":"/apps/seer"},"chad":{"site":null}},
      "mirror":{"title":"mirror","href":{"site":"/apps/mirror"},"chad":{"site":null}},
      "groups":{"title":"Groups","href":{"glob":{"base":"groups","glob-reference":{"hash":"0v1","location":{"http":"https://example.com"}}}},"chad":{"glob":null}}
    }}
    """#
    let listed = try charges(in: try JSONValue.parse(Data(raw.utf8)))
    let labeled = registry.labeled(listed)
    #expect(labeled.map(\.desk.value) == ["groups", "mirror", "seer", "urgit"])
    #expect(labeled.map(\.title) == ["Groups", "mirror", "Seer", "Forge"])
    let urgit = try #require(listed.last)
    let forge = try #require(labeled.last)
    #expect(forge.color == urgit.color)
    #expect(forge.href == urgit.href)
    #expect(forge.chad == urgit.chad)
    let ship = try #require(URL(string: "https://ship.example"))
    #expect(forge.pageURL(on: ship) == urgit.pageURL(on: ship))
    #expect(moduleID(registry.resolve(charge: forge, manifest: try manifest("urgit", "1.0.0"))) == "urgit")
    #expect(try NativeRegistry([]).labeled(listed) == listed)
}

private func manifest(_ id: String, _ version: String) throws -> NativeManifest {
    let body = Data(#"{"module":"\#(id)","minVersion":"\#(version)"}"#.utf8)
    let parsed = NativeManifest.interpret(contentType: "application/json", body: body)
    return try #require(parsed)
}

private func moduleID(_ module: (any NativeModule)?) -> String? {
    module?.id.value
}

private func globBody(_ base: String) -> String {
    #"{"glob":{"base":"\#(base)","glob-reference":{"hash":"0v1","location":{"http":"https://example.com"}}}}"#
}

private func servedGlob(desk: String, base: String, chad: String = #"{"glob":null}"#) throws -> Charge {
    try oneCharge(desk: desk, href: globBody(base), chad: chad)
}

private func servedSite(desk: String, path: String) throws -> Charge {
    try oneCharge(desk: desk, href: #"{"site":"\#(path)"}"#, chad: #"{"site":null}"#)
}

private func oneCharge(desk: String, href: String, chad: String) throws -> Charge {
    let raw = """
    {"initial":{"\(desk)":{"title":"Title","info":"info","color":"0x0","href":\(href),"image":null,"version":"1.0.0","license":"MIT","website":"https://example.com","chad":\(chad)}}}
    """
    let parsed = try charges(in: try JSONValue.parse(Data(raw.utf8)))
    return try #require(parsed.first)
}

private func groupsRegistry() throws -> NativeRegistry {
    try NativeRegistry(
        [
            StubModule(id: try ModuleID("groups"), version: try ModuleVersion("1.0.0")),
            StubModule(id: try ModuleID("seer"), version: try ModuleVersion("1.0.0")),
        ],
        builtIns: [try BuiltInBinding(desk: "groups", module: "groups", minDocket: "12.2.0")]
    )
}

private func groupsCharge(version: String?, chad: String = #"{"glob":null}"#) throws -> Charge {
    let field = version.map { #","version":"\#($0)""# } ?? ""
    let raw = """
    {"initial":{"groups":{"title":"Groups","color":"0x0","href":\(globBody("groups")),"chad":\(chad)\(field)}}}
    """
    let parsed = try charges(in: try JSONValue.parse(Data(raw.utf8)))
    return try #require(parsed.first)
}

@Test func builtInBindingResolvesAGlobDeskAtOrAboveItsFloor() throws {
    let registry = try groupsRegistry()
    #expect(moduleID(registry.resolve(charge: try groupsCharge(version: "12.5.0"), manifest: nil)) == "groups")
    #expect(moduleID(registry.resolve(charge: try groupsCharge(version: "12.2.0"), manifest: nil)) == "groups")
    #expect(moduleID(registry.resolve(charge: try groupsCharge(version: "13.0.0"), manifest: nil)) == "groups")
    #expect(registry.resolve(charge: try groupsCharge(version: "11.4.0"), manifest: nil) == nil)
    #expect(registry.resolve(charge: try groupsCharge(version: "12.1.9"), manifest: nil) == nil)
}

@Test func builtInBindingNeedsAReadableDocketVersion() throws {
    let registry = try groupsRegistry()
    #expect(registry.resolve(charge: try groupsCharge(version: nil), manifest: nil) == nil)
    #expect(registry.resolve(charge: try groupsCharge(version: "12.5"), manifest: nil) == nil)
    #expect(registry.resolve(charge: try groupsCharge(version: "twelve"), manifest: nil) == nil)
    #expect(registry.resolve(charge: try groupsCharge(version: "99999999999999999999.0.0"), manifest: nil) == nil)
}

@Test func servedManifestWinsOverABuiltInBinding() throws {
    let registry = try groupsRegistry()
    let charge = try groupsCharge(version: "12.5.0")
    #expect(moduleID(registry.resolve(charge: charge, manifest: try manifest("seer", "1.0.0"))) == "seer")
    #expect(moduleID(registry.resolve(charge: charge, manifest: try manifest("missing", "1.0.0"))) == "groups")
}

@Test func builtInBindingNeedsAServedChargeAndARegisteredModule() throws {
    let registry = try groupsRegistry()
    let installing = try groupsCharge(version: "12.5.0", chad: #"{"install":null}"#)
    #expect(registry.resolve(charge: installing, manifest: nil) == nil)
    let unregistered = try NativeRegistry(
        [StubModule(id: try ModuleID("seer"), version: try ModuleVersion("1.0.0"))],
        builtIns: [try BuiltInBinding(desk: "groups", module: "groups", minDocket: "12.2.0")]
    )
    #expect(unregistered.resolve(charge: try groupsCharge(version: "12.5.0"), manifest: nil) == nil)
    let other = try oneCharge(desk: "seer", href: #"{"site":"/apps/seer"}"#, chad: #"{"site":null}"#)
    #expect(registry.resolve(charge: other, manifest: nil) == nil)
}

@Test func builtInBindingsRejectDuplicatesAndBadInput() throws {
    let binding = try BuiltInBinding(desk: "groups", module: "groups", minDocket: "12.2.0")
    #expect(throws: NativeModuleError.duplicateBinding("groups")) {
        try NativeRegistry([], builtIns: [binding, binding])
    }
    #expect(throws: NativeModuleError.invalidVersion("12.2")) {
        try BuiltInBinding(desk: "groups", module: "groups", minDocket: "12.2")
    }
    #expect(throws: NativeModuleError.invalidID("Groups")) {
        try BuiltInBinding(desk: "groups", module: "Groups", minDocket: "12.2.0")
    }
    #expect(throws: AeroError.invalidTerm("Groups")) {
        try BuiltInBinding(desk: "Groups", module: "groups", minDocket: "12.2.0")
    }
}
