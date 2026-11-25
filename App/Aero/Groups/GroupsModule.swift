import AeroKit
import SwiftUI

struct GroupsModule: NativeScreen {
    let id: ModuleID
    let version: ModuleVersion
    let title: String? = "Groups"

    init() throws {
        id = try ModuleID("groups")
        version = try ModuleVersion("1.0.0")
    }

    static func binding() throws -> BuiltInBinding {
        try BuiltInBinding(desk: "groups", module: "groups", minDocket: "12.2.0")
    }

    @MainActor func makeView(_ context: NativeContext) -> AnyView {
        AnyView(GroupsScreen(access: context.access, ship: context.ship, openWeb: context.openWeb).id(context.id))
    }
}
