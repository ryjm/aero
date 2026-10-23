import AeroKit

actor ObeliskWorkbench: WorkbenchAdapter {
    nonisolated let app = WorkbenchApp.obelisk
    let api: ObeliskAPI
    let files: WorkbenchFiles
    private var database: ObeliskDatabase?

    init(access: any ShipAccess, database: ObeliskDatabase? = nil) throws {
        api = ObeliskAPI(access: access)
        files = try WorkbenchFiles(route: "/apps/obelisk/files", access: access)
        self.database = database
    }

    func reference() async throws -> [ReferenceSection] {
        var sections = await schemaSections()
        sections.append(await fileSection("scripts", title: "Scripts", emptyText: "No scripts"))
        sections.append(await fileSection("results", title: "Results", emptyText: "No results"))
        return sections
    }

    private func schemaSections() async -> [ReferenceSection] {
        do {
            let schema = try await api.schema(database: database)
            if database == nil { database = try ObeliskDatabase(schema.defaultDatabase) }
            return schema.databases.flatMap { database in
                database.namespaces.map { namespace in
                    let name = "\(database.name).\(namespace.name)"
                    return ReferenceSection(id: name, title: name, items: namespace.relations.map { relation in
                        let qualified = "\(relation.database).\(relation.namespace).\(relation.name)"
                        let columns = relation.columns.map { "\($0.name) \($0.aura)" }.joined(separator: " · ")
                        return ReferenceItem(id: qualified, title: relation.name, kind: .relation(draft: "SELECT * FROM \(qualified);"),
                                             secondary: "\(relation.kind.rawValue.capitalized) · \(columns)")
                    }, emptyText: "No relations")
                }
            }
        } catch {
            return [ReferenceSection(id: "schema", title: "Schema", items: [], problem: .friendly(error), emptyText: "No relations")]
        }
    }

    private func fileSection(_ scope: String, title: String, emptyText: String) async -> ReferenceSection {
        do {
            return ReferenceSection(id: scope, title: title, items: try await files.browse([scope]), emptyText: emptyText)
        } catch {
            return ReferenceSection(id: scope, title: title, items: [], problem: .friendly(error), emptyText: emptyText)
        }
    }

    func retrySection(_ section: ReferenceSection) async throws -> [ReferenceSection] {
        if section.id == "scripts" || section.id == "results" {
            return [await fileSection(section.id, title: section.title, emptyText: section.emptyText)]
        }
        return await schemaSections()
    }

    func children(of item: ReferenceItem) async throws -> [ReferenceItem] {
        do { return try await files.browse(item.path) }
        catch { throw WorkbenchProblem.friendly(error) }
    }

    func open(_ item: ReferenceItem) async throws -> WorkbenchDocument {
        if case let .relation(source) = item.kind {
            return WorkbenchDocument(title: item.title, path: [], text: source, editable: true)
        }
        do { return try await files.open(item, readOnly: item.path.first == "results") }
        catch { throw WorkbenchProblem.friendly(error) }
    }

    private func resolvedDatabase() async throws -> ObeliskDatabase {
        if let database { return database }
        let schema = try await api.schema(database: nil)
        if let database { return database }
        let learned = try ObeliskDatabase(schema.defaultDatabase)
        database = learned
        return learned
    }

    func run(_ source: String, document: WorkbenchDocument?) async throws -> WorkbenchResult {
        do { return .tables(try await api.run(source, database: resolvedDatabase()).commands) }
        catch { return .problem(.friendly(error)) }
    }
}
