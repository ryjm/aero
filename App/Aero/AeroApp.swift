import AeroKit
import SwiftUI

@main
struct AeroApp: App {
    @State private var shell = ShipShell(
        registry: try! NativeRegistry([]),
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
