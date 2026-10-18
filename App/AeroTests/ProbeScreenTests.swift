import AeroKit
import SwiftUI
import Testing
import UIKit

@Test @MainActor func probeScreenCanBeHosted() throws {
    let screen = ProbeScreen(id: try ModuleID("example"), version: try ModuleVersion("1.0.0"))
    let controller = UIHostingController(rootView: screen.makeView())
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
