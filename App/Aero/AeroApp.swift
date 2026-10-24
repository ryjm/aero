import AeroKit
import SwiftUI

func aeroRegistry() throws -> NativeRegistry {
    try NativeRegistry([try SeerModule(), try ObeliskModule(), try GraphVizModule(), try HeathcliffModule()])
}

@main
struct AeroApp: App {
    @State private var shell = ShipShell(
        registry: try! aeroRegistry(),
        codes: KeychainCodeStore(),
        fleet: DefaultsFleetStore()
    )

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if let value = UserDefaults.standard.string(forKey: "ryjm.aero.workbench-stage"),
               value == "solo" || WorkbenchApp.ID(rawValue: value) != nil {
                WorkbenchStage(start: value)
            } else {
                ShellView(shell: shell)
                    .task { await shell.restore() }
            }
            #else
            ShellView(shell: shell)
                .task { await shell.restore() }
            #endif
        }
    }
}
