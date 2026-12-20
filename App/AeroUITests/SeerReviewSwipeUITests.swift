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
            let swipes: [(grade: String, x: CGFloat, y: CGFloat)] = [("good", 118, 0), ("hard", 112, -89), ("easy", 112, 89), ("again", -118, 0)]
            var expected: [String] = []
            for (card, swipe) in zip(cards, swipes) {
                assertFace(front, label: card.front)
                if expected.isEmpty {
                    dragPaper(front, x: 115, y: 0)
                    assertFace(front, label: card.front)
                    XCTAssertTrue(ship.seer.formPosts.isEmpty)
                }
                show.tap()
                assertFace(back, label: card.back)
                waitFor(good.isEnabled, "The revealed answer never became gradable")
                if expected.isEmpty {
                    dragPaper(back, x: 34, y: 0)
                    assertFace(back, label: card.back)
                    dragPaper(back, x: 28, y: -110)
                    assertFace(back, label: card.back)
                    back.tap()
                    assertFace(front, label: card.front)
                    front.tap()
                    assertFace(back, label: card.back)
                    waitFor(good.isEnabled, "Tapping the paper did not reveal a gradable answer")
                    XCTAssertTrue(ship.seer.formPosts.isEmpty)
                }
                dragPaper(back, x: swipe.x, y: swipe.y)
                expected.append(swipe.grade)
                waitFor(ship.seer.revlog.count == expected.count, "The card swipe did not submit \(swipe.grade)")
                XCTAssertEqual(ship.seer.revlog.map(\.answer), expected)
                XCTAssertEqual(ship.seer.formPosts.map { $0.fields["answer"] }, expected)
                XCTAssertEqual(ship.seer.formPosts.last?.fields["item"], card.id)
            }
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
            let initial = back.frame.minY
            let viewport = app.scrollViews.firstMatch
            let start = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55))
            start.press(forDuration: 0.08, thenDragTo: start.withOffset(CGVector(dx: 14, dy: -150)),
                        withVelocity: .slow, thenHoldForDuration: 0.2)
            waitFor(back.frame.minY < initial - 60, "The card did not scroll")
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
            let lookup = "/apps/seer/operation-result"
            ship.setPage(lookup, .held)
            defer { ship.setPage(lookup, nil) }
            start.press(forDuration: 0.08, thenDragTo: start.withOffset(CGVector(dx: 115, dy: 0)),
                        withVelocity: .slow, thenHoldForDuration: 0.2)
            waitFor(ship.isHolding(lookup), "The visible part of the answer did not accept the swipe")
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
        start.press(forDuration: 0.08, thenDragTo: start.withOffset(CGVector(dx: x, dy: y)), withVelocity: .slow, thenHoldForDuration: 0.4)
    }
}
