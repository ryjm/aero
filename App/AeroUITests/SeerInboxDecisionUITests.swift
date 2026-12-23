import XCTest

extension SeerUITests {
    @objc func testInboxDraftOpensNativeSettingsAndReturnsToSameDraft() throws {
        try withShip { app, ship in
            let id = "lesson-draft"
            ship.seer.assistant { ai in
                ai.models = []
                ai.inbox.captures[id] = ai.inbox.capture(id, title: "Lesson draft", goal: "Review gates", source: "")
            }
            openSeer(app, due: 3)
            let ui = SeerInboxControls(app: app)
            ui.tap("seer-open-inbox")
            ui.tap("seer-capture-" + id)
            ui.tap("seer-capture-open-settings")
            _ = ui.row("seer-account-summary-codex")
            XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
            ui.back()
            XCTAssertTrue(app.staticTexts["Lesson draft"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.navigationBars["Card draft"].exists)
            ui.tap("seer-draft-details")
            XCTAssertEqual(ui.row("seer-discard-capture").label, "Discard entire draft")
            ui.tap("seer-discard-capture")
            XCTAssertTrue(ui.element("seer-confirm-consequence").label.contains("Lesson draft"))
            ui.confirm()
            waitFor(ship.seer.formPosts.map(\.route) == ["discard-capture"], "Back did not restore the draft's actions")
            XCTAssertEqual(ship.seer.formPosts.first?.fields["capture"], id)
            XCTAssertEqual(ship.requestCount("/apps/seer/settings"), 0)
        }
    }

    @objc func testInboxStaleChangeOffersNamedRejectionAtAX5() throws {
        let large = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        try withShip(arguments: large) { app, ship in
            ship.seer.assistant { ai in
                ai.inbox.seed()
                ai.inbox.changes["change-1"]?["plan_digest"] = "0x123"
            }
            openSeer(app, due: 3)
            let ui = SeerInboxControls(app: app)
            ui.tap("seer-open-inbox")
            ui.tap("seer-change-change-1")
            let problem = ui.row("seer-preview-problem-change-1")
            XCTAssertTrue(problem.label.contains("Reject it and request an updated plan."))
            XCTAssertFalse(app.buttons["Reload preview"].exists)
            XCTAssertFalse(ui.element("seer-apply-change").exists)
            XCTAssertFalse(ui.element("seer-plan-details-change-1").exists)
            ui.tap("seer-change-details")
            let digest = "Plan: " + FakeSeerInbox.changeDigest
            XCTAssertEqual(ui.row("seer-plan-details-change-1").label, digest)
            XCTAssertEqual(ui.row("seer-plan-target-change-1-0").label, "Stack: hoon-runes · Card: bartis")
            ui.tap("seer-reject-change")
            XCTAssertTrue(ui.element("seer-confirm-consequence").label.contains("Shorten the answers in Hoon runes."))
            let confirm = app.buttons.matching(identifier: "seer-form-confirm").firstMatch
            for _ in 0..<8 where !confirm.isHittable { app.swipeUp() }
            XCTAssertEqual(confirm.label, "Reject change")
            XCTAssertFalse(app.navigationBars.buttons.matching(identifier: "seer-form-confirm").firstMatch.exists)
            ui.confirm()
            waitFor(ship.seer.formPosts.map(\.route) == ["reject-change"], "Rejection did not reach the ship")
            XCTAssertEqual(ship.seer.formPosts.first?.fields["change-id"], "change-1")
        }
    }
}
