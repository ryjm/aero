import XCTest

@MainActor
final class GroupsChatUITests: XCTestCase {
    private func launch(_ scene: String) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ryjm.aero.ship", "", "-ryjm.aero.fleet", "", "-ryjm.aero.groups-stage", scene]
        app.launch()
        return app
    }

    func testOneUnreadPostClearsWithoutScrolling() {
        let app = launch("short-unread")
        defer { app.terminate() }
        let divider = app.element("groups-new")
        assertOneUnreadAtBottom(divider, in: app)
        XCTAssertTrue(divider.waitForAbsence(timeout: 10))
        assertLatest(app)
        let workshop = leaveWorkshop(app)
        waitFor(!workshop.label.contains("unread"), "Workshop still has unread posts")
    }

    func testLeavingBeforeTheDelayKeepsThePostUnread() {
        let app = launch("short-unread")
        defer { app.terminate() }
        let divider = app.element("groups-new")
        assertOneUnreadAtBottom(divider, in: app)
        let workshop = leaveWorkshop(app)
        assertHolds(workshop.label.contains("1 unread"), for: 4, "Leaving chat must cancel the read timer")
        workshop.tap()
        assertOneUnreadAtBottom(divider, in: app)
        assertHolds(divider.isHittable, for: 1, "One second is too soon to mark the post read")
        XCTAssertTrue(divider.waitForAbsence(timeout: 10))
        assertLatest(app)
    }

    func testReturningFromRepliesClearsOneUnreadPostWithoutScrolling() {
        let app = launch("short-unread")
        defer { app.terminate() }
        let divider = app.element("groups-new")
        assertOneUnreadAtBottom(divider, in: app)
        app.element("groups-reply-summary-1795545420000").tap()
        let replies = app.element("groups-replies")
        assertSettled(replies, hittable: false)
        assertHolds(replies.exists && !app.element("groups-chat").exists, for: 4, "Replies must replace the chat")
        let back = app.element("groups-replies-back")
        (back.exists ? back : app.element("chrome-back")).tap()
        assertOneUnreadAtBottom(divider, in: app)
        XCTAssertTrue(divider.waitForAbsence(timeout: 10))
        assertLatest(app)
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
        XCTAssertEqual(divider.label, "48 new")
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
        XCTAssertEqual(divider.label, "48 new")
        XCTAssertTrue(jump.waitForAbsence(timeout: 5))
    }

    func testReadChannelOpensAtLatest() {
        let app = launch("thread")
        defer { app.terminate() }
        assertLatest(app)
        XCTAssertFalse(app.element("groups-new").exists)
    }

    func testDraggingPastBothEndsKeepsTheSamePostOffset() throws {
        let app = launch("thread")
        defer { app.terminate() }
        assertLatest(app)
        let chat = app.element("groups-chat")
        let upper = chat.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        let lower = chat.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        let last = app.element("groups-post-1795545420000")
        try assertBounce(last, from: lower, to: upper)
        assertLatest(app)

        let first = app.element("groups-post-1795340400000")
        for _ in 0..<16 {
            if first.isHittable { break }
            chat.swipeDown(velocity: .fast)
        }
        assertSettled(first)
        chat.swipeDown(velocity: .fast)
        assertSettled(app.element("groups-channel-threshold"), hittable: false)
        try assertBounce(first, from: upper, to: lower)
    }

    private func assertBounce(_ post: XCUIElement, from start: XCUICoordinate, to end: XCUICoordinate) throws {
        let before = try XCTUnwrap(post.settledFrame())
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
        let after = try XCTUnwrap(post.settledFrame())
        XCTAssertEqual(after.minY, before.minY, accuracy: 1)
        assertHolds(post.isHittable && abs(post.frame.minY - before.minY) <= 1, for: 0.5, "Post moved again after release")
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

    private func assertOneUnreadAtBottom(_ divider: XCUIElement, in app: XCUIApplication) {
        let jump = app.element("groups-jump-latest")
        waitFor(divider.exists && divider.isHittable && divider.label == "1 new" && !jump.exists,
                "Expected one visible unread post at the bottom")
    }

    private func leaveWorkshop(_ app: XCUIApplication) -> XCUIElement {
        let workshop = app.element("groups-channel-chat/~dister-littel-wolfur/workshop")
        if workshop.exists {
            app.element("groups-channel-diary/~dister-littel-wolfur/notices").tap()
        } else {
            app.element("chrome-back").tap()
        }
        XCTAssertTrue(app.element("groups-chat").waitForAbsence(timeout: 5))
        assertSettled(workshop)
        return workshop
    }

    private func assertLatest(_ app: XCUIApplication) {
        let last = app.element("groups-post-1795545420000")
        assertSettled(last)
        XCTAssertLessThanOrEqual(last.frame.maxY, app.element("groups-composer").frame.minY)
        XCTAssertTrue(app.element("groups-jump-latest").waitForAbsence(timeout: 5))
    }
}
