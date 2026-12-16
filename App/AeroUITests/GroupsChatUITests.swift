import XCTest

@MainActor
final class GroupsChatUITests: XCTestCase {
    private func launch(_ scene: String, holdRead: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ryjm.aero.ship", "", "-ryjm.aero.fleet", "", "-ryjm.aero.groups-stage", scene]
        if holdRead { app.launchArguments += ["-ryjm.aero.groups-hold-read", "YES"] }
        app.launch()
        assertSettled(app.element("groups-chat"), hittable: false)
        return app
    }

    func testOneUnreadPostClearsWithoutScrolling() {
        let app = launch("short-unread")
        defer { app.terminate() }
        assertLatest(app)
        XCTAssertTrue(app.element("groups-new").waitForAbsence(timeout: 10))
        app.element("chrome-back").tap()
        let workshop = app.element("groups-channel-chat/~dister-littel-wolfur/workshop")
        assertSettled(workshop)
        waitFor(!workshop.label.contains("unread"), "Workshop still has unread posts")
    }

    func testLeavingBeforeTheDelayKeepsThePostUnread() {
        let app = launch("short-unread", holdRead: true)
        defer { app.terminate() }
        let divider = app.element("groups-new")
        assertSettled(divider)
        XCTAssertEqual(divider.label, "1 new")
        assertLatest(app)
        app.element("chrome-back").tap()
        let workshop = app.element("groups-channel-chat/~dister-littel-wolfur/workshop")
        assertSettled(workshop)
        XCTAssertTrue(workshop.label.contains("1 unread"))
        workshop.tap()
        assertSettled(divider)
        XCTAssertEqual(divider.label, "1 new")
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
        assertHolds(divider.isHittable, for: 4, "Unread posts below the fold must wait for a scroll")
        latest.tap()
        assertLatest(app)
        XCTAssertTrue(app.element("groups-jump-unread").waitForAbsence(timeout: 5))
    }

    func testScrollingAwayAndBackPreservesUnread() {
        let app = launch("unread")
        defer { app.terminate() }
        let divider = app.element("groups-new")
        assertSettled(divider)
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        let jump = app.element("groups-jump-unread")
        assertSettled(jump)
        jump.tap()
        assertSettled(divider)
        XCTAssertEqual(divider.label, "16 new")
        XCTAssertTrue(jump.waitForAbsence(timeout: 5))
    }

    func testReadChannelOpensAtLatest() {
        let app = launch("thread")
        defer { app.terminate() }
        assertLatest(app)
        XCTAssertFalse(app.element("groups-new").exists)
    }

    func testScrollingToTheEndClearsUnread() {
        let app = launch("channel")
        defer { app.terminate() }
        let divider = app.element("groups-new")
        assertSettled(divider)
        XCTAssertEqual(divider.label, "9 new")
        app.element("groups-chat").swipeUp(velocity: .fast)
        assertLatest(app)
        XCTAssertTrue(divider.waitForAbsence(timeout: 5))
        XCTAssertTrue(app.element("groups-jump-unread").waitForAbsence(timeout: 5))
    }

    private func assertLatest(_ app: XCUIApplication) {
        let last = app.element("groups-post-1795545420000")
        assertSettled(last)
        XCTAssertLessThanOrEqual(last.frame.maxY, app.element("groups-composer").frame.minY)
        XCTAssertTrue(app.element("groups-jump-latest").waitForAbsence(timeout: 5))
    }
}
