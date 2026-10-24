import AeroKit
import SwiftUI

protocol WorkbenchModule: NativeScreen {
    var app: WorkbenchApp { get }
    func adapter(_ access: any ShipAccess) throws -> any WorkbenchAdapter
}

extension WorkbenchModule {
    @MainActor func makeSession(_ access: any ShipAccess) throws -> WorkbenchSession {
        WorkbenchSession(adapters: [try adapter(access)], startingAt: app.id)
    }

    @MainActor func makeView(_ context: NativeContext) -> AnyView {
        AnyView(WorkbenchOpen(context: context, module: self).id(context.id))
    }
}

struct WorkbenchEntry {
    let charge: Charge
    let module: any WorkbenchModule
}

func workbenchEntries(opened: Charge, module: any WorkbenchModule, siblings: [NativeSibling]) -> [WorkbenchEntry] {
    var entries = [WorkbenchEntry(charge: opened, module: module)]
    for sibling in siblings.sorted(by: { $0.charge.desk.value < $1.charge.desk.value }) {
        guard let module = sibling.module as? any WorkbenchModule,
              !entries.contains(where: { $0.module.app.id == module.app.id }) else { continue }
        entries.append(WorkbenchEntry(charge: sibling.charge, module: module))
    }
    return WorkbenchApp.ID.allCases.compactMap { id in entries.first { $0.module.app.id == id } }
}

extension WorkbenchModule {
    @MainActor func makeSession(_ context: NativeContext) throws -> WorkbenchSession {
        WorkbenchSession(adapters: [try adapter(context.access)], startingAt: app.id) { id in
            let entries = workbenchEntries(opened: context.charge, module: self, siblings: context.siblings.entries)
            if let entry = entries.first(where: { $0.module.app.id == id }) { context.selectCharge(entry.charge) }
        }
    }

    @MainActor func includeSiblings(in session: WorkbenchSession, context: NativeContext) {
        let entries = workbenchEntries(opened: context.charge, module: self, siblings: context.siblings.entries)
        let existing = Set(session.models.map { $0.app.id })
        session.include(entries.filter { !existing.contains($0.module.app.id) }.compactMap { try? $0.module.adapter(context.access) })
    }
}

struct ObeliskModule: WorkbenchModule {
    let id: ModuleID
    let version: ModuleVersion
    let app = WorkbenchApp.obelisk

    init() throws {
        id = try ModuleID("obelisk")
        version = try ModuleVersion("1.0.0")
    }

    func adapter(_ access: any ShipAccess) throws -> any WorkbenchAdapter {
        try ObeliskWorkbench(access: access)
    }
}

struct GraphVizModule: WorkbenchModule {
    let id: ModuleID
    let version: ModuleVersion
    let app = WorkbenchApp.graphViz

    init() throws {
        id = try ModuleID("graph-viz")
        version = try ModuleVersion("1.0.0")
    }

    func adapter(_ access: any ShipAccess) throws -> any WorkbenchAdapter {
        try GraphVizWorkbench(access: access)
    }
}

struct HeathcliffModule: WorkbenchModule {
    let id: ModuleID
    let version: ModuleVersion
    let app = WorkbenchApp.heathcliff

    init() throws {
        id = try ModuleID("heathcliff")
        version = try ModuleVersion("1.0.0")
    }

    func adapter(_ access: any ShipAccess) throws -> any WorkbenchAdapter {
        try HeathcliffWorkbench(access: access)
    }
}

@MainActor
struct WorkbenchOpen: View {
    let context: NativeContext
    let module: any WorkbenchModule
    @State private var session: WorkbenchSession?

    init(context: NativeContext, module: any WorkbenchModule) {
        self.context = context
        self.module = module
        _session = State(initialValue: try? module.makeSession(context))
    }

    var body: some View {
        if let session {
            WorkbenchScreen(session: session)
                .onChange(of: context.siblings.loaded, initial: true) { _, loaded in
                    if loaded { module.includeSiblings(in: session, context: context) }
                }
        } else {
            Color.clear.task { await context.openWeb() }
        }
    }
}
