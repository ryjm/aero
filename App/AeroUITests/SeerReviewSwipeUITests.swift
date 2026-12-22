import XCTest

extension SeerUITests {
    @objc func testSwipingTheAnswerGradesOnlyOnReleaseInAllFourDirections() throws {
        let cards = [
            FakeSeerCard(id: "year", title: "Mercury", front: "Which planet has the shortest year?", back: "Mercury"),
            FakeSeerCard(id: "moon", title: "Titan", front: "What is Saturn’s largest moon?", back: "Titan"),
            FakeSeerCard(id: "star", title: "Sirius", front: "Which star is brightest in the night sky?", back: "Sirius"),
            FakeSeerCard(id: "spot", title: "Jupiter", front: "Which planet has the Great Red Spot?", back: "Jupiter"),
        ]
        let library = FakeSeerShip.libraryJSON(own: [FakeSeerDeck(owner: "~zod", name: "sky", title: "Astronomy", cards: cards)],
                                               queue: cards.map { ("~zod", "sky", $0.id) })
        try withShip(reviewCount: cards.count, stacksJSON: library) { app, ship in
            openSeer(app, due: cards.count)
            app.element("seer-start-review").tap()
            let front = app.element("seer-card-front")
            let back = app.element("seer-card-back")
            let good = app.element("seer-grade-good")
            let show = app.element("seer-show-answer")
            let swipes: [(grade: String, x: CGFloat, y: CGFloat)] = [("good", 118, 0), ("hard", 100, -100), ("easy", 100, 100), ("again", -118, 0)]
            for (card, swipe) in zip(cards, swipes) {
                waitFor(front.exists && front.label == card.front, "The review did not reach \(card.front)")
                show.tap()
                waitFor(back.exists && back.label == card.back && good.exists && good.isEnabled, "Could not grade \(card.back)")
                dragPaper(back, x: swipe.x, y: swipe.y)
            }
            waitFor(ship.seer.revlog.count == cards.count, "The swipes did not grade all four cards")
            XCTAssertEqual(ship.seer.revlog.map(\.answer), swipes.map(\.grade))
            XCTAssertEqual(ship.seer.formPosts.map { $0.fields["answer"] }, swipes.map(\.grade))
            XCTAssertEqual(ship.seer.formPosts.map { $0.fields["item"] }, cards.map(\.id))
        }
    }

    @objc func testShallowRightDiagonalSelectsAndSubmitsGood() throws {
        try withShip { app, ship in
            openSeer(app, due: 3)
            app.element("seer-start-review").tap()
            let front = app.element("seer-card-front")
            let back = app.element("seer-card-back")
            let good = app.element("seer-grade-good")
            assertFace(front, label: "First front")
            app.element("seer-show-answer").tap()
            assertFace(back, label: "First back")
            waitFor(good.exists && good.isEnabled, "The answer never became gradable")
            let lookup = "/apps/seer/operation-result"
            ship.setPage(lookup, .held)
            defer { ship.setPage(lookup, nil) }
            dragPaper(back, x: 112, y: -56)
            waitFor(ship.isHolding(lookup), "The diagonal swipe did not reach the receipt lookup")
            XCTAssertTrue(good.isSelected)
            XCTAssertEqual(ship.seer.formPosts.map { $0.fields["answer"] }, ["good"])
            ship.setPage(lookup, nil)
            assertFace(front, label: "Second front")
            XCTAssertEqual(ship.seer.revlog.map(\.answer), ["good"])
        }
    }

    @objc func testNewlyDueCardsWaitForTheCurrentSwipe() throws {
        try newlyDueCardsWaitForTheCurrentSwipe(checksAnswers: false)
    }

    @objc func testNewlyDueCardsWaitForTheCurrentSwipeOnACheckedShip() throws {
        try newlyDueCardsWaitForTheCurrentSwipe(checksAnswers: true)
    }

