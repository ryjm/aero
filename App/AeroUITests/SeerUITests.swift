import XCTest

@MainActor
final class SeerUITests: XCTestCase {
    func testReviewGradesThroughTheBrowserFormAndFollowsTheShipsQueue() throws {
        try withShip(reviewCount: 8, stacksJSON: FakeSeerShip.library) { app, ship in
            openSeer(app, due: 8)
            let review = element("seer-start-review", in: app)
            XCTAssertTrue(review.waitForExistence(timeout: 10))
            review.tap()
            let front = element("seer-card-front", in: app)
            assertFace(front, label: "What does |= produce?")
            XCTAssertEqual(front.value as? String, "Question, Gate, card 1 of 8")
            waitFor(ship.seer.reviewRenders >= 1, "The ship never rendered the review page for the first card")
            XCTAssertEqual(element("seer-tally", in: app).label, "8 to go")
            app.buttons["Show answer"].tap()
            let back = element("seer-card-back", in: app)
            assertFace(back, label: "A gate: a core with one arm, $, and a sample.\n\n|=  a=@ud  (add a 1) is a function that adds one.")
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
            app.typeKey(" ", modifierFlags: [])
            let again = element("seer-grade-again", in: app)
            waitFor(again.isEnabled, "Again never enabled on the second card")
            app.typeKey("1", modifierFlags: [])
            assertFace(front, label: "How does ?: branch?")
            XCTAssertEqual(ship.seer.formPosts.last?.fields["answer"], "again")
            XCTAssertEqual(ship.seer.formPosts.last?.fields["item"], "nock")
            backInSeer(app)
            let due = element("seer-due", in: app)
            waitFor(due.label == "6 due", "The live count did not follow the answers: \(due.label)")
            openOverflow(app)
            app.buttons["Open on web"].tap()
            XCTAssertTrue(element("ship-web", in: app).waitForExistence(timeout: 10))
            returnToApps(app)
            XCTAssertTrue(ship.channelActions.contains { $0.name == "subscribe" && $0.path == "/seer-primary" })
            XCTAssertTrue(ship.channelActions.contains { $0.name == "unsubscribe" })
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
            hard.tap()
            let problem = element("seer-review-problem", in: app)
            XCTAssertTrue(problem.waitForExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts["This request does not have the required permission. Use Seer for manual actions."].exists)
            let back = element("seer-card-back", in: app)
            XCTAssertTrue(back.waitForExistence(timeout: 5), "The refused card left the table")
            XCTAssertEqual(element("seer-tally", in: app).label, "8 to go")
            app.buttons["Dismiss"].tap()
            XCTAssertFalse(problem.waitForExistence(timeout: 2))
            returnToApps(app)
        }
    }

    func testTheLastCardEndsTheSessionWithTheWebsLine() throws {
        let single = FakeSeerShip.libraryJSON(
            own: [FakeSeerDeck(owner: "~zod", name: "practice", title: "Practice", cards: [
                FakeSeerCard(id: "only", title: "Only card", front: "Only front", back: "Only back"),
            ])],
            queue: [("~zod", "practice", "only")]
        )
        try withShip(reviewCount: 1, stacksJSON: single) { app, ship in
            openSeer(app, due: 1)
            element("seer-start-review", in: app).tap()
            assertFace(element("seer-card-front", in: app), label: "Only front")
            app.buttons["Show answer"].tap()
            let easy = element("seer-grade-easy", in: app)
            waitFor(easy.isEnabled, "Easy never enabled")
            easy.tap()
            XCTAssertTrue(app.staticTexts["Session complete"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts["1 card reviewed. Missed cards return here in moments."].exists)
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["answer"])
            element("seer-open-library", in: app).tap()
            XCTAssertTrue(element("seer-due", in: app).waitForExistence(timeout: 5))
            returnToApps(app)
        }
    }

    func testStackPageListsCardsByIdWithTheirFaces() throws {
        try withShip(stacksJSON: FakeSeerShip.library) { app, ship in
            openSeer(app, due: 3)
            let stack = element("seer-stack-hoon-runes", in: app)
            XCTAssertTrue(stack.waitForExistence(timeout: 10))
            stack.tap()
            let header = element("seer-stack-header", in: app)
            XCTAssertTrue(header.waitForExistence(timeout: 5))
            XCTAssertTrue(header.label.contains("6 cards · owned by ~zod"), header.label)
            let first = element("seer-card-barcen", in: app)
            XCTAssertTrue(first.waitForExistence(timeout: 5))
            let order = ["barcen", "bartis", "colhep", "sigpam", "tisfas", "wutcol"].map { element("seer-card-\($0)", in: app).frame.minY }
            XCTAssertEqual(order, order.sorted(), "Cards are not listed by id")
            first.tap()
            let answer = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "A core with no sample")).firstMatch
            XCTAssertTrue(answer.waitForExistence(timeout: 5), "The expanded card does not show its back")
            backInSeer(app)
            let followed = element("seer-followed-sampel-palnet-japanese-kana", in: app)
            for _ in 0..<6 where !followed.isHittable { app.swipeUp() }
            followed.tap()
            XCTAssertTrue(header.waitForExistence(timeout: 5))
            waitFor(header.label.contains("3 cards · owned by ~sampel-palnet"), "The followed stack header is \(header.label)")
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

