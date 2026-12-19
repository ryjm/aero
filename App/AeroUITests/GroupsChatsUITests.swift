import XCTest

@MainActor
final class GroupsChatsUITests: XCTestCase {
    private let workshop = "groups-chat-chat/~dister-littel-wolfur/workshop"
    private let market = "groups-chat-chat/~hastuc-dibtux/general"
    private let patterns = "groups-chat-chat/~master-littel-wolfur/general"

    private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-ryjm.aero.ship", "", "-ryjm.aero.fleet", "", "-ryjm.aero.groups-stage", "home",
            "-ryjm.aero.groups-stage-profile", UUID().uuidString,
        ]
        app.launch()
        assertSettled(app.element("groups-home"), hittable: false)
        return app
    }

    private func openChats(_ app: XCUIApplication) {
        let picker = app.element("groups-home-mode")
        let chats = picker.buttons.element(boundBy: 1)
        assertSettled(chats, hittable: false)
        XCTAssertEqual(chats.label, "Chats")
        picker.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5)).tap()
        let rooms = app.element("groups-filter-rooms")
        assertSettled(rooms)
        rooms.tap()
        assertSettled(app.element("groups-chats"), hittable: false)
    }

    private func backToChats(_ app: XCUIApplication) {
        let back = app.element("chrome-back")
        assertSettled(back)
        XCTAssertEqual(back.label, "Back to Chats")
        back.tap()
        assertSettled(app.element(market))
        XCTAssertTrue(app.element("groups-thread").waitForAbsence(timeout: 5))
    }

    func testChatsShowOnlyChatChannelsInMessageOrderAndOpenTheRightGeneral() {
        let app = launch()
        defer { app.terminate() }
        openChats(app)
        let list = app.element("groups-chats")
        let first = list.element(workshop)
        let second = list.element(market)
        let third = list.element(patterns)
        assertSettled(first)
        assertSettled(second)
        assertSettled(third)
        XCTAssertLessThan(first.frame.minY, second.frame.minY)
        XCTAssertLessThan(second.frame.minY, third.frame.minY)
        XCTAssertTrue(first.label.contains("9 unread, notifying"))
        XCTAssertTrue(second.label.contains("General, Night Market"))
        XCTAssertTrue(second.label.contains("~sampel-palnet: two loaves left"))
        XCTAssertTrue(second.label.contains("27 unread"))
        let rows = list.buttons.allElementsBoundByIndex.map(\.identifier)
        XCTAssertEqual(Array(rows.prefix(3)), [workshop, market, patterns])
        XCTAssertTrue(rows.allSatisfy { $0.hasPrefix("groups-chat-chat/") })
        XCTAssertFalse(app.element("groups-home").exists)
        let screenshot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screenshot.name = app.element("groups-rail").exists ? "Chats unfolded" : "Chats folded"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        second.tap()
        assertSettled(app.element("groups-chat"), hittable: false)
        XCTAssertTrue(app.element("groups-arrival").waitForLabel("General, Night Market", timeout: 10))
        if app.element("groups-rail").exists {
            assertSettled(list, hittable: false)
            XCTAssertTrue(second.isSelected)
        }
        backToChats(app)
        waitFor(!second.label.contains("unread"), "Expected Night Market to be marked read")
        XCTAssertTrue(first.label.contains("9 unread, notifying"))
    }

    func testChatsWithHiddenSidebar() throws {
        let app = launch()
        defer { app.terminate() }
        let rail = app.element("groups-rail")
        guard rail.exists else { throw XCTSkip("Requires the Groups split layout") }
        let toggle = app.element("groups-sidebar-toggle")
        assertSettled(toggle)
        toggle.tap()
        XCTAssertTrue(rail.waitForAbsence(timeout: 5))
        openChats(app)
        let row = app.element(market)
        assertSettled(row)
        row.tap()
        assertSettled(app.element("groups-chat"), hittable: false)
        XCTAssertFalse(app.element("groups-chats").exists)
        backToChats(app)
        XCTAssertFalse(rail.exists)
        assertSettled(toggle)
        toggle.tap()
        assertSettled(rail, hittable: false)
        assertSettled(row)
    }
}
