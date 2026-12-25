import XCTest

@MainActor
struct SeerInboxControls {
    let app: XCUIApplication

    func element(_ id: String) -> XCUIElement { app.element(id) }

    @discardableResult
    func row(_ id: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let target = element(id)
        if !target.exists { _ = target.waitForExistence(timeout: 2) }
        if id == "seer-open-inbox" {
            XCTAssertTrue(app.navigationBars.buttons.matching(identifier: id).firstMatch.waitForExistence(timeout: 10), file: file, line: line)
            return target
        }
        func bounds() -> ClosedRange<CGFloat> {
            var top = app.frame.minY, bottom = app.frame.maxY - 32
            for bar in app.navigationBars.allElementsBoundByIndex where bar.isHittable { top = max(top, bar.frame.maxY) }
            let keyboard = app.keyboards.firstMatch
            if keyboard.exists { bottom = min(bottom, keyboard.frame.minY) }
            return top...max(top, bottom)
        }
        func visible() -> Bool { target.isHittable && bounds().contains(target.frame.midY) }
        let initialUp = !target.exists || target.frame.midY >= app.frame.midY
        for up in [initialUp, !initialUp] {
            for _ in 0..<16 {
                if visible() { return target }
                let viewport = bounds()
                let height = viewport.upperBound - viewport.lowerBound
                let origin = app.coordinate(withNormalizedOffset: CGVector(dx: 0.68, dy: 0))
                let top = viewport.lowerBound - app.frame.minY
                let first = origin.withOffset(CGVector(dx: 0, dy: top + height * (up ? 0.72 : 0.28)))
                let end = origin.withOffset(CGVector(dx: 0, dy: top + height * (up ? 0.28 : 0.72)))
                first.press(forDuration: 0.08, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
            }
        }
        XCTFail("No visible row for \(id)", file: file, line: line)
        return target
    }

    func tap(_ id: String) {
        let target = row(id)
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in target.exists && target.isEnabled && target.isHittable }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 10), .completed, id)
        target.tap()
    }

    func confirm() {
        let button = app.buttons.matching(identifier: "seer-form-confirm").firstMatch
        if !app.navigationBars.buttons.matching(identifier: "seer-form-confirm").firstMatch.exists {
            _ = row("seer-form-confirm")
        }
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in button.exists && button.isHittable && button.isEnabled }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
        let candidates = app.buttons.matching(identifier: "seer-form-confirm").allElementsBoundByIndex.filter(\.isHittable)
        XCTAssertEqual(candidates.count, 1, "Only the current sheet may submit")
        guard let confirm = candidates.first else { return }
        XCTAssertTrue(confirm.isEnabled)
        confirm.tap()
    }

    func dismissOutcome() {
        let dismiss = element("seer-library-dismiss"), details = element("seer-library-status-details")
        let result = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in dismiss.isHittable || details.isHittable }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [result], timeout: 10), .completed)
        if !dismiss.isHittable { details.tap() }
        XCTAssertTrue(dismiss.waitForExistence(timeout: 10) && dismiss.isHittable)
        dismiss.tap()
    }

    func back() { element("chrome-back").tap() }
}

extension SeerUITests {
    private func inboxSession(seed: Bool = true, target: String = "library", _ visit: (SeerInboxControls, FakeSeerShip) throws -> Void) throws {
        try withShip(reviewCount: 8, stacksJSON: FakeSeerShip.library) { app, ship in
            ship.seer.assistant {
                $0.models = [FakeSeerAI.studyMini]
                if seed { $0.inbox.seed(target: target) }
            }
            openSeer(app, due: 8)
            let ui = SeerInboxControls(app: app)
            let inbox = ui.row("seer-open-inbox")
            waitFor(inbox.value as? String == (seed ? "2 waiting" : "0 waiting"), "Home did not read the Inbox count")
            inbox.tap()
            try visit(ui, ship)
        }
    }

