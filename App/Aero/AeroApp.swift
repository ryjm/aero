import AeroKit
import SwiftUI

@main
struct AeroApp: App {
    @State private var shell = ShipShell(
        registry: try! NativeRegistry([try! SeerModule()]),
        codes: KeychainCodeStore(),
        addresses: DefaultsAddressStore()
    )

    var body: some Scene {
        WindowGroup {
            ShellView(shell: shell)
                .task { await shell.restore() }
        }
    }
}
