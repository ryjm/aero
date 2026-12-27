import XCTest

extension SeerUITests {
    @objc func testSettingsPrioritizeReviewAndKeepAdvancedDetailsOptional() throws {
        try withShip { app, ship in
            openProviderSettings(app)
            let review = element("seer-review-order", in: app)
            let codex = element("seer-account-summary-codex", in: app)
            XCTAssertTrue(review.isHittable)
            XCTAssertEqual(review.label, "Review order")
            XCTAssertEqual(review.value as? String, "By your grades")
            XCTAssertLessThan(review.frame.maxY, codex.frame.minY)
            XCTAssertFalse(element("seer-rwkv-ordering", in: app).exists)
            XCTAssertFalse(element("seer-activity-lookup", in: app).exists)
            XCTAssertFalse(element("seer-web-saved-copy", in: app).exists)
            XCTAssertFalse(element("seer-sign-in-codex", in: app).exists)
            XCTAssertFalse(element("seer-import-claude", in: app).exists)
            review.tap()
            XCTAssertTrue(element("seer-rwkv-ordering", in: app).waitForLabel("Ordered by SM-2", timeout: 5))
            tapAdvancedSetting("seer-activity-lookup", in: app)
            XCTAssertTrue(app.navigationBars["Find an action"].waitForExistence(timeout: 5))
            XCTAssertTrue(element("seer-lookup-operation", in: app).isHittable)
            XCTAssertFalse(element("seer-lookup-find", in: app).isEnabled)
            XCTAssertFalse(element("seer-lookup-unconfirmed", in: app).exists)
            XCTAssertFalse(element("seer-lookup-epoch", in: app).exists)
            XCTAssertFalse(element("seer-lookup-digest", in: app).exists)
            tapSettingsControl(element("seer-lookup-advanced", in: app), in: app)
            XCTAssertTrue(element("seer-lookup-epoch", in: app).waitForExistence(timeout: 5))
            XCTAssertTrue(element("seer-lookup-digest", in: app).exists)
            XCTAssertTrue(element("seer-web-activity", in: app).exists)
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
        }
    }

