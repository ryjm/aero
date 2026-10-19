import AeroKit
import SwiftUI
import Testing
import UIKit
@testable import Aero

@Test @MainActor func probeScreenCanBeHosted() async throws {
    let harness = try await NativeHarness.ready()
    let context = try await harness.openNative()
    hostProbe(context)
    await harness.shell.closeOpened()
}

@MainActor private func hostProbe(_ context: NativeContext) {
    let screen = ProbeScreen(id: try! ModuleID("example"), version: try! ModuleVersion("1.0.0"))
    let controller = UIHostingController(rootView: screen.makeView(context))
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 120, height: 120))
    window.rootViewController = controller
    window.makeKeyAndVisible()
    controller.beginAppearanceTransition(true, animated: false)
    controller.endAppearanceTransition()
    controller.view.layoutIfNeeded()
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    #expect(hasIdentifier("native-example", in: controller.view))
}

@MainActor
private func hasIdentifier(_ identifier: String, in view: UIView) -> Bool {
    if view.accessibilityIdentifier == identifier { return true }
    for subview in view.subviews where hasIdentifier(identifier, in: subview) {
        return true
    }
    return false
}