    @objc func testInboxCreatesDraftsAndReadsPreparedSourcesAndChangePlan() throws {
        try inboxSession(seed: false) { ui, ship in
            XCTAssertTrue(ui.element("seer-inbox-empty").waitForExistence(timeout: 10))
            ui.tap("seer-draft-cards")
            let title = ui.row("seer-draft-title")
            waitFor(title.exists && ui.app.keyboards.firstMatch.exists, "The draft did not focus Topic")
            XCTAssertEqual(ui.element("seer-form-confirm").label, "Create draft")
            title.typeText("How cores work")
            let goal = ui.row("seer-draft-goal")
            goal.tap(); goal.typeText("Batteries, payloads and arms.")
            let lookup = "/apps/seer/operation-result"
            ship.setPage(lookup, .held)
            defer { ship.setPage(lookup, nil) }
            ui.confirm()
            waitFor(ship.seer.formPosts.count == 1, "Draft was not submitted")
            let begin = try XCTUnwrap(ship.seer.formPosts.first)
            XCTAssertEqual(begin.route, "begin-capture")
            XCTAssertEqual(begin.fields["title"], "How cores work")
            XCTAssertEqual(begin.fields["goal"], "Batteries, payloads and arms.")
            XCTAssertTrue(ship.seer.receipt(for: begin)["work_ref"] is NSNull)
            let capture = FakeSeerInbox.formID("capture", fields: begin.fields)
            waitFor(ship.isHolding(lookup), "Receipt did not wait for the operator's original lookup")
            ship.seer.assistant { ai in
                ai.inbox.captures["another-draft"] = ai.inbox.capture("another-draft", title: "How cores work", goal: "Batteries, payloads and arms.", source: "")
                ai.inbox.captures["another-draft"]?["created_at"] = "~2026.11.23..20.46.00"
                ai.notes = [.init(id: "lesson", label: "Lesson notes", scope: .capture(capture), snapshot: "0x123", text: "A gate has a sample.", allowed: ["codex"])]
            }
            ship.setPage(lookup, nil)
            waitFor(!title.exists, "Confirmed form did not close")
            ui.dismissOutcome()
            XCTAssertTrue(ui.element("seer-capture-detail").waitForExistence(timeout: 10))
            XCTAssertEqual(ui.element("seer-capture-detail").label, "How cores work")
            XCTAssertTrue(ui.app.navigationBars["Card draft"].exists)
            XCTAssertFalse(ui.element("seer-capture-source-lesson").exists)
            ui.tap("seer-draft-details")
            XCTAssertTrue(ui.row("seer-capture-source-lesson").isEnabled)
            ui.tap("seer-draft-details")
            ui.tap("seer-prepare-sources")
            waitFor(ship.seer.formPosts.count == 2, "Prepare was not sent")
            let prepare = try XCTUnwrap(ship.seer.formPosts.last)
            XCTAssertEqual(prepare.route, "prepare-capture")
            XCTAssertEqual(prepare.fields["context-lesson"], "1")
            XCTAssertEqual(prepare.fields["capture"], capture)
            XCTAssertEqual(prepare.fields["model"], "study-mini")
            ui.dismissOutcome()
            ui.tap("seer-draft-details")
            _ = ui.row("seer-packet-disclosure")
            let packet = "/~/scry/seer/context-packet/" + FakeSeerAI.reference(FakeSeerAI.formKey(prepare.fields)) + "/262.144.json"
            waitFor(ship.requestCount(packet) > 0, "Detail did not read the prepared packet")
            let evidence = ui.row("seer-packet-entry-lesson")
            XCTAssertEqual(evidence.label, "Lesson notes")
            XCTAssertEqual(evidence.value as? String, "Included · 20 bytes")
            ui.back()
            let other = ui.row("seer-capture-another-draft")
            XCTAssertTrue(other.label.contains("How cores work"))
            XCTAssertFalse(other.label.contains("another-draft"))
            let created = ui.row("seer-capture-" + capture)
            XCTAssertTrue(created.label.contains("How cores work"))
            XCTAssertFalse(created.label.contains(capture))
            ui.tap("seer-request-change")
            let prompt = ui.row("seer-change-prompt")
            prompt.tap(); prompt.typeText("Shorten the answer about gates.")
            ui.confirm()
            waitFor(ship.seer.formPosts.count == 3, "Request was not sent")
            let request = try XCTUnwrap(ship.seer.formPosts.last)
            XCTAssertEqual(request.route, "request-change")
            XCTAssertEqual(request.fields["target"], "library")
            XCTAssertEqual(request.fields["model"], "study-mini")
            XCTAssertEqual(request.fields["prompt"], "Shorten the answer about gates.")
            let change = try ship.seer.acceptedWork("change", for: request)
            XCTAssertEqual(change, FakeSeerInbox.formID("change", fields: request.fields))
            waitFor(!prompt.exists, "Confirmed change composer did not close")
            ui.dismissOutcome()
            XCTAssertTrue(ui.element("seer-change-detail").waitForExistence(timeout: 10))
            XCTAssertEqual(ui.element("seer-change-detail").label, "Shorten the answer about gates.")
            XCTAssertTrue(ui.app.navigationBars["Change request"].exists)
            ui.tap("seer-start-change")
            waitFor(ship.seer.formPosts.last?.route == "start-change", "Change request never queued")
            XCTAssertEqual(ship.seer.formPosts.last?.fields["change-id"], change)
            ship.seer.assistant { $0.inbox.finish(change) }
            ui.dismissOutcome()
            XCTAssertTrue(ui.row("seer-apply-change").isEnabled)
            ui.back()
            XCTAssertTrue(ui.row("seer-change-" + change).label.contains("Shorten the answer about gates."))
        }
    }

