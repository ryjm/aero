#if DEBUG
import SwiftUI
import UIKit
import Testing
@testable import Aero

@Test func shipRailNeedsRoomAndMoreThanOneShip() {
    #expect(!ShipRail.shows(width: 466, ships: 3))
    #expect(!ShipRail.shows(width: 393, ships: 3))
    #expect(ShipRail.shows(width: 669, ships: 3))
    #expect(ShipRail.shows(width: 852, ships: 2))
    #expect(!ShipRail.shows(width: 951, ships: 1))
}

@Test func navigationMovesToTheSideOnlyOnWideLayouts() {
    #expect(ChromePlacement(width: 393) == .top)
    #expect(ChromePlacement(width: 466) == .top)
    #expect(ChromePlacement(width: 599) == .top)
    #expect(ChromePlacement(width: 600) == .side)
    #expect(ChromePlacement(width: 669) == .side)
    #expect(ChromePlacement(width: 951) == .side)
}

@Test func unmeasuredWidthKeepsTheTopBar() {
    #expect(ChromePlacement(width: 0) == .top)
}

@Test func shipRailAndSideNavigationShareOneThreshold() {
    for width: CGFloat in [393, 466, 599, 600, 669, 852, 951] {
        #expect(ShipRail.shows(width: width, ships: 3) == (ChromePlacement(width: width) == .side))
    }
}

@Test func diffSplitsByAvailableWidth() {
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