    func testALongAnswerScrollsAndTheGradesStayReachable() throws {
        let answer = String(repeating: "A long answer needs room to scroll and remains readable. ", count: 60)
        let long = FakeSeerShip.libraryJSON(
            own: [FakeSeerDeck(owner: "~zod", name: "practice", title: "Practice", cards: [
                FakeSeerCard(id: "long", title: "Long card", front: "Long front", back: answer),
            ])],
            queue: [("~zod", "practice", "long")]
        )
        try withShip(reviewCount: 1, stacksJSON: long) { app, ship in
            openSeer(app, due: 1)
            element("seer-start-review", in: app).tap()
            assertFace(element("seer-card-front", in: app), label: "Long front")
            app.buttons["Show answer"].tap()
            let back = element("seer-card-back", in: app)
            XCTAssertTrue(back.waitForExistence(timeout: 5))
            _ = XCTWaiter.wait(for: [XCTestExpectation(description: "indicators settle")], timeout: 1.5)
            let unscrolled = back.screenshot().pngRepresentation
            back.swipeUp()
            XCTAssertNotEqual(back.screenshot().pngRepresentation, unscrolled, "The long answer did not scroll")
            XCTAssertTrue(element("seer-grade-good", in: app).isHittable)
            returnToApps(app)
        }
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

    func testReviewPassesTheAuditInLightDarkAndLargestText() throws {
        let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        for (appearance, arguments) in [(XCUIDevice.Appearance.light, []), (.dark, []), (.light, largest)] {
            XCUIDevice.shared.appearance = appearance
            defer { XCUIDevice.shared.appearance = .light }
            let scheme = appearance == .dark ? "dark" : "light"
            try withShip(reviewCount: 8, stacksJSON: FakeSeerShip.library, arguments: ["-ryjm.aero.appearance", scheme] + arguments) { app, ship in
                waitForAppearance(scheme, in: app)
                openSeer(app, due: 8)
                try audit(app)
                let review = element("seer-start-review", in: app)
                for _ in 0..<4 where !review.isHittable { app.swipeUp() }
                review.tap()
                let front = element("seer-card-front", in: app)
                XCTAssertTrue(front.waitForExistence(timeout: 10))
                try audit(app)
                let show = app.buttons["Show answer"]
                XCTAssertTrue(show.isHittable, "Show answer is unreachable")
                show.tap()
                XCTAssertTrue(element("seer-card-back", in: app).waitForExistence(timeout: 5))
                let good = element("seer-grade-good", in: app)
                waitFor(good.isEnabled, "Good never enabled")
                XCTAssertTrue(good.isHittable, "The grades are unreachable")
                try audit(app)
                returnToApps(app)
            }
        }
    }

    private func openSeer(_ app: XCUIApplication, due: Int) {
        connectToFakeShip(app, to: currentShip!)
        app.buttons["Seer"].tap()
        XCTAssertTrue(element("seer-screen", in: app).waitForExistence(timeout: 10))
        let count = element("seer-due", in: app)
        XCTAssertTrue(count.waitForExistence(timeout: 10))
        waitFor(count.label == "\(due) due", "The due count never reached \(due): \(count.label)")
    }

    private var currentShip: FakeSeerShip?

    private func withShip(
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

    private func waitFor(_ condition: @autoclosure @escaping () -> Bool, _ message: String, timeout: TimeInterval = 10) {
        let met = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [met], timeout: timeout), .completed, message)
    }

    private func assertFace(_ face: XCUIElement, label: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(face.waitForExistence(timeout: 10), file: file, line: line)
        let matches = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: face)
        XCTAssertEqual(XCTWaiter.wait(for: [matches], timeout: 10), .completed, "face is \(face.label)", file: file, line: line)
    }

    private func backInSeer(_ app: XCUIApplication) {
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

    private func audit(_ app: XCUIApplication) throws {
        let report: (XCUIAccessibilityAuditIssue) throws -> Bool = { [self] issue in
            print("AUDIT", issue.auditType.rawValue, issue.compactDescription, issue.detailedDescription, issue.element?.identifier ?? "", issue.element?.label ?? "", issue.element.map { "\($0.frame)" } ?? "")
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            shot.name = "audit-issue"
            shot.lifetime = .keepAlways
            add(shot)
            return false
        }
        do {
            try app.performAccessibilityAudit(for: .all, report)
        } catch let error as NSError where error.domain == "com.apple.xcode.xctest.accessibilityAudit" && error.code == -56 {
            try app.performAccessibilityAudit(for: .all, report)
        }
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }
}