    @objc func testSettingsDeviceChallengeCanBeCancelledAndDismissed() throws {
        try withShip { app, ship in
            openProviderSettings(app)
            tapSettingsControl(element("seer-account-summary-codex", in: app), in: app)
            let signIn = element("seer-sign-in-codex", in: app)
            tapSettingsControl(signIn, in: app)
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
            tapSettingsControl(element("seer-account-summary-claude", in: app), in: app)
            tapSettingsControl(element("seer-sign-in-claude", in: app), in: app)
            waitFor(ship.seer.formPosts.first?.route == "request-login", "No Claude sign-in form")
            ship.seer.assistant { XCTAssertTrue($0.offerChallenge("claude")) }
            let field = app.secureTextFields["seer-login-code-claude"]
            XCTAssertTrue(field.waitForExistence(timeout: 10))
            tapSettingsControl(field, in: app)
            field.typeText("fixture")
            finishEditing(field, in: app)
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["request-login"], "Done must not exchange the code")
            tapSettingsControl(app.buttons["seer-submit-login-code"], in: app)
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
            waitFor(summary.exists && summary.label.contains("Not signed in"), "The confirmed logout did not refresh the account")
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
            tapSettingsControl(element("seer-account-summary-claude", in: app), in: app)
            let logout = element("seer-sign-out-claude", in: app)
            let route = "/apps/seer/actions/request-logout"
            ship.setPage(route, .held)
            defer { ship.setPage(route, nil) }
            tapSettingsControl(logout, in: app)
            waitFor(ship.isHolding(route), "The logout never reached the ship")
            ship.seer.assistant { $0.accounts.removeValue(forKey: "claude") }
            ship.setPage(route, nil)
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
            let lookups = ship.seer.lookupOperations.count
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
            XCTAssertEqual(Array(ship.seer.lookupOperations.dropFirst(lookups)), [acknowledgement, prior, prior])
            XCTAssertEqual(Array(ship.seer.lookupEpochs.dropFirst(lookups)), [oldEpoch, oldEpoch, ship.seer.epoch])
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["request-logout", "retire-operation-epoch"])
        }
    }

    @objc func testSettingsInvalidImportHTMLIsNotAReceiptAndCheckNeverReposts() throws {
        try withShip { app, ship in
            openProviderSettings(app)
            tapSettingsControl(element("seer-account-summary-codex", in: app), in: app)
            tapSettingsControl(element("seer-import-codex", in: app), in: app)
            let field = app.secureTextFields["seer-credentials-codex"]
            tapSettingsControl(field, in: app)
            field.typeText("{}")
            finishEditing(field, in: app)
            XCTAssertTrue(ship.seer.formPosts.isEmpty, "Done must not import credentials")
            ship.seer.mismatchReceipt(true)
            tapSettingsControl(app.buttons["seer-save-credentials-codex"], in: app)
            let check = element("seer-check-mutation", in: app)
            XCTAssertTrue(check.waitForExistence(timeout: 10), "A miss for a different operation cannot settle this form")
            let post = try XCTUnwrap(ship.seer.formPosts.last)
            XCTAssertEqual(post.route, "import-account")
            XCTAssertFalse(post.fields.keys.contains("credentials"))
            let operation = try XCTUnwrap(post.fields["operation-id"])
            let baseline = ship.seer.lookupOperations.count
            tapAdvancedSetting("seer-activity-lookup", in: app)
            tapSettingsControl(element("seer-lookup-unconfirmed", in: app), in: app)
            XCTAssertTrue(element("seer-lookup-operation", in: app).waitForValue(operation, timeout: 5))
            let epoch = try XCTUnwrap(post.fields["idempotency-epoch"])
            XCTAssertTrue(element("seer-lookup-epoch", in: app).waitForValue(epoch, timeout: 5))
            XCTAssertEqual(ship.seer.lookupOperations.count, baseline)
            element("chrome-back", in: app).tap()
            XCTAssertTrue(check.waitForExistence(timeout: 5))
            ship.seer.mismatchReceipt(false)
            check.tap()
            let notice = element("seer-notice", in: app)
            waitFor(ship.seer.lookupOperations.count > baseline && notice.exists && notice.label.contains("Not applied"),
                    "A matching miss after a completed import form must release it as not applied")
            XCTAssertEqual(Set(ship.seer.lookupOperations), [operation])
            XCTAssertEqual(ship.seer.formPosts.count, 1)
            XCTAssertFalse(check.exists)
            let summary = element("seer-account-summary-codex", in: app)
            waitFor(!check.exists && summary.exists && summary.label.contains("Not signed in"), "An invalid import claimed to sign in")
            XCTAssertEqual(ship.seer.formPosts.count, 1)
        }
    }

    @objc func testSettingsLeavingCredentialImportAtAX5DiscardsTheDraft() throws {
        try withShip(arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]) { app, ship in
            openProviderSettings(app)
            tapSettingsControl(element("seer-account-summary-codex", in: app), in: app)
            let disclosure = element("seer-import-codex", in: app)
            tapSettingsControl(disclosure, in: app)
            let field = app.secureTextFields["seer-credentials-codex"]
            tapSettingsControl(field, in: app)
            field.typeText("{}")
            finishEditing(field, in: app)
            let save = app.buttons["seer-save-credentials-codex"]
            XCTAssertTrue(save.exists && save.isEnabled)
            XCTAssertGreaterThan(save.frame.midY, field.frame.midY)

            element("chrome-back", in: app).tap()
            openSettingsFromToolbar(app)
            if !disclosure.exists && !element("seer-sign-in-codex", in: app).exists {
                tapSettingsControl(element("seer-account-summary-codex", in: app), in: app)
            }
            revealSettingsControl(disclosure, in: app)
            assertSettled(disclosure, timeout: 10)
            if !field.exists { tapSettingsControl(disclosure, in: app) }
            revealSettingsControl(field, in: app)
            XCTAssertTrue(field.exists && field.isEnabled, "The import form did not reopen")
            XCTAssertTrue(save.exists)
            XCTAssertFalse(save.isEnabled, "Reopening Settings must not restore the credential draft")
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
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
            tapAdvancedSetting("seer-web-saved-copy", in: app)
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

    @objc func testSettingsReplacedAccountAndLoginDiscardTheirDrafts() throws {
        try withShip { app, ship in
            let noStackRead: (String, String, String?) -> Bool = { _, _, _ in
                XCTFail("Changing a sign-in must not consult a source's stack")
                return false
            }
            func startChallenge(_ ai: inout FakeSeerAI) {
                XCTAssertEqual(ai.apply(.start, ["provider": "claude"], importMethod: nil, linkedStack: noStackRead).status, "ok")
                XCTAssertTrue(ai.offerChallenge("claude"))
            }
            ship.seer.assistant { startChallenge(&$0) }
            openProviderSettings(app)
            tapSettingsControl(element("seer-account-summary-codex", in: app), in: app)
            tapSettingsControl(element("seer-import-codex", in: app), in: app)
            let credentials = app.secureTextFields["seer-credentials-codex"]
            let save = app.buttons["seer-save-credentials-codex"]
            tapSettingsControl(credentials, in: app)
            credentials.typeText("{}")
            finishEditing(credentials, in: app)
            XCTAssertTrue(save.isEnabled)
            ship.seer.assistant { $0.install("api-key", for: "codex") }
            let summary = element("seer-account-summary-codex", in: app)
            waitFor(summary.label.contains("API key") && credentials.exists && credentials.isEnabled && save.exists && !save.isEnabled,
                    "A credential draft survived the change of account")

            tapSettingsControl(summary, in: app) { assertSettled(summary) }
            XCTAssertTrue(save.waitForAbsence(timeout: 5))
            let claude = element("seer-account-summary-claude", in: app)
            waitFor(claude.exists && claude.label.contains("Finish signing in"), "The existing Claude challenge was not shown")
            tapSettingsControl(claude, in: app) { assertSettled(claude) }
            let code = app.secureTextFields["seer-login-code-claude"]
            let complete = app.buttons["seer-submit-login-code"]
            tapSettingsControl(code, in: app)
            code.typeText("fixture")
            finishEditing(code, in: app)
            XCTAssertTrue(complete.isEnabled)
            ship.seer.assistant { ai in
                for _ in 0..<2 {
                    XCTAssertEqual(ai.apply(.cancel, ["login-id": "login-claude"], importMethod: nil, linkedStack: noStackRead).status, "ok")
                }
                startChallenge(&ai)
            }
            waitFor(code.exists && code.isEnabled && complete.exists && !complete.isEnabled,
                    "A replacement challenge reused the previous challenge's draft")
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
        }
    }

    private func openSettingsFromToolbar(_ app: XCUIApplication) {
        let settings = app.navigationBars.buttons.matching(identifier: "seer-open-settings").firstMatch
        assertSettled(settings)
        settings.tap()
        let summary = element("seer-account-summary-codex", in: app)
        assertSettled(summary, hittable: false, timeout: 10)
        XCTAssertTrue(summary.label.contains("Not signed in"))
    }

    private func openProviderSettings(_ app: XCUIApplication) {
        openSeer(app, due: 3)
        openSettingsFromToolbar(app)
    }

    private func tapAdvancedSetting(_ id: String, in app: XCUIApplication) {
        let action = element(id, in: app)
        let advanced = element("seer-settings-advanced", in: app)
        revealSettingsControl(advanced, in: app)
        if !action.exists { tapSettingsControl(advanced, in: app) }
        tapSettingsControl(action, in: app) {
            XCTAssertEqual(action.label, id == "seer-web-saved-copy" ? "Saved copies (web)" : "Look up an action")
        }
    }

    private func lookupSettingsOperation(_ id: String, epoch: String? = nil, in app: XCUIApplication) {
        tapAdvancedSetting("seer-activity-lookup", in: app)
        let field = element("seer-lookup-operation", in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(id)
        finishEditing(field, in: app)
        XCTAssertTrue(field.waitForValue(id, timeout: 5))
        if let epoch {
            tapSettingsControl(element("seer-lookup-advanced", in: app), in: app)
            let date = element("seer-lookup-epoch", in: app)
            tapSettingsControl(date, in: app)
            date.typeText(epoch)
            finishEditing(date, in: app)
            XCTAssertTrue(date.waitForValue(epoch, timeout: 5))
        }
        tapSettingsControl(element("seer-lookup-find", in: app), in: app)
        revealSettingsControl(element("seer-lookup-outcome", in: app), in: app)
    }

    private func finishEditing(_ field: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(app.keyboards.firstMatch.exists, "The software keyboard must be open")
        field.typeText("\n")
        waitFor(!app.keyboards.firstMatch.exists, "Done must dismiss the keyboard")
    }

    private func revealSettingsControl(_ target: XCUIElement, in app: XCUIApplication) {
        let screen = app.frame
        let bar = app.navigationBars.firstMatch
        let top = bar.exists ? bar.frame.maxY : screen.minY
        let keyboard = app.keyboards.firstMatch
        let bottom = keyboard.exists ? min(screen.maxY, keyboard.frame.minY) : screen.maxY - 24
        guard bottom > top else { return XCTFail("No visible form content") }
        func visible() -> Bool {
            target.exists && target.isHittable && (top...bottom).contains(target.frame.midY)
        }
        let height = bottom - top
        let first = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: screen.midX, dy: top + height * 0.30))
        let last = first.withOffset(CGVector(dx: 0, dy: height * 0.40))
        let upward = !target.exists || target.frame.midY > (top + bottom) / 2
        for up in [upward, !upward] {
            for _ in 0..<10 {
                if visible() { return }
                (up ? last : first).press(forDuration: 0.08, thenDragTo: up ? first : last, withVelocity: .slow, thenHoldForDuration: 0)
            }
        }
        XCTAssertTrue(visible(), "Control is not reachable inside the visible form: \(target.description)")
    }

    private func tapSettingsControl(_ target: XCUIElement, in app: XCUIApplication, beforeTap: () -> Void = {}) {
        revealSettingsControl(target, in: app)
        if !target.isEnabled { waitFor(target.isEnabled, "Control did not become available") }
        beforeTap()
        target.tap()
    }
}
