import AeroKit
import Foundation
import Testing
@testable import Aero
@testable import AeroKit

private let workbenchIDs = ["obelisk", "graph-viz", "heathcliff"]

@MainActor
struct WorkbenchModuleTests {
    @Test(arguments: workbenchIDs) func workbenchModulesMatchTheirAppIds(id: String) throws {
        let module = try Self.module(id)
        #expect(module.id.value == id)
        #expect(module.app.id.rawValue == id)
        #expect(module.version == (try ModuleVersion("1.0.0")))
    }

    @Test func registryAcceptsSeerAndTheThreeWorkbenchModules() throws {
        let registry = try NativeRegistry([try SeerModule(), try ObeliskModule(), try GraphVizModule(), try HeathcliffModule()])
        let seer = try #require(Charge(desk: Term("seer"), json: .object([
            "title": .string("Seer"), "href": .object(["site": .string("/apps/seer")]), "chad": .object(["site": .null])
        ])))
        #expect(registry.resolve(charge: seer, manifest: try Self.manifest("seer")) is SeerModule)
        for id in workbenchIDs {
            let resolved = try #require(registry.resolve(charge: try Self.charge(id), manifest: try Self.manifest(id)))
            Self.expectModule(resolved, for: id)
        }
    }

    @Test(arguments: workbenchIDs) func chargesPublishTheirManifestAtTheAgreedPath(id: String) throws {
        #expect(try Self.charge(id).manifestPath == Self.manifestPath(id))
        if id == "obelisk" {
            #expect(try Self.globCharge(id).manifestPath == Self.manifestPath(id))
        }
    }

    @Test(arguments: workbenchIDs) func compatibleManifestOpensTheWorkbenchNatively(id: String) throws {
        let registry = try Self.registry()
        let charge = try Self.charge(id)
        let resolved = try #require(registry.resolve(charge: charge, manifest: try Self.manifest(id)))
        Self.expectModule(resolved, for: id)
        guard case let .native(screen) = Destination.choose(charge: charge, module: resolved, ship: try Self.ship()) else {
            Issue.record("A compatible manifest must choose the native screen"); return
        }
        #expect(screen.id.value == id)
    }

    @Test(arguments: workbenchIDs) func newerManifestOpensTheWeb(id: String) throws {
        let registry = try Self.registry()
        let charge = try Self.charge(id)
        let resolved = registry.resolve(charge: charge, manifest: try Self.manifest(id, minVersion: "2.0.0"))
        #expect(resolved == nil)
        guard case let .web(page) = Destination.choose(charge: charge, module: resolved, ship: try Self.ship()) else {
            Issue.record("A newer manifest must choose the web page"); return
        }
        #expect(page.path == Self.pagePath(id))
    }

    @Test(arguments: workbenchIDs) func missingManifestOpensTheWeb(id: String) throws {
        let registry = try Self.registry()
        let charge = try Self.charge(id)
        let resolved = registry.resolve(charge: charge, manifest: nil)
        #expect(resolved == nil)
        guard case let .web(page) = Destination.choose(charge: charge, module: resolved, ship: try Self.ship()) else {
            Issue.record("A missing manifest must choose the web page"); return
        }
        #expect(page.path == Self.pagePath(id))
    }

    @Test(arguments: workbenchIDs) func makeSessionHoldsOneAdapterForItsApp(id: String) async throws {
        let access = WorkbenchTestAccess([])
        let session = try Self.module(id).makeSession(access)
        #expect(session.models.count == 1)
        #expect(session.current.app.id.rawValue == id)
        #expect(!session.ring.canSwipe)
        let adapter = session.current.adapter
        switch id {
        case "obelisk": #expect(adapter is ObeliskWorkbench)
        case "graph-viz": #expect(adapter is GraphVizWorkbench)
        default: #expect(adapter is HeathcliffWorkbench)
        }
        #expect(await access.calls.isEmpty)
    }

    @Test(.timeLimit(.minutes(1))) func makeViewConstructsOverTheOpenScopeWithoutShipRequests() async throws {
        let manifest = NativeManifest(module: try ModuleID("obelisk"), minVersion: try ModuleVersion("1.0.0"))
        let h = try await NativeHarness.ready(module: try ObeliskModule(), manifest: manifest)
        let context = try await h.openNative()
        guard case let .native(screen, _) = h.shell.opened else {
            Issue.record("expected native Obelisk"); return
        }
        #expect(screen is ObeliskModule)
        _ = screen.makeView(context)
        #expect(h.ship.accessCalls.value == 1)
        #expect(await h.ship.events.isEmpty)
        await h.shell.closeOpened()
        #expect(h.shell.opened == nil)
    }

    private static func module(_ id: String) throws -> any WorkbenchModule {
        switch id {
        case "obelisk": try ObeliskModule()
        case "graph-viz": try GraphVizModule()
        default: try HeathcliffModule()
        }
    }

    private static func expectModule(_ module: any NativeModule, for id: String) {
        switch id {
        case "obelisk": #expect(module is ObeliskModule)
        case "graph-viz": #expect(module is GraphVizModule)
        default: #expect(module is HeathcliffModule)
        }
    }

    private static func registry() throws -> NativeRegistry {
        try NativeRegistry([try ObeliskModule(), try GraphVizModule(), try HeathcliffModule()])
    }

    private static func ship() throws -> URL {
        try #require(URL(string: "https://ship.example"))
    }

    private static func pagePath(_ id: String) -> String {
        id == "heathcliff" ? "/heathcliff" : "/apps/\(id)"
    }

    private static func manifestPath(_ id: String) -> String {
        pagePath(id) + "/aero.json"
    }

    private static func charge(_ id: String) throws -> Charge {
        try #require(Charge(desk: Term(id), json: .object([
            "title": .string(id), "href": .object(["site": .string(pagePath(id))]), "chad": .object(["site": .null])
        ])))
    }

    private static func globCharge(_ id: String) throws -> Charge {
        try #require(Charge(desk: Term(id), json: .object([
            "title": .string(id), "href": .object(["glob": .object(["base": .string(id)])]), "chad": .object(["glob": .null])
        ])))
    }

    private static func manifest(_ id: String, minVersion: String = "1.0.0") throws -> NativeManifest {
        try #require(NativeManifest.interpret(
            contentType: "application/json",
            body: Data("{\"module\":\"\(id)\",\"minVersion\":\"\(minVersion)\"}".utf8)
        ))
    }
}
