import AeroKit

struct WorkbenchFiles: Sendable {
    let wire: FileWire

    init(route: String, access: any ShipAccess) throws {
        wire = FileWire(route: try ShipPath(route), access: access)
    }

    func browse(_ path: [String]) async throws -> [ReferenceItem] {
        let entries = try await wire.browse(UruiPath(path))
        let scope = path
        return entries.compactMap { entry in
            let parts = entry.path.segments
            let file = entry.kind == .file
            guard parts.starts(with: scope), parts.count == scope.count + (file ? 2 : 1) else { return nil }
            return ReferenceItem(id: parts.joined(separator: "/"), title: Self.title(parts, file: file),
                                 kind: file ? .file : .folder, path: parts)
        }
    }

    func open(_ item: ReferenceItem, readOnly: Bool = false) async throws -> WorkbenchDocument {
        let loaded = try await wire.load(UruiPath(item.path))
        return WorkbenchDocument(title: item.title, path: item.path, text: loaded.text,
                                 editable: !readOnly && loaded.access == .editable)
    }

    static func title(_ path: [String], file: Bool) -> String {
        guard let last = path.last else { return "Files" }
        if file, path.count > 1, !last.contains(".") { return path[path.count - 2] + "." + last }
        return last
    }
}
