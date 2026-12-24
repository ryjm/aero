import XCTest

extension SeerUITests {
    @objc func testLibraryDraftSurvivesPendingAndUnknownUntilExplicitDiscard() throws {
        try withShip { app, ship in
            openSeer(app, due: 3)
            let lookup = "/apps/seer/operation-result"
            let snapshot = "/seer/stacks.json"
            ship.seer.mismatchReceipt(true)
            ship.setPage(lookup, .held)
            defer {
                ship.setPage(lookup, nil)
                ship.setPage(snapshot, nil)
            }
            let title = submitStackDraft("Moon journal", in: app)
            waitFor(ship.isHolding(lookup), "The ship did not receive the original receipt lookup")
            let close = app.buttons["Close"]
            let keep = app.buttons["Keep editing"]
            let warning = element("seer-confirm-consequence", in: app)
            close.tap()
            XCTAssertTrue(warning.waitForExistence(timeout: 5) && warning.label.contains("does not cancel"))
            let keepFrame = try XCTUnwrap(keep.settledFrame())
            XCTAssertGreaterThanOrEqual(keepFrame.height, 44)
            keep.tap()
            XCTAssertTrue(title.waitForValue("Moon journal", timeout: 5))

            ship.setPage(lookup, nil)
            let stopID = "seer-form-stop-waiting"
            XCTAssertTrue(element(stopID, in: app).waitForExistence(timeout: 10))
            XCTAssertTrue(element("seer-form-check-mutation", in: app).exists)
            close.tap()
            XCTAssertTrue(warning.waitForExistence(timeout: 5) && warning.label.contains("does not cancel"))
            assertSettled(keep)
            keep.tap()
            XCTAssertTrue(title.waitForValue("Moon journal", timeout: 5))
            ship.setPage(snapshot, .held)
            let stop = element(stopID, in: app)
            waitFor(stop.isHittable && stop.isEnabled, "Keep editing must restore the sheet’s recovery controls")
            stop.tap()
            waitFor(ship.isHolding(snapshot), "Stopping must read the current library")
            XCTAssertFalse(title.isEnabled)
            app.typeKey(.return, modifierFlags: .command)
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["new-stack"])
            ship.setPage(snapshot, nil)
            waitFor(title.isEnabled, "A fresh snapshot must unlock the form")
            XCTAssertEqual(title.value as? String, "Moon journal")
            app.buttons["Cancel"].tap()
            element("seer-discard-draft", in: app).tap()
            waitFor(!title.exists, "Explicitly discarding the draft must close the sheet")
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["new-stack"])
        }
    }

    @objc func testDiscardingUnknownLibraryDraftLeavesOriginalReceiptCheckable() throws {
        try withShip { app, ship in
            openSeer(app, due: 3)
            ship.seer.mismatchReceipt(true)
            let title = submitStackDraft("Moon journal", in: app)
            XCTAssertTrue(element("seer-form-stop-waiting", in: app).waitForExistence(timeout: 10))
            let operation = try XCTUnwrap(ship.seer.formPosts.first?.fields["operation-id"])
            app.buttons["Close"].tap()
            element("seer-discard-draft", in: app).tap()
            waitFor(!title.exists, "Discarding the draft must leave the form")
            ship.seer.mismatchReceipt(false)
            let check = element("seer-check-mutation", in: app)
            XCTAssertTrue(check.waitForExistence(timeout: 10))
            check.tap()
            let newStack = element("seer-new-stack", in: app)
            waitFor(!check.exists && newStack.isEnabled, "The original receipt must unlock Library")
            XCTAssertEqual(Set(ship.seer.lookupOperations), [operation])
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["new-stack"])
            XCTAssertFalse(element("seer-stack-header", in: app).exists)
        }
    }

    @objc func testLibraryReceiptLimitOpensSettingsOnlyAfterDiscardingDraft() throws {
        try withShip { app, ship in
            openSeer(app, due: 3)
            ship.seer.exhaustNextCommand()
            let title = submitStackDraft("Moon journal", in: app)
            let settings = element("seer-form-open-settings", in: app)
            XCTAssertTrue(settings.waitForExistence(timeout: 10))
            settings.tap()
            app.buttons["Keep editing"].tap()
            XCTAssertEqual(title.value as? String, "Moon journal")
            XCTAssertEqual(ship.requestCount("/apps/seer/settings"), 0)
            settings.tap()
            let discard = element("seer-discard-draft", in: app)
            XCTAssertEqual(discard.label, "Discard and open Settings")
            discard.tap()
            XCTAssertTrue(app.webViews.staticTexts["Seer settings"].waitForExistence(timeout: 10))
            XCTAssertEqual(ship.requestCount("/apps/seer/settings"), 1)
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["new-stack"])
        }
    }

    @objc func testUnconfirmedAnswerExplainsLibraryLockAndReturnsToOriginatingStack() throws {
        try withShip { app, ship in
            openSeer(app, due: 3)
            element("seer-start-review", in: app).tap()
            assertFace(element("seer-card-front", in: app), label: "First front")
            app.buttons["Show answer"].tap()
            let good = element("seer-grade-good", in: app)
            waitFor(good.isEnabled, "The first answer must be gradable")
            ship.seer.mismatchReceipt(true)
            good.tap()
            let check = element("seer-check-result", in: app)
            XCTAssertTrue(check.waitForExistence(timeout: 10))
            let original = try XCTUnwrap(ship.seer.formPosts.first)
            backInSeer(app)

            let reason = element("seer-grade-lock-reason", in: app)
            let review = element("seer-grade-lock-review", in: app)
            XCTAssertTrue(reason.waitForExistence(timeout: 5))
            XCTAssertTrue(reason.label.contains("answer"))
            let create = element("seer-new-stack", in: app)
            XCTAssertTrue(create.exists && !create.isEnabled)
            review.tap()
            XCTAssertTrue(check.waitForExistence(timeout: 5))
            XCTAssertFalse(review.exists)
            backInSeer(app)

            let stack = element("seer-stack-practice", in: app)
            for _ in 0..<6 where !stack.isHittable { app.swipeUp() }
            stack.tap()
            let actions = element("seer-stack-actions", in: app)
            XCTAssertTrue(actions.waitForExistence(timeout: 5))
            XCTAssertFalse(actions.isEnabled)
            XCTAssertTrue(reason.exists)
            review.tap()
            XCTAssertTrue(check.waitForExistence(timeout: 5))
            XCTAssertFalse(reason.exists)
            ship.seer.mismatchReceipt(false)
            check.tap()
            assertFace(element("seer-card-front", in: app), label: "Second front")
            element("chrome-back", in: app).tap()
            waitFor(actions.exists && actions.isEnabled, "The originating stack did not unlock")
            XCTAssertFalse(review.exists)
            XCTAssertEqual(ship.seer.formPosts, [original])
        }
    }

    private func submitStackDraft(_ name: String, in app: XCUIApplication) -> XCUIElement {
        element("seer-new-stack", in: app).tap()
        let title = element("seer-new-stack-title", in: app)
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        title.tap()
        title.typeText(name + "\n")
        element("seer-form-confirm", in: app).tap()
        return title
    }
}
