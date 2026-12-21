import AeroKit
import Foundation
import Testing
@testable import Aero

private let liveShipConfig = LiveShipConfig.load()

@MainActor
@Suite(
    .serialized,
    .enabled(
        if: liveShipConfig != nil,
        "Set AERO_SHIP_URL, AERO_SHIP_CODE and AERO_SHIP_NAME in .aero-ship.env or export all three with the TEST_RUNNER_ prefix for xcodebuild."
    )
)
struct LiveWorkbenchTests {
    @Test(arguments: WorkbenchApp.ID.allCases) func readsLiveWorkbench(id: WorkbenchApp.ID) async throws {
        let config = try #require(liveShipConfig)
        let session = AeroSession(shipURL: config.url)
        do {
            try await session.login(code: config.code)
        } catch {
            try? await session.close()
            throw LiveShipFailure.sanitized(error, during: .login)
        }
        let scope = ModuleScope(session)
        do {
            let identityMatches = await session.ship == config.expectedShip
            try #require(identityMatches, "The signed-in ship does not match AERO_SHIP_NAME.")
            let adapter = try await openAdapter(id, session: session, scope: scope)
            switch id {
            case .obelisk: try await readObelisk(adapter)
            case .graphViz: try await readGraphViz(adapter)
            case .heathcliff: try await readHeathcliff(adapter)
            }
        } catch {
            await scope.end()
            try? await session.close()
            throw LiveShipFailure.sanitized(error, during: .request)
        }
        await scope.end()
        try await session.close()
    }

    private func openAdapter(_ id: WorkbenchApp.ID, session: AeroSession, scope: ModuleScope) async throws -> any WorkbenchAdapter {
        let charges = try await session.charges()
        let charge = try #require(charges.first(where: { $0.desk.value == id.rawValue }))
        let fetched = try await session.nativeManifest(for: charge)
        let manifest = try #require(fetched)
        #expect(manifest.module.value == id.rawValue)
        let registry = try aeroRegistry()
        let module = try #require(registry.resolve(charge: charge, manifest: manifest) as? any WorkbenchModule)
        #expect(module.app.id == id)
        return try module.adapter(scope)
    }

