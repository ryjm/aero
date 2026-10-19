import AeroKit
import SwiftUI
import UIKit
@testable import Aero

struct ProbeScreen: NativeScreen {
    let id: ModuleID
    let version: ModuleVersion

    @MainActor func makeView(_ context: NativeContext) -> AnyView {
        AnyView(
            ProbeMarker()
                .frame(width: 8, height: 8)
                .accessibilityIdentifier("native-example")
        )
    }
}

private struct ProbeMarker: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: CGRect(x: 0, y: 0, width: 8, height: 8))
        view.isAccessibilityElement = true
        view.accessibilityIdentifier = "native-example"
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}
