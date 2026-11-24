import XCTest

extension SeerUITests {
    @objc func testSettingsDeviceChallengeCanBeCancelledAndDismissed() throws {
        try withShip { app, ship in
            openProviderSettings(app)
            let signIn = element("seer-sign-in-codex", in: app)
            signIn.tap()
            waitFor(ship.seer.formPosts.map(\.route) == ["request-login"], "No device sign-in form")
            let start = try XCTUnwrap(ship.seer.formPosts.first)
            XCTAssertEqual(start.fields["provider"], "codex")
            XCTAssertEqual(start.fields["return"], "settings")
            let cancel = element("seer-login-cancel-codex", in: app)
            XCTAssertTrue(cancel.waitForExistence(timeout: 10))
            ship.seer.assistant { XCTAssertTrue($0.offerChallenge("codex")) }
            let instruction = element("seer-login-user-code", in: app)
            XCTAssertTrue(instruction.waitForExistence(timeout: 10), "No public challenge after polling")
            XCTAssertTrue(instruction.label.contains("DEMO ONLY"))
            XCTAssertTrue(element("seer-open-sign-in-codex", in: app).exists)
            tapSettingsControl(cancel, in: app)
            let terminal = element("seer-login-failure-codex", in: app)
            XCTAssertTrue(terminal.waitForExistence(timeout: 10))
            XCTAssertTrue(terminal.label.localizedCaseInsensitiveContains("cancel"))
            XCTAssertFalse(instruction.exists)
            XCTAssertFalse(element("seer-open-sign-in-codex", in: app).exists)
            tapSettingsControl(element("seer-login-dismiss-codex", in: app), in: app)
            XCTAssertTrue(signIn.waitForExistence(timeout: 10))
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["request-login", "cancel-login", "cancel-login"])
            XCTAssertTrue(ship.seer.formPosts.dropFirst().allSatisfy { $0.fields["login-id"] == "login-codex" })
        }
    }

    @objc func testSettingsClaudeExchangeAndLogoutCanBeFoundByID() throws {
        try withShip { app, ship in
            openProviderSettings(app)
            tapSettingsControl(element("seer-sign-in-claude", in: app), in: app)
            waitFor(ship.seer.formPosts.first?.route == "request-login", "No Claude sign-in form")
            ship.seer.assistant { XCTAssertTrue($0.offerChallenge("claude")) }
            let field = element("seer-login-code-claude", in: app)
            XCTAssertTrue(field.waitForExistence(timeout: 10))
            tapSettingsControl(field, in: app)
            field.typeText("fixture") // Not a credential; no provider is contacted.
            tapSettingsControl(element("seer-submit-login-code", in: app), in: app)
            waitFor(ship.seer.formPosts.last?.route == "submit-login-code", "The exchange was not requested")
            let exchange = try XCTUnwrap(ship.seer.formPosts.last)
            XCTAssertEqual(exchange.fields["login-id"], "login-claude")
            XCTAssertFalse(exchange.fields.keys.contains("code"))
            ship.seer.assistant { XCTAssertTrue($0.finishExchange("claude")) }
            let summary = element("seer-account-summary-claude", in: app)
            waitFor(summary.exists && summary.label.contains("Signed in · Claude sign-in"), "The provider's exchange did not finish visibly")
            tapSettingsControl(element("seer-login-dismiss-claude", in: app), in: app)
            XCTAssertTrue(element("seer-sign-in-claude", in: app).waitForExistence(timeout: 10))
            ship.seer.mismatchReceipt(true)
            tapSettingsControl(element("seer-sign-out-claude", in: app), in: app)
            let check = element("seer-check-mutation", in: app)
            XCTAssertTrue(check.waitForExistence(timeout: 10), "A receipt for another operation cannot confirm logout")
            XCTAssertTrue(summary.label.contains("Signed in · Claude sign-in"))
            XCTAssertFalse(element("seer-sign-out-claude", in: app).isEnabled)
            ship.seer.mismatchReceipt(false)
            check.tap()
            waitFor(summary.exists && summary.label == "Not signed in on this ship.", "The confirmed logout did not refresh the account")
            let post = try XCTUnwrap(ship.seer.formPosts.last)
            XCTAssertEqual(post.route, "request-logout")
            XCTAssertEqual(post.fields["provider"], "claude")
            let operation = try XCTUnwrap(post.fields["operation-id"])
            let baseline = ship.seer.lookupOperations.filter { $0 == operation }.count
            lookupSettingsOperation(operation, in: app)
            let outcome = element("seer-lookup-outcome", in: app)
            XCTAssertTrue(outcome.waitForExistence(timeout: 10))
            XCTAssertEqual(outcome.label, "The provider sign-in was removed from this ship.")
            XCTAssertGreaterThan(ship.seer.lookupOperations.filter { $0 == operation }.count, baseline)
            tapSettingsControl(element("seer-web-activity", in: app), in: app)
            XCTAssertTrue(app.webViews.staticTexts["Seer activity"].waitForExistence(timeout: 10))
            XCTAssertGreaterThan(ship.requestCount("/apps/seer/activity"), 0)
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["request-login", "submit-login-code", "cancel-login", "request-logout"])
        }
    }

    @objc func testSettingsRetirementRequiresConsentAndKeepsOnlyItsOwnAcknowledgement() throws {
        try withShip { app, ship in
            ship.seer.assistant { $0.accounts["claude"] = "oauth" }
            openProviderSettings(app)
            let logout = element("seer-sign-out-claude", in: app)
            tapSettingsControl(logout, in: app) {
                // A second operator signed out after this screen read the account.
                ship.seer.assistant { $0.accounts.removeValue(forKey: "claude") }
            }
            let notice = element("seer-notice", in: app)
            waitFor(notice.exists && notice.label == "No change was needed.", "No matched clear-account/no-change confirmation")
            let post = try XCTUnwrap(ship.seer.formPosts.last)
            XCTAssertEqual(post.route, "request-logout")
            let oldEpoch = try XCTUnwrap(post.fields["idempotency-epoch"])
            let prior = try XCTUnwrap(post.fields["operation-id"])
            tapSettingsControl(element("seer-clear-history", in: app), in: app)
            let confirm = element("seer-confirm-clear-history", in: app)
            XCTAssertTrue(confirm.waitForExistence(timeout: 10))
            XCTAssertFalse(confirm.isEnabled)
            XCTAssertEqual(ship.seer.formPosts.count, 1)
            let acknowledgementSwitch = app.switches["seer-ack-clear-history"]
            XCTAssertTrue(acknowledgementSwitch.isHittable)
            // The accessibility frame includes the text. Only the trailing switch changes the value.
            acknowledgementSwitch.coordinate(withNormalizedOffset: CGVector(dx: 0.90, dy: 0.5)).tap()
            waitFor(acknowledgementSwitch.value as? String == "1" && confirm.isEnabled, "The approval must be explicit")
            tapSettingsControl(confirm, in: app)
            let cleared = "Activity history was cleared. Review interrupted AI tasks before starting more work."
            waitFor(notice.exists && notice.label == cleared, "The old-epoch retirement acknowledgement was not accepted")
            let retirement = try XCTUnwrap(ship.seer.formPosts.last)
            XCTAssertEqual(retirement.route, "retire-operation-epoch")
            XCTAssertEqual(retirement.fields["idempotency-epoch"], oldEpoch)
            XCTAssertNotEqual(ship.seer.epoch, oldEpoch)
            let acknowledgement = try XCTUnwrap(retirement.fields["operation-id"])
            lookupSettingsOperation(acknowledgement, epoch: oldEpoch, in: app)
            let outcome = element("seer-lookup-outcome", in: app)
            XCTAssertTrue(outcome.waitForExistence(timeout: 10))
            XCTAssertEqual(outcome.label, cleared)
            element("chrome-back", in: app).tap()
            lookupSettingsOperation(prior, epoch: oldEpoch, in: app)
            XCTAssertTrue(outcome.waitForExistence(timeout: 10))
            XCTAssertTrue(outcome.label.contains("activity history that was cleared"))
            element("chrome-back", in: app).tap()
            lookupSettingsOperation(prior, in: app)
            XCTAssertTrue(outcome.waitForExistence(timeout: 10))
            XCTAssertTrue(outcome.label.contains("No saved result was found"), "Blank epoch did not search current history")
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["request-logout", "retire-operation-epoch"])
        }
    }

    @objc func testSettingsInvalidImportHTMLIsNotAReceiptAndCheckNeverReposts() throws {
        try withShip { app, ship in
            openProviderSettings(app)
            tapSettingsControl(element("seer-import-codex", in: app), in: app)
            let field = element("seer-credentials-codex", in: app)
            tapSettingsControl(field, in: app)
            field.typeText("{}") // Valid JSON; no credential fields.
            ship.seer.mismatchReceipt(true)
            tapSettingsControl(element("seer-save-credentials-codex", in: app), in: app)
            let check = element("seer-check-mutation", in: app)
            XCTAssertTrue(check.waitForExistence(timeout: 10), "A miss for a different operation cannot settle this form")
            let post = try XCTUnwrap(ship.seer.formPosts.last)
            XCTAssertEqual(post.route, "import-account")
            XCTAssertFalse(post.fields.keys.contains("credentials"))
            let operation = try XCTUnwrap(post.fields["operation-id"])
            let baseline = ship.seer.lookupOperations.count
            ship.seer.mismatchReceipt(false)
            check.tap()
            let notice = element("seer-notice", in: app)
            waitFor(ship.seer.lookupOperations.count > baseline && notice.exists && notice.label.contains("Not applied"),
                    "A matching miss after a completed import form must release it as not applied")
            XCTAssertEqual(Set(ship.seer.lookupOperations), [operation])
            XCTAssertEqual(ship.seer.formPosts.count, 1)
            XCTAssertFalse(check.exists)
            let summary = element("seer-account-summary-codex", in: app)
            waitFor(!check.exists && summary.exists && summary.label == "Not signed in on this ship.", "An invalid import claimed to sign in")
            XCTAssertEqual(ship.seer.formPosts.count, 1)
        }
    }

    @objc func testSettingsArchiveAndCollectionKeepTheLinkedSourceAndHandoffDeletion() throws {
        try withShip { app, ship in
            ship.seer.assistant {
                $0.captures = ["current"]
                $0.notes = [.init(id: "old", label: "Draft notes", capture: "removed", snapshot: "0x1"),
                            .init(id: "current", label: "Current notes", capture: "current", snapshot: "0x2")]
                $0.oldSnapshots = ["0x1", "0x2"]
            }
            openProviderSettings(app)
            tapSettingsControl(element("seer-unused-sources", in: app), in: app)
            let archive = element("seer-archive-unused", in: app)
            XCTAssertTrue(app.staticTexts["Draft notes"].exists)
            XCTAssertFalse(app.staticTexts["Current notes"].exists)
            tapSettingsControl(archive, in: app)
            let notice = element("seer-notice", in: app)
            waitFor(notice.exists && notice.label == "Sources belonging to removed items were archived.", "No archive confirmation")
            waitFor(!archive.exists, "Archived source still offered for archiving")
            ship.seer.assistant { XCTAssertEqual($0.oldSnapshots, ["0x1", "0x2"], "Archiving is not deletion") }
            tapSettingsControl(element("seer-collect-unused", in: app), in: app)
            waitFor(notice.label == "Unused source copies were removed.", "No collection confirmation")
            ship.seer.assistant { XCTAssertEqual($0.oldSnapshots, ["0x2"], "The linked snapshot must survive collection") }
            tapSettingsControl(element("seer-web-saved-copy", in: app), in: app)
            XCTAssertTrue(app.webViews.staticTexts["Seer settings"].waitForExistence(timeout: 10))
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["archive-orphan-contexts", "collect-retained"])
        }
    }

    @objc func testSettingsUnreadableOwnerLoginUsesScopedWebWithoutStartingAnotherSignIn() throws {
        try withShip { app, ship in
            ship.setPage("/~/scry/seer/logins.noun", .missing)
            openProviderSettings(app)
            XCTAssertFalse(element("seer-sign-in-codex", in: app).exists)
            XCTAssertFalse(element("seer-login-user-code", in: app).exists)
            tapSettingsControl(element("seer-web-settings", in: app), in: app)
            XCTAssertTrue(app.webViews.staticTexts["Seer settings"].waitForExistence(timeout: 10))
            XCTAssertGreaterThan(ship.requestCount("/apps/seer/settings"), 0)
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
        }
    }

    private func openProviderSettings(_ app: XCUIApplication) {
        openSeer(app, due: 3)
        tapSettingsControl(element("seer-open-settings", in: app), in: app)
        let summary = element("seer-account-summary-codex", in: app)
        XCTAssertTrue(summary.waitForExistence(timeout: 10))
        XCTAssertEqual(summary.label, "Not signed in on this ship.")
    }

    private func lookupSettingsOperation(_ id: String, epoch: String? = nil, in app: XCUIApplication) {
        tapSettingsControl(element("seer-activity-lookup", in: app), in: app)
        let field = element("seer-lookup-operation", in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(id)
        if let epoch {
            let date = element("seer-lookup-epoch", in: app)
            tapSettingsControl(date, in: app)
            date.typeText(epoch)
        }
        tapSettingsControl(element("seer-lookup-find", in: app), in: app)
    }

    private func tapSettingsControl(_ target: XCUIElement, in app: XCUIApplication, beforeTap: () -> Void = {}) {
        for _ in 0..<8 {
            if target.isHittable { break }
            app.swipeUp()
        }
        for _ in 0..<8 {
            if target.isHittable { break }
            app.swipeDown()
        }
        XCTAssertTrue(target.isHittable)
        if !target.isEnabled { waitFor(target.isEnabled, "Control did not become available") }
        beforeTap()
        target.tap()
    }
}
