import XCTest

@MainActor
final class GroupsLiveUITests: XCTestCase {
    private let app = XCUIApplication()
    private let first = "groups-post-1795545600000"
    private let last = "groups-post-1795545603000"
    private var bottomGap: CGFloat?

    private func launch(_ appearance: String) {
        continueAfterFailure = false
        app.launchArguments = [
            "-ryjm.aero.ship", "", "-ryjm.aero.fleet", "", "-ryjm.aero.groups-stage", "live",
            "-ryjm.aero.appearance", appearance
        ]
        app.launch()
        atEnd("groups-post-1795545420000")
    }

    private func step(_ name: String) {
        let button = app.element("groups-live-\(name)")
        waitFor(button.exists && button.isHittable, "Stage control missing: \(name)")
        button.tap()
    }

    private func atEnd(_ id: String) {
        let post = app.element(id)
        assertSettled(post)
        let gap = (app.element("groups-composer").frame.minY - post.frame.maxY).rounded()
        XCTAssertGreaterThanOrEqual(gap, 0)
        if let bottomGap {
            XCTAssertEqual(gap, bottomGap, accuracy: 1)
        } else {
            bottomGap = gap
        }
        XCTAssertTrue(app.element("groups-jump-latest").waitForAbsence(timeout: 5))
    }

    private func scrollBack() {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
        let end = start.withOffset(CGVector(dx: 0, dy: 260))
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
        assertSettled(app.element("groups-jump-latest"))
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testLiveChatAndHomeInLight() throws {
        try exercise("light")
    }

    func testLiveChatAndHomeInDark() throws {
        try exercise("dark")
    }

    private func exercise(_ appearance: String) throws {
        launch(appearance)
        defer { app.terminate() }
        capture("\(appearance)-before")
        step("post")
        atEnd(first)
        let live = app.element(first)
        XCTAssertTrue(live.label.contains("The new build"))
        capture("\(appearance)-after")
        step("react")
        waitFor(live.label.contains("👍"), "Reaction missing")
        step("edit")
        waitFor(live.label.contains("Build 215"), "Edit missing")
        atEnd(first)

        scrollBack()
        let top = try app.firstVisiblePost()
        let frame = try XCTUnwrap(top.settledFrame(hittable: false))
        let pill = app.element("groups-jump-latest")
        step("more")
        XCTAssertTrue(pill.waitForLabel("Jump to latest, 3 new", timeout: 10))
        assertSettled(pill)
        capture("\(appearance)-pill")
        try assertAnchor(top, frame: frame)
        let thread = app.element("groups-thread")
        let value = try XCTUnwrap(thread.value as? String)
        let count = try XCTUnwrap(Int(value.prefix { $0.isNumber }))
        step("history")
        XCTAssertTrue(thread.waitForValue("\(count - 1) posts", timeout: 10))
        try assertAnchor(top, frame: frame)
        step("delete")
        XCTAssertTrue(thread.waitForValue("\(count - 2) posts", timeout: 10))
        XCTAssertTrue(live.waitForAbsence(timeout: 5))
        try assertAnchor(top, frame: frame)
        XCTAssertEqual(pill.label, "Jump to latest, 3 new")
        pill.tap()
        atEnd(last)

        app.element("chrome-back").tap()
        let porch = app.element("groups-channel-chat/~dister-littel-wolfur/porch")
        assertSettled(porch)
        XCTAssertFalse(porch.label.contains("unread"))
        step("unread")
        waitFor(porch.label.contains("7 unread, notifying"), "Front Porch unread count did not change")
        assertSettled(porch)
        capture("\(appearance)-home")
        app.element("chrome-back").tap()
        let patterns = app.element("groups-row-~master-littel-wolfur/patterns")
        assertSettled(patterns)
        XCTAssertTrue(patterns.label.contains("7 unread, notifying"))
        let tidepool = app.element("groups-row-~dister-littel-wolfur/tidepool")
        XCTAssertLessThan(patterns.frame.minY, tidepool.frame.minY)
        capture("\(appearance)-groups")
        step("rename")
        waitFor(tidepool.label.hasPrefix("Tidepool Studio"), "Missing group update")
    }

    private func assertAnchor(_ post: XCUIElement, frame: CGRect) throws {
        let current = try app.firstVisiblePost()
        XCTAssertEqual(current.identifier, post.identifier)
        let settled = try XCTUnwrap(current.settledFrame(hittable: false))
        XCTAssertEqual(settled.minY, frame.minY, accuracy: 1)
    }

    func testBurstWhileReadingHistory() throws {
        launch("light")
        defer { app.terminate() }
        scrollBack()
        let top = try app.firstVisiblePost()
        let frame = try XCTUnwrap(top.settledFrame(hittable: false))
        let pill = app.element("groups-jump-latest")
        step("post")
        XCTAssertTrue(pill.waitForLabel("Jump to latest, 1 new", timeout: 10))
        step("burst")
        XCTAssertTrue(pill.waitForLabel("Jump to latest, 201 new", timeout: 10))
        try assertAnchor(top, frame: frame)
        pill.tap()
        let newest = "groups-post-1795545803000"
        atEnd(newest)
        XCTAssertTrue(app.element(newest).label.contains("Workshop update 200"))
    }
}