    private func newlyDueCardsWaitForTheCurrentSwipe(checksAnswers: Bool) throws {
        let cards = [
            FakeSeerCard(id: "year", title: "Mercury", front: "Which planet has the shortest year?", back: "Mercury"),
            FakeSeerCard(id: "moon", title: "Titan", front: "What is Saturn’s largest moon?", back: "Titan"),
            FakeSeerCard(id: "star", title: "Sirius", front: "Which star is brightest in the night sky?", back: "Sirius"),
        ].sorted { FakeSeerAgent.listsFirst($1.id, $0.id) }
        let (current, duringQuestion, duringAnswer) = (cards[0], cards[1], cards[2])
        let deck = FakeSeerDeck(owner: "~zod", name: "sky", title: "Astronomy", cards: cards)
        let library = FakeSeerShip.libraryJSON(own: [deck], queue: [(deck.owner, deck.name, current.id)])
        try withShip(reviewCount: 1, stacksJSON: library) { app, ship in
            if checksAnswers { ship.seer.checkAnswers() }
            openSeer(app, due: 1)
            app.element("seer-start-review").tap()
            let front = app.element("seer-card-front")
            let back = app.element("seer-card-back")
            let tally = app.element("seer-tally")
            let good = app.element("seer-grade-good")
            assertFace(front, label: current.front)
            let key = "\(deck.owner)|\(deck.name)|\(current.id)"
            let shown = try XCTUnwrap(ship.seer.shownAt(key))
            let reads = ship.seer.reviewPageReadsSinceLastPost

            ship.makeDue(stack: deck.name, item: duringQuestion.id)
            waitFor(tally.label == "2 to go", "The first arrival did not update the remaining count")
            assertFace(front, label: current.front)
            app.element("seer-show-answer").tap()
            assertFace(back, label: current.back)
            ship.makeDue(stack: deck.name, item: duringAnswer.id)
            waitFor(tally.label == "3 to go", "The second arrival did not update the remaining count")
            assertFace(back, label: current.back)
            waitFor(good.exists && good.isEnabled, "The original answer did not remain gradable")
            XCTAssertEqual(ship.seer.reviewPageReadsSinceLastPost, reads)
            XCTAssertTrue(ship.seer.formPosts.isEmpty)

            dragPaper(back, x: 118, y: 0)
            assertFace(front, label: duringAnswer.front)
            waitFor(tally.label == "1 down · 2 to go", "The swipe did not advance exactly once")
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["answer"])
            XCTAssertNil(ship.seer.formPosts.first?.fields["head-revision"])
            XCTAssertEqual(ship.seer.formPosts.map { $0.fields["item"] }, [current.id])
            XCTAssertEqual(ship.seer.revlog.map(\.key), [key])
            XCTAssertEqual(ship.seer.revlog.map(\.answer), ["good"])
            XCTAssertEqual(ship.seer.revlog.first?.shownAt, shown)
        }
    }

    @objc func testCancelledCardSwipesPreserveTapToRevealAndHide() throws {
        try withShip { app, ship in
            openSeer(app, due: 3)
            app.element("seer-start-review").tap()
            let front = app.element("seer-card-front")
            let back = app.element("seer-card-back")
            let good = app.element("seer-grade-good")
            assertFace(front, label: "First front")
            dragPaper(front, x: 115, y: 0)
            assertFace(front, label: "First front")
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
            app.element("seer-show-answer").tap()
            assertFace(back, label: "First back")
            waitFor(good.isEnabled, "The revealed answer never became gradable")
            dragPaper(back, x: 34, y: 0)
            assertFace(back, label: "First back")
            dragPaper(back, x: 28, y: -110)
            assertFace(back, label: "First back")
            back.tap()
            assertFace(front, label: "First front")
            front.tap()
            assertFace(back, label: "First back")
            waitFor(good.isEnabled, "Tapping the paper did not reveal a gradable answer")
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
        }
    }

    @objc func testRefusedCardSwipeRestoresTheAnswerBeforeRetrying() throws {
        try withShip { app, ship in
            openSeer(app, due: 3)
            app.element("seer-start-review").tap()
            let front = app.element("seer-card-front")
            let back = app.element("seer-card-back")
            let good = app.element("seer-grade-good")
            let tally = app.element("seer-tally")
            assertFace(front, label: "First front")
            app.element("seer-show-answer").tap()
            assertFace(back, label: "First back")
            waitFor(good.isEnabled, "The answer never became gradable")
            let original = try XCTUnwrap(back.settledFrame())
            let lookup = "/apps/seer/operation-result"
            ship.seer.refuse("answer", status: "unauthorized", reason: "operator-entrypoint-required")
            ship.setPage(lookup, .held)
            defer { ship.setPage(lookup, nil) }
            dragPaper(back, x: 100, y: -100)
            waitFor(ship.isHolding(lookup), "The Hard swipe did not reach the receipt lookup")
            XCTAssertTrue(app.element("seer-grade-hard").isSelected)
            let refused = try XCTUnwrap(ship.seer.formPosts.first)
            XCTAssertEqual(refused.fields["item"], "first")
            XCTAssertEqual(refused.fields["answer"], "hard")
            XCTAssertEqual(tally.label, "3 to go")
            ship.setPage(lookup, nil)
            let problem = app.element("seer-review-problem")
            XCTAssertTrue(problem.waitForExistence(timeout: 10))
            assertFace(back, label: "First back")
            XCTAssertEqual(ship.seer.formPosts, [refused])
            XCTAssertTrue(ship.seer.revlog.isEmpty)
            ship.seer.allow("answer")
            app.buttons["Dismiss"].tap()
            XCTAssertTrue(problem.waitForAbsence(timeout: 5))
            waitFor(good.exists && good.isEnabled, "The restored answer is no longer gradable")
            let restored = try XCTUnwrap(back.settledFrame())
            XCTAssertEqual(restored.midX, original.midX, accuracy: 1)
            XCTAssertEqual(restored.midY, original.midY, accuracy: 1)
            dragPaper(back, x: 118, y: 0)
            assertFace(front, label: "Second front")
            waitFor(tally.label == "1 down · 2 to go", "The retry did not advance exactly once")
            let posts = ship.seer.formPosts
            XCTAssertEqual(posts.map { $0.fields["item"] }, ["first", "first"])
            XCTAssertEqual(posts.map { $0.fields["answer"] }, ["hard", "good"])
            XCTAssertNotEqual(posts.last?.fields["operation-id"], refused.fields["operation-id"])
            XCTAssertEqual(ship.seer.revlog.map(\.key), ["~zod|practice|first"])
            XCTAssertEqual(ship.seer.revlog.map(\.answer), ["good"])
        }
    }

    @objc func testLongAnswerScrollAndPendingSwipeCannotSubmitAnotherGrade() throws {
        let answer = String(repeating: "A long answer to scroll through.\n\n", count: 12)
        let deck = FakeSeerDeck(owner: "~zod", name: "sky", title: "Astronomy", cards: [
            FakeSeerCard(id: "one", title: "One", front: "First?", back: answer),
            FakeSeerCard(id: "two", title: "Two", front: "Second?", back: "Second answer")
        ])
        let library = FakeSeerShip.libraryJSON(own: [deck], queue: [("~zod", "sky", "one"), ("~zod", "sky", "two")])
        try withShip(reviewCount: 2, stacksJSON: library, arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]) { app, ship in
            openSeer(app, due: 2)
            app.element("seer-start-review").tap()
            let show = app.element("seer-show-answer")
            XCTAssertTrue(show.waitForExistence(timeout: 10))
            for _ in 0..<4 where !show.isHittable { app.swipeUp() }
            show.tap()
            let back = app.element("seer-card-back")
            assertSettled(back)
            let initial = back.frame
            let viewport = app.scrollViews.firstMatch
            let start = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
            start.press(forDuration: 0.08, thenDragTo: start.withOffset(CGVector(dx: 14, dy: -150)),
                        withVelocity: .slow, thenHoldForDuration: 0.2)
            waitFor(back.frame.minY < initial.minY - 60, "The card did not scroll")
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
            let lookup = "/apps/seer/operation-result"
            ship.setPage(lookup, .held)
            defer { ship.setPage(lookup, nil) }
            start.press(forDuration: 0.08, thenDragTo: start.withOffset(CGVector(dx: 115, dy: 0)),
                        withVelocity: .slow, thenHoldForDuration: 0.2)
            waitFor(ship.isHolding(lookup), "The visible part of the answer did not accept the swipe")
            let held = try XCTUnwrap(back.settledFrame(hittable: false))
            XCTAssertEqual(held.midX, initial.midX, accuracy: 1)
            start.press(forDuration: 0.08, thenDragTo: start.withOffset(CGVector(dx: -115, dy: 0)),
                        withVelocity: .fast, thenHoldForDuration: 0)
            ship.setPage(lookup, nil)
            assertFace(app.element("seer-card-front"), label: "Second?")
            XCTAssertEqual(ship.seer.revlog.map(\.answer), ["good"])
            XCTAssertEqual(ship.seer.formPosts.count, 1)
        }
    }

    private func dragPaper(_ text: XCUIElement, x: CGFloat, y: CGFloat) {
        assertSettled(text)
        let start = text.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: 0, dy: 110))
        start.press(forDuration: 0.08, thenDragTo: start.withOffset(CGVector(dx: x, dy: y)), withVelocity: .slow, thenHoldForDuration: 0.2)
    }
}