    private func readObelisk(_ adapter: any WorkbenchAdapter) async throws {
        let obelisk = try #require(adapter as? ObeliskWorkbench)
        let schema = try await obelisk.api.schema(database: nil)
        #expect(!schema.defaultDatabase.isEmpty)
        #expect(!schema.databases.isEmpty)
        #expect(schema.databases.contains { $0.name == schema.defaultDatabase })
        for relation in schema.databases.flatMap({ $0.namespaces.flatMap(\.relations) }) {
            #expect(!relation.name.isEmpty)
            #expect(!relation.columns.isEmpty)
            #expect(relation.columns.allSatisfy { !$0.name.isEmpty && !$0.aura.isEmpty })
            #expect(Set(relation.columns.map(\.ordinal)).count == relation.columns.count)
        }
        let sections = try await obelisk.reference()
        #expect(sections.compactMap(\.problem).isEmpty)
        let scripts = try #require(sections.first(where: { $0.id == "scripts" }))
        let results = try #require(sections.first(where: { $0.id == "results" }))
        #expect(sections.contains { $0.id != "scripts" && $0.id != "results" })
        if let file = try await walk(scripts.items + results.items, in: obelisk) {
            let document = try await obelisk.open(file)
            #expect(document.path == file.path)
            if file.path.first == "results" { #expect(!document.editable) }
        }
    }

    private func readGraphViz(_ adapter: any WorkbenchAdapter) async throws {
        let graphViz = try #require(adapter as? GraphVizWorkbench)
        let sections = try await graphViz.reference()
        #expect(sections.map(\.id) == ["files"])
        let items = sections.first?.items ?? []
        #expect(items.allSatisfy { $0.expandable || $0.title.hasSuffix(".dot") })
        if let file = try await walk(items, in: graphViz) {
            #expect(file.path.last == "txt")
            _ = try await graphViz.open(file)
        } else {
            Issue.record("No file found under graph-viz")
        }
        guard case let .svg(svg) = try await graphViz.run("digraph { a -> b }", document: nil) else {
            Issue.record("Expected SVG"); return
        }
        #expect(String(data: svg.data, encoding: .utf8)?.contains("<svg") == true)
        guard case .problem = try await graphViz.run("digraph {", document: nil) else {
            Issue.record("Expected problem"); return
        }
    }

    private func readHeathcliff(_ adapter: any WorkbenchAdapter) async throws {
        let heathcliff = try #require(adapter as? HeathcliffWorkbench)
        let roots = try await heathcliff.api.roots()
        #expect(!roots.isEmpty)
        #expect(Set(roots.map(\.desk.name)).count == roots.count)
        #expect(roots.allSatisfy { !$0.title.isEmpty && $0.head >= 0 })
        let sections = try await heathcliff.reference()
        #expect(sections.map(\.id) == ["desks"])
        let items = sections.first?.items ?? []
        #expect(!items.isEmpty)
        #expect(Set(items.map(\.id)).count == items.count)
        #expect(items.allSatisfy { $0.path == [$0.id, "now"] })
        let rootItem = try #require(items.sorted(by: { $0.id < $1.id }).first { item in
            roots.contains { $0.desk.name == item.id && $0.head >= 1 }
        })
        let desk = try HeathcliffDesk(try #require(rootItem.path.first))
        let tree = try await heathcliff.api.tree(desk, at: .now, scope: UruiPath([]))
        #expect(tree.at == .now)
        #expect(!tree.paths.isEmpty)
        #expect(tree.head >= 1)
        #expect(tree.tombs.isSubset(of: tree.paths))
        let children = try await heathcliff.children(of: rootItem)
        #expect(!children.isEmpty)
        #expect(children.allSatisfy { $0.path.starts(with: [desk.name, "now"]) })
        if let file = try await walk(children, in: heathcliff, prefer: { $0.path.last == "md" }) {
            let document = try await heathcliff.open(file)
            #expect(!document.editable)
            #expect(document.path == file.path)
        } else {
            Issue.record("No file found under heathcliff")
        }
        let html = try await heathcliff.api.markdown("# Live\n\nA *check*.\n")
        #expect(html.contains("<h1"))
        #expect(html.contains("<em>"))
    }

    private func walk(_ items: [ReferenceItem], in adapter: any WorkbenchAdapter,
                      prefer: (ReferenceItem) -> Bool = { _ in true }) async throws -> ReferenceItem? {
        var queue = items.map { (item: $0, depth: 0) }
        var fallback: ReferenceItem?
        var folders = 0
        while !queue.isEmpty {
            let (item, depth) = queue.removeFirst()
            if !item.expandable {
                if prefer(item) { return item }
                if fallback == nil { fallback = item }
                continue
            }
            guard folders < 12, depth < 4 else { continue }
            folders += 1
            let children = try await adapter.children(of: item)
            #expect(children.allSatisfy { $0.path.starts(with: item.path) })
            queue += children.map { (item: $0, depth: depth + 1) }
        }
        return fallback
    }
}

private struct LiveShipFailure: Error, CustomStringConvertible {
    enum Stage: String {
        case login
        case request
    }

    let stage: Stage
    let status: Int?

    static func sanitized(_ error: any Error, during stage: Stage) -> any Error {
        switch (stage, error) {
        case (.login, AeroError.loginRejected(let status)), (_, AeroError.http(let status, _)):
            LiveShipFailure(stage: stage, status: status)
        case (.login, _), (.request, AeroError.invalidShip), (.request, AeroError.loginRejected):
            LiveShipFailure(stage: stage, status: nil)
        default:
            error
        }
    }

    var description: String {
        status.map { "Live \(stage.rawValue) failed with status \($0)" } ?? "Live \(stage.rawValue) failed"
    }
}
