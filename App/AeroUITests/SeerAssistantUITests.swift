import XCTest

@MainActor
struct SeerAssistantControls {
    let app: XCUIApplication

    func element(_ id: String) -> XCUIElement { app.element(id) }

    @discardableResult
    func show(_ target: XCUIElement, towardTop: Bool = false, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        if !target.exists { _ = target.waitForExistence(timeout: 2) }
        if !target.isHittable {
            let downFirst = target.exists ? target.frame.midY < app.frame.midY : towardTop
            for down in [downFirst, !downFirst] {
                for _ in 0..<6 {
                    if target.isHittable { break }
                    let bottom = dragBottom
                    let top = min(0.30, bottom - 0.1)
                    let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: down ? top : bottom))
                    let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: down ? bottom : top))
                    start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .default, thenHoldForDuration: 0)
                }
                if target.isHittable { break }
            }
        }
        XCTAssertTrue(target.isHittable, "Could not reach \(target)", file: file, line: line)
        return target
    }

    var composerTop: CGFloat? {
        let message = element("seer-assistant-message")
        guard message.exists && message.isHittable else { return nil }
        let edit = element("seer-assistant-mode-edit")
        return edit.exists ? min(edit.frame.minY, message.frame.minY) : message.frame.minY
    }

    private var dragBottom: CGFloat {
        let keyboard = app.keyboards.firstMatch
        let bottom = composerTop ?? (keyboard.exists ? keyboard.frame.minY : app.frame.maxY)
        return min(0.76, (bottom - app.frame.minY - 20) / app.frame.height)
    }

    func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let top = id.hasPrefix("seer-assistant-model-") || id == "seer-assistant-message"
        let target = show(element(id), towardTop: top, file: file, line: line)
        let bar = app.navigationBars["Card assistant"]
        if id != "seer-assistant-done", bar.exists, target.frame.midY <= bar.frame.maxY {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.40))
            start.press(forDuration: 0.08, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: 0.67)),
                        withVelocity: .slow, thenHoldForDuration: 0)
        }
        let pinned = id == "seer-assistant-message" || id == "seer-assistant-send" || id.hasPrefix("seer-assistant-mode-")
        if !pinned, let panelTop = composerTop, target.frame.midY >= panelTop {
            let bottom = dragBottom
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: bottom))
            start.press(forDuration: 0.08, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: min(0.30, bottom - 0.1))),
                        withVelocity: .slow, thenHoldForDuration: 0)
            XCTAssertTrue(target.isHittable && target.frame.midY < (composerTop ?? app.frame.maxY),
                          "The row is covered by the composer", file: file, line: line)
        }
        let enabled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in target.isEnabled }, object: nil)
        if !target.isEnabled { XCTAssertEqual(XCTWaiter.wait(for: [enabled], timeout: 10), .completed, id, file: file, line: line) }
        if target.elementType == .switch {
            target.coordinate(withNormalizedOffset: CGVector(dx: 0.90, dy: 0.5)).tap()
        } else { target.tap() }
    }

    func type(_ text: String, into id: String) {
        tap(id)
        element(id).typeText(text)
    }

    func openCard(_ id: String) {
        tap("seer-card-" + id)
        tap("seer-card-assistant-" + id)
        XCTAssertTrue(element("seer-assistant-done").waitForExistence(timeout: 10))
    }

}

extension SeerUITests {
    @objc func testAssistantSendsTheAstraProfileWithoutChangingThePicker() throws {
        try withShip(reviewCount: 8, stacksJSON: FakeSeerShip.library) { app, ship in
            let ui = SeerAssistantControls(app: app)
            ship.seer.assistant { ai in
                ai.install("oauth", for: "codex")
                var astra = FakeSeerAI.model("codex-gpt-6-3-astra", label: "GPT-6.3-Astra")
                astra["model"] = "gpt-6.3-astra"
                astra["selector"] = "openai-codex/gpt-6.3-astra"
                ai.models = [FakeSeerAI.studyMini, astra]
            }
            openSeer(app, due: 8)
            ui.tap("seer-stack-hoon-runes")
            ui.openCard("bartis")
            let astra = ui.show(ui.element("seer-assistant-model-codex-gpt-6-3-astra"))
            XCTAssertTrue(astra.isSelected)
            XCTAssertFalse(ui.element("seer-assistant-model-study-mini").isSelected)
            ui.type("Explain the sample.", into: "seer-assistant-message")
            ui.tap("seer-assistant-send")
            waitFor(ship.seer.formPosts.count == 1, "The question did not reach the ship")
            let post = try XCTUnwrap(ship.seer.formPosts.first)
            XCTAssertEqual(post.route, "ask-card")
            XCTAssertEqual(post.fields["model"], "codex-gpt-6-3-astra")
            _ = try ship.seer.acceptedWork("question", for: post)
        }
    }

