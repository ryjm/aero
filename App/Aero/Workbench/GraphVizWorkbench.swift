import AeroKit

struct GraphVizWorkbench: WorkbenchAdapter {
    let app = WorkbenchApp.graphViz
    let api: GraphVizAPI
    let files: WorkbenchFiles

    init(access: any ShipAccess) throws {
        api = GraphVizAPI(access: access)
        files = try WorkbenchFiles(route: "/apps/graph-viz/files", access: access)
    }

    func reference() async throws -> [ReferenceSection] {
        do { return [ReferenceSection(id: "files", title: "Files", items: Self.dotFiles(try await files.browse([])))] }
        catch { throw WorkbenchProblem.friendly(error) }
    }

    func children(of item: ReferenceItem) async throws -> [ReferenceItem] {
        do { return Self.dotFiles(try await files.browse(item.path)) }
        catch { throw WorkbenchProblem.friendly(error) }
    }

    private static func dotFiles(_ items: [ReferenceItem]) -> [ReferenceItem] {
        items.compactMap { item in
            if item.expandable { return item }
            guard item.path.last == "txt", let name = item.path.dropLast().last else { return nil }
            return ReferenceItem(id: item.id, title: name + ".dot", kind: item.kind,
                                 path: item.path, secondary: item.secondary)
        }
    }

    func open(_ item: ReferenceItem) async throws -> WorkbenchDocument {
        do { return try await files.open(item) }
        catch { throw WorkbenchProblem.friendly(error) }
    }

    func run(_ source: String, document: WorkbenchDocument?) async throws -> WorkbenchResult {
        do { return .svg(try await api.render(DotSource(source))) }
        catch { return .problem(.friendly(error)) }
    }
}
