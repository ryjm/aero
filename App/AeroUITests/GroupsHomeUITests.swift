import XCTest

@MainActor
final class GroupsHomeUITests: XCTestCase {
    private let tidepool = "~dister-littel-wolfur/tidepool"
    private let patterns = "~master-littel-wolfur/patterns"

    private func launch(largeText: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ryjm.aero.ship", "", "-ryjm.aero.fleet", "", "-ryjm.aero.groups-stage", "home"]
        if largeText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        }
        app.launch()
        assertSettled(app.element("groups-home"), hittable: false)
        return app
    }

    func testRowsDistinguishMentionsAndOpenTheGroup() {
        let app = launch()
        defer { app.terminate() }
        let first = app.element("groups-row-\(tidepool)")
        let third = app.element("groups-row-\(patterns)")
        assertSettled(first)
        assertSettled(third)
        XCTAssertTrue(first.label.contains("12 unread, notifying"))
        XCTAssertTrue(third.label.contains("3 unread"))
        XCTAssertFalse(third.label.contains("notifying"))
        first.tap()
        assertSettled(app.element("groups-channel-chat/~dister-littel-wolfur/workshop"))
    }

    func testLargeTextKeepsShortcutsInOneRowAboveTheList() {
        let app = launch(largeText: true)
        defer { app.terminate() }
        let first = app.element("groups-lit-\(tidepool)")
        let last = app.element("groups-lit-\(patterns)")
        let row = app.element("groups-row-\(tidepool)")
        assertSettled(first)
        assertSettled(row)
        XCTAssertLessThanOrEqual(first.frame.maxY, row.frame.minY)
        let top = first.frame.minY
        if !last.exists || !app.frame.contains(last.frame) { first.swipeLeft() }
        assertSettled(last)
        XCTAssertEqual(last.frame.minY, top, accuracy: 1)
        XCTAssertTrue(last.label.contains("Pattern Language Circle"))
        last.tap()
        assertSettled(app.element("groups-channel-chat/~master-littel-wolfur/general"))
    }

    func testMessagesRetainTheirPreviewAndUnreadLabel() {
        let app = launch()
        defer { app.terminate() }
        app.element("groups-home").swipeUp()
        let message = app.element("groups-dm-~sampel-palnet")
        assertSettled(message)
        XCTAssertTrue(message.label.contains("the fold animation is so good now"))
        XCTAssertTrue(message.label.contains("2 unread, notifying"))
    }
}
