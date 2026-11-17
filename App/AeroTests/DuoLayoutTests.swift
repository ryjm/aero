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

@Test func navigationMovesToTheLeadingSideOnWideLayouts() {
    #expect(ChromePlacement(width: 393) == .top)
    #expect(ChromePlacement(width: 466) == .top)
    #expect(ChromePlacement(width: 599) == .top)
    #expect(ChromePlacement(width: 600) == .leading)
    #expect(ChromePlacement(width: 669) == .leading)
    #expect(ChromePlacement(width: 951) == .leading)
}

@Test func unmeasuredWidthKeepsTheTopBar() {
    #expect(ChromePlacement(width: 0) == .top)
}

@Test func statusBarOnTheRightPutsNavigationOnTheRight() {
    let folded = EdgeInsets(top: 0, leading: 0, bottom: 20, trailing: 44)
    #expect(ChromePlacement(width: 422, insets: folded) == .trailing)
}

@Test func statusBarOnTheLeftPutsNavigationOnTheLeft() {
    let folded = EdgeInsets(top: 0, leading: 44, bottom: 20, trailing: 0)
    #expect(ChromePlacement(width: 422, insets: folded) == .leading)
}

@Test func normalPortraitInsetsKeepTheTopBar() {
    #expect(ChromePlacement(width: 393, insets: EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0)) == .top)
    #expect(ChromePlacement(width: 393, insets: EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4)) == .top)
}

@Test func tallNarrowStatusBarAtTheRightEdgePutsNavigationOnTheRight() {
    let column = CGRect(x: 378, y: 0, width: 44, height: 200)
    #expect(ChromePlacement(width: 422, insets: EdgeInsets(top: 59, leading: 0, bottom: 20, trailing: 0), statusBar: column, sceneWidth: 422) == .trailing)
}

@Test func tallNarrowStatusBarAtTheLeftEdgePutsNavigationOnTheLeft() {
    let column = CGRect(x: 0, y: 0, width: 44, height: 200)
    #expect(ChromePlacement(width: 422, insets: EdgeInsets(top: 59, leading: 0, bottom: 20, trailing: 0), statusBar: column, sceneWidth: 422) == .leading)
}

@Test func wideStatusBarAlongTheTopKeepsTheTopBar() {
    let strip = CGRect(x: 0, y: 0, width: 422, height: 54)
    #expect(ChromePlacement(width: 422, insets: EdgeInsets(top: 54, leading: 0, bottom: 20, trailing: 0), statusBar: strip, sceneWidth: 422) == .top)
}

@Test func tallStatusBarAwayFromTheEdgeKeepsTheTopBar() {
    let floating = CGRect(x: 200, y: 0, width: 44, height: 200)
    #expect(ChromePlacement(width: 422, insets: EdgeInsets(top: 59, leading: 0, bottom: 20, trailing: 0), statusBar: floating, sceneWidth: 422) == .top)
}

@Test func unmeasuredStatusBarKeepsTheTopBar() {
    #expect(ChromePlacement(width: 422, insets: EdgeInsets(top: 59, leading: 0, bottom: 20, trailing: 0), statusBar: .zero, sceneWidth: 422) == .top)
}

@Test func forcedPlacementWinsOverEverySignal() {
    let portrait = EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0)
    let column = CGRect(x: 378, y: 0, width: 44, height: 200)
    #expect(ChromePlacement(width: 393, insets: portrait, forced: .trailing) == .trailing)
    #expect(ChromePlacement(width: 393, insets: portrait, forced: .leading) == .leading)
    #expect(ChromePlacement(width: 951, insets: portrait, forced: .top) == .top)
    #expect(ChromePlacement(width: 422, insets: portrait, statusBar: column, sceneWidth: 422, forced: .top) == .top)
}

@Test func overrideArgumentParsesKnownPlacementsOnly() {
    #expect(ChromePlacement(argument: "top") == .top)
    #expect(ChromePlacement(argument: "leading") == .leading)
    #expect(ChromePlacement(argument: "trailing") == .trailing)
    #expect(ChromePlacement(argument: "sideways") == nil)
    #expect(ChromePlacement(argument: nil) == nil)
}

@Test func sideNavigationStartsUnderTheMeasuredStatusColumn() {
    let pill = StatusBarGeometry(frame: CGRect(x: 391, y: 20, width: 55, height: 138), sceneWidth: 466)
    #expect(pill.navigationTop() == 158 + StatusBarGeometry.navigationGap)
    let short = StatusBarGeometry(frame: CGRect(x: 422, y: 0, width: 44, height: 90), sceneWidth: 466)
    #expect(short.navigationTop() == 90 + StatusBarGeometry.navigationGap)
}

@Test func sideNavigationClearsTheStatusColumnWhenNoneIsMeasured() {
    let clear = StatusBarGeometry.unmeasuredSideBottom + StatusBarGeometry.navigationGap
    #expect(StatusBarGeometry().navigationTop() == clear)
    #expect(StatusBarGeometry(frame: CGRect(x: 0, y: 0, width: 466, height: 0), sceneWidth: 466).navigationTop() == clear)
    #expect(StatusBarGeometry(frame: CGRect(x: 0, y: 0, width: 466, height: 54), sceneWidth: 466).navigationTop() == clear)
}

@Test func sideNavigationNeverStartsAboveItsContainer() {
    let pill = StatusBarGeometry(frame: CGRect(x: 391, y: 20, width: 55, height: 138), sceneWidth: 466)
    #expect(pill.navigationTop(containerTop: 300) == 300 + StatusBarGeometry.navigationGap)
    #expect(pill.navigationTop(containerTop: 40) == 158 + StatusBarGeometry.navigationGap)
}

@Test func wideLayoutsKeepTheLeadingColumnWhateverTheInsets() {
    let landscape = EdgeInsets(top: 0, leading: 0, bottom: 21, trailing: 59)
    #expect(ChromePlacement(width: 734, insets: landscape) == .leading)
    #expect(ChromePlacement(width: 669, insets: EdgeInsets(top: 32, leading: 0, bottom: 20, trailing: 0)) == .leading)
}

@Test func shipRailOnlyShowsWithTheLeadingColumn() {
    for width: CGFloat in [393, 466, 599, 600, 669, 852, 951] {
        #expect(ShipRail.shows(width: width, ships: 3) == (ChromePlacement(width: width) == .leading))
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
