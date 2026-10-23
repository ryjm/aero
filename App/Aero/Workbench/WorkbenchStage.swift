#if DEBUG
import AeroKit
import SwiftUI

struct WorkbenchFixtureAdapter: WorkbenchAdapter {
    let app: WorkbenchApp

    func reference() async throws -> [ReferenceSection] {
        try await Task.sleep(for: .milliseconds(120))
        switch app.id {
        case .obelisk:
            return [
                ReferenceSection(id: "schema", title: "animal-shelter.dbo", items: [
                    ReferenceItem(id: "animals", title: "animals", kind: .relation(draft: "SELECT * FROM animal-shelter.dbo.animals;"),
                                  secondary: "id @ud · name @t · species @t")
                ]),
                ReferenceSection(id: "scripts", title: "Scripts", items: [file("intake.txt", path: ["scripts", "intake", "txt"]), file("broken.txt", path: ["scripts", "broken", "txt"])], emptyText: "No scripts"),
                ReferenceSection(id: "results", title: "Results", items: [file("intake.txt", path: ["results", "intake", "txt"])], emptyText: "No results")
            ]
        case .graphViz:
            return [ReferenceSection(id: "files", title: "Files", items: [file("hello.dot", path: ["hello", "txt"])])]
        case .heathcliff:
            return [ReferenceSection(id: "desks", title: "Desks", items: [
                ReferenceItem(id: "base", title: "base", kind: .desk, path: ["base", "now"])
            ], emptyText: "No desks")]
        }
    }

    func children(of item: ReferenceItem) async throws -> [ReferenceItem] {
        try await Task.sleep(for: .milliseconds(120))
        return [ReferenceItem(id: "base/now/readme/md", title: "readme.md", kind: .file, path: ["base", "now", "readme", "md"])]
    }

    func open(_ item: ReferenceItem) async throws -> WorkbenchDocument {
        try await Task.sleep(for: .milliseconds(120))
        let source: String
        switch app.id {
        case .obelisk:
            if case let .relation(draft) = item.kind { source = draft }
            else { source = item.title == "broken.txt" ? "SELECT *\nFROM animals\nWHERE = ;" : "SELECT * FROM animal-shelter.dbo.animals;" }
        case .graphViz: source = "digraph Intake {\n  Intake -> Assessment;\n  Assessment -> Adoption;\n}"
        case .heathcliff: source = "# Shelter handbook\n\n## Intake\n\nRecord each animal’s name and species.\n\n## Adoption\n\nMatch each animal with a home."
        }
        return WorkbenchDocument(title: item.title, path: item.path, text: source, editable: app.id != .heathcliff && item.path.first != "results")
    }

    func run(_ source: String, document: WorkbenchDocument?) async throws -> WorkbenchResult {
        try await Task.sleep(for: .milliseconds(180))
        switch app.id {
        case .obelisk:
            if source.contains("WHERE =") {
                return .problem(WorkbenchProblem(title: "Check the script", message: "Expected a condition after WHERE.", line: 3, column: 9))
            }
            let columns = [ObeliskColumnHead(name: "name", aura: "@t"), ObeliskColumnHead(name: "species", aura: "@t")]
            let rows = [("Clover", "Cat"), ("Milo", "Dog"), ("Fern", "Rabbit")].map { name, species in
                [ObeliskCell(name: "name", aura: "@t", value: name), ObeliskCell(name: "species", aura: "@t", value: species)]
            }
            return .tables([ObeliskCommand(index: 0, results: [.resultSet(ObeliskResultSet(columns: columns, rows: rows))])])
        case .graphViz:
            return .svg(try GraphVizSVG(ShipResponse(status: 200, contentType: "image/svg+xml", body: Data(Self.svg.utf8))))
        case .heathcliff:
            return .html("<h1>Shelter handbook</h1><h2>Intake</h2><p>Record each animal’s name and species.</p><h2>Adoption</h2><p>Match each animal with a home.</p>")
        }
    }

    private func file(_ title: String, path: [String]) -> ReferenceItem {
        ReferenceItem(id: path.joined(separator: "/"), title: title, kind: .file, path: path)
    }

    static let svg = """
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 280 330" role="img" aria-label="Intake to assessment to adoption">
    <g fill="#eef5f2" stroke="#315f64" stroke-width="2">
    <rect x="45" y="20" width="190" height="60" rx="12"/>
    <rect x="45" y="135" width="190" height="60" rx="12"/>
    <rect x="45" y="250" width="190" height="60" rx="12"/>
    <path d="M140 80V125m-7-8 7 8 7-8M140 195v45m-7-8 7 8 7-8" fill="none"/>
    </g><g fill="#142422" font-family="sans-serif" font-size="20" text-anchor="middle">
    <text x="140" y="57">Intake</text><text x="140" y="172">Assessment</text><text x="140" y="287">Adoption</text>
    </g></svg>
    """
}

@MainActor
struct WorkbenchStage: View {
    @State private var session: WorkbenchSession
    @State private var chrome = AppChrome()

    init(start: String) {
        let apps: [WorkbenchApp] = start == "solo" ? [.obelisk] : [.obelisk, .graphViz, .heathcliff]
        _session = State(initialValue: WorkbenchSession(adapters: apps.map { WorkbenchFixtureAdapter(app: $0) },
                                                       startingAt: WorkbenchApp.ID(rawValue: start) ?? .obelisk))
    }

    var body: some View {
        NavigationStack {
            if let ship = URL(string: "http://localhost") {
                WorkbenchScreen(session: session)
                    .environment(\.workbenchReduceMotion, UserDefaults.standard.bool(forKey: "ryjm.aero.workbench-reduce-motion"))
                    .modifier(IslandChrome(chrome: chrome, actions: actions(ship: ship)))
                    .onChange(of: session.current.app.id) { _, _ in chrome.switched() }
            }
        }
    }

    private func chargeColor(_ id: WorkbenchApp.ID) -> String {
        switch id {
        case .obelisk: "0x2f.5d.62"
        case .graphViz: "0x7a.4e.9c"
        case .heathcliff: "0xc4.6b.3d"
        }
    }

    private func charge(_ app: WorkbenchApp) -> Charge? {
        guard let desk = try? Term(app.id.rawValue) else { return nil }
        return Charge(desk: desk, json: .object([
            "title": .string(app.title), "color": .string(chargeColor(app.id)),
            "href": .object(["site": .string("/apps/\(app.id.rawValue)")]), "chad": .object(["site": .null])
        ]))
    }

    private func actions(ship: URL) -> IslandActions {
        IslandActions(charge: charge(session.current.app), ship: ship,
                      charges: session.models.compactMap { charge($0.app) }, kind: .native,
                      apps: {}, openWeb: nil, reload: nil, switchTo: { charge in
            if let id = WorkbenchApp.ID(rawValue: charge.desk.value) { session.switchTo(id) }
        })
    }
}

#Preview("Obelisk") { WorkbenchStage(start: "obelisk") }
#Preview("Graph Viz") { WorkbenchStage(start: "graph-viz") }
#Preview("Heathcliff") { WorkbenchStage(start: "heathcliff") }
#endif
