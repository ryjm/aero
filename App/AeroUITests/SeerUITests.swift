import Vision
import XCTest

@MainActor
final class SeerUITests: XCTestCase {
    func testHeldSpaceRevealsOnceAndCannotGradeTheNextCard() throws {
        try withShip { app, ship in
            openSeer(app, due: 3)
            element("seer-start-review", in: app).tap()
            let front = element("seer-card-front", in: app)
            assertFace(front, label: "First front")
            try holdSpace(for: 1.6)
            assertFace(element("seer-card-back", in: app), label: "First back")
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
            XCTAssertTrue(ship.seer.revlog.isEmpty)

            try holdSpace(for: 1.6)
            assertFace(front, label: "Second front")
            XCTAssertEqual(ship.seer.formPosts.map { $0.fields["item"] }, ["first"])
            XCTAssertEqual(ship.seer.revlog.map(\.answer), ["good"])
            returnToApps(app)
        }
    }

    func testDoubleTapOnShowAnswerDoesNotSelectAGrade() throws {
        try withShip { app, ship in
            openSeer(app, due: 3)
            element("seer-start-review", in: app).tap()
            assertFace(element("seer-card-front", in: app), label: "First front")
            app.buttons["Show answer"].coordinate(withNormalizedOffset: CGVector(dx: 0.625, dy: 0.5)).doubleTap()
            assertFace(element("seer-card-back", in: app), label: "First back")
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
            XCTAssertTrue(ship.seer.revlog.isEmpty)
            let hard = element("seer-grade-hard", in: app)
            waitFor(hard.isEnabled, "Hard never became ready")
            hard.tap()
            assertFace(element("seer-card-front", in: app), label: "Second front")
            XCTAssertEqual(ship.seer.revlog.map(\.answer), ["hard"])
            returnToApps(app)
        }
    }