    @objc func testAssistantCardNotePermissionSelectionAndAnswerFromStackAndReview() throws {
        try withShip(reviewCount: 8, stacksJSON: FakeSeerShip.library) { app, ship in
            let ui = SeerAssistantControls(app: app)
            ship.seer.assistant {
                $0.models = [FakeSeerAI.studyMini, FakeSeerAI.model("study-model", label: "Study model", provider: "claude")]
                $0.notes = [.init(id: "background", label: "Rune outline", scope: .stack(owner: "~zod", stack: "hoon-runes", card: "bartis"),
                                  snapshot: "0xabc", text: "The stack covers Hoon runes.", allowed: ["codex", "claude"])]
            }
            openSeer(app, due: 8)
            ui.tap("seer-stack-hoon-runes")
            ui.openCard("bartis")
            XCTAssertFalse(ui.element("seer-add-source").exists)
            ui.tap("seer-assistant-sources")
            ui.tap("seer-add-source")
            XCTAssertTrue(app.navigationBars["Add source"].waitForExistence(timeout: 5), "Add source must open above this card")
            XCTAssertEqual(ui.element("seer-form-confirm").label, "Save note")
            ui.type("Gate notes", into: "seer-source-label")
            let quote = "A gate takes a sample."
            ui.type(quote, into: "seer-source-note")
            ui.tap("seer-form-confirm")
            waitFor(ship.seer.formPosts.count == 1, "The ship did not receive the note")
            let added = try XCTUnwrap(ship.seer.formPosts.first)
            XCTAssertEqual(added.route, "add-context-source")
            XCTAssertEqual(added.fields["kind"], "note")
            XCTAssertEqual(added.fields["card"], "bartis")
            let id = try ship.seer.acceptedWork("context", for: added)
            let choice = ui.element("seer-assistant-source-" + id)
            ui.show(choice)
            XCTAssertFalse(choice.isEnabled, "A new note must be private until sharing is saved")
            XCTAssertTrue(choice.label.contains("Not shared with"))
            let oldSnapshot = "/~/scry/seer/evidence-snapshot/0xabc/0/32.768/65.536.json"
            ship.setPage(oldSnapshot, .held)
            defer { ship.setPage(oldSnapshot, nil) }
            ui.tap("seer-source-background")
            waitFor(ship.isHolding(oldSnapshot), "The first saved copy was not requested")
            ui.tap("seer-source-done")
            ui.tap("seer-source-" + id)
            XCTAssertTrue(ui.element("seer-source-done").waitForExistence(timeout: 5))
            let saved = ui.element("seer-source-saved-text")
            assertFace(saved, label: quote)
            ship.setPage(oldSnapshot, nil)
            XCTAssertEqual(ui.show(ui.element("seer-source-allow-claude")).value as? String, "0")
            ui.tap("seer-source-allow-codex")
            ui.tap("seer-save-sharing")
            waitFor(ship.seer.formPosts.count == 2, "Missing permission change")
            let shared = try XCTUnwrap(ship.seer.formPosts.last)
            XCTAssertEqual(shared.route, "set-context-egress")
            XCTAssertEqual(shared.fields["context-id"], id)
            XCTAssertEqual(shared.fields["codex"], "1")
            XCTAssertNil(shared.fields["claude"])
            XCTAssertEqual(saved.label, quote, "The departed source replaced this note's saved text")
            ui.tap("seer-source-done")
            XCTAssertTrue(ui.element("seer-notice").waitForAbsence(timeout: 5))
            ui.tap("seer-assistant-model-study-model")
            let consent = ui.element("seer-assistant-consent")
            assertFace(consent, label: "Sends this card, your message and 1 source excerpt to Claude Code. Charges may apply.")
            ui.show(choice)
            XCTAssertFalse(choice.isEnabled)
            XCTAssertEqual(choice.value as? String, "0")
            ui.tap("seer-assistant-model-study-mini")
            assertFace(consent, label: "Sends this card, your message and 2 source excerpts to Codex. Charges may apply.")
            ui.show(choice)
            XCTAssertTrue(choice.isEnabled)
            XCTAssertEqual(choice.value as? String, "1")
            ui.tap("seer-assistant-source-background")
            ui.type("How does a gate receive input?", into: "seer-assistant-message")
            assertFace(consent, label: "Sends this card, your message and 1 source excerpt to Codex. Charges may apply.")
            assertSettled(consent)
            let send = ui.element("seer-assistant-send")
            XCTAssertLessThanOrEqual(consent.frame.maxY, send.frame.minY)
            if app.keyboards.firstMatch.exists { XCTAssertLessThanOrEqual(send.frame.maxY, app.keyboards.firstMatch.frame.minY) }
            ui.tap("seer-assistant-send")
            waitFor(ship.seer.formPosts.count == 3, "Missing question")
            let ask = try XCTUnwrap(ship.seer.formPosts.last)
            XCTAssertEqual(ask.route, "ask-card")
            XCTAssertEqual(ask.fields["owner"], "~zod")
            XCTAssertEqual(ask.fields["stack"], "hoon-runes")
            XCTAssertEqual(ask.fields["item"], "bartis")
            XCTAssertEqual(ask.fields["return"], "stack")
            XCTAssertEqual(ask.fields["mode"], "ask")
            XCTAssertEqual(ask.fields["model"], "study-mini")
            XCTAssertEqual(ask.fields["max-bytes"], "32768")
            XCTAssertEqual(ask.fields["excerpt-bytes"], "8192")
            XCTAssertEqual(ask.fields.filter { $0.key.hasPrefix("context-") }, ["context-" + id: "1"])
            let question = try ship.seer.acceptedWork("question", for: ask)
            let waiting = ui.element("seer-question-waiting-" + question)
            assertSettled(waiting)
            XCTAssertFalse(app.keyboards.firstMatch.exists)
            XCTAssertFalse(ui.element("seer-notice").exists)
            ui.show(ui.element("seer-question-cancel-" + question))
            let answer = ui.element("seer-question-answer")
            XCTAssertFalse(answer.exists, "An accepted request is not a provider answer")
            XCTAssertTrue(ship.seer.finishQuestion(question).published)
            assertFace(answer, label: FakeSeerAI.answer)
            assertFace(ui.element("seer-question-model-" + question), label: "Study mini")
            XCTAssertFalse(waiting.exists)
            XCTAssertFalse(ui.element("seer-notice").exists)
            ui.tap("seer-packet-disclosure")
            var packetRef: String?
            ship.seer.assistant { packetRef = $0.questions.first(where: { $0.id == question })?.packet }
            let packetPath = "/~/scry/seer/context-packet/\(try XCTUnwrap(packetRef))/262.144.json"
            waitFor(ship.requestCount(packetPath) > 0, "Opening Prepared sources must request this question's packet")
            let included = ui.show(ui.element("seer-packet-entry-" + id))
            XCTAssertEqual(included.label, "Gate notes")
            XCTAssertEqual(included.value as? String, "Included · \(quote.utf8.count) bytes")
            ui.show(app.staticTexts[quote].firstMatch)
            ui.tap("seer-assistant-done")
            assertSettled(ui.element("seer-card-bartis"))
            XCTAssertFalse(ui.element("seer-notice").exists)
            backInSeer(app)
            ui.tap("seer-start-review")
            ui.tap("seer-review-assistant")
            assertFace(ui.show(answer), label: FakeSeerAI.answer)
            ui.tap("seer-learning-disclosure")
            ui.show(app.staticTexts["Earlier response unavailable for this assistant or its sources."].firstMatch)
            ui.show(app.staticTexts[quote].firstMatch)
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["add-context-source", "set-context-egress", "ask-card"])
        }
    }

    @objc func testAssistantConsentAndFailedQuestionStayWithTheChosenCard() throws {
        try withShip(reviewCount: 8, stacksJSON: FakeSeerShip.library) { app, ship in
            let ui = SeerAssistantControls(app: app)
            ship.seer.assistant {
                $0.models = [FakeSeerAI.studyMini]
                $0.notes = [.init(id: "outline", label: "Outline", scope: .stack(owner: "~zod", stack: "hoon-runes", card: nil),
                                  snapshot: "0xabc", text: "Overview of gates.", allowed: ["codex"])]
            }
            openSeer(app, due: 8)
            ui.tap("seer-stack-hoon-runes")
            ui.openCard("bartis")
            let consent = ui.element("seer-assistant-consent")
            assertFace(consent, label: "Sends this card, your message and 1 source excerpt to Codex. Charges may apply.")
            XCTAssertFalse(ui.element("seer-assistant-model-study-mini").exists)
            XCTAssertEqual(ui.element("seer-assistant-only-model").value as? String, "Study mini")
            let sources = ui.element("seer-assistant-sources")
            assertFace(sources, label: "Sources (1)")
            XCTAssertFalse(ui.element("seer-assistant-source-outline").exists)
            XCTAssertFalse(ui.element("seer-assistant-max-bytes").exists)
            ui.tap("seer-assistant-sources")
            XCTAssertTrue(ui.show(ui.element("seer-assistant-max-bytes")).isEnabled)
            XCTAssertTrue(ui.show(ui.element("seer-assistant-excerpt-bytes")).isEnabled)
            ui.tap("seer-assistant-source-outline")
            ui.type("Explain the sample.", into: "seer-assistant-message")
            assertFace(consent, label: "Sends this card and your message to Codex. Charges may apply.")
            assertSettled(consent)
            ui.tap("seer-assistant-source-outline")
            assertFace(consent, label: "Sends this card, your message and 1 source excerpt to Codex. Charges may apply.")
            ui.tap("seer-assistant-send")
            waitFor(ship.seer.formPosts.count == 1, "The question did not reach the ship")
            let post = try XCTUnwrap(ship.seer.formPosts.first)
            XCTAssertEqual(post.fields["context-outline"], "1")
            let question = try ship.seer.acceptedWork("question", for: post)
            let waiting = ui.element("seer-question-waiting-" + question)
            assertSettled(waiting)
            ship.seer.assistant { $0.notes[0].allowed = [] }
            XCTAssertFalse(ship.seer.finishQuestion(question).published)
            let problem = ui.element("seer-question-problem-" + question)
            assertSettled(problem)
            XCTAssertTrue(problem.label.contains("sharing permissions"))
            XCTAssertFalse(waiting.exists)
            XCTAssertFalse(ui.element("seer-notice").exists)
            ui.show(ui.element("seer-question-retry-" + question))
            ui.show(ui.element("seer-question-dismiss-" + question))
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["ask-card"])
        }
    }

    @objc func testAssistantEditUnknownReceiptChecksOnceAfterDepartureAndChangesOwnedCard() throws {
        try withShip(reviewCount: 8, stacksJSON: FakeSeerShip.library) { app, ship in
            let ui = SeerAssistantControls(app: app)
            ship.seer.assistant { $0.models = [FakeSeerAI.studyMini] }
            openSeer(app, due: 8)
            ui.tap("seer-stack-hoon-runes")
            ui.openCard("bartis")
            assertFace(ui.element("seer-assistant-mode-ask"), label: "Ask")
            assertFace(ui.element("seer-assistant-mode-edit"), label: "Edit")
            ui.tap("seer-assistant-mode-edit")
            XCTAssertTrue(ui.element("seer-assistant-mode-edit").isSelected)
            ui.type("Clarify the sample on both sides.", into: "seer-assistant-message")
            ship.seer.mismatchReceipt(true)
            ui.tap("seer-assistant-send")
            let check = ui.element("seer-check-mutation")
            XCTAssertTrue(check.waitForExistence(timeout: 10))
            XCTAssertFalse(ui.element("seer-assistant-send").isEnabled)
            let post = try XCTUnwrap(ship.seer.formPosts.first)
            XCTAssertEqual(post.fields["mode"], "edit")
            let question = try ship.seer.acceptedWork("question", for: post)
            ui.tap("seer-assistant-done")
            ui.tap("seer-discard-assistant")
            let original = ui.show(ui.element("seer-card-bartis"))
            XCTAssertTrue(original.label.contains("Gate"))
            XCTAssertFalse(original.label.contains(FakeSeerAI.CardText.edited.title), "Accepting the form must not edit the card")
            ui.openCard("colhep")
            let draft = "Keep this other card's question."
            ui.type(draft, into: "seer-assistant-message")
            ship.seer.mismatchReceipt(false)
            ui.tap("seer-check-mutation")
            waitFor(!check.exists && ui.element("seer-assistant-send").isEnabled, "Checking did not release the pending edit")
            XCTAssertEqual(Set(ship.seer.lookupOperations), [try XCTUnwrap(post.fields["operation-id"])])
            let result = ship.seer.finishQuestion(question)
            XCTAssertTrue(result.published)
            ship.emitPrimary(try XCTUnwrap(result.stackFact))
            XCTAssertEqual(ui.element("seer-assistant-message").value as? String, draft)
            XCTAssertFalse(ui.element("seer-question-answer").exists, "Another card's answer appeared on this visit")
            ui.tap("seer-assistant-done")
            ui.tap("seer-discard-assistant")
            ui.show(original)
            waitFor(original.label.contains(FakeSeerAI.CardText.edited.title), "The primary fact did not update the real stack row")
            backInSeer(app)
            ui.tap("seer-start-review")
            assertFace(ui.element("seer-card-front"), label: FakeSeerAI.CardText.edited.front)
            app.buttons["Show answer"].tap()
            assertFace(ui.element("seer-card-back"), label: FakeSeerAI.CardText.edited.back)
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["ask-card"])
        }
    }

    @objc func testAssistantFollowedReviewAllowsQuestionsButNotDirectEdit() throws {
        try withShip(reviewCount: 1, stacksJSON: FakeSeerShip.sameNamedStacks) { app, ship in
            let ui = SeerAssistantControls(app: app)
            ship.seer.assistant { $0.models = [FakeSeerAI.studyMini] }
            openSeer(app, due: 1)
            ui.tap("seer-start-review")
            ui.tap("seer-review-assistant")
            XCTAssertTrue(ui.show(ui.element("seer-assistant-mode-ask")).exists)
            XCTAssertFalse(ui.element("seer-assistant-mode-edit").exists)
            ui.type("Explain this card.", into: "seer-assistant-message")
            let lookup = "/apps/seer/operation-result"
            ship.setPage(lookup, .held)
            defer { ship.setPage(lookup, nil) }
            ui.tap("seer-assistant-send")
            waitFor(ship.isHolding(lookup), "Followed card never reached receipt lookup")
            let ask = try XCTUnwrap(ship.seer.formPosts.first)
            XCTAssertEqual(ask.fields["return"], "stack", "Rendering Review here stamps a card behind the sheet.")
            XCTAssertEqual(ask.fields["mode"], "ask")
            XCTAssertEqual(ask.fields["owner"], "~nec")
            XCTAssertEqual(ask.fields["stack"], "shared")
            XCTAssertEqual(ask.fields["item"], "remote")
            ui.tap("seer-assistant-done")
            ui.tap("seer-discard-assistant")
            ui.tap("seer-review-assistant")
            ui.type("Explain this card.", into: "seer-assistant-message")
            ship.setPage(lookup, nil)
            let send = ui.show(ui.element("seer-assistant-send"))
            waitFor(send.isEnabled, "The late receipt cleared the new draft or left it locked")
            XCTAssertEqual(ui.element("seer-assistant-message").value as? String, "Explain this card.")
            let question = try ship.seer.acceptedWork("question", for: ask)
            XCTAssertTrue(ship.seer.finishQuestion(question).published)
            ui.show(ui.element("seer-question-answer"))
            assertFace(ui.element("seer-question-answer"), label: FakeSeerAI.answer)
            ui.tap("seer-assistant-done")
            ui.tap("seer-discard-assistant")
            assertFace(ui.element("seer-card-front"), label: "Remote prompt")
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["ask-card"])
        }
    }
}

extension FakeSeerAI {
    static var studyMini: [String: String] { model("study-mini", role: "smol", label: "Study mini") }
}

extension FakeSeerAgent {
    func acceptedWork(_ kind: String, for post: Post, file: StaticString = #filePath, line: UInt = #line) throws -> String {
        let result = receipt(for: post)
        XCTAssertEqual(result["operation_id"] as? String, post.fields["operation-id"], file: file, line: line)
        XCTAssertEqual(result["action"] as? String, post.route, file: file, line: line)
        XCTAssertEqual(result["status"] as? String, "ok", file: file, line: line)
        XCTAssertEqual(result["effect"] as? String, "none", file: file, line: line)
        let work = try XCTUnwrap(result["work_ref"] as? [String: String], file: file, line: line)
        XCTAssertEqual(work["kind"], kind, file: file, line: line)
        return try XCTUnwrap(work["id"], file: file, line: line)
    }
}
