import XCTest

extension XCTestCase {
    @MainActor
    func tapGroupsAction(_ identifier: String, titled title: String, choosing option: String? = nil, in app: XCUIApplication) {
        let direct = app.element(identifier)
        let more = app.navigationBars.buttons["More"].firstMatch
        waitFor((direct.exists && direct.isHittable) || (more.exists && more.isHittable), "Cannot reach \(title)")
        let inMenu = !direct.exists || !direct.isHittable
        if inMenu {
            assertSettled(more)
            more.tap()
        }
        let action = inMenu ? app.buttons[title].firstMatch : direct
        assertSettled(action)
        action.tap()
        if let option {
            let choice = app.buttons[option].firstMatch
            assertSettled(choice)
            choice.tap()
        }
        if inMenu {
            XCTAssertTrue(action.waitForAbsence(timeout: 5))
        }
    }
}

@MainActor
final class GroupsHomeUITests: XCTestCase {
    private let tidepool = "~dister-littel-wolfur/tidepool"
    private let patterns = "~master-littel-wolfur/patterns"

    private func launch(largeText: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-ryjm.aero.ship", "", "-ryjm.aero.fleet", "", "-ryjm.aero.groups-stage", "home",
            "-ryjm.aero.groups-stage-profile", UUID().uuidString
        ]
        if largeText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        }
        app.launch()
        assertSettled(app.element("groups-home"), hittable: false)
        return app
    }

    func testSidebarStaysHiddenThroughRotationAndNextUnread() throws {
        let app = launch()
        defer { app.terminate() }
        let rail = app.element("groups-rail")
        guard rail.exists else { throw XCTSkip("Requires the Groups split layout") }
        let toggle = app.element("groups-sidebar-toggle")
        let next = app.element("groups-next-unread")
        let title = app.element("groups-arrival")
        let group = app.element("groups-group-page")
        let thread = app.element("groups-thread")
        assertSettled(next)
        next.tap()
        XCTAssertTrue(title.waitForLabel("Notices, Tidepool", timeout: 10))
        assertSettled(rail, hittable: false)
        assertSettled(group, hittable: false)
        assertSettled(thread, hittable: false)
        let sidebarEdge = group.frame.maxX
        XCTAssertLessThan(sidebarEdge, app.frame.maxX)

        func hideSidebar() {
            assertSettled(toggle)
            XCTAssertEqual(toggle.label, "Hide sidebar")
            toggle.tap()
            waitFor(!rail.exists && !group.exists, "Expected both sidebar columns to disappear")
            assertSettled(thread, hittable: false)
        }

        hideSidebar()
        assertSettled(next)
        next.tap()
        XCTAssertTrue(title.waitForLabel("Workshop, Tidepool", timeout: 10))
        XCTAssertFalse(rail.exists)
        XCTAssertFalse(group.exists)
        assertSettled(toggle)
        XCTAssertEqual(toggle.label, "Show sidebar")
        toggle.tap()
        assertSettled(rail, hittable: false)
        assertSettled(group, hittable: false)
        assertSettled(thread, hittable: false)
        XCTAssertEqual(group.frame.maxX, sidebarEdge, accuracy: 1)
        XCTAssertEqual(title.label, "Workshop, Tidepool")

        hideSidebar()
        let orientation = XCUIDevice.shared.orientation
        defer { XCUIDevice.shared.orientation = orientation }
        let landscape = app.frame.width > app.frame.height
        XCUIDevice.shared.orientation = landscape ? .portrait : .landscapeLeft
        if let frame = app.settledFrame(hittable: false), (frame.width > frame.height) != landscape {
            assertSettled(thread, hittable: false)
            XCTAssertFalse(rail.exists)
            XCTAssertFalse(group.exists)
        }
    }

    func testNextUnreadOpensTheNotebookThenChatAtTheUnreadDivider() {
        let app = launch()
        defer { app.terminate() }
        let next = app.element("groups-next-unread")
        assertSettled(next)
        XCTAssertEqual(next.label, "Next unread channel")
        next.tap()
        assertSettled(app.element("groups-new-note"))
        assertSettled(next)
        next.tap()
        let divider = app.element("groups-new")
        assertSettled(divider)
        XCTAssertEqual(divider.label, "9 new")
    }

    func testNextUnreadArrivalShowsGroupAndChannel() throws {
        let app = launch()
        defer { app.terminate() }
        let next = app.element("groups-next-unread")
        let title = app.element("groups-arrival")
        let unread = app.element("groups-arrival-unread")
        assertSettled(next)
        for destination in ["Notices, Tidepool", "Workshop, Tidepool", "Screens, Tidepool"] {
            next.tap()
            XCTAssertTrue(title.waitForLabel(destination, timeout: 10))
            assertSettled(title, hittable: false)
            XCTAssertTrue(unread.waitForAbsence(timeout: 5))
            XCTAssertEqual(title.label, destination)
        }

        func tapNext() throws -> (count: String, frame: CGRect) {
            next.tap()
            let count = try unread.snapshot().label
            return (count, title.frame)
        }

        var arrival = try tapNext()
        waitFor(title.exists && title.label != "Screens, Tidepool", "Expected the next unread channel")
        if title.label == "Workshop, Tidepool" {
            assertSettled(next)
            arrival = try tapNext()
        }
        XCTAssertEqual(arrival.count, "27 new")
        XCTAssertTrue(title.waitForLabel("General, Night Market", timeout: 10))
        XCTAssertTrue(unread.waitForAbsence(timeout: 5))
        XCTAssertEqual(title.frame, arrival.frame)
        XCTAssertEqual(title.label, "General, Night Market")
        if app.element("groups-rail").exists {
            let group = app.element("groups-rail-~hastuc-dibtux/night-market")
            let room = app.element("groups-channel-chat/~hastuc-dibtux/general")
            waitFor(group.exists && group.isSelected && room.exists && room.isSelected,
                    "Expected Night Market and General to be selected")
        }

        next.doubleTap()
        XCTAssertEqual(try unread.snapshot().label, "1 new")
        let final = "General, Sailing Club"
        XCTAssertTrue(title.waitForLabel(final, timeout: 10))
        assertSettled(title, hittable: false)
        XCTAssertTrue(unread.waitForAbsence(timeout: 5))
        XCTAssertEqual(title.label, final)
    }

    func testGroupAndChannelSortsSurviveRelaunchIndependently() {
        let app = launch()
        defer { app.terminate() }
        let school = app.element("groups-row-~sampel-palnet/hoon-school")
        let market = app.element("groups-row-~hastuc-dibtux/night-market")
        let workshop = app.element("groups-channel-chat/~dister-littel-wolfur/workshop")
        let porch = app.element("groups-channel-chat/~dister-littel-wolfur/porch")
        let screens = app.element("groups-channel-heap/~dister-littel-wolfur/screens")
        let shortcut = app.element("groups-lit-\(tidepool)")

        assertBefore(market, school)
        tapGroupsAction("groups-sort-groups", titled: "Sort groups", choosing: "Name", in: app)
        assertBefore(school, market)
        shortcut.tap()
        assertBefore(porch, workshop)
        tapGroupsAction("groups-sort-channels", titled: "Sort channels", choosing: "Unread first", in: app)
        assertBefore(workshop, porch)
        assertBefore(screens, porch)
        let sorted = app.element("groups-band-sorted")
        let garden = sorted.element("groups-channel-chat/~dister-littel-wolfur/garden")
        assertSettled(garden, hittable: false)
        XCTAssertTrue(garden.label.contains("restricted"))

        app.terminate()
        app.launch()
        assertBefore(school, market)
        shortcut.tap()
        assertBefore(workshop, porch)
        assertBefore(screens, porch)
        tapGroupsAction("groups-sort-channels", titled: "Sort channels", choosing: "Rooms", in: app)
        assertBefore(porch, workshop)
        assertSettled(app.element("groups-band-quiet"), hittable: false)
    }

    private func assertBefore(_ first: XCUIElement, _ second: XCUIElement) {
        assertSettled(first)
        assertSettled(second)
        waitFor(first.exists && second.exists && first.frame.minY < second.frame.minY,
                "Expected \(first.identifier) above \(second.identifier)")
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
        message.tap()
        assertSettled(app.element("groups-dm-composer-field"))
        let back = app.element("chrome-back")
        assertSettled(back)
        XCTAssertEqual(back.label, "Back to Groups")
        back.tap()
        assertSettled(app.element("groups-home"), hittable: false)
        XCTAssertTrue(app.element("groups-dm-thread").waitForAbsence(timeout: 5))
    }
}
