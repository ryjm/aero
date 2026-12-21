#if DEBUG
import SwiftUI
import UIKit
import Testing
@testable import Aero

@Test @MainActor func shipRailNeedsRegularWidthAndMoreThanOneShip() {
    #expect(ShipRail.shows(sizeClass: .regular, ships: 3))
    #expect(ShipRail.shows(sizeClass: .regular, ships: 2))
    #expect(!ShipRail.shows(sizeClass: .regular, ships: 1))
    #expect(!ShipRail.shows(sizeClass: .compact, ships: 3))
    #expect(!ShipRail.shows(sizeClass: nil, ships: 3))
}

@Test @MainActor func diffSplitsByAvailableWidth() {
    #expect(!ForgeDiffView.splits(width: 466, accessibilitySize: false))
    #expect(!ForgeDiffView.splits(width: 669, accessibilitySize: false))
    #expect(ForgeDiffView.splits(width: 951, accessibilitySize: false))
    #expect(!ForgeDiffView.splits(width: 1024, accessibilitySize: true))
}

@MainActor
struct WorkbenchPagerResizeTests {
    @Test func resizingKeepsTheSelectedPage() async throws {
        let model = WorkbenchModel(adapter: WorkbenchFixtureAdapter(app: .obelisk))
        await model.loadReference()
        model.ring.jump(to: .editor)
        let host = UIHostingController(rootView: WorkbenchPager(model: model))
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        let selected = model.ring.position
        for size in [CGSize(width: 466, height: 678), CGSize(width: 669, height: 951), CGSize(width: 951, height: 669), CGSize(width: 466, height: 678)] {
            window.frame = CGRect(origin: .zero, size: size)
            host.view.frame = window.bounds
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(400))
            host.view.layoutIfNeeded()
            #expect(model.ring.position == selected)
            #expect(model.ring.pane == .editor)
        }
    }
}
#endif
