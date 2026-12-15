import XCTest

@MainActor
final class GroupsRoomsUITests: XCTestCase {
    private func launch(_ scene: String, largeText: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ryjm.aero.ship", "", "-ryjm.aero.fleet", "", "-ryjm.aero.groups-stage", scene]
        if largeText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        }
        app.launch()
        assertSettled(app.element("groups-group-page"), hittable: false)
        return app
    }

    func testRoomBandsShareEdgesAndDistinguishMentions() {
        let app = launch("group")
        defer { app.terminate() }
        let notices = app.element("groups-channel-diary/~dister-littel-wolfur/notices")
        let workshop = app.element("groups-channel-chat/~dister-littel-wolfur/workshop")
        let garden = app.element("groups-channel-chat/~dister-littel-wolfur/garden")
        assertSettled(notices)
        assertSettled(workshop)
        assertSettled(garden, hittable: false)
        for room in [notices, garden] {
            XCTAssertEqual(room.frame.minX, workshop.frame.minX, accuracy: 1)
            XCTAssertEqual(room.frame.maxX, workshop.frame.maxX, accuracy: 1)
        }
        XCTAssertTrue(notices.label.hasPrefix("Notices, Notebook, 3 unread"))
        XCTAssertFalse(notices.label.contains("notifying"))
        XCTAssertTrue(workshop.label.hasPrefix("Workshop, Chat, 9 unread, notifying"))
        XCTAssertTrue(garden.label.contains("restricted"))
        workshop.tap()
        assertSettled(app.element("groups-chat"), hittable: false)
    }

    func testQuietRoomsRemainTappableAtLargeText() {
        let app = launch("quiet", largeText: true)
        defer { app.terminate() }
        let keepers = app.element("groups-channel-chat/~nocsyx-lassul/keepers")
        let logbook = app.element("groups-channel-diary/~nocsyx-lassul/logbook")
        assertSettled(keepers)
        assertSettled(logbook)
        XCTAssertTrue(keepers.label.contains("restricted"))
        XCTAssertTrue(logbook.label.hasPrefix("Logbook, Notebook, "))
        XCTAssertLessThanOrEqual(keepers.frame.maxY, logbook.frame.minY)
        logbook.tap()
        assertSettled(app.element("groups-thread"), hittable: false)
    }
}
