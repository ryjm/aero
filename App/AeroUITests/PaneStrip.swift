import UIKit
import XCTest

enum PaneStrip {
    case dots, tabs

    @MainActor
    init(look: String = "slab", accessibilitySize: Bool? = nil) {
        let large = accessibilitySize ?? UIApplication.shared.preferredContentSizeCategory.isAccessibilityCategory
        self = look == "quiet" || large ? .dots : .tabs
    }
}

@MainActor
func tapPane(_ index: Int, strip: PaneStrip? = nil, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    let control = app.descendants(matching: .any).matching(identifier: "workbench-pane-control").firstMatch
    XCTAssertTrue(control.waitForExistence(timeout: 5), file: file, line: line)
    switch strip ?? PaneStrip() {
    case .dots:
        control.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1))
            .withOffset(CGVector(dx: CGFloat(index - 1) * 44, dy: -22)).tap()
    case .tabs:
        control.coordinate(withNormalizedOffset: CGVector(dx: (CGFloat(index) + 0.5) / 3, dy: 0.5)).tap()
    }
}
