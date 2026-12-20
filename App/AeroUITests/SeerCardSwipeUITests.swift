import XCTest

extension SeerUITests {
    @objc func testCardSwipeRevealsCommandsWithoutSubmitting() throws {
        try withShip(reviewCount: 8, stacksJSON: FakeSeerShip.library) { app, ship in
            openSeer(app, due: 8)
            let ui = SeerAssistantControls(app: app)
            ui.tap("seer-stack-hoon-runes")
            let first = ui.show(app.element("seer-card-barcen"))
            let original = try XCTUnwrap(first.settledFrame())
            let review = app.element("seer-swipe-raise-barcen")
            let assistant = app.element("seer-swipe-assistant-barcen")
            XCTAssertFalse(review.exists)
            XCTAssertFalse(assistant.exists)
            swipeForCardCommands(first, in: app)
            assertSettled(review)
            XCTAssertEqual(review.label, "Review next")
            XCTAssertTrue(assistant.isHittable)
            XCTAssertEqual(assistant.label, "Card assistant")
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
            XCTAssertEqual(ship.seer.queueCount, 8)

            let second = ui.show(app.element("seer-card-bartis"))
            swipeForCardCommands(second, in: app)
            assertSettled(app.element("seer-swipe-assistant-bartis"))
            let restored = try XCTUnwrap(first.settledFrame())
            XCTAssertEqual(restored.minX, original.minX, accuracy: 1)
            XCTAssertFalse(review.exists)
            XCTAssertFalse(assistant.exists)
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
            swipeForCardCommands(first, in: app)
            assertSettled(review)
            review.tap()
            waitFor(first.label.contains("due"), "The selected card did not enter the queue")
            XCTAssertEqual(ship.seer.queueCount, 9)
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["raise-item"])
            let request = try XCTUnwrap(ship.seer.formPosts.first)
            XCTAssertEqual(request.fields["stack"], "hoon-runes")
            XCTAssertEqual(request.fields["item"], "barcen")
            XCTAssertFalse(review.exists)
            assertSettled(first)
            first.tap()
            XCTAssertTrue(app.element("seer-card-assistant-barcen").waitForExistence(timeout: 5))
        }
    }

    @objc func testFollowedCardSwipeOnlyOffersTheAssistant() throws {
        let deck = FakeSeerDeck(owner: "~nec", name: "shared", title: "Published", cards: [
            FakeSeerCard(id: "remote", title: "Shared card", front: "Published question", back: "Published answer")
        ])
        try withShip(reviewCount: 0, stacksJSON: FakeSeerShip.libraryJSON(own: [], followed: [deck], queue: [])) { app, ship in
            openSeer(app, due: 0)
            let ui = SeerAssistantControls(app: app)
            ui.tap("seer-followed-nec-shared")
            let row = ui.show(app.element("seer-card-remote"))
            swipeForCardCommands(row, in: app)
            let assistant = app.element("seer-swipe-assistant-remote")
            assertSettled(assistant)
            XCTAssertFalse(app.element("seer-swipe-raise-remote").exists)
            XCTAssertFalse(app.element("seer-delete-remote").exists)
            XCTAssertFalse(app.element("seer-assistant-done").exists)
            assistant.tap()
            XCTAssertTrue(app.element("seer-assistant-done").waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts["Published question"].waitForExistence(timeout: 5))
            ui.tap("seer-assistant-done")
            assertSettled(row)
            XCTAssertFalse(assistant.exists)
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
        }
    }

    private func swipeForCardCommands(_ row: XCUIElement, in app: XCUIApplication) {
        assertSettled(row)
        let y = row.frame.midY / app.frame.height
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: y))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.08, dy: y))
        start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
    }
}
