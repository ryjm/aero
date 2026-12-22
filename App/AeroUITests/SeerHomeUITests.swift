import XCTest

extension SeerUITests {
    @objc func testHomeKeepsItsTitleAndInboxPositionAndCountsThePublisherQueue() throws {
        try withShip(reviewCount: 8, stacksJSON: FakeSeerShip.library) { app, ship in
            ship.seer.assistant { $0.inbox.seed() }
            openSeer(app, due: 8)
            let inbox = app.element("seer-open-inbox")
            let settings = app.element("seer-open-settings")
            let due = app.element("seer-due")
            let title = app.navigationBars["Seer"]
            XCTAssertTrue(inbox.waitForValue("2 waiting", timeout: 10))
            let original = try XCTUnwrap(due.settledFrame(hittable: false))
            XCTAssertTrue(title.exists)
            XCTAssertTrue(inbox.isHittable && settings.isHittable)
            XCTAssertTrue(title.buttons.matching(identifier: "seer-open-inbox").firstMatch.exists)
            XCTAssertTrue(title.buttons.matching(identifier: "seer-open-settings").firstMatch.exists)
            let local = app.element("seer-stack-japanese-kana")
            XCTAssertEqual(local.label, "Japanese kana, 1 card")
            let shared = app.element("seer-followed-sampel-palnet-japanese-kana")
            XCTAssertEqual(shared.label, "Japanese kana, 3 cards · 1 due · from ~sampel-palnet")
            let ui = SeerInboxControls(app: app)
            inbox.tap()
            ui.tap("seer-change-change-1")
            XCTAssertEqual(ui.row("seer-preview-change-1-0").label, "Update card")
            let question = app.staticTexts.matching(NSPredicate(format: "label == %@", "What does |= produce?"))
            XCTAssertEqual(question.count, 1)
            XCTAssertTrue(app.staticTexts["Current answer"].exists)
            XCTAssertTrue(app.staticTexts["Proposed answer"].exists)
            XCTAssertTrue(app.staticTexts["A gate."].exists)
            XCTAssertTrue(app.staticTexts["Review progress is preserved."].exists)
            XCTAssertTrue(ui.row("seer-apply-change").isEnabled)
            ui.back()
            XCTAssertTrue(app.navigationBars["Inbox"].waitForExistence(timeout: 5))
            backInSeer(app)
            XCTAssertTrue(inbox.waitForValue("2 waiting", timeout: 10))
            XCTAssertTrue(title.exists)
            let restored = try XCTUnwrap(due.settledFrame(hittable: false))
            XCTAssertEqual(restored.minY, original.minY, accuracy: 2)
            settings.tap()
            XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
            backInSeer(app)
            XCTAssertTrue(title.waitForExistence(timeout: 5))
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
        }
    }
}
