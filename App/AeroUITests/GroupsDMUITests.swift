import XCTest

@MainActor
final class GroupsDMUITests: XCTestCase {
    private let robin = "groups-dm-~sampel-palnet"
    private let sail = "groups-dm-0v42"
    private let room = "groups-chat-chat/~dister-littel-wolfur/workshop"
    private let letters = "groups-dm-scroll"
    private let hero = "groups-dm-hero"

    private func launch(accessibility: Bool = false) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-ryjm.aero.ship", "", "-ryjm.aero.fleet", "", "-ryjm.aero.groups-stage", "dms",
            "-ryjm.aero.groups-stage-profile", UUID().uuidString,
        ]
        if accessibility {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        }
        app.launch()
        assertSettled(app.element("groups-filter-all"))
        return app
    }

    private func tap(_ id: String, in app: XCUIApplication) {
        let button = app.element(id)
        assertSettled(button)
        button.tap()
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func back(_ app: XCUIApplication) {
        let button = app.element("chrome-back")
        assertSettled(button)
        XCTAssertEqual(button.label, "Back to Chats")
        button.tap()
        XCTAssertTrue(app.element(letters).waitForAbsence(timeout: 5))
        assertSettled(app.element("groups-chats"), hittable: false)
    }

    private func showHero(_ app: XCUIApplication) {
        let scroll = app.element(letters)
        assertSettled(scroll, hittable: false)
        let heading = app.element(hero)
        if !heading.isHittable { scroll.swipeDown() }
        assertSettled(heading)
    }

    func testMixedInboxAndSessionFilters() {
        let app = launch()
        defer { app.terminate() }
        let first = app.element(robin)
        let workshop = app.element(room)
        let club = app.element(sail)
        let dms = app.element("groups-filter-dms")
        assertSettled(first)
        assertSettled(workshop, hittable: false)
        XCTAssertLessThan(first.frame.minY, workshop.frame.minY)
        XCTAssertTrue(first.label.contains("2 unread"))
        XCTAssertTrue(dms.waitForValue("3 unread", timeout: 5))
        capture(app.element("groups-rail").exists ? "All chats unfolded" : "All chats folded")

        tap("groups-filter-rooms", in: app)
        assertSettled(workshop)
        XCTAssertTrue(first.waitForAbsence(timeout: 5))
        XCTAssertFalse(app.element("groups-accept-~nec").exists)
        XCTAssertFalse(club.exists)

        tap("groups-filter-dms", in: app)
        assertSettled(first)
        assertSettled(club, hittable: false)
        XCTAssertTrue(workshop.waitForAbsence(timeout: 5))
        XCTAssertLessThan(first.frame.minY, club.frame.minY)
        XCTAssertTrue(club.label.contains("Saturday sail"))
        XCTAssertTrue(club.label.contains("1 unread"))
        first.tap()
        assertSettled(app.element("groups-dm-new"))
        back(app)
        XCTAssertTrue(dms.isSelected)
        XCTAssertFalse(workshop.exists)
        tap("groups-filter-all", in: app)
        assertSettled(workshop, hittable: false)
    }

    func testLettersAndReplies() {
        let app = launch()
        defer { app.terminate() }
        tap(robin, in: app)
        let divider = app.element("groups-dm-new")
        assertSettled(divider)
        XCTAssertEqual(divider.label, "2 new")
        assertSettled(app.element("groups-dm-composer-field"))
        showHero(app)
        let heading = app.element(hero)
        waitFor(heading.label.contains("Robin") && heading.label.contains("Tidepool"), "Missing profile or shared group")
        capture("Robin and shared groups")
        let preview = app.element("groups-dm-reply-summary-102")
        if !preview.isHittable { app.element(letters).swipeUp() }
        assertSettled(preview)
        XCTAssertTrue(preview.label.contains("2 replies"))
        XCTAssertTrue(preview.label.contains("lighthouse"))
        preview.tap()
        assertSettled(app.element("groups-dm-reply-112"))
        assertSettled(app.element("groups-dm-reply-composer-field"))
        tap("groups-dm-replies-done", in: app)
        XCTAssertTrue(app.element("groups-dm-replies").waitForAbsence(timeout: 5))
        back(app)
    }

    func testAnswerBothKindsOfInvite() {
        let app = launch()
        defer { app.terminate() }
        tap("groups-decline-~nec", in: app)
        XCTAssertTrue(app.element("groups-decline-~nec").waitForAbsence(timeout: 5))
        tap("groups-accept-0v71", in: app)
        showHero(app)
        XCTAssertTrue(app.element(hero).label.contains("Reading circle"))
        back(app)
        XCTAssertFalse(app.element("groups-accept-0v71").exists)
    }

    func testNextUnreadCrossesFromLettersToWorkshopToClub() {
        let app = launch()
        defer { app.terminate() }
        tap("groups-next-unread", in: app)
        assertSettled(app.element("groups-dm-post-104"))
        tap("groups-next-unread", in: app)
        XCTAssertTrue(app.element("groups-arrival").waitForLabel("Workshop, Tidepool", timeout: 10))
        tap("groups-next-unread", in: app)
        let deleted = app.element("groups-dm-post-203")
        assertSettled(app.element("groups-dm-post-205"))
        if !deleted.isHittable { app.element(letters).swipeDown() }
        assertSettled(deleted)
        XCTAssertEqual(deleted.label, "Message deleted")
        showHero(app)
        XCTAssertTrue(app.element(hero).label.contains("Saturday sail"))
        XCTAssertTrue(app.element("groups-dm-post-201").label.contains("joined the chat"))
        capture("Saturday sail")
        back(app)
    }

    func testNewDMFromBareShipAndFirstSend() {
        let app = launch()
        defer { app.terminate() }
        tap("groups-new-message", in: app)
        let to = app.element("groups-new-message-to")
        assertSettled(to)
        to.tap()
        to.typeText("bud")
        let start = app.element("groups-new-message-start")
        waitFor(start.isEnabled && start.label == "Start DM", "Expected a valid bare ship")
        tap("groups-new-message-start", in: app)
        let field = app.element("groups-dm-composer-field")
        assertSettled(field)
        field.tap()
        field.typeText("Meet at the dock")
        tap("groups-dm-composer-send", in: app)
        let message = app.element("groups-dm-post-501")
        assertSettled(message)
        XCTAssertTrue(message.label.contains("Meet at the dock"))
        back(app)
        assertSettled(app.element("groups-dm-~bud"))
    }

    func testGroupMessageTokensAndNewClub() {
        let app = launch()
        defer { app.terminate() }
        tap("groups-new-message", in: app)
        let start = app.element("groups-new-message-start")
        assertSettled(start, hittable: false)
        XCTAssertFalse(start.isEnabled)
        tap("groups-new-message-contact-~hastuc-dibtux", in: app)
        XCTAssertTrue(start.waitForLabel("Start DM", timeout: 5))
        tap("groups-new-message-contact-~palfun-foslup", in: app)
        XCTAssertTrue(start.waitForLabel("Start group DM · 2", timeout: 5))
        capture("New group DM")
        tap("groups-new-message-token-~palfun-foslup", in: app)
        XCTAssertTrue(start.waitForLabel("Start DM", timeout: 5))
        tap("groups-new-message-contact-~palfun-foslup", in: app)
        tap("groups-new-message-start", in: app)
        showHero(app)
        let heading = app.element(hero)
        XCTAssertTrue(heading.label.contains("Hester"))
        XCTAssertTrue(heading.label.contains("Pal"))
        assertSettled(app.element("groups-dm-composer-field"))
    }

    func testHiddenSidebarPreservesSelectionAndFilter() throws {
        let app = launch()
        defer { app.terminate() }
        let rail = app.element("groups-rail")
        guard rail.exists else { throw XCTSkip("Requires the Groups split layout") }
        tap("groups-filter-dms", in: app)
        tap(robin, in: app)
        assertSettled(app.element(letters), hittable: false)
        XCTAssertTrue(app.element(robin).isSelected)
        tap("groups-sidebar-toggle", in: app)
        XCTAssertTrue(rail.waitForAbsence(timeout: 5))
        XCTAssertFalse(app.element("groups-chats").exists)
        assertSettled(app.element("groups-dm-composer-field"))
        capture("Letters with sidebar hidden")
        back(app)
        XCTAssertFalse(rail.exists)
        XCTAssertTrue(app.element("groups-filter-dms").isSelected)
        tap("groups-sidebar-toggle", in: app)
        assertSettled(rail, hittable: false)
        assertSettled(app.element(robin))
    }

    func testComposeAtAccessibilitySize() {
        let app = launch(accessibility: true)
        defer { app.terminate() }
        tap("groups-new-message", in: app)
        assertSettled(app.element("groups-new-message-to"))
        assertSettled(app.element("groups-new-message-start"), hittable: false)
        capture("New message at accessibility size")
    }
}