    func testSlidingOffCancelsAndSlidingAcrossGradesOnlyTheReleaseChoice() throws {
        try withShip { app, ship in
            openSeer(app, due: 3)
            element("seer-start-review", in: app).tap()
            let front = element("seer-card-front", in: app)
            assertFace(front, label: "First front")
            element("seer-show-answer", in: app).tap()
            let back = element("seer-card-back", in: app)
            assertFace(back, label: "First back")
            let again = element("seer-grade-again", in: app)
            let good = element("seer-grade-good", in: app)
            waitFor(again.isEnabled && good.isEnabled, "The grade row did not enable")
            let center = CGVector(dx: 0.5, dy: 0.5)
            let start = again.coordinate(withNormalizedOffset: center)
            let end = good.coordinate(withNormalizedOffset: center)
            start.press(forDuration: 0.1, thenDragTo: end.withOffset(CGVector(dx: 0, dy: -90)),
                        withVelocity: .slow, thenHoldForDuration: 0)
            assertFace(back, label: "First back")
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
            XCTAssertTrue(ship.seer.revlog.isEmpty)
            let lookup = "/apps/seer/operation-result"
            ship.setPage(lookup, .held)
            defer { ship.setPage(lookup, nil) }
            start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.2)
            waitFor(ship.isHolding(lookup), "Releasing on Good did not submit the answer")
            assertFace(back, label: "First back")
            XCTAssertTrue(good.isSelected)
            XCTAssertEqual(element("seer-tally", in: app).label, "3 to go")
            assertPending(app)
            XCTAssertTrue(element("seer-review-saving", in: app).waitForExistence(timeout: 5))
            XCTAssertFalse(element("seer-review-assistant", in: app).exists)
            app.typeKey("4", modifierFlags: [])
            ship.setPage(lookup, nil)
            assertFace(front, label: "Second front")
            XCTAssertEqual(ship.seer.revlog.map(\.answer), ["good"])
            XCTAssertEqual(ship.seer.formPosts.count, 1)
            XCTAssertEqual(element("seer-tally", in: app).label, "1 down · 2 to go")
            returnToApps(app)
        }
    }

    func testReviewHidesTheAnswerTitleUntilReveal() throws {
        let moon = FakeSeerCard(id: "moon", title: "Full moon", front: "Which phase is opposite the Sun?", back: "Full moon")
        let library = FakeSeerShip.libraryJSON(
            own: [FakeSeerDeck(owner: "~zod", name: "sky", title: "Astronomy", cards: [moon])],
            queue: [("~zod", "sky", "moon")]
        )
        try withShip(reviewCount: 1, stacksJSON: library) { app, ship in
            openSeer(app, due: 1)
            element("seer-start-review", in: app).tap()
            let front = element("seer-card-front", in: app)
            assertFace(front, label: "Which phase is opposite the Sun?")
            XCTAssertEqual(front.value as? String, "Question, Astronomy, card 1 of 1")
            let leak = NSPredicate(format: "label CONTAINS[c] %@ OR value CONTAINS[c] %@", "Full moon", "Full moon")
            XCTAssertFalse(app.descendants(matching: .any).matching(leak).firstMatch.exists)
            XCTAssertFalse(try screenContains("Full moon"))
            let grades = ["again", "hard", "good", "easy"].map { element("seer-grade-\($0)", in: app) }
            for grade in grades { XCTAssertFalse(grade.exists) }
            let origin = app.element("seer-card-origin")
            let promptFrame = try XCTUnwrap(front.settledFrame())
            XCTAssertLessThan(origin.frame.maxY, promptFrame.minY)
            let show = app.element("seer-show-answer")
            let showFrame = try XCTUnwrap(show.settledFrame())
            show.tap()
            let back = element("seer-card-back", in: app)
            assertFace(back, label: "Full moon")
            let question = element("seer-card-question", in: app)
            XCTAssertEqual(question.label, "Which phase is opposite the Sun?")
            let revealedFrame = try XCTUnwrap(question.settledFrame())
            XCTAssertEqual(revealedFrame.minX, promptFrame.minX, accuracy: 1)
            XCTAssertEqual(revealedFrame.minY, promptFrame.minY, accuracy: 1)
            XCTAssertEqual(revealedFrame.height, promptFrame.height, accuracy: 1)
            XCTAssertLessThan(revealedFrame.maxY, back.frame.minY)
            XCTAssertFalse(element("seer-card-title", in: app).exists)
            XCTAssertTrue(try screenContains("Full moon"))
            let labels = ["Again, 5 seconds", "Hard, 15 minutes", "Good, 15 minutes", "Easy, 1 day"]
            for (grade, label) in zip(grades, labels) {
                waitFor(grade.isEnabled && grade.label == label, "Expected a grade labelled \(label)")
                XCTAssertEqual(grade.frame.minY, showFrame.minY, accuracy: 1)
                XCTAssertEqual(grade.frame.height, showFrame.height, accuracy: 1)
                XCTAssertEqual(grade.frame.height, 56, accuracy: 1)
            }
            element("seer-grade-good", in: app).tap()
            XCTAssertTrue(app.staticTexts["1 card reviewed."].waitForExistence(timeout: 10))
            XCTAssertFalse(app.staticTexts["Missed cards return here in moments."].exists)
            XCTAssertEqual(ship.seer.revlog.map(\.answer), ["good"])
            returnToApps(app)
        }
    }

    func testScrollingCodeDoesNotGradeTheCard() throws {
        let code = "|=  a=@ud  " + Array(repeating: "(add a 1)", count: 8).joined(separator: "  ")
        let item = FakeSeerCard(id: "gate", title: "Gate", front: "Which gate?", back: "```hoon\n\(code)\n```")
        let library = FakeSeerShip.libraryJSON(
            own: [FakeSeerDeck(owner: "~zod", name: "runes", title: "Runes", cards: [item])],
            queue: [("~zod", "runes", "gate")]
        )
        try withShip(reviewCount: 1, stacksJSON: library) { app, ship in
            openSeer(app, due: 1)
            app.element("seer-start-review").tap()
            let show = app.element("seer-show-answer")
            assertSettled(show)
            show.tap()
            let back = app.element("seer-card-back")
            assertFace(back, label: code)
            let good = app.element("seer-grade-good")
            waitFor(good.exists && good.isEnabled, "The code answer never became gradable")
            assertSettled(back)
            let start = back.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.5))
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: -120, dy: 0)),
                        withVelocity: .slow, thenHoldForDuration: 0)
            assertSettled(back)
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
            XCTAssertTrue(good.isEnabled)
            good.tap()
            XCTAssertTrue(app.element("seer-review-empty").waitForExistence(timeout: 10))
            XCTAssertEqual(ship.seer.revlog.map(\.answer), ["good"])
        }
    }

    func testReviewGradesThroughTheBrowserFormAndFollowsTheShipsQueue() throws {
        try withShip(reviewCount: 8, stacksJSON: FakeSeerShip.library) { app, ship in
            openSeer(app, due: 8)
            let libraryReads = ship.stacksRequestCount
            let review = element("seer-start-review", in: app)
            XCTAssertTrue(review.waitForExistence(timeout: 10))
            review.tap()
            let front = element("seer-card-front", in: app)
            assertFace(front, label: "What does |= produce?")
            XCTAssertEqual(front.value as? String, "Question, Hoon runes, card 1 of 8")
            let firstKey = "~zod|hoon-runes|bartis"
            waitFor(ship.seer.shownAt(firstKey) != nil, "The ship never stamped the first card")
            let shown = try XCTUnwrap(ship.seer.shownAt(firstKey))
            for key in ["1", "2", "3", "4"] { app.typeKey(key, modifierFlags: []) }
            assertFace(front, label: "What does |= produce?")
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
            let initialProgress = app.progressIndicators["seer-tally"]
            XCTAssertEqual(initialProgress.label, "8 to go")
            XCTAssertEqual(initialProgress.value as? String, "0%")
            app.buttons["Show answer"].tap()
            let back = element("seer-card-back", in: app)
            assertFace(back, label: "A gate: a core with one arm, $, and a sample.\n\n|=  a=@ud  (add a 1) is a function that adds one.")
            back.tap()
            assertFace(front, label: "What does |= produce?")
            XCTAssertFalse(element("seer-grade-good", in: app).exists)
            app.typeKey(" ", modifierFlags: [])
            XCTAssertTrue(back.waitForExistence(timeout: 5))
            let good = element("seer-grade-good", in: app)
            waitFor(good.isEnabled, "Good never enabled")
            app.typeKey(" ", modifierFlags: [])
            assertFace(front, label: "What is Nock?")
            let tally = element("seer-tally", in: app)
            waitFor(tally.label == "1 down · 7 to go", "The tally did not count the grade")
            let posts = ship.seer.formPosts
            XCTAssertEqual(posts.count, 1)
            XCTAssertEqual(posts.first?.route, "answer")
            XCTAssertEqual(posts.first?.fields["owner"], "~zod")
            XCTAssertEqual(posts.first?.fields["stack"], "hoon-runes")
            XCTAssertEqual(posts.first?.fields["item"], "bartis")
            XCTAssertEqual(posts.first?.fields["answer"], "good")
            XCTAssertEqual(posts.first?.fields["idempotency-epoch"], ship.seer.epoch)
            XCTAssertTrue(posts.first?.fields["operation-id"]?.hasPrefix("aero-") == true)
            let first = try XCTUnwrap(ship.seer.revlog.first)
            XCTAssertEqual(first.key, firstKey)
            XCTAssertEqual(first.shownAt, shown)
            XCTAssertLessThan(first.shownAt, first.answeredAt)
            app.typeKey(" ", modifierFlags: [])
            let again = element("seer-grade-again", in: app)
            waitFor(again.isEnabled, "Again never enabled on the second card")
            app.typeKey("1", modifierFlags: [])
            assertFace(front, label: "How does ?: branch?")
            XCTAssertEqual(ship.seer.formPosts.last?.fields["answer"], "again")
            XCTAssertEqual(ship.seer.formPosts.last?.fields["item"], "nock")
            var checks = 2
            XCTAssertEqual(ship.stacksRequestCount, libraryReads + checks, "Local grade facts must not download the whole library")
            for (key, grade, item, next) in [
                ("2", "hard", "wutcol", "What does check-ship-alignment.mjs verify?"),
                ("3", "good", "canary", "What is :-?"),
            ] {
                app.typeKey(" ", modifierFlags: [])
                let button = element("seer-grade-\(grade)", in: app)
                waitFor(button.exists && button.isEnabled, "\(grade) never enabled")
                app.typeKey(key, modifierFlags: [])
                assertFace(front, label: next)
                XCTAssertEqual(ship.seer.formPosts.last?.fields["item"], item)
                XCTAssertEqual(ship.seer.formPosts.last?.fields["answer"], grade)
                checks += 1
                XCTAssertEqual(ship.stacksRequestCount, libraryReads + checks, "Local grade facts must not download the whole library")
            }
            app.typeKey(" ", modifierFlags: [])
            let easy = element("seer-grade-easy", in: app)
            waitFor(easy.exists && easy.isEnabled, "easy never enabled")
            app.typeKey("4", modifierFlags: [])
            assertFace(front, label: "How is か read?")
            XCTAssertEqual(ship.seer.formPosts.last?.fields["item"], "colhep")
            XCTAssertEqual(ship.seer.formPosts.last?.fields["answer"], "easy")
            checks += 1
            XCTAssertGreaterThanOrEqual(ship.stacksRequestCount, libraryReads + checks + 1, "The followed head was shown without reading its owner's current copy")
            XCTAssertEqual(ship.seer.revlog.map(\.answer), ["good", "again", "hard", "good", "easy"])
            backInSeer(app)
            let due = element("seer-due", in: app)
            waitFor(due.label == "3 due", "The live count did not follow the answers: \(due.label)")
            openOverflow(app)
            app.buttons["Open on web"].tap()
            XCTAssertTrue(element("ship-web", in: app).waitForExistence(timeout: 10))
            returnToApps(app)
            XCTAssertTrue(ship.channelActions.contains { $0.name == "subscribe" && $0.path == "/seer-primary" })
            XCTAssertTrue(ship.channelActions.contains { $0.name == "unsubscribe" })
        }
    }

    func testUnrelatedStackDeletionKeepsTheRevealedAnswer() throws {
        try withShip { app, ship in
            openSeer(app, due: 3)
            let libraryReads = ship.stacksRequestCount
            element("seer-start-review", in: app).tap()
            assertFace(element("seer-card-front", in: app), label: "First front")
            app.buttons["Show answer"].tap()
            let back = element("seer-card-back", in: app)
            assertFace(back, label: "First back")
            let easy = element("seer-grade-easy", in: app)
            waitFor(easy.isEnabled, "Easy never became ready")

            let queue = "/seer/update-review.json"
            ship.setPage(queue, .held)
            defer { ship.setPage(queue, nil) }
            ship.deleteStack(named: "secondary")
            waitFor(ship.isHolding(queue), "Deletion did not reconcile the ordered queue")
            assertFace(back, label: "First back")
            app.typeKey("4", modifierFlags: [])
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
            ship.setPage(queue, nil)
            let tally = element("seer-tally", in: app)
            waitFor(tally.label == "2 to go", "The removed stack still counts toward the queue")
            assertFace(back, label: "First back")
            waitFor(easy.isEnabled, "Easy is not ready after reconciliation")
            easy.tap()
            assertFace(element("seer-card-front", in: app), label: "Second front")
            XCTAssertEqual(ship.seer.revlog.map(\.key), ["~zod|practice|first"])
            XCTAssertEqual(ship.stacksRequestCount, libraryReads + 1, "Only the grade's own check reads the whole library")
            returnToApps(app)
        }
    }

    func testReceiptLimitOpensSettingsWithoutPostingAgain() throws {
        try withShip { app, ship in
            openSeer(app, due: 3)
            element("seer-start-review", in: app).tap()
            assertFace(element("seer-card-front", in: app), label: "First front")
            app.buttons["Show answer"].tap()
            ship.seer.exhaustNextCommand()
            let good = element("seer-grade-good", in: app)
            waitFor(good.isEnabled, "Good never became ready")
            good.tap()
            let settings = element("seer-open-settings", in: app)
            XCTAssertTrue(settings.waitForExistence(timeout: 10))
            assertNoControls(app)
            XCTAssertFalse(element("seer-resend-original", in: app).exists)
            settings.tap()
            XCTAssertTrue(app.webViews.staticTexts["Seer settings"].waitForExistence(timeout: 10))
            XCTAssertEqual(ship.requestCount("/apps/seer/settings"), 1)
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["answer"])
            XCTAssertTrue(ship.seer.revlog.isEmpty)
            returnToApps(app)
        }
    }

    func testLeavingAnUnconfirmedChangedCardNeverGradesItsReplacement() throws {
        try withShip { app, ship in
            openSeer(app, due: 3)
            element("seer-start-review", in: app).tap()
            assertFace(element("seer-card-front", in: app), label: "First front")
            app.buttons["Show answer"].tap()
            ship.seer.missNextCommandChangingHead()
            let hard = element("seer-grade-hard", in: app)
            waitFor(hard.isEnabled, "Hard never became ready")
            hard.tap()
            let leave = element("seer-leave-unconfirmed", in: app)
            XCTAssertTrue(leave.waitForExistence(timeout: 10))
            assertNoControls(app)
            let original = try XCTUnwrap(ship.seer.formPosts.first)
            element("seer-check-result", in: app).tap()
            XCTAssertTrue(leave.waitForExistence(timeout: 10))
            leave.tap()
            assertFace(element("seer-card-front", in: app), label: "Second front")
            XCTAssertEqual(element("seer-tally", in: app).label, "2 to go")
            XCTAssertEqual(ship.seer.formPosts, [original])
            XCTAssertTrue(ship.seer.revlog.isEmpty)
            returnToApps(app)
        }
    }

    func testRefusedGradeShowsTheShipsReasonAndKeepsTheCard() throws {
        try withShip(stacksJSON: FakeSeerShip.library) { app, ship in
            ship.seer.refuse("answer", status: "unauthorized", reason: "operator-entrypoint-required")
            openSeer(app, due: 3)
            element("seer-start-review", in: app).tap()
            let front = element("seer-card-front", in: app)
            assertFace(front, label: "What does |= produce?")
            app.buttons["Show answer"].tap()
            let hard = element("seer-grade-hard", in: app)
            waitFor(hard.isEnabled, "Hard never enabled")
            let beforeProblem = try XCTUnwrap(hard.settledFrame())
            hard.tap()
            let problem = element("seer-review-problem", in: app)
            XCTAssertTrue(problem.waitForExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts["Grade not saved. This session lacks permission."].exists)
            let back = element("seer-card-back", in: app)
            XCTAssertTrue(back.waitForExistence(timeout: 5), "The refused card left the table")
            let afterProblem = try XCTUnwrap(hard.settledFrame())
            XCTAssertEqual(beforeProblem.minY, afterProblem.minY, accuracy: 1)
            XCTAssertLessThan(problem.frame.maxY, afterProblem.minY)
            XCTAssertEqual(element("seer-tally", in: app).label, "8 to go")
            let refused = try XCTUnwrap(ship.seer.formPosts.first)
            XCTAssertEqual(ship.seer.formPosts, [refused])
            XCTAssertTrue(ship.seer.revlog.isEmpty, "A refused grade reached the revlog")
            ship.seer.allow("answer")
            app.buttons["Dismiss"].tap()
            XCTAssertTrue(problem.waitForAbsence(timeout: 5), "The problem notice was not dismissed")
            assertFace(back, label: "A gate: a core with one arm, $, and a sample.\n\n|=  a=@ud  (add a 1) is a function that adds one.")
            let good = element("seer-grade-good", in: app)
            waitFor(good.isEnabled, "The refused card is no longer gradable")
            good.tap()
            assertFace(front, label: "What is Nock?")
            let tally = element("seer-tally", in: app)
            waitFor(tally.label == "1 down · 7 to go", "The accepted grade was not counted once")
            let posts = ship.seer.formPosts
            XCTAssertEqual(posts.count, 2)
            let accepted = posts[1]
            XCTAssertEqual(accepted.fields["item"], "bartis")
            XCTAssertEqual(accepted.fields["answer"], "good")
            XCTAssertNotEqual(accepted.fields["operation-id"], refused.fields["operation-id"], "The grade after a refusal is a fresh operation")
            XCTAssertEqual(ship.seer.revlog.map(\.key), ["~zod|hoon-runes|bartis"])
            XCTAssertEqual(ship.seer.revlog.map(\.answer), ["good"])
            returnToApps(app)
        }
    }

    func testRefusedGradeThenGoodOnTheSameCardCountsOnce() throws { try refusalThenGood(large: false) }
    func testRefusedGradeThenGoodOnTheSameCardCountsOnceAtLargestText() throws { try refusalThenGood(large: true) }

    private func refusalThenGood(large: Bool) throws {
        let arguments = large ? ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] : []
        try withShip(reviewCount: 1, stacksJSON: FakeSeerShip.single, arguments: arguments) { app, ship in
            ship.seer.refuse("answer", status: "unauthorized", reason: "operator-entrypoint-required")
            openSeer(app, due: 1)
            let start = element("seer-start-review", in: app)
            for _ in 0..<4 where !start.isHittable { app.swipeUp() }
            start.tap()
            assertFace(element("seer-card-front", in: app), label: "Only front")
            let show = element("seer-show-answer", in: app)
            if large { try scroll(app, toReach: show) }
            show.tap()
            let good = element("seer-grade-good", in: app)
            waitFor(good.exists && good.isEnabled, "Good never became ready")
            if large { try scroll(app, toReach: good) }
            good.tap()
            let message = app.staticTexts["Grade not saved. This session lacks permission."]
            XCTAssertTrue(message.waitForExistence(timeout: 10))
            let refused = try XCTUnwrap(ship.seer.formPosts.first)
            XCTAssertEqual(ship.seer.formPosts, [refused])
            XCTAssertEqual(refused.route, "answer")
            for (field, value) in [("owner", "~zod"), ("stack", "practice"), ("item", "only"), ("answer", "good")] {
                XCTAssertEqual(refused.fields[field], value, "The refused form must name the shown card and grade")
            }
            XCTAssertTrue(ship.seer.revlog.isEmpty, "A refused grade reached the revlog")
            XCTAssertEqual(element("seer-tally", in: app).label, "1 to go")
            assertFace(element("seer-card-back", in: app), label: "Only back")
            ship.seer.allow("answer")
            let dismiss = app.buttons["Dismiss"]
            if large {
                try scroll(app, toReach: dismiss)
                let dismissFrame = try XCTUnwrap(dismiss.settledFrame())
                XCTAssertGreaterThanOrEqual(dismissFrame.height, 44)
            }
            dismiss.tap()
            waitFor(!message.exists, "The refusal was not dismissed")
            XCTAssertEqual(ship.seer.formPosts, [refused], "Dismissing sends nothing")
            waitFor(good.exists && good.isEnabled, "The refused card is no longer gradable")
            if large { try scroll(app, toReach: good) }
            good.tap()
            XCTAssertTrue(app.staticTexts["Session complete"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts["1 card reviewed."].exists, "The accepted grade was not counted exactly once")
            let posts = ship.seer.formPosts
            XCTAssertEqual(posts.count, 2)
            let accepted = posts[1]
            for (field, value) in [("owner", "~zod"), ("stack", "practice"), ("item", "only"), ("answer", "good")] {
                XCTAssertEqual(accepted.fields[field], value)
            }
            XCTAssertNotEqual(accepted.fields["operation-id"], refused.fields["operation-id"], "The grade after a refusal is a fresh operation")
            XCTAssertEqual(ship.seer.revlog.map(\.key), ["~zod|practice|only"])
            XCTAssertEqual(ship.seer.revlog.map(\.answer), ["good"])
            XCTAssertEqual(ship.seer.queueCount, 0)
            returnToApps(app)
        }
    }

    func testCardChangedOnTheShipIsRefusedAndTheCurrentCardShown() throws {
        try withShip(reviewCount: 1, stacksJSON: FakeSeerShip.single) { app, ship in
            ship.seer.checkAnswers()
            openSeer(app, due: 1)
            let start = element("seer-start-review", in: app)
            for _ in 0..<4 where !start.isHittable { app.swipeUp() }
            start.tap()
            assertFace(element("seer-card-front", in: app), label: "Only front")
            element("seer-show-answer", in: app).tap()
            assertFace(element("seer-card-back", in: app), label: "Only back")
            ship.seer.editBackWithoutFact(stack: "practice", item: "only", back: "Edited back")
            let good = element("seer-grade-good", in: app)
            waitFor(good.exists && good.isEnabled, "Good never became ready")
            good.tap()
            let message = app.staticTexts["This card changed on your ship. Showing the current card."]
            XCTAssertTrue(message.waitForExistence(timeout: 10))
            assertFace(element("seer-card-front", in: app), label: "Only front")
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "seer-card-changed-light"
            shot.lifetime = .keepAlways
            add(shot)
            let refused = try XCTUnwrap(ship.seer.formPosts.first)
            XCTAssertEqual(ship.seer.formPosts, [refused])
            for (field, value) in [("owner", "~zod"), ("stack", "practice"), ("item", "only"), ("answer", "good")] {
                XCTAssertEqual(refused.fields[field], value, "The refused form must name the shown card and grade")
            }
            let cited = try XCTUnwrap(refused.fields["head-revision"], "The form must cite the revision its card was shown with")
            XCTAssertFalse(cited.isEmpty)
            XCTAssertEqual(refused.route, "conditional-answer", "A form citing a revision goes only to the route that checks it")
            XCTAssertTrue(ship.seer.revlog.isEmpty, "A refused grade reached the revlog")
            XCTAssertEqual(element("seer-tally", in: app).label, "1 to go")
            app.buttons["Dismiss"].tap()
            waitFor(!message.exists, "The notice was not dismissed")
            XCTAssertEqual(ship.seer.formPosts, [refused], "The refused answer is never sent again")
            ship.seer.takeReviewSlot(stack: "practice", item: "only", by: "~nec")
            element("seer-show-answer", in: app).tap()
            assertFace(element("seer-card-back", in: app), label: "Edited back")
            waitFor(good.exists && good.isEnabled, "The current card is not gradable")
            good.tap()
            let reason = "Another card of the same name is due for review, so this answer was not recorded. Recording it would have taken that card out of the review queue."
            let taken = app.staticTexts.matching(NSPredicate(format: "label == %@", reason)).firstMatch
            XCTAssertTrue(taken.waitForExistence(timeout: 10))
            assertFace(element("seer-card-front", in: app), label: "Only front")
            let takenShot = XCTAttachment(screenshot: app.screenshot())
            takenShot.name = "seer-slot-taken-light"
            takenShot.lifetime = .keepAlways
            add(takenShot)
            XCTAssertEqual(ship.seer.formPosts.count, 2)
            let held = try XCTUnwrap(ship.seer.formPosts.last)
            XCTAssertEqual(held.route, "conditional-answer")
            XCTAssertNotEqual(held.fields["operation-id"], refused.fields["operation-id"], "The grade after a refusal is a fresh operation")
            let current = try XCTUnwrap(held.fields["head-revision"], "The form must cite the revision its card was shown with")
            XCTAssertNotEqual(current, cited, "The grade cites the changed card's revision")
            XCTAssertTrue(ship.seer.revlog.isEmpty, "A refused grade reached the revlog")
            let tally = element("seer-tally", in: app)
            waitFor(tally.label == "2 to go", "The card in the slot is not still due")
            app.buttons["Dismiss"].tap()
            waitFor(!taken.exists, "The notice was not dismissed")
            element("seer-show-answer", in: app).tap()
            assertFace(element("seer-card-back", in: app), label: "Edited back")
            assertHolds(good.exists && !good.isEnabled, for: 1.5, "A card the ship refuses at this revision is offered for grading again")
            XCTAssertEqual(ship.seer.formPosts.count, 2, "The refused answer is never sent again")
            ship.editBack(stack: "practice", item: "only", back: "Final back")
            assertFace(element("seer-card-front", in: app), label: "Only front")
            element("seer-show-answer", in: app).tap()
            assertFace(element("seer-card-back", in: app), label: "Final back")
            waitFor(good.exists && good.isEnabled, "The edited card is not gradable")
            good.tap()
            XCTAssertTrue(app.staticTexts["Session complete"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts["1 card reviewed."].exists, "The accepted grade was not counted exactly once")
            let posts = ship.seer.formPosts
            XCTAssertEqual(posts.count, 3)
            XCTAssertEqual(Set(posts.compactMap { $0.fields["operation-id"] }).count, 3, "Each grade after a refusal is a fresh operation")
            XCTAssertNotEqual(posts[2].fields["head-revision"], current, "The last grade cites the edited card's revision")
            XCTAssertEqual(posts[2].route, "conditional-answer")
            XCTAssertEqual(ship.seer.revlog.map(\.key), ["~zod|practice|only"])
            XCTAssertEqual(ship.seer.revlog.map(\.answer), ["good"])
            returnToApps(app)
        }
    }

    func testShipThatLostTheCheckKeepsTheAnswerUnconfirmed() throws {
        try withShip(reviewCount: 1, stacksJSON: FakeSeerShip.single) { app, ship in
            ship.seer.checkAnswers()
            openSeer(app, due: 1)
            let start = element("seer-start-review", in: app)
            for _ in 0..<4 where !start.isHittable { app.swipeUp() }
            start.tap()
            assertFace(element("seer-card-front", in: app), label: "Only front")
            element("seer-show-answer", in: app).tap()
            assertFace(element("seer-card-back", in: app), label: "Only back")
            ship.seer.downgrade()
            let good = element("seer-grade-good", in: app)
            waitFor(good.exists && good.isEnabled, "Good never became ready")
            good.tap()
            let leave = element("seer-leave-unconfirmed", in: app)
            XCTAssertTrue(leave.waitForExistence(timeout: 10))
            let first = element("seer-review-problem", in: app)
            let second = element("seer-review-problem-2", in: app)
            waitFor(first.exists && first.label == "Your ship no longer checks answers, so this one can't be confirmed."
                    && second.exists && second.label == "Its Seer may be an older version.", "The page never said the ship lost the check")
            XCTAssertFalse(element("seer-resend-original", in: app).exists, "A route the ship lacks is not offered again")
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "seer-check-lost-light"
            shot.lifetime = .keepAlways
            add(shot)
            let sent = try XCTUnwrap(ship.seer.formPosts.first)
            XCTAssertEqual(ship.seer.formPosts, [sent])
            XCTAssertEqual(sent.route, "conditional-answer")
            XCTAssertNotNil(sent.fields["head-revision"])
            XCTAssertTrue(ship.seer.revlog.isEmpty)
            element("seer-check-result", in: app).tap()
            XCTAssertTrue(leave.waitForExistence(timeout: 10))
            XCTAssertEqual(ship.seer.formPosts, [sent], "Checking the result sends nothing")
            leave.tap()
            let notice = "The original answer may still be recorded. It was not counted here."
            XCTAssertTrue(app.staticTexts[notice].waitForExistence(timeout: 10))
            assertFace(element("seer-card-front", in: app), label: "Only front")
            XCTAssertEqual(element("seer-tally", in: app).label, "1 to go")
            XCTAssertEqual(ship.seer.formPosts, [sent], "Leaving unconfirmed sends nothing")
            app.buttons["Dismiss"].tap()
            element("seer-show-answer", in: app).tap()
            assertFace(element("seer-card-back", in: app), label: "Only back")
            waitFor(good.exists && good.isEnabled, "The card is not gradable on the older desk")
            good.tap()
            XCTAssertTrue(app.staticTexts["Session complete"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts["1 card reviewed."].exists)
            let posts = ship.seer.formPosts
            XCTAssertEqual(posts.count, 2)
            XCTAssertEqual(posts[1].route, "answer")
            XCTAssertNil(posts[1].fields["head-revision"])
            XCTAssertNotEqual(posts[1].fields["operation-id"], sent.fields["operation-id"])
            XCTAssertEqual(ship.seer.revlog.map(\.key), ["~zod|practice|only"])
            returnToApps(app)
        }
    }

    func testRefusalOnALongAnswerIsInViewBeforeAnyDragAtLargestText() throws {
        let answer = String(repeating: "One row of the long answer.\n\n", count: 9) + "Amber finch"
        let cards = FakeSeerShip.libraryJSON(
            own: [FakeSeerDeck(owner: "~zod", name: "practice", title: "Practice", cards: [
                FakeSeerCard(id: "long", title: "Long card", front: "Long front", back: answer),
            ])],
            queue: [("~zod", "practice", "long")]
        )
        try withShip(reviewCount: 1, stacksJSON: cards, arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]) { app, ship in
            ship.seer.refuse("answer", status: "unauthorized", reason: "operator-entrypoint-required")
            openSeer(app, due: 1)
            let start = element("seer-start-review", in: app)
            for _ in 0..<4 where !start.isHittable { app.swipeUp() }
            start.tap()
            assertFace(element("seer-card-front", in: app), label: "Long front")
            app.typeKey(" ", modifierFlags: [])
            let good = element("seer-grade-good", in: app)
            waitFor(good.exists && good.isEnabled, "Long answer controls did not appear")
            XCTAssertFalse(good.isHittable, "The grade must be sent from the top of the answer")
            app.typeKey("3", modifierFlags: [])
            let message = app.staticTexts["Grade not saved. This session lacks permission."]
            XCTAssertTrue(message.waitForExistence(timeout: 10))
            waitFor(message.isHittable, "The refusal was out of view when the card returned")
            XCTAssertTrue(app.buttons["Dismiss"].isHittable, "Dismiss was out of view when the card returned")
            XCTAssertEqual(ship.seer.formPosts.count, 1)
            XCTAssertTrue(ship.seer.revlog.isEmpty, "A refused grade reached the revlog")
            ship.seer.allow("answer")
            app.buttons["Dismiss"].tap()
            waitFor(!message.exists, "The refusal was not dismissed")
            waitFor(good.exists && good.isEnabled, "The refused card is no longer gradable")
            try scroll(app, toReach: good)
            good.tap()
            XCTAssertTrue(app.staticTexts["Session complete"].waitForExistence(timeout: 10))
            XCTAssertEqual(ship.seer.formPosts.count, 2)
            XCTAssertEqual(ship.seer.revlog.map(\.answer), ["good"])
            returnToApps(app)
        }
    }

    func testLastCardReceiptSurvivesPopAndReentryBeforeCompletion() throws {
        try withShip(reviewCount: 1, stacksJSON: FakeSeerShip.single) { app, ship in
            openSeer(app, due: 1)
            element("seer-start-review", in: app).tap()
            assertFace(element("seer-card-front", in: app), label: "Only front")
            app.buttons["Show answer"].tap()
            let easy = element("seer-grade-easy", in: app)
            waitFor(easy.isEnabled, "Easy never enabled")
            let lookup = "/apps/seer/operation-result"
            ship.setPage(lookup, .held)
            defer { ship.setPage(lookup, nil) }
            easy.tap()
            waitFor(ship.isHolding(lookup), "Expected a lookup after the ship applied the last grade")
            let saving = element("seer-review-saving", in: app)
            XCTAssertTrue(saving.waitForExistence(timeout: 5))
            assertFace(element("seer-card-back", in: app), label: "Only back")
            XCTAssertTrue(easy.isSelected)
            assertPending(app)
            backInSeer(app)
            let resume = app.element("seer-grade-lock-review")
            assertSettled(resume)
            XCTAssertEqual(resume.label, "Open Review")
            XCTAssertTrue(resume.isEnabled)
            XCTAssertEqual(ship.seer.queueCount, 0)
            XCTAssertTrue(app.element("seer-start-review").waitForAbsence(timeout: 5))
            resume.tap()
            XCTAssertTrue(saving.waitForExistence(timeout: 5))
            for key in [" ", "4"] { app.typeKey(key, modifierFlags: []) }
            assertPending(app)
            let envelope = try XCTUnwrap(ship.seer.formPosts.first)
            XCTAssertNotNil(envelope.fields["operation-id"])
            XCTAssertEqual(envelope.fields["idempotency-epoch"], ship.seer.epoch)
            XCTAssertEqual(ship.seer.revlog.count, 1)
            ship.setPage(lookup, nil)
            XCTAssertTrue(app.staticTexts["Session complete"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts["1 card reviewed."].exists)
            XCTAssertFalse(app.staticTexts["Missed cards return here in moments."].exists)
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["answer"])
            XCTAssertEqual(ship.seer.formPosts, [envelope])
            XCTAssertEqual(ship.seer.revlog.map(\.key), ["~zod|practice|only"])
            element("seer-open-library", in: app).tap()
            XCTAssertTrue(element("seer-due", in: app).waitForExistence(timeout: 5))
            returnToApps(app)
        }
    }

    func testLibraryRetryRestartsFeedsAndFollowedGradeKeepsTheHeadAndRefusesTheCopy() throws {
        try withShip(reviewCount: 1, stacksJSON: FakeSeerShip.sameNamedStacks) { app, ship in
            connectToFakeShip(app, to: ship)
            ship.setPage("/seer/stacks.json", .serverError)
            app.buttons["Seer"].tap()
            let retry = element("seer-retry", in: app)
            XCTAssertTrue(retry.waitForExistence(timeout: 10))
            ship.setPage("/seer/stacks.json", nil)
            retry.tap()
            let due = element("seer-due", in: app)
            XCTAssertTrue(due.waitForExistence(timeout: 10))
            waitFor(ship.primarySubscriptionCount == 1 && ship.seertileSubscriptionCount == 1, "Seer did not resume both feeds")
            ship.emitReview(4)
            waitFor(due.label == "4 due", "Home did not consume the tile after Retry")
            element("seer-start-review", in: app).tap()
            let front = element("seer-card-front", in: app)
            assertFace(front, label: "Remote prompt")
            XCTAssertEqual(front.value as? String, "Question, Remote stack · ~nec, card 1 of 1")
            app.buttons["Show answer"].tap()
            let back = element("seer-card-back", in: app)
            assertFace(back, label: "Remote answer")
            XCTAssertEqual(back.value as? String, "Answer, Remote stack · ~nec, card 1 of 1")
            let good = element("seer-grade-good", in: app)
            waitFor(good.isEnabled, "Remote grade disabled")
            good.tap()
            let tally = element("seer-tally", in: app)
            waitFor(tally.label == "1 down · 1 to go", "The followed grade was not counted once: \(tally.label)")
            let reread = "Question, Remote stack · ~nec, card 2 of 2"
            waitFor(front.exists && front.value as? String == reread, "The reread head is not the followed card again")
            assertFace(front, label: "Remote prompt")
            XCTAssertTrue(element("seer-show-answer", in: app).exists)
            XCTAssertNotNil(ship.seer.shownAt("~nec|shared|remote"), "The ship never rendered the unchanged head again")
            XCTAssertGreaterThanOrEqual(ship.seer.reviewPageReadsSinceLastPost, 1, "The unchanged head was shown without reading the review page after the answer")
            XCTAssertEqual(ship.seer.queueCount, 1)
            XCTAssertEqual(ship.seer.revlog.map(\.key), ["~nec|shared|remote"])
            let posts = ship.seer.formPosts
            XCTAssertEqual(posts.count, 1)
            for (field, value) in [("owner", "~nec"), ("stack", "shared"), ("item", "remote"), ("answer", "good")] {
                XCTAssertEqual(posts.first?.fields[field], value)
            }
            backInSeer(app)
            let stack = element("seer-stack-shared", in: app)
            for _ in 0..<4 where !stack.isHittable { app.swipeUp() }
            stack.tap()
            let header = element("seer-stack-header", in: app)
            waitFor(header.label == "Local stack, 2 cards", "Not our own stack: \(header.label)")
            let fork = element("seer-card-remote", in: app)
            XCTAssertTrue(fork.exists)
            XCTAssertTrue(element("seer-card-local", in: app).exists)
            let held = try XCTUnwrap(ship.seer.ownStack("shared"))
            XCTAssertEqual(ship.deliverRemoteCopy(), .refused("card-id-in-use"), "Our stack already has the copied id")
            XCTAssertNil(ship.deliverRemoteCopy(), "One followed grade pokes one copy")
            XCTAssertEqual(ship.seer.ownStack("shared"), held, "A refused copy changed our stack")
            XCTAssertEqual(ship.seer.queueCount, 1)
            XCTAssertEqual(header.label, "Local stack, 2 cards")
            let forked = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(held.utf8)) as? [String: Any])
            func author(_ map: String, _ id: String) -> String? {
                (((forked[map] as? [String: Any])?[id] as? [String: Any])?["content"] as? [String: Any])?["author"] as? String
            }
            XCTAssertEqual(author("items", "remote"), "~zod")
            XCTAssertEqual(author("review-items", "remote"), "~nec")
            XCTAssertEqual(ship.copyFollowedCard(owner: "~nec", stack: "shared", item: "extra"), .added)
            waitFor(header.label == "Local stack, 3 cards", "The direct copy did not reach our stack: \(header.label)")
            XCTAssertTrue(element("seer-card-extra", in: app).waitForExistence(timeout: 5))
            XCTAssertEqual(ship.seer.queueCount, 2)
            fork.tap()
            for text in ["Forked prompt", "Forked answer"] {
                XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch.waitForExistence(timeout: 5))
            }
            XCTAssertEqual(ship.seer.formPosts, posts)
            XCTAssertEqual(ship.seer.revlog.count, 1)
            returnToApps(app)
        }
    }

    func testDanglingHeadHasNoFlipOrGrade() throws {
        try withShip(reviewCount: 1, stacksJSON: FakeSeerShip.dangling) { app, ship in
            openSeer(app, due: 1)
            element("seer-start-review", in: app).tap()
            XCTAssertTrue(element("seer-card-missing", in: app).waitForExistence(timeout: 10))
            XCTAssertTrue(element("seer-review-retry", in: app).exists)
            for key in [" ", "1", "2", "3", "4"] { app.typeKey(key, modifierFlags: []) }
            XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "identifier IN %@", Self.reviewControlIDs)).firstMatch.exists)
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
            XCTAssertTrue(ship.seer.revlog.isEmpty)
            returnToApps(app)
        }
    }

    func testFailedRenderRequiresRefreshBeforeGrading() throws {
        try withShip { app, ship in
            openSeer(app, due: 3)
            let render = "/apps/seer/review"
            ship.setPage(render, .serverError)
            element("seer-start-review", in: app).tap()
            let refresh = element("seer-review-retry", in: app)
            XCTAssertTrue(refresh.waitForExistence(timeout: 10))
            XCTAssertEqual(refresh.label, "Refresh")
            for key in [" ", "3"] { app.typeKey(key, modifierFlags: []) }
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
            XCTAssertNil(ship.seer.shownAt("~zod|practice|first"))
            ship.setPage(render, nil)
            refresh.tap()
            assertFace(element("seer-card-front", in: app), label: "First front")
            app.buttons["Show answer"].tap()
            let good = element("seer-grade-good", in: app)
            waitFor(good.exists && good.isEnabled, "Refreshed card is not gradable")
            good.tap()
            assertFace(element("seer-card-front", in: app), label: "Second front")
            XCTAssertEqual(ship.seer.revlog.map(\.key), ["~zod|practice|first"])
            returnToApps(app)
        }
    }

    func testMalformedThenMismatchedReceiptOnlyRetriesLookup() throws {
        try withShip { app, ship in
            openSeer(app, due: 3)
            element("seer-start-review", in: app).tap()
            assertFace(element("seer-card-front", in: app), label: "First front")
            app.buttons["Show answer"].tap()
            let good = element("seer-grade-good", in: app)
            waitFor(good.isEnabled, "No grade available")
            let lookup = "/apps/seer/operation-result"
            ship.setPage(lookup, .malformedJSON)
            good.tap()
            let check = app.buttons["Check result"]
            XCTAssertTrue(check.waitForExistence(timeout: 10))
            assertPending(app)
            let envelope = try XCTUnwrap(ship.seer.formPosts.first)
            let operation = try XCTUnwrap(envelope.fields["operation-id"])
            ship.seer.mismatchReceipt(true)
            ship.setPage(lookup, nil)
            check.tap()
            waitFor(ship.seer.formPosts.count == 1 && ship.seer.lookupOperations.contains(operation), "Original receipt was not requested")
            waitFor(check.exists && check.isEnabled, "Mismatched success must remain unknown")
            assertPending(app)
            ship.seer.mismatchReceipt(false)
            check.tap()
            assertFace(element("seer-card-front", in: app), label: "Second front")
            XCTAssertEqual(ship.seer.formPosts, [envelope])
            XCTAssertEqual(ship.seer.revlog.map(\.key), ["~zod|practice|first"])
            XCTAssertEqual(Set(ship.seer.lookupOperations), [operation])
            returnToApps(app)
        }
    }

    func testMissingResultCanResendOnlyTheOriginalGrade() throws {
        try withShip { app, ship in
            openSeer(app, due: 3)
            element("seer-start-review", in: app).tap()
            assertFace(element("seer-card-front", in: app), label: "First front")
            app.buttons["Show answer"].tap()
            ship.seer.returnFormWithoutReceipt()
            let hard = element("seer-grade-hard", in: app)
            waitFor(hard.isEnabled, "Hard never became ready")
            hard.tap()
            let resend = element("seer-resend-original", in: app)
            XCTAssertTrue(resend.waitForExistence(timeout: 10))
            XCTAssertEqual(resend.label, "Resend Hard")
            assertPending(app)
            let original = try XCTUnwrap(ship.seer.formPosts.first)
            XCTAssertEqual(ship.seer.formPosts, [original], "HTML is not an instruction to resend")
            XCTAssertTrue(ship.seer.revlog.isEmpty)
            let lookup = "/apps/seer/operation-result"
            let lookups = ship.seer.lookupOperations.count
            ship.setPage(lookup, .held)
            defer { ship.setPage(lookup, nil) }
            app.buttons["Check result"].tap()
            waitFor(ship.isHolding(lookup), "Check result did not ask for the receipt")
            let checking = element("seer-review-checking", in: app)
            XCTAssertTrue(checking.waitForExistence(timeout: 5), "Checking shows no busy page")
            XCTAssertTrue(checking.label.contains("Checking result"), checking.label)
            XCTAssertFalse(element("seer-review-saving", in: app).exists, "Checking is not sending")
            assertPending(app)
            XCTAssertEqual(ship.seer.formPosts, [original], "Checking the result is a GET")
            ship.setPage(lookup, nil)
            XCTAssertTrue(resend.waitForExistence(timeout: 10))
            XCTAssertEqual(ship.seer.lookupOperations.count, lookups + 1)
            XCTAssertEqual(ship.seer.formPosts, [original], "Checking the result is a GET")
            resend.tap()
            assertFace(element("seer-card-front", in: app), label: "Second front")
            XCTAssertEqual(ship.seer.formPosts, [original, original])
            XCTAssertEqual(ship.seer.revlog.map(\.answer), ["hard"])
            returnToApps(app)
        }
    }

    func testLeavingAnUnconfirmedLastCardKeepsItsStatusOnTheEmptyPage() throws {
        try withShip(reviewCount: 1, stacksJSON: FakeSeerShip.single) { app, ship in
            openSeer(app, due: 1)
            element("seer-start-review", in: app).tap()
            assertFace(element("seer-card-front", in: app), label: "Only front")
            app.buttons["Show answer"].tap()
            let hard = element("seer-grade-hard", in: app)
            waitFor(hard.isEnabled, "Hard never became ready")
            ship.seer.missNextCommandChangingHead()
            hard.tap()
            let leave = element("seer-leave-unconfirmed", in: app)
            XCTAssertTrue(leave.waitForExistence(timeout: 10))
            assertPending(app)
            XCTAssertEqual(ship.seer.queueCount, 0)
            let original = try XCTUnwrap(ship.seer.formPosts.first)
            XCTAssertEqual(ship.seer.formPosts, [original])
            leave.tap()
            let empty = element("seer-review-empty", in: app)
            XCTAssertTrue(empty.waitForExistence(timeout: 10))
            XCTAssertEqual(empty.label, "All caught up", "Leaving unconfirmed counted the answer")
            XCTAssertFalse(app.staticTexts["Session complete"].exists)
            let notice = "The original answer may still be recorded. It was not counted here."
            let problem = element("seer-review-problem", in: app)
            @MainActor func noticeShown() -> Bool {
                problem.exists && (problem.label == notice || problem.staticTexts[notice].exists)
            }
            waitFor(noticeShown(), "The empty page dropped the unconfirmed answer's status")
            let dismiss = app.buttons["Dismiss"]
            XCTAssertTrue(dismiss.exists)
            XCTAssertFalse(element("seer-resend-original", in: app).exists)
            let polls = ship.requestCount("/seer/update-review.json")
            waitFor(ship.requestCount("/seer/update-review.json") > polls, "The empty page never polled", timeout: 15)
            XCTAssertTrue(noticeShown(), "The status must stay until dismissed")
            XCTAssertEqual(empty.label, "All caught up")
            XCTAssertEqual(ship.seer.formPosts, [original], "Leaving unconfirmed resent the answer")
            XCTAssertTrue(ship.seer.revlog.isEmpty)
            dismiss.tap()
            waitFor(!problem.exists, "Dismiss left the status")
            XCTAssertTrue(empty.exists)
            XCTAssertEqual(ship.seer.formPosts, [original])
            returnToApps(app)
        }
    }

    func testEmptyQueuePollRecoversFromOneFailureWithoutPush() throws {
        let empty = emptyLibrary()
        try withShip(reviewCount: 0, stacksJSON: empty) { app, ship in
            openSeer(app, due: 0)
            ship.emitReview(1)
            let review = app.element("seer-start-review")
            waitFor(review.exists && review.label == "Review 1 card", "A new tile did not enable Review")
            review.tap()
            XCTAssertTrue(element("seer-review-empty", in: app).waitForExistence(timeout: 10))
            ship.seer.returnAfterFailedPoll(owner: "~zod", stack: "practice", item: "missed")
            let front = element("seer-card-front", in: app)
            XCTAssertTrue(front.waitForExistence(timeout: 20))
            assertFace(front, label: "Returned prompt")
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
            returnToApps(app)
        }
    }

    private func emptyLibrary() -> String {
        FakeSeerShip.libraryJSON(own: [
            FakeSeerDeck(owner: "~zod", name: "practice", title: "Practice", cards: [
                FakeSeerCard(id: "missed", title: "Missed", front: "Returned prompt", back: "Returned answer")
            ])
        ], queue: [])
    }

    func testNonJSONLibraryHandsOffTheSameCharge() throws {
        try withShip { app, ship in
            connectToFakeShip(app, to: ship)
            ship.setPage("/seer/stacks.json", .malformedJSON)
            app.buttons["Seer"].tap()
            XCTAssertTrue(element("ship-web", in: app).waitForExistence(timeout: 10))
            XCTAssertTrue(app.webViews.staticTexts["Fake Seer web"].waitForExistence(timeout: 10))
            XCTAssertFalse(element("seer-retry", in: app).exists)
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
            returnToApps(app)
        }
    }

    func testMalformedQueueOpensScopedWebInsteadOfOfflineRetry() throws {
        try withShip { app, ship in
            openSeer(app, due: 3)
            ship.setPage("/seer/update-review.json", .malformedJSON)
            element("seer-start-review", in: app).tap()
            XCTAssertTrue(element("ship-web", in: app).waitForExistence(timeout: 10))
            XCTAssertTrue(app.webViews.staticTexts["Fake Seer web"].waitForExistence(timeout: 10))
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
            returnToApps(app)
        }
    }

    func testStackPageListsCardsByIdWithTheirFaces() throws {
        try withShip(reviewCount: 8, stacksJSON: FakeSeerShip.library) { app, _ in
            openSeer(app, due: 8)
            let stack = element("seer-stack-hoon-runes", in: app)
            XCTAssertTrue(stack.waitForExistence(timeout: 10))
            XCTAssertTrue(stack.label.contains("6 cards"))
            XCTAssertTrue(stack.label.contains("3 due"))
            stack.tap()
            let header = element("seer-stack-header", in: app)
            XCTAssertTrue(header.waitForExistence(timeout: 5))
            XCTAssertEqual(header.label, "Hoon runes, 6 cards")
            let first = element("seer-card-barcen", in: app)
            XCTAssertTrue(first.waitForExistence(timeout: 5))
            XCTAssertEqual(first.label, "Core with arms, What does |% build?")
            XCTAssertEqual(first.value as? String, "Collapsed")
            for _ in 0..<4 where !first.isHittable { app.swipeUp(velocity: .slow) }
            first.tap()
            let question = app.element("seer-card-prompt-barcen")
            let answer = app.element("seer-card-answer-barcen")
            XCTAssertTrue(question.waitForLabel("Question", timeout: 5))
            XCTAssertTrue(question.waitForValue("What does |% build?", timeout: 5))
            assertSettled(answer, hittable: false)
            XCTAssertEqual(answer.label, "Answer")
            XCTAssertTrue((answer.value as? String)?.hasPrefix("A core with no sample") == true)
            XCTAssertLessThan(question.frame.maxY, answer.frame.minY)
            first.tap()
            let ids = ["barcen", "bartis", "colhep", "sigpam", "tisfas", "wutcol"]
            let rows = ids.map { element("seer-card-\($0)", in: app) }
            var encountered: [String] = []
            for _ in 0..<8 {
                let visible = zip(ids, rows).filter { $0.1.isHittable }.sorted { $0.1.frame.minY < $1.1.frame.minY }
                for (id, _) in visible where !encountered.contains(id) { encountered.append(id) }
                if encountered.count == ids.count { break }
                let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
                let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.42))
                start.press(forDuration: 0.1, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
            }
            XCTAssertEqual(encountered, ids, "Cards are not listed by id")
            backInSeer(app)
            let followed = element("seer-followed-sampel-palnet-japanese-kana", in: app)
            for _ in 0..<6 where !followed.isHittable { app.swipeUp() }
            followed.tap()
            XCTAssertTrue(header.waitForExistence(timeout: 5))
            waitFor(header.label == "Japanese kana, 3 cards · from ~sampel-palnet", "The followed stack header is \(header.label)")
            backInSeer(app)
            returnToApps(app)
        }
    }

    func testLiveCountUpdatesWithoutReloadingOrResubscribing() throws {
        try withShip { app, ship in
            connectToFakeShip(app, to: ship)
            waitFor(ship.seertileSubscriptionCount == 1, "Home never watched the due count")
            let baseline = ship.channelActions.filter { $0.name == "subscribe" && $0.path == "/seertile" }.count
            app.buttons["Seer"].tap()
            let due = element("seer-due", in: app)
            XCTAssertTrue(due.waitForExistence(timeout: 10))
            waitFor(due.label == "3 due", "The opening count is not the tile's: \(due.label)")
            element("seer-start-review", in: app).tap()
            assertFace(element("seer-card-front", in: app), label: "First front")
            ship.emitReview(8)
            backInSeer(app)
            waitFor(due.label == "8 due", "The live count did not land: \(due.label)")
            XCTAssertEqual(ship.seertileSubscriptionCount, 1)
            XCTAssertEqual(ship.stacksRequestCount, 1)
            XCTAssertEqual(ship.channelActions.filter { $0.name == "subscribe" && $0.path == "/seertile" }.count, baseline + 1)
            returnToApps(app)
            waitFor(ship.seertileSubscriptionCount == 1, "Home did not watch the count again")
        }
    }

    func testLargestTextShowsShortAnswerAndScrollsToFinalLongAnswerLine() throws {
        let answer = String(repeating: "One row of the long answer.\n\n", count: 9) + "Amber finch"
        let cards = FakeSeerShip.libraryJSON(
            own: [FakeSeerDeck(owner: "~zod", name: "practice", title: "Practice", cards: [
                FakeSeerCard(id: "short", title: "Silver swan", front: "Which bird?", back: "Silver swan"),
                FakeSeerCard(id: "long", title: "Long card", front: "Long front", back: answer),
            ])],
            queue: [("~zod", "practice", "short"), ("~zod", "practice", "long")]
        )
        try withShip(reviewCount: 2, stacksJSON: cards, arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]) { app, ship in
            openSeer(app, due: 2)
            let start = element("seer-start-review", in: app)
            for _ in 0..<4 where !start.isHittable { app.swipeUp() }
            start.tap()
            let front = element("seer-card-front", in: app)
            assertFace(front, label: "Which bird?")
            XCTAssertEqual(front.value as? String, "Question, Practice, card 1 of 2")
            XCTAssertFalse(try screenContains("Silver swan"))
            let tally = element("seer-tally", in: app)
            let initialHeight = tally.frame.height
            let show = element("seer-show-answer", in: app)
            try scroll(app, toReach: show)
            show.tap()
            let good = element("seer-grade-good", in: app)
            waitFor(good.exists && good.isEnabled, "Short answer controls did not appear")
            XCTAssertTrue(try screenContains("Silver swan"), "No short answer visible before scrolling at AX5")
            try scroll(app, toReach: good)
            let shortAnswer = app.element("seer-card-back")
            let again = element("seer-grade-again", in: app)
            XCTAssertGreaterThanOrEqual(again.frame.minY - shortAnswer.frame.maxY, 32)
            XCTAssertEqual(again.label, "Again, 5 seconds")
            XCTAssertEqual(good.label, "Good, 15 minutes")
            XCTAssertLessThan(again.frame.maxY, good.frame.minY)
            good.tap()
            assertFace(front, label: "Long front")
            XCTAssertEqual(tally.frame.height, initialHeight, accuracy: 1)
            try scroll(app, toReach: show)
            show.tap()
            let back = element("seer-card-back", in: app)
            XCTAssertTrue(back.waitForExistence(timeout: 5))
            waitFor(good.exists && good.isEnabled, "Long answer controls did not appear")
            XCTAssertFalse(try screenContains("Amber finch"), "Fixture does not require scrolling")
            XCTAssertFalse(good.isHittable, "At AX5 the grades follow the answer; they are not pinned over it")
            let ending = ScreenPixels.tokens("Amber finch")
            let viewport = app.element("seer-review-scroll")
            let bounds = try XCTUnwrap(viewport.settledFrame(hittable: false))
            var bottom = try XCTUnwrap(back.settledFrame(hittable: false)).maxY
            XCTAssertGreaterThan(bottom, bounds.maxY)
            var reading: [String] = []
            var lastShot: XCUIScreenshot?
            scrollAnswer: for _ in 0..<24 {
                guard let frame = try dragUp(viewport, tracking: back, from: bottom) else { break }
                bottom = frame.maxY
                guard bottom <= bounds.maxY else { continue }
                let place = try XCTUnwrap(SeerAuditEvidence.location(of: try back.snapshot(), tree: try app.snapshot(), bounds: app.frame))
                guard place.unobstructed, !place.readablePart.isEmpty, place.viewport.maxY >= place.frame.maxY else { continue }
                let shot = XCUIScreen.main.screenshot()
                lastShot = shot
                let pixels = try SeerAuditEvidence.pixels(shot, in: app)
                for recognition in [VNRequestTextRecognitionLevel.accurate, .fast] {
                    let crop = try XCTUnwrap(pixels.read(place.readablePart, recognition: recognition))
                    reading = crop.words.suffix(ending.count).map(\.text)
                    if reading == ending { break scrollAnswer }
                }
            }
            let evidence = XCTAttachment(screenshot: lastShot ?? XCUIScreen.main.screenshot())
            evidence.name = "seer-final-answer-line-ax5"
            evidence.lifetime = .keepAlways
            add(evidence)
            XCTAssertEqual(reading, ending, "Expected the final answer line at AX5; answer bottom \(bottom), viewport \(bounds)")
            try scroll(app, toReach: good)
            let grades = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            grades.name = "seer-grades-after-long-answer-ax5"
            grades.lifetime = .keepAlways
            add(grades)
            XCTAssertEqual(ship.seer.revlog.count, 1)
            good.tap()
            XCTAssertTrue(app.staticTexts["Session complete"].waitForExistence(timeout: 10))
            assertSettled(app.element("seer-review-empty"))
            XCTAssertTrue(try screenContains("Session complete"), "The completion heading clips at AX5")
            let completion = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            completion.name = "seer-completion-ax5"
            completion.lifetime = .keepAlways
            add(completion)
            XCTAssertEqual(ship.seer.revlog.count, 2)
            returnToApps(app)
        }
    }

    private func scroll(_ app: XCUIApplication, toReach control: XCUIElement) throws {
        let viewport = app.element("seer-review-scroll")
        let bounds = try XCTUnwrap(viewport.settledFrame(hittable: false))
        var frame = try XCTUnwrap(control.settledFrame(hittable: false))
        while frame.maxY > bounds.maxY {
            guard let next = try dragUp(viewport, tracking: control, from: frame.maxY) else { break }
            frame = next
        }
        XCTAssertTrue(control.isHittable && bounds.contains(frame),
                      "\(control.identifier) did not scroll fully into view: \(frame) in \(bounds)")
    }

    private func dragUp(_ viewport: XCUIElement, tracking element: XCUIElement, from bottom: CGFloat) throws -> CGRect? {
        for _ in 0..<2 {
            SeerRecoveryAudit.drag(viewport, up: true)
            let frame = try XCTUnwrap(element.settledFrame(hittable: false))
            if frame.maxY < bottom { return frame }
        }
        return nil
    }

    func testNewerSeerManifestUsesWebWithoutPokes() throws {
        try withShip(minVersion: "3.0.0") { app, ship in
            connectToFakeShip(app, to: ship)
            app.buttons["Seer"].tap()
            XCTAssertTrue(element("ship-web", in: app).waitForExistence(timeout: 10))
            XCTAssertTrue(app.webViews.staticTexts["Fake Seer web"].waitForExistence(timeout: 10))
            XCTAssertFalse(element("seer-screen", in: app).exists)
            returnToApps(app)
            XCTAssertFalse(ship.channelActions.contains { $0.name == "subscribe" })
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
        }
    }

    func testRecoveryInstructionsHaveReadableContrastInBothAppearances() throws { try auditRecovery(.miss) }
    func testChangedMissRecoveryAcrossAppearancesSizesAndOrientations() throws { try auditRecovery(.changedMiss) }
    func testExpiredResultAcrossAppearancesSizesAndOrientations() throws { try auditRecovery(.expiry) }
    func testReceiptLimitAcrossAppearancesSizesAndOrientations() throws { try auditRecovery(.receiptLimit) }
    func testUnavailableReviewAcrossAppearancesSizesAndOrientations() throws { try auditRecovery(.unavailable) }
    func testDanglingCardAcrossAppearancesSizesAndOrientations() throws { try auditRecovery(.dangling) }
    func testFailedHomeAcrossAppearancesSizesAndOrientations() throws { try auditRecovery(.homeFailed) }
    func testMissingStackAcrossAppearancesSizesAndOrientations() throws { try auditRecovery(.stackMissing) }
    func testCardsHeaderAcrossAppearancesSizesAndOrientations() throws { try auditRecovery(.stack) }
    func testEmptyReviewAcrossAppearancesSizesAndOrientations() throws { try auditRecovery(.empty) }
    func testCompletedReviewAcrossAppearancesSizesAndOrientations() throws { try auditRecovery(.complete) }

    private func auditRecovery(_ scene: SeerRecoveryScene) throws {
        var findings: [String] = []
        var advisories: [String] = []
        defer {
            XCUIDevice.shared.appearance = .light
            XCUIDevice.shared.orientation = .portrait
        }
        let fixture = scene.fixture
        var regular: [String: [String: [[CGFloat]]]] = [:]
        for appearance in [XCUIDevice.Appearance.light, .dark] {
            let scheme = appearance == .dark ? "dark" : "light"
            XCUIDevice.shared.appearance = appearance
            for large in [false, true] {
                let size = large ? "ax5" : "regular"
                XCUIDevice.shared.orientation = .portrait
                var args = ["-ryjm.aero.appearance", scheme]
                if large { args += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
                try withShip(reviewCount: fixture.due, stacksJSON: fixture.library, arguments: args) { app, ship in
                    waitForAppearance(scheme, in: app)
                    if scene == .homeFailed { connectToFakeShip(app, to: ship) }
                    else { openSeer(app, due: fixture.due) }
                    scene.open(in: app, ship: ship)
                    for landscape in large ? [false, true] : [false] {
                        XCUIDevice.shared.orientation = landscape ? .landscapeLeft : .portrait
                        waitFor((app.frame.width > app.frame.height) == landscape, "App did not rotate")
                        let orientation = landscape ? "landscape" : "portrait"
                        let name = "\(scene.rawValue)-\(scheme)-\(size)-\(orientation)"
                        let audit = SeerRecoveryAudit(app: app, test: self, scene: name)
                        let result = try audit.inspect(scene.inventory(in: app))
                        if scene == .stack && large { advisories += result.findings } else { findings += result.findings }
                        if scene == .stackMissing {
                            XCTAssertTrue(element("chrome-back", in: app).isHittable, "\(name): missing stack has no reachable Back")
                        }
                        if !large { regular[scheme] = result.heights }
                        else if scene == .empty || scene == .complete {
                            let title = { (key: String) in key == "Review" || key.hasPrefix("Review #") }
                            let before = (regular[scheme] ?? [:]).filter { !title($0.key) }
                            if before.isEmpty { findings.append("\(name): no regular-size text to compare") }
                            for text in SeerRecoveryAudit.ungrown(regular: before, large: result.heights.filter { !title($0.key) }) {
                                findings.append("\(name): \(text) did not grow at AX5")
                            }
                        }
                    }
                    XCUIDevice.shared.orientation = .portrait
                    returnToApps(app)
                }
            }
        }
        if !advisories.isEmpty {
            let note = advisories.joined(separator: "\n")
            print("ADVISORY \(scene.rawValue) at AX5, text recognition only:\n\(note)")
            let attachment = XCTAttachment(string: note)
            attachment.name = "advisory-\(scene.rawValue)-ax5"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        XCTAssertTrue(findings.isEmpty, findings.joined(separator: "\n"))
    }

    func testReviewPassesTheAuditInLightDarkAndLargestText() throws {
        defer { XCUIDevice.shared.appearance = .light }
        var findings: [String] = []
        for appearance in [XCUIDevice.Appearance.light, .dark] {
            XCUIDevice.shared.appearance = appearance
            let scheme = appearance == .dark ? "dark" : "light"
            for large in [false, true] {
                let suffix = "\(scheme)-\(large ? "ax5" : "regular")"
                var launch = ["-ryjm.aero.appearance", scheme]
                if large { launch += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
                try withShip(reviewCount: 1, stacksJSON: FakeSeerShip.sameNamedStacks, arguments: launch) { app, ship in
                    waitForAppearance(scheme, in: app)
                    openSeer(app, due: 1)
                    findings += try SeerAuditEvidence.audit(app, scene: "home-\(suffix)", test: self)
                    let review = element("seer-start-review", in: app)
                    for _ in 0..<4 where !review.isHittable { app.swipeUp() }
                    review.tap()
                    @MainActor func face(_ side: String) throws {
                        let card = element("seer-card-\(side)", in: app)
                        XCTAssertTrue(card.waitForExistence(timeout: 10))
                        let audit = SeerRecoveryAudit(app: app, test: self, scene: "followed-\(side)-\(suffix)")
                        var labels = [SeerRecoveryAudit.Text(label: "1 to go", element: element("seer-tally", in: app))]
                        if large {
                            labels.insert(.init(label: "Remote stack · ~nec", element: app.element("seer-card-origin")), at: 0)
                            labels.append(.init(label: side == "back" ? "Remote answer" : "Remote prompt", element: card))
                        }
                        if side == "back" {
                            let again = app.element("seer-grade-again")
                            XCTAssertTrue(again.waitForLabel("Again, 5 seconds", timeout: 10))
                            labels.append(.init(label: "Again, 5 sec", element: again, parts: ["Again", "5 sec"]))
                            for grade in ["Hard", "Good", "Easy"] {
                                let key = app.element("seer-grade-\(grade.lowercased())")
                                labels.append(.init(label: grade, element: key, action: true))
                            }
                        } else {
                            labels.append(.init(label: "Show answer", element: app.element("seer-show-answer"), action: true))
                        }
                        findings += try audit.inspect(labels).findings
                        if side == "back" {
                            let again = app.element("seer-grade-again")
                            XCTAssertTrue(again.isEnabled && again.isHittable)
                        }
                    }
                    try face("front")
                    app.buttons["Show answer"].tap()
                    let good = element("seer-grade-good", in: app)
                    waitFor(good.exists && good.isEnabled, "Good never enabled")
                    try face("back")
                    ship.seer.refuse("answer", status: "unauthorized", reason: "operator-entrypoint-required")
                    good.tap()
                    let problem = "Grade not saved. This session lacks permission."
                    let message = app.staticTexts[problem]
                    XCTAssertTrue(message.waitForExistence(timeout: 10))
                    let audit = SeerRecoveryAudit(app: app, test: self, scene: "refused-\(suffix)")
                    findings += try audit.inspect([.init(label: problem, element: message),
                                                   .init(label: "Dismiss", element: app.buttons["Dismiss"], action: true)]).findings
                    returnToApps(app)
                }
            }
        }
        XCTAssertTrue(findings.isEmpty, findings.joined(separator: "\n"))
    }

    private static let reviewControlIDs = ["seer-show-answer", "seer-grade-again", "seer-grade-hard", "seer-grade-good", "seer-grade-easy"]

    private func assertNoControls(_ app: XCUIApplication) {
        let enabled = NSPredicate(format: "identifier IN %@ AND enabled == YES", Self.reviewControlIDs)
        XCTAssertFalse(app.descendants(matching: .any).matching(enabled).firstMatch.exists)
    }

    private func assertPending(_ app: XCUIApplication) {
        assertNoControls(app)
        XCTAssertFalse(element("seer-review-empty", in: app).exists)
        XCTAssertFalse(element("seer-open-library", in: app).exists)
        XCTAssertFalse(app.staticTexts["Session complete"].exists)
    }

    private func screenContains(_ phrase: String) throws -> Bool {
        let image = try XCTUnwrap(XCUIScreen.main.screenshot().image.cgImage)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: " ")
        return text.localizedCaseInsensitiveContains(phrase)
    }

    func openSeer(_ app: XCUIApplication, due: Int) {
        connectToFakeShip(app, to: currentShip!)
        app.buttons["Seer"].tap()
        XCTAssertTrue(element("seer-screen", in: app).waitForExistence(timeout: 10))
        let review = element("seer-start-review", in: app)
        let count = element("seer-due", in: app)
        if due == 0 {
            waitFor(count.exists && count.label == "All caught up", "Home did not show an empty queue")
            XCTAssertFalse(review.exists)
        } else {
            let title = due == 1 ? "Review 1 card" : "Review \(due) cards"
            waitFor(review.exists && review.label == title, "Home never offered \(title)")
            XCTAssertTrue(count.exists)
        }
    }

    private var currentShip: FakeSeerShip?

    func withShip(
        minVersion: String = "1.0.0",
        reviewCount: Int = 3,
        stacksJSON: String = FakeSeerShip.stacks,
        arguments: [String] = [],
        body: (XCUIApplication, FakeSeerShip) throws -> Void
    ) throws {
        continueAfterFailure = false
        let ship = try FakeSeerShip(minVersion: minVersion, reviewCount: reviewCount, stacksJSON: stacksJSON)
        currentShip = ship
        let app = XCUIApplication()
        app.launchArguments = ["-ryjm.aero.ship", "", "-ryjm.aero.fleet", ""] + arguments
        app.launch()
        defer {
            if element("ship-switcher", in: app).isHittable {
                element("ship-switcher", in: app).tap()
                let disconnect = element("home-disconnect", in: app)
                if disconnect.waitForExistence(timeout: 5) {
                    disconnect.tap()
                    XCTAssertTrue(element("ship-url", in: app).waitForExistence(timeout: 10))
                }
            }
            app.terminate()
            ship.stop()
            currentShip = nil
            XCTAssertEqual(ship.pokeCount, 0, "Seer writes go through its form routes, never a channel poke")
        }
        try body(app, ship)
    }

    func assertFace(_ face: XCUIElement, label: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(face.waitForExistence(timeout: 10), file: file, line: line)
        XCTAssertTrue(face.waitForLabel(label, timeout: 10), "face is \(face.label)", file: file, line: line)
    }

    func backInSeer(_ app: XCUIApplication) {
        let back = element("chrome-back", in: app)
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertEqual(back.label, "Back to Seer")
        back.tap()
    }

    private func returnToApps(_ app: XCUIApplication) {
        let back = element("chrome-back", in: app)
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        for _ in 0..<4 where back.label != "Apps" { back.tap() }
        XCTAssertEqual(back.label, "Apps")
        back.tap()
        XCTAssertTrue(element("ship-switcher", in: app).waitForExistence(timeout: 10))
    }

    private func openOverflow(_ app: XCUIApplication) {
        let more = app.navigationBars.buttons["More"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 5), "The system overflow button is missing")
        more.tap()
    }
}
