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
    @State private var session: WorkbenchSession?

    init(context: NativeContext, module: any WorkbenchModule) {
        self.context = context
        _session = State(initialValue: try? module.makeSession(context.access))
    }

    var body: some View {
        if let session {
            WorkbenchScreen(session: session)
        } else {
            Color.clear.task { await context.openWeb() }
        }
    }
}
