import XCTest

@MainActor
final class GroupsChatUITests: XCTestCase {
    private func launch(_ scene: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ryjm.aero.ship", "", "-ryjm.aero.fleet", "", "-ryjm.aero.groups-stage", scene]
        app.launch()
        assertSettled(app.element("groups-chat"), hittable: false)
        return app
    }

    func testOpensAtTheFirstUnreadThenJumpsToLatest() {
        let app = launch("unread")
        defer { app.terminate() }
        let previous = app.element("groups-post-1795527600000")
        let divider = app.element("groups-new")
        let first = app.element("groups-post-1795527720000")
        let latest = app.element("groups-jump-latest")
        assertSettled(divider)
        assertSettled(previous)
        assertSettled(first)
        assertSettled(latest)
        XCTAssertEqual(divider.label, "16 new")
        XCTAssertLessThanOrEqual(previous.frame.maxY, divider.frame.minY)
        XCTAssertLessThan(divider.frame.midY, app.frame.height / 3)
        XCTAssertLessThanOrEqual(divider.frame.maxY, first.frame.minY)
        XCTAssertTrue(latest.label.contains(divider.label))
        latest.tap()
        assertLatest(app)
    }

    func testReadChannelOpensAtLatest() {
        let app = launch("channel")
        defer { app.terminate() }
        assertLatest(app)
        XCTAssertFalse(app.element("groups-new").exists)
    }

    private func assertLatest(_ app: XCUIApplication) {
        let last = app.element("groups-post-1795545420000")
        assertSettled(last)
        XCTAssertLessThanOrEqual(last.frame.maxY, app.element("groups-composer").frame.minY)
        XCTAssertTrue(app.element("groups-jump-latest").waitForAbsence(timeout: 5))
    }
}
