import AeroKit

struct HeathcliffWorkbench: WorkbenchAdapter {
    let app = WorkbenchApp.heathcliff
    let api: HeathcliffAPI
    let files: WorkbenchFiles

    init(access: any ShipAccess) throws {
        api = HeathcliffAPI(access: access)
        files = try WorkbenchFiles(route: "/heathcliff/files", access: access)
    }

    func reference() async throws -> [ReferenceSection] {
        do {
            let items = try await api.roots().map { root in
                ReferenceItem(id: root.desk.name, title: root.title, kind: .desk, path: [root.desk.name, "now"])
            }
            return [ReferenceSection(id: "desks", title: "Desks", items: items, emptyText: "No desks")]
        } catch { throw WorkbenchProblem.friendly(error) }
    }

    func children(of item: ReferenceItem) async throws -> [ReferenceItem] {
        do {
            guard let desk = item.path.first else { return [] }
            let scope = Array(item.path.dropFirst(2))
            let tree = try await api.tree(HeathcliffDesk(desk), at: .now, scope: UruiPath(scope))
            var seen: Set<String> = []
            return tree.paths.filter { !tree.tombs.contains($0) }.compactMap { path in
                let parts = path.segments
                guard parts.starts(with: scope), parts.count > scope.count else { return nil }
                let file = parts.count <= scope.count + 2
                let child = file ? parts : Array(parts.prefix(scope.count + 1))
                let wirePath = [desk, "now"] + child
                let id = wirePath.joined(separator: "/")
                guard seen.insert(id).inserted else { return nil }
                return ReferenceItem(id: id, title: WorkbenchFiles.title(child, file: file),
                                     kind: file ? .file : .folder, path: wirePath)
            }
        } catch { throw WorkbenchProblem.friendly(error) }
    }

    func open(_ item: ReferenceItem) async throws -> WorkbenchDocument {
        do { return try await files.open(item, readOnly: true) }
        catch { throw WorkbenchProblem.friendly(error) }
    }

    func run(_ source: String, document: WorkbenchDocument?) async throws -> WorkbenchResult {
        guard document?.path.last == "md" || document?.title.lowercased().hasSuffix(".md") == true else { return .text(source) }
        do { return .html(try await api.markdown(source)) }
        catch { return .problem(.friendly(error)) }
    }
}
