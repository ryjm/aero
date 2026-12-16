import AeroKit
import SwiftUI

func aeroRegistry() throws -> NativeRegistry {
    try NativeRegistry(
        [try SeerModule(), try ObeliskModule(), try GraphVizModule(), try HeathcliffModule(), try ForgeModule(), try GroupsModule()],
        builtIns: [try GroupsModule.binding()]
    )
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
            Group {
                if let value = UserDefaults.standard.string(forKey: "ryjm.aero.workbench-stage"),
                   value == "solo" || WorkbenchApp.ID(rawValue: value) != nil {
                    WorkbenchStage(start: value)
                } else if let value = UserDefaults.standard.string(forKey: "ryjm.aero.forge-stage"),
                          let scene = ForgeScene(rawValue: value) {
                    ForgeStage(scene: scene)
                } else if let value = UserDefaults.standard.string(forKey: "ryjm.aero.groups-stage"),
                          let scene = GroupsScene(rawValue: value) {
                    let profile = UserDefaults.standard.string(forKey: "ryjm.aero.groups-stage-profile") ?? value
                    GroupsStage(scene: scene)
                        .defaultAppStorage(UserDefaults(suiteName: "ryjm.aero.groups-stage.\(profile)") ?? .standard)
                } else {
                    ShellView(shell: shell)
                        .task { await shell.restore() }
                }
            }
            .modifier(DebugAppearance())
            #else
            ShellView(shell: shell)
                .task { await shell.restore() }
            #endif
        }
    }
}

#if DEBUG
private struct DebugAppearance: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    private var preferred: ColorScheme? {
        switch UserDefaults.standard.string(forKey: "ryjm.aero.appearance") {
        case "dark": .dark
        case "light": .light
        default: nil
        }
    }

    func body(content: Content) -> some View {
        content
            .preferredColorScheme(preferred)
            .background(alignment: .topLeading) {
                Color.clear
                    .frame(width: 1, height: 1)
                    .accessibilityElement()
                    .accessibilityLabel("Appearance")
                    .accessibilityValue(colorScheme == .dark ? "dark" : "light")
                    .accessibilityIdentifier("aero-appearance")
            }
    }
}
#endif