    @objc func testInboxApprovalsProjectReviewedEffectsIntoLibraryAndHistory() throws {
        try inboxSession { ui, ship in
            XCTAssertTrue(ui.row("seer-capture-capture-1").label.contains("1 draft to approve"))
            ui.tap("seer-capture-capture-1")
            let preview = ui.element("seer-preview-proposal-1-0")
            assertSettled(preview)
            XCTAssertEqual(preview.label, "Add card")
            XCTAssertEqual(ui.app.staticTexts.matching(NSPredicate(format: "label == %@", "Call a gate")).count, 1)
            XCTAssertEqual(ui.row("seer-approve-proposal-1").label, "Add to Hoon runes")
            XCTAssertFalse(ui.element("seer-capture-detail").exists)
            XCTAssertFalse(ui.element("seer-packet-disclosure").exists)
            XCTAssertFalse(ui.element("seer-discard-capture").exists)
            ui.tap("seer-reject-proposal-1")
            XCTAssertTrue(ui.row("seer-confirm-consequence").label.contains("Call a gate"))
            XCTAssertEqual(ui.row("seer-form-confirm").label, "Reject this card")
            ui.app.buttons["Cancel"].tap()
            waitFor(!ui.element("seer-confirm-consequence").exists, "Reject confirmation did not close")
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
            ui.tap("seer-approve-proposal-1")
            waitFor(ship.seer.formPosts.count == 1, "Suggestion was not approved")
            let proposal = try XCTUnwrap(ship.seer.formPosts.first)
            XCTAssertEqual(proposal.route, "approve-proposal")
            XCTAssertEqual(proposal.fields["proposal"], "proposal-1")
            XCTAssertEqual(proposal.fields["capture"], "capture-1")
            XCTAssertEqual(proposal.fields["digest"], FakeSeerInbox.proposalDigest)
            ui.dismissOutcome()
            let resolved = ui.element("seer-resolved-proposal-1")
            assertSettled(resolved)
            XCTAssertEqual(resolved.label, "Added “Call a gate”")
            XCTAssertFalse(ui.element("seer-approve-proposal-1").exists)
            ui.back()
            ui.tap("seer-change-change-1")
            XCTAssertEqual(ui.row("seer-preview-change-1-0").label, "Update card")
            XCTAssertFalse(ui.element("seer-change-detail").exists)
            ui.tap("seer-apply-change")
            waitFor(ship.seer.formPosts.count == 2, "Plan was not applied")
            let change = try XCTUnwrap(ship.seer.formPosts.last)
            XCTAssertEqual(change.route, "apply-change")
            XCTAssertEqual(change.fields["change-id"], "change-1")
            XCTAssertEqual(change.fields["digest"], FakeSeerInbox.changeDigest)
            for approval in [proposal, change] {
                let receipt = ship.seer.receipt(for: approval)
                XCTAssertEqual(receipt["idempotency_epoch"] as? String, approval.fields["idempotency-epoch"])
                XCTAssertEqual(receipt["authority"] as? String, "operator")
                XCTAssertEqual(receipt["plan_digest"] as? String, approval.fields["digest"])
            }
            ui.dismissOutcome()
            assertFace(ui.element("seer-resolved-change-1"), label: "Changes applied.")
            ui.back()
            XCTAssertTrue(ui.element("seer-inbox-empty").waitForExistence(timeout: 10))
            XCTAssertTrue(ui.row("seer-capture-capture-1").label.contains("1 approved"))
            XCTAssertTrue(ui.row("seer-change-change-1").label.contains("Applied"))
            ui.tap("seer-change-change-1")
            ui.tap("seer-delete-change")
            ui.confirm()
            ui.dismissOutcome()
            XCTAssertTrue(ui.element("seer-inbox-empty").waitForExistence(timeout: 10))
            waitFor(!ui.element("seer-change-change-1").exists, "Deleted change still in history")
            XCTAssertEqual(ship.seer.formPosts.last?.route, "delete-change")
            ui.back()
            ui.tap("seer-stack-hoon-runes")
            let added = ui.row("seer-card-gate-call")
            XCTAssertTrue(added.label.contains("Call a gate") && added.value as? String == "Collapsed, due", added.label)
            ui.tap("seer-card-bartis")
            let revised = ui.element("seer-card-answer-bartis")
            XCTAssertTrue(revised.waitForLabel("Answer", timeout: 10))
            XCTAssertTrue(revised.waitForValue("A gate.", timeout: 10), "The actual card did not acquire its approved answer")
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["approve-proposal", "apply-change", "delete-change"])
        }
    }

    @objc func testInboxRejectionKeepsTheReviewedCardVisible() throws {
        try inboxSession { ui, ship in
            ui.tap("seer-capture-capture-1")
            ui.tap("seer-draft-details")
            XCTAssertEqual(ui.row("seer-capture-detail").label, "How gates work")
            XCTAssertEqual(ui.row("seer-plan-details-proposal-1").label, "Plan: " + FakeSeerInbox.proposalDigest)
            ui.tap("seer-draft-details")
            ui.tap("seer-reject-proposal-1")
            ui.confirm()
            ui.dismissOutcome()
            let resolved = ui.element("seer-resolved-proposal-1")
            assertSettled(resolved)
            XCTAssertEqual(resolved.label, "Rejected “Call a gate”")
            XCTAssertFalse(ui.element("seer-reject-proposal-1").exists)
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["reject-proposal"])
        }
    }

    @objc func testInboxRecoversCreatedChangeAfterComposerClosesWithoutOpeningIt() throws {
        try inboxSession(seed: false) { ui, ship in
            ui.tap("seer-request-change")
            let prompt = ui.row("seer-change-prompt")
            prompt.tap(); prompt.typeText("Consolidate duplicate cards.")
            ship.seer.mismatchReceipt(true)
            ui.confirm()
            XCTAssertTrue(ui.element("seer-form-check-mutation").waitForExistence(timeout: 10))
            let original = try XCTUnwrap(ship.seer.formPosts.first)
            XCTAssertEqual(original.route, "request-change")
            XCTAssertFalse(ui.element("seer-change-detail").exists)
            ui.app.buttons["Close"].tap()
            ui.tap("seer-discard-draft")
            ship.seer.mismatchReceipt(false)
            ui.tap("seer-check-mutation")
            ui.dismissOutcome()
            let change = try ship.seer.acceptedWork("change", for: original)
            XCTAssertTrue(ui.row("seer-change-" + change).label.contains("Consolidate duplicate cards."))
            XCTAssertFalse(ui.element("seer-change-detail").exists)
            let operation = try XCTUnwrap(original.fields["operation-id"])
            let epoch = try XCTUnwrap(original.fields["idempotency-epoch"])
            XCTAssertEqual(ship.seer.lookupOperations, [operation, operation])
            XCTAssertEqual(ship.seer.lookupEpochs, [epoch, epoch])
            XCTAssertEqual(ship.seer.formPosts, [original])
        }
    }

    @objc func testInboxChecksLatePlanBoundReceiptWithoutResubmitting() throws {
        try inboxSession { ui, ship in
            ui.tap("seer-capture-capture-1")
            let lookup = "/apps/seer/operation-result"
            ship.setPage(lookup, .held)
            defer { ship.setPage(lookup, nil) }
            ship.seer.overrideLookupPlan(FakeSeerInbox.changeDigest)
            ui.tap("seer-approve-proposal-1")
            waitFor(ship.isHolding(lookup), "Original lookup did not arrive")
            let original = try XCTUnwrap(ship.seer.formPosts.first)
            XCTAssertEqual(original.fields["digest"], FakeSeerInbox.proposalDigest)
            ship.setPage(lookup, nil)
            let check = ui.element("seer-check-mutation")
            XCTAssertTrue(check.waitForExistence(timeout: 10), "A receipt for another plan cannot confirm this approval")
            XCTAssertFalse(ui.element("seer-resolved-proposal-1").exists)
            ship.seer.overrideLookupPlan(nil)
            check.tap()
            ui.dismissOutcome()
            assertFace(ui.element("seer-resolved-proposal-1"), label: "Added “Call a gate”")
            let operation = try XCTUnwrap(original.fields["operation-id"])
            XCTAssertEqual(ship.seer.lookupOperations, [operation, operation])
            let epoch = try XCTUnwrap(original.fields["idempotency-epoch"])
            XCTAssertEqual(ship.seer.lookupEpochs, [epoch, epoch])
            XCTAssertEqual(ship.seer.formPosts, [original])
            ui.back()
            XCTAssertTrue(ui.row("seer-capture-capture-1").label.contains("1 approved"))
        }
    }

    @objc func testInboxMissingReceiptDoesNotCreateOrDismissChangeDraft() throws {
        try inboxSession(seed: false) { ui, ship in
            ui.tap("seer-request-change")
            let prompt = ui.row("seer-change-prompt")
            prompt.tap(); prompt.typeText("Consolidate duplicate cards.")
            ship.seer.returnFormWithoutReceipt()
            ui.confirm()
            let refused = ui.element("seer-form-problem")
            XCTAssertTrue(refused.waitForExistence(timeout: 10), "HTTP 200 with no receipt must preserve the draft")
            XCTAssertTrue(refused.label.contains("Draft not created"), refused.label)
            XCTAssertEqual(prompt.value as? String, "Consolidate duplicate cards.")
            ui.app.buttons["Cancel"].tap()
            ui.element("seer-discard-draft").tap()
            XCTAssertTrue(ui.element("seer-inbox-empty").waitForExistence(timeout: 10))
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["request-change"])
        }
    }

    @objc func testInboxRefusesIncompleteMissingAndStalePreviews() throws {
        try inboxSession { ui, ship in
            ship.seer.assistant { $0.inbox.incomplete = true }
            ui.tap("seer-capture-capture-1")
            _ = ui.row("seer-preview-problem-proposal-1")
            XCTAssertFalse(ui.element("seer-approve-proposal-1").exists && ui.element("seer-approve-proposal-1").isEnabled)
            ui.back()
            ship.seer.assistant { $0.inbox.incomplete = false; $0.inbox.changes["change-1"]?["plan_digest"] = "0x123" }
            ui.tap("seer-change-change-1")
            _ = ui.row("seer-preview-problem-change-1")
            XCTAssertFalse(ui.element("seer-apply-change").exists && ui.element("seer-apply-change").isEnabled)
            ui.back()
            let path = "/~/scry/seer/preview-proposal/capture-1/proposal-1/262.144.json"
            ship.setPage(path, .missing)
            ui.tap("seer-capture-capture-1")
            _ = ui.row("seer-preview-problem-proposal-1")
            XCTAssertFalse(ui.element("seer-approve-proposal-1").exists && ui.element("seer-approve-proposal-1").isEnabled)
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
        }
    }

    @objc func testInboxApprovalNeverRebindsWhenPlanChangesAfterPreview() throws {
        try inboxSession { ui, ship in
            ui.tap("seer-capture-capture-1")
            let approve = ui.row("seer-approve-proposal-1")
            ship.seer.assistant { $0.inbox.proposalDigestAtNextApproval = "0xbeef" }
            approve.tap()
            ui.dismissOutcome()
            let post = try XCTUnwrap(ship.seer.formPosts.first)
            XCTAssertEqual(post.fields["digest"], FakeSeerInbox.proposalDigest)
            XCTAssertEqual(ship.seer.receipt(for: post)["reason"] as? String, "plan-digest-mismatch")
            XCTAssertFalse(ui.element("seer-resolved-proposal-1").exists)
            ui.back()
            XCTAssertTrue(ui.row("seer-capture-capture-1").label.contains("1 draft to approve"))
            XCTAssertEqual(ship.seer.formPosts, [post])
        }
    }

    @objc func testInboxDeskProposalHasNoLibraryApplyAction() throws {
        try inboxSession(target: "desk") { ui, ship in
            ui.tap("seer-change-change-1")
            _ = ui.row("seer-reject-change")
            XCTAssertFalse(ui.element("seer-apply-change").exists)
            ui.tap("seer-reject-change")
            ui.confirm()
            ui.dismissOutcome()
            assertFace(ui.element("seer-resolved-change-1"), label: "No proposed changes were applied.")
            ui.back()
            XCTAssertTrue(ui.row("seer-change-change-1").label.contains("Closed"))
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["reject-change"])
            XCTAssertEqual(ship.requestCount("/~/scry/seer/preview-change/change-1/262.144.json"), 0)
        }
    }
}
