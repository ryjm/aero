import AeroKit
import SwiftUI

@main
struct AeroApp: App {
    @State private var shell = ShipShell(
        registry: try! NativeRegistry([try! SeerModule(), try! ObeliskModule(), try! GraphVizModule(), try! HeathcliffModule()]),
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
