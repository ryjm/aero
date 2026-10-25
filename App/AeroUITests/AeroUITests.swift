import XCTest

@MainActor
final class AeroUITests: XCTestCase {
    func testConnectFieldsExist() {
        let app = launchIsolatedApp()
        defer { app.terminate() }
        XCTAssertTrue(app.descendants(matching: .any)["ship-url"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.descendants(matching: .any)["access-code"].waitForExistence(timeout: 10))
    }

    func testSeerNativeBrowsingAndWebAreReadOnly() throws {
        try withShip { app, ship in
            connect(app, to: ship)
            app.buttons["Seer"].tap()
            XCTAssertTrue(element("seer-screen", in: app).waitForExistence(timeout: 10))
            let due = element("seer-due", in: app)
            XCTAssertTrue(due.waitForExistence(timeout: 10))
            let liveCount = NSPredicate(format: "label == %@", "\(ship.reviewCount) due")
            expectation(for: liveCount, evaluatedWith: due)
            waitForExpectations(timeout: 10)
            XCTAssertFalse(element("ship-web", in: app).exists)
            let stack = element("seer-stack-practice", in: app)
            XCTAssertTrue(stack.waitForExistence(timeout: 10))
            try auditSeer(app)
            stack.tap()
            let front = element("seer-card-front", in: app)
            XCTAssertTrue(front.waitForExistence(timeout: 10))
            XCTAssertEqual(front.label, "First front")
            try auditSeer(app)
            front.tap()
            let back = element("seer-card-back", in: app)
            XCTAssertTrue(back.waitForExistence(timeout: 5))
            XCTAssertEqual(back.label, "First back")
            try auditSeer(app)
            back.swipeLeft()
            XCTAssertTrue(front.waitForExistence(timeout: 5))
            XCTAssertEqual(front.label, "Second front")
            XCTAssertFalse(back.exists)
            front.tap()
            XCTAssertTrue(back.waitForExistence(timeout: 5))
            XCTAssertEqual(back.label, "Second back")
            back.swipeRight()
            XCTAssertTrue(front.waitForExistence(timeout: 5))
            XCTAssertEqual(front.label, "First front")
            backInSeer(app)
            XCTAssertTrue(stack.waitForExistence(timeout: 5))
            expectation(for: liveCount, evaluatedWith: due)
            waitForExpectations(timeout: 10)
            stack.tap()
            XCTAssertTrue(front.waitForExistence(timeout: 5))
            openIsland(app)
            app.buttons["Open on web"].tap()
            XCTAssertTrue(element("ship-web", in: app).waitForExistence(timeout: 10))
            XCTAssertTrue(app.webViews.staticTexts["Fake Seer web"].waitForExistence(timeout: 10))
            XCTAssertFalse(element("seer-screen", in: app).exists)
            returnToApps(app)
            XCTAssertTrue(ship.channelActions.contains {
                $0.name == "subscribe" && $0.app == "seer" && $0.path == "/seertile"
            })
            XCTAssertTrue(ship.channelActions.contains { $0.name == "unsubscribe" })
            XCTAssertEqual(ship.pokeCount, 0)
        }
    }

    func testLiveCountUpdatesMidDeckWithoutReloadingOrResubscribing() throws {
        try withShip { app, ship in
            connect(app, to: ship)
            let homeSubscription = NSPredicate { _, _ in ship.seertileSubscriptionCount == 1 }
            expectation(for: homeSubscription, evaluatedWith: nil)
            waitForExpectations(timeout: 10)
            let baseline = ship.channelActions.filter {
                $0.name == "subscribe" && $0.app == "seer" && $0.path == "/seertile"
            }.count
            app.buttons["Seer"].tap()
            let stack = element("seer-stack-practice", in: app)
            XCTAssertTrue(stack.waitForExistence(timeout: 10))
            let due = element("seer-due", in: app)
            expectation(for: NSPredicate(format: "label == %@", "\(ship.reviewCount) due"), evaluatedWith: due)
            waitForExpectations(timeout: 10)
            stack.tap()
            let front = element("seer-card-front", in: app)
            let back = element("seer-card-back", in: app)
            assertFace(front, label: "First front")
            front.tap()
            assertFace(back, label: "First back")
            back.swipeLeft()
            assertFace(front, label: "Second front")
            front.tap()
            assertFace(back, label: "Second back")
            let updatedCount = ship.reviewCount + 5
            ship.emitReview(updatedCount)
            expectation(for: NSPredicate(format: "label == %@", "\(updatedCount) due"), evaluatedWith: due)
            waitForExpectations(timeout: 10)
            assertFace(back, label: "Second back")
            XCTAssertFalse(front.exists)
            back.swipeRight()
            assertFace(front, label: "First front")
            app.buttons["Next"].tap()
            assertFace(front, label: "Second front")
            backInSeer(app)
            XCTAssertTrue(stack.waitForExistence(timeout: 5))
            expectation(for: NSPredicate(format: "label == %@", "\(updatedCount) due"), evaluatedWith: due)
            waitForExpectations(timeout: 10)
            XCTAssertEqual(ship.seertileSubscriptionCount, 1)
            XCTAssertEqual(ship.stacksRequestCount, 1)
            XCTAssertEqual(ship.channelActions.filter {
                $0.name == "subscribe" && $0.app == "seer" && $0.path == "/seertile"
            }.count, baseline + 1)
            returnToApps(app)
            expectation(for: homeSubscription, evaluatedWith: nil)
            waitForExpectations(timeout: 10)
        }
    }

    func testBrowseAllSwipesAcrossStacks() throws {
        try withShip { app, ship in
            connect(app, to: ship)
            app.buttons["Seer"].tap()
            let secondStack = element("seer-stack-secondary", in: app)
            XCTAssertTrue(secondStack.waitForExistence(timeout: 10))
            let browseAll = element("seer-browse-all", in: app)
            XCTAssertTrue(browseAll.waitForExistence(timeout: 5))
            browseAll.tap()
            let front = element("seer-card-front", in: app)
            let back = element("seer-card-back", in: app)
            assertFace(front, label: "First front")
            front.swipeLeft()
            assertFace(front, label: "Second front")
            front.swipeLeft()
            assertFace(front, label: "Third front")
            front.tap()
            assertFace(back, label: "Third back")
            back.swipeRight()
            assertFace(front, label: "Second front")
            backInSeer(app)
            XCTAssertTrue(secondStack.waitForExistence(timeout: 5))
            secondStack.tap()
            assertFace(front, label: "Third front")
            backInSeer(app)
            returnToApps(app)
        }
    }

    func testLongAnswerScrollStillAllowsSwipesAndNavigationButtons() throws {
        let answer = String(repeating: "A long answer needs room to scroll and remains readable. ", count: 100)
        let stacksJSON = FakeSeerShip.stacks.replacingOccurrences(of: "First back", with: answer)
        try withShip(stacksJSON: stacksJSON) { app, ship in
            connect(app, to: ship)
            app.buttons["Seer"].tap()
            let stack = element("seer-stack-practice", in: app)
            XCTAssertTrue(stack.waitForExistence(timeout: 10))
            stack.tap()
            let front = element("seer-card-front", in: app)
            let back = element("seer-card-back", in: app)
            assertFace(front, label: "First front")
            front.tap()
            assertFace(back, label: answer)
            XCTAssertTrue(back.isHittable)
            let flip = app.buttons["Show question"]
            XCTAssertTrue(flip.isHittable)
            _ = XCTWaiter.wait(for: [XCTestExpectation(description: "indicators settle")], timeout: 1.5)
            let unscrolled = back.screenshot().pngRepresentation
            back.swipeUp()
            assertFace(back, label: answer)
            XCTAssertFalse(front.exists)
            XCTAssertTrue(flip.isHittable)
            XCTAssertNotEqual(back.screenshot().pngRepresentation, unscrolled, "The long answer did not scroll")
            back.swipeLeft()
            assertFace(front, label: "Second front")
            let previous = app.buttons["Previous"]
            XCTAssertTrue(previous.isHittable)
            previous.tap()
            assertFace(front, label: "First front")
            let next = app.buttons["Next"]
            XCTAssertTrue(next.isHittable)
            next.tap()
            assertFace(front, label: "Second front")
            backInSeer(app)
            returnToApps(app)
        }
    }

    func testWrappedNoteFacesShowOnlyTheirBody() throws {
        let stacksJSON = FakeSeerShip.stacks
            .replacingOccurrences(
                of: #""front":"First front""#,
                with: #""front":":-  :~\n  [%author ~zod]\n  [%tags (silt ~[%aero])]\n    ==\n;>\n\nFirst front""#
            )
            .replacingOccurrences(
                of: #""back":"First back""#,
                with: #""back":":-  :~\n  [%author ~zod]\n    ==\n;>\n\nFirst `back`\n""#
            )
        try withShip(stacksJSON: stacksJSON) { app, ship in
            connect(app, to: ship)
            app.buttons["Seer"].tap()
            let stack = element("seer-stack-practice", in: app)
            XCTAssertTrue(stack.waitForExistence(timeout: 10))
            stack.tap()
            let front = element("seer-card-front", in: app)
            let back = element("seer-card-back", in: app)
            assertFace(front, label: "First front")
            front.tap()
            assertFace(back, label: "First back")
            backInSeer(app)
            returnToApps(app)
        }
    }

    func testAccessibilitySizeDeckLabelsScrollingAndAudit() throws {
        let answer = String(repeating: "A long answer needs room to scroll and remains readable. ", count: 40)
        let stacksJSON = FakeSeerShip.stacks.replacingOccurrences(of: "First back", with: answer)
        let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        try withShip(stacksJSON: stacksJSON, arguments: largest) { app, ship in
            connect(app, to: ship)
            app.buttons["Seer"].tap()
            let browseAll = element("seer-browse-all", in: app)
            XCTAssertTrue(browseAll.waitForExistence(timeout: 10))
            try auditSeer(app)
            browseAll.tap()
            let front = element("seer-card-front", in: app)
            let back = element("seer-card-back", in: app)
            assertFace(front, label: "First front")
            try auditSeer(app)
            let showAnswer = app.buttons["Show answer"]
            XCTAssertTrue(showAnswer.isHittable)
            XCTAssertEqual(showAnswer.label, "Show answer")
            XCTAssertTrue(app.buttons["Next"].isHittable)
            showAnswer.tap()
            assertFace(back, label: answer)
            try auditSeer(app)
            _ = XCTWaiter.wait(for: [XCTestExpectation(description: "indicators settle")], timeout: 1.5)
            let unscrolled = back.screenshot().pngRepresentation
            let header = try XCTUnwrap(topBand(of: back))
            back.swipeUp()
            assertFace(back, label: answer)
            XCTAssertNotEqual(back.screenshot().pngRepresentation, unscrolled, "The answer did not scroll at AX5")
            let scrolledHeader = try XCTUnwrap(topBand(of: back))
            XCTAssertNotEqual(scrolledHeader, header, "At AX5 the card header must scroll away with the body")
            XCTAssertTrue(app.buttons["Show question"].isHittable)
            backInSeer(app)
            returnToApps(app)
        }
    }

    func testVoiceOverCardSurfaceAndExplicitNavigationControls() throws {
        try withShip { app, ship in
            connect(app, to: ship)
            app.buttons["Seer"].tap()
            let stack = element("seer-stack-practice", in: app)
            XCTAssertTrue(stack.waitForExistence(timeout: 10))
            stack.tap()
            let front = element("seer-card-front", in: app)
            let back = element("seer-card-back", in: app)
            assertFace(front, label: "First front")
            XCTAssertEqual(front.value as? String, "Question, card 1 of 2")
            XCTAssertTrue(front.elementType == .button || front.isHittable)
            let previous = app.buttons["Previous"]
            let next = app.buttons["Next"]
            let showAnswer = app.buttons["Show answer"]
            XCTAssertTrue(previous.exists)
            XCTAssertTrue(next.isHittable)
            XCTAssertTrue(showAnswer.isHittable)
            showAnswer.tap()
            assertFace(back, label: "First back")
            XCTAssertEqual(back.value as? String, "Answer, card 1 of 2")
            XCTAssertTrue(back.elementType == .button || back.isHittable)
            let showQuestion = app.buttons["Show question"]
            XCTAssertTrue(showQuestion.isHittable)
            showQuestion.tap()
            assertFace(front, label: "First front")
            XCTAssertEqual(front.value as? String, "Question, card 1 of 2")
            next.tap()
            assertFace(front, label: "Second front")
            XCTAssertEqual(front.value as? String, "Question, card 2 of 2")
            XCTAssertTrue(previous.isHittable)
            previous.tap()
            assertFace(front, label: "First front")
            backInSeer(app)
            returnToApps(app)
        }
    }

    func testNewerSeerManifestUsesWebWithoutPokes() throws {
        try withShip(minVersion: "2.0.0") { app, ship in
            connect(app, to: ship)
            app.buttons["Seer"].tap()
            XCTAssertTrue(element("ship-web", in: app).waitForExistence(timeout: 10))
            XCTAssertTrue(app.webViews.staticTexts["Fake Seer web"].waitForExistence(timeout: 10))
            XCTAssertFalse(element("seer-screen", in: app).exists)
            returnToApps(app)
            XCTAssertFalse(ship.channelActions.contains { $0.name == "subscribe" })
            XCTAssertEqual(ship.pokeCount, 0)
        }
    }

    func testHomeNamesTheShipOnlyInTheIslandAndDocksEveryAppAsAButton() throws {
        try withShip(chargesJSON: Self.harbor) { app, ship in
            connect(app, to: ship)
            XCTAssertTrue(element("ship-switcher", in: app).waitForExistence(timeout: 10))
            XCTAssertTrue(element("ship-switcher", in: app).isHittable)
            let titles = ["Groups", "Seer", "Talk", "Terminal"]
            for title in titles {
                XCTAssertTrue(app.buttons[title].isHittable, "\(title) is not a docked button")
            }
            for (left, right) in zip(titles, titles.dropFirst()) {
                XCTAssertLessThan(app.buttons[left].frame.minX, app.buttons[right].frame.minX)
                XCTAssertEqual(app.buttons[left].frame.midY, app.buttons[right].frame.midY, accuracy: 1)
            }
            XCTAssertGreaterThan(app.buttons["Groups"].frame.minY, element("ship-switcher", in: app).frame.maxY)
            XCTAssertEqual(element("ship-switcher", in: app).label, "~zod")
            XCTAssertFalse(element("ship-title", in: app).exists)
            let named = NSPredicate(format: "label == %@", "~zod")
            XCTAssertEqual(app.staticTexts.matching(named).count, element("ship-switcher", in: app).staticTexts.matching(named).count, "The ship name shows outside the island")
            XCTAssertFalse(app.buttons["Disconnect"].exists)
            let all = app.buttons["All apps"]
            XCTAssertTrue(all.isHittable)
            all.tap()
            let close = app.buttons["Close apps"]
            XCTAssertTrue(close.waitForExistence(timeout: 5))
            XCTAssertTrue(element("dock-section-dock", in: app).exists)
            XCTAssertFalse(element("dock-section-more", in: app).exists)
            for (upper, lower) in zip(titles, titles.dropFirst()) {
                XCTAssertLessThan(app.buttons[upper].frame.minY, app.buttons[lower].frame.minY)
            }
            app.buttons["Talk"].tap()
            XCTAssertTrue(element("ship-web", in: app).waitForExistence(timeout: 10))
            returnToApps(app)
            XCTAssertTrue(element("ship-switcher", in: app).waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["Close apps"].exists || app.buttons["All apps"].exists)
        }
    }

    func testOpenedAppsWearTheIslandInsteadOfANavigationBar() throws {
        try withShip(reviewCount: 165, chargesJSON: Self.harbor) { app, ship in
            connect(app, to: ship)
            app.buttons["Talk"].tap()
            XCTAssertTrue(element("ship-web", in: app).waitForExistence(timeout: 10))
            let heading = app.webViews.staticTexts["Fake Talk"]
            XCTAssertTrue(heading.waitForExistence(timeout: 10))
            let island = element("chrome-island", in: app)
            XCTAssertTrue(island.waitForExistence(timeout: 5))
            XCTAssertEqual(island.label, "Talk")
            XCTAssertFalse(app.navigationBars.firstMatch.exists, "An opened app must not sit under a navigation bar")
            let back = element("chrome-back", in: app)
            XCTAssertEqual(back.label, "Apps")
            XCTAssertLessThanOrEqual(island.frame.height, 60)
            let web = element("ship-web", in: app)
            let placed = Date().addingTimeInterval(5)
            var headerClear = false
            while Date() < placed {
                if web.frame.minY < island.frame.minY,
                   web.frame.maxY >= app.frame.maxY - 1,
                   heading.frame.minY >= island.frame.maxY - 0.5 {
                    headerClear = true
                    break
                }
                Thread.sleep(forTimeInterval: 0.2)
            }
            XCTAssertTrue(headerClear, "web \(web.frame) heading \(heading.frame) island \(island.frame)")
            XCTAssertLessThan(web.frame.minY, island.frame.minY, "The page background extends above the island")
            XCTAssertGreaterThanOrEqual(web.frame.maxY, app.frame.maxY - 1, "The page background reaches the bottom edge")
            XCTAssertGreaterThanOrEqual(heading.frame.minY, island.frame.maxY - 0.5, "The page header sits below the island")
            XCTAssertGreaterThanOrEqual(island.frame.minY, 20, "The island sits below the status bar")
            openIsland(app)
            XCTAssertTrue(app.buttons["Reload"].isHittable)
            XCTAssertFalse(app.buttons["Open on web"].exists)
            XCTAssertFalse(app.buttons["Switch to Talk"].exists)
            app.buttons["Switch to Seer"].tap()
            let due = element("seer-due", in: app)
            XCTAssertTrue(due.waitForExistence(timeout: 10))
            expectation(for: NSPredicate(format: "label == %@", "165 due"), evaluatedWith: due)
            waitForExpectations(timeout: 10)
            XCTAssertEqual(island.label, "Seer")
            XCTAssertFalse(app.navigationBars.firstMatch.exists)
            XCTAssertGreaterThanOrEqual(due.frame.minY, island.frame.maxY, "The island covers Seer's count")
            XCTAssertGreaterThanOrEqual(due.frame.minY, back.frame.maxY)
            element("seer-stack-practice", in: app).tap()
            XCTAssertTrue(element("seer-card-front", in: app).waitForExistence(timeout: 5))
            XCTAssertEqual(back.label, "Back to Seer")
            back.tap()
            XCTAssertTrue(element("seer-stack-practice", in: app).waitForExistence(timeout: 5))
            XCTAssertEqual(back.label, "Apps")
            openIsland(app)
            XCTAssertTrue(app.buttons["Open on web"].isHittable)
            XCTAssertFalse(app.buttons["Reload"].exists)
            element("chrome-island-dismiss", in: app).tap()
            XCTAssertFalse(app.buttons["Open on web"].waitForExistence(timeout: 1))
            returnToApps(app)
        }
    }

    func testWebPagesKeepEdgeMarkersClearOfTheIslandAndHomeIndicator() throws {
        try withShip(chargesJSON: Self.viewportPages) { app, ship in
            let address = element("ship-url", in: app)
            XCTAssertTrue(address.waitForExistence(timeout: 10))
            address.tap()
            address.typeText(ship.url.absoluteString)
            let code = element("access-code", in: app)
            code.tap()
            code.typeText(ship.code)
            app.buttons["Connect"].tap()
            XCTAssertTrue(app.buttons["Cover"].waitForExistence(timeout: 15))
            app.buttons["Cover"].tap()
            assertViewportEdges(app, top: "Cover top", bottom: "Cover bottom", insetsFollowTheObstruction: true)
            returnToApps(app)
            app.buttons["Plain"].tap()
            assertViewportEdges(app, top: "Plain top", bottom: "Plain bottom", insetsFollowTheObstruction: false)
            returnToApps(app)
        }
    }

    func testTheKeyboardKeepsABottomComposerInView() throws {
        try withShip(chargesJSON: Self.viewportPages) { app, ship in
            let address = element("ship-url", in: app)
            XCTAssertTrue(address.waitForExistence(timeout: 10))
            address.tap()
            address.typeText(ship.url.absoluteString)
            let code = element("access-code", in: app)
            code.tap()
            code.typeText(ship.code)
            app.buttons["Connect"].tap()
            XCTAssertTrue(app.buttons["Form"].waitForExistence(timeout: 15))
            app.buttons["Form"].tap()
            let composer = app.webViews.textFields["Message"]
            XCTAssertTrue(composer.waitForExistence(timeout: 10))
            let island = element("chrome-island", in: app)
            XCTAssertTrue(island.waitForExistence(timeout: 10))
            let clearance = island.frame.minY > 40 ? CGFloat(20) : 0
            XCTAssertLessThanOrEqual(composer.frame.maxY, app.frame.maxY - clearance, "The composer clears the home indicator")
            composer.tap()
            let keyboard = app.keyboards.firstMatch
            XCTAssertTrue(keyboard.waitForExistence(timeout: 10))
            let deadline = Date().addingTimeInterval(5)
            while Date() < deadline, composer.frame.maxY > keyboard.frame.minY + 1 {
                Thread.sleep(forTimeInterval: 0.2)
            }
            XCTAssertLessThanOrEqual(composer.frame.maxY, keyboard.frame.minY + 1, "composer \(composer.frame) keyboard \(keyboard.frame)")
            XCTAssertGreaterThanOrEqual(composer.frame.minY, island.frame.maxY, "composer \(composer.frame) island \(island.frame)")
            composer.typeText("ahoy")
            XCTAssertEqual(composer.value as? String, "ahoy")
        }
    }

    func testRejectedCodeShowsTheReasonAndKeepsTheAddress() throws {
        try withShip { app, ship in
            let address = element("ship-url", in: app)
            XCTAssertTrue(address.waitForExistence(timeout: 10))
            address.tap()
            address.typeText(ship.url.absoluteString)
            let code = element("access-code", in: app)
            code.tap()
            code.typeText("wrong-code")
            app.buttons["Connect"].tap()
            let reason = app.staticTexts["connection-error"]
            XCTAssertTrue(reason.waitForExistence(timeout: 10))
            XCTAssertEqual(address.value as? String, ship.url.absoluteString)
            XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5))
            try waitForSettledFrame(of: reason)
            try auditOverMovingWater(app)
        }
    }

    func testReturnWalksFromTheAddressToTheCodeAndConnects() throws {
        try withShip { app, ship in
            let address = element("ship-url", in: app)
            XCTAssertTrue(address.waitForExistence(timeout: 10))
            address.tap()
            address.typeText(ship.url.absoluteString + "\n")
            app.typeText(ship.code + "\n")
            XCTAssertTrue(element("ship-switcher", in: app).waitForExistence(timeout: 15))
            XCTAssertFalse(address.exists)
        }
    }

    func testAPageTheShipDoesNotServeSaysWhyAndRetryRecovers() throws {
        try withShip(chargesJSON: Self.wharf) { app, ship in
            connect(app, to: ship)
            app.buttons["Late"].tap()
            let failure = element("web-failure", in: app)
            XCTAssertTrue(failure.waitForExistence(timeout: 15))
            XCTAssertTrue(app.staticTexts["Page not found"].exists)
            XCTAssertTrue(app.staticTexts["The ship has nothing at /apps/late."].exists)
            element("web-retry", in: app).tap()
            XCTAssertTrue(app.webViews.staticTexts["Fake Talk"].waitForExistence(timeout: 15))
            let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: failure)
            XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 5), .completed)
            element("chrome-back", in: app).tap()
            XCTAssertTrue(element("ship-switcher", in: app).waitForExistence(timeout: 10))
        }
    }

    func testAStoppedShipSaysItCannotBeReachedInsteadOfABlankPage() throws {
        try withShip(chargesJSON: Self.wharf) { app, ship in
            connect(app, to: ship)
            ship.stop()
            app.buttons["Talk"].tap()
            XCTAssertTrue(element("web-failure", in: app).waitForExistence(timeout: 30))
            XCTAssertTrue(app.staticTexts["Can’t reach the ship"].exists)
            XCTAssertTrue(element("web-retry", in: app).isHittable)
            element("chrome-back", in: app).tap()
            XCTAssertTrue(element("ship-switcher", in: app).waitForExistence(timeout: 10))
        }
    }

    func testAWebAppShowsLoadProgressUntilThePageArrives() throws {
        try withShip(chargesJSON: Self.wharf) { app, ship in
            connect(app, to: ship)
            app.buttons["Held"].tap()
            let progress = element("web-progress", in: app)
            XCTAssertTrue(progress.waitForExistence(timeout: 15))
            XCTAssertFalse(app.webViews.staticTexts["Fake Talk"].exists)
            ship.releaseHeld()
            XCTAssertTrue(app.webViews.staticTexts["Fake Talk"].waitForExistence(timeout: 15))
            let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: progress)
            XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 5), .completed)
            XCTAssertFalse(element("web-failure", in: app).exists)
            element("chrome-back", in: app).tap()
            XCTAssertTrue(element("ship-switcher", in: app).waitForExistence(timeout: 10))
        }
    }

    func testAPageReadsAndTakesTapsWhileAnImageIsStillLoading() throws {
        try withShip(chargesJSON: Self.voyage) { app, ship in
            connect(app, to: ship)
            app.buttons["Slow"].tap()
            let press = app.webViews.buttons["Press"]
            XCTAssertTrue(press.waitForExistence(timeout: 15))
            let lifted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element("web-opening", in: app))
            XCTAssertEqual(XCTWaiter.wait(for: [lifted], timeout: 5), .completed)
            let progress = element("web-progress", in: app)
            XCTAssertTrue(progress.exists)
            press.tap()
            XCTAssertTrue(app.webViews.buttons["Pressed"].waitForExistence(timeout: 5))
            ship.releaseHeld()
            let done = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: progress)
            XCTAssertEqual(XCTWaiter.wait(for: [done], timeout: 10), .completed)
            element("chrome-back", in: app).tap()
            XCTAssertTrue(element("ship-switcher", in: app).waitForExistence(timeout: 10))
        }
    }

    func testRetryAfterAFailedHopLoadsTheHopNotThePageBehindIt() throws {
        try withShip(chargesJSON: Self.voyage) { app, ship in
            connect(app, to: ship)
            app.buttons["Trip"].tap()
            let onward = app.webViews.links["Onward"]
            XCTAssertTrue(onward.waitForExistence(timeout: 15))
            onward.tap()
            let failure = element("web-failure", in: app)
            XCTAssertTrue(failure.waitForExistence(timeout: 15))
            let hidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.webViews.staticTexts["Fake Trip"])
            XCTAssertEqual(XCTWaiter.wait(for: [hidden], timeout: 5), .completed, "The page behind the failure stays in the accessibility tree")
            ship.releaseHeld()
            element("web-retry", in: app).tap()
            XCTAssertTrue(app.webViews.staticTexts["Fake Far"].waitForExistence(timeout: 15))
            let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: failure)
            XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 5), .completed)
            XCTAssertFalse(app.webViews.staticTexts["Fake Trip"].exists)
            element("chrome-back", in: app).tap()
            XCTAssertTrue(element("ship-switcher", in: app).waitForExistence(timeout: 10))
        }
    }

    func testEdgeSwipeLeavesAnOpenedAppButCardSwipesStayInSeer() throws {
        try withShip(chargesJSON: Self.harbor) { app, ship in
            connect(app, to: ship)
            app.buttons["Talk"].tap()
            XCTAssertTrue(app.webViews.staticTexts["Fake Talk"].waitForExistence(timeout: 10))
            edgeSwipe(app)
            XCTAssertTrue(element("ship-switcher", in: app).waitForExistence(timeout: 5), "The edge swipe did not leave the web app")
            app.buttons["Seer"].tap()
            let stack = element("seer-stack-practice", in: app)
            XCTAssertTrue(stack.waitForExistence(timeout: 10))
            stack.tap()
            let front = element("seer-card-front", in: app)
            assertFace(front, label: "First front")
            front.swipeLeft()
            assertFace(front, label: "Second front")
            front.swipeRight()
            assertFace(front, label: "First front")
            XCTAssertTrue(element("seer-screen", in: app).exists)
            edgeSwipe(app)
            let closed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: front)
            XCTAssertEqual(XCTWaiter.wait(for: [closed], timeout: 5), .completed, "The edge swipe did not close the stack like the back button")
            XCTAssertTrue(stack.waitForExistence(timeout: 5))
            XCTAssertFalse(element("ship-switcher", in: app).exists, "The edge swipe left Seer from inside a stack")
            edgeSwipe(app)
            XCTAssertTrue(element("ship-switcher", in: app).waitForExistence(timeout: 5), "The edge swipe did not leave Seer")
            app.buttons["Talk"].tap()
            XCTAssertTrue(element("chrome-island", in: app).waitForExistence(timeout: 10))
            returnToApps(app)
        }
    }

    func testConnectHomeAndOpenedAppsPassTheAuditInLightDarkAndLargestText() throws {
        let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        for (appearance, arguments) in [(XCUIDevice.Appearance.light, []), (.dark, []), (.light, largest)] {
            XCUIDevice.shared.appearance = appearance
            defer { XCUIDevice.shared.appearance = .light }
            let scheme = appearance == .dark ? "dark" : "light"
            try withShip(chargesJSON: Self.harbor, arguments: ["-ryjm.aero.appearance", scheme] + arguments) { app, ship in
                waitForAppearance(scheme, in: app)
                XCTAssertTrue(element("ship-url", in: app).waitForExistence(timeout: 10))
                try waitForSettledFrame(of: app.buttons["Connect"])
                try auditOverMovingWater(app)
                connect(app, to: ship)
                XCTAssertTrue(element("ship-switcher", in: app).waitForExistence(timeout: 10))
                try auditOverMovingWater(app)
                openShipPanel(app)
                try waitForSettledFrame(of: element("ship-switcher-dismiss", in: app))
                try auditOverMovingWater(app)
                element("ship-switcher-dismiss", in: app).tap()
                XCTAssertTrue(element("ship-switcher", in: app).waitForExistence(timeout: 5))
                let terminal = app.buttons["Terminal"]
                if arguments.isEmpty {
                    app.buttons["All apps"].tap()
                    XCTAssertTrue(app.buttons["Close apps"].waitForExistence(timeout: 5))
                    try auditOverMovingWater(app)
                    app.buttons["Close apps"].tap()
                    XCTAssertTrue(app.buttons["All apps"].waitForExistence(timeout: 5))
                } else {
                    XCTAssertFalse(app.buttons["All apps"].exists, "The largest text sizes list every app by name")
                    for _ in 0..<6 where !terminal.isHittable {
                        app.swipeUp()
                    }
                    XCTAssertTrue(terminal.isHittable, "The last app is unreachable at the largest text size")
                }
                for _ in 0..<6 where !app.buttons["Talk"].isHittable {
                    app.swipeDown()
                }
                app.buttons["Talk"].tap()
                let talk = app.webViews.firstMatch
                XCTAssertTrue(talk.waitForExistence(timeout: 10))
                XCTAssertTrue(talk.staticTexts["Fake Talk"].waitForExistence(timeout: 10))
                try waitForSettledFrame(of: element("chrome-island", in: app))
                try audit(app) { issue in
                    print("AUDIT", issue.auditType.rawValue, issue.compactDescription, issue.element?.identifier ?? "", issue.element?.label ?? "", issue.element.map { "\($0.frame)" } ?? "")
                    return false
                }
                openIsland(app)
                try waitForSettledFrame(of: app.buttons["Reload"])
                try audit(app) { issue in
                    print("AUDIT", issue.auditType.rawValue, issue.compactDescription, issue.element?.identifier ?? "", issue.element?.label ?? "", issue.element.map { "\($0.frame)" } ?? "")
                    return false
                }
                element("chrome-island-dismiss", in: app).tap()
                XCTAssertFalse(app.buttons["Reload"].waitForExistence(timeout: 1))
                returnToApps(app)
                for _ in 0..<6 where !app.buttons["Seer"].isHittable {
                    app.swipeDown()
                }
                app.buttons["Seer"].tap()
                XCTAssertTrue(element("seer-stack-practice", in: app).waitForExistence(timeout: 10))
                try waitForSettledFrame(of: element("chrome-island", in: app))
                try auditSeer(app)
                returnToApps(app)
            }
        }
    }

    func testIslandSwitchesShipsAndRedealsTheDock() throws {
        try withTwoShips { app, zod, nec in
            connect(app, to: zod)
            openShipPanel(app)
            element("ship-add", in: app).tap()
            connect(app, to: nec)
            assertFace(element("ship-switcher", in: app), label: "~nec")
            XCTAssertTrue(app.buttons["Pals"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.buttons["Terminal"].exists)
            XCTAssertFalse(app.buttons["Groups"].exists)
            openShipPanel(app)
            XCTAssertEqual(shipRows(in: app).count, 2)
            XCTAssertTrue(element("ship-row-0", in: app).label.hasPrefix("~nec"))
            XCTAssertTrue(element("ship-row-1", in: app).label.hasPrefix("~zod"))
            XCTAssertTrue(app.staticTexts["apps"].firstMatch.exists)
            element("ship-row-1", in: app).tap()
            assertFace(element("ship-switcher", in: app), label: "~zod")
            XCTAssertTrue(app.buttons["Groups"].waitForExistence(timeout: 10))
            XCTAssertFalse(app.buttons["Pals"].exists)
            try auditOverMovingWater(app)
            openShipPanel(app)
            XCTAssertTrue(element("ship-row-1", in: app).label.hasPrefix("~nec"))
            element("ship-row-1", in: app).press(forDuration: 1.0)
            app.buttons["Remove"].tap()
            let oneRow = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 1"), object: shipRows(in: app))
            XCTAssertEqual(XCTWaiter.wait(for: [oneRow], timeout: 5), .completed)
            XCTAssertTrue(element("ship-row-0", in: app).label.hasPrefix("~zod"))
            element("home-disconnect", in: app).tap()
            XCTAssertTrue(element("ship-url", in: app).waitForExistence(timeout: 10))
        }
    }

    func testPillSettlesOnTheExactNameSwitchingBothWays() throws {
        let short = try FakeSeerShip(shipName: "~sampel-palnet")
        defer { short.stop() }
        let long = try FakeSeerShip(shipName: "~mister-dozzod-sampel-palnet")
        defer { long.stop() }
        let app = launchIsolatedApp()
        defer {
            app.terminate()
            XCTAssertEqual(short.pokeCount, 0)
            XCTAssertEqual(long.pokeCount, 0)
        }
        let pill = app.descendants(matching: .any)["ship-switcher"].firstMatch
        connect(app, to: short)
        let w1 = settledWidth(pill)
        openShipPanel(app)
        element("ship-add", in: app).tap()
        connect(app, to: long)
        let w2 = settledWidth(pill)
        XCTAssertGreaterThan(w2, w1)

        openShipPanel(app)
        let shortRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(short.shipName),")).firstMatch
        XCTAssertTrue(shortRow.waitForExistence(timeout: 5))
        shortRow.tap()
        assertFace(pill, label: short.shipName)
        XCTAssertEqual(settledWidth(pill), w1, accuracy: 1)
        XCTAssertEqual(pill.label, "~sampel-palnet")

        openShipPanel(app)
        let longRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(long.shipName),")).firstMatch
        XCTAssertTrue(longRow.waitForExistence(timeout: 5))
        longRow.tap()
        assertFace(pill, label: long.shipName)
        XCTAssertEqual(settledWidth(pill), w2, accuracy: 1)
        XCTAssertEqual(pill.label, "~mister-dozzod-sampel-palnet")
    }

    private func settledWidth(_ element: XCUIElement, timeout: TimeInterval = 6) -> CGFloat {
        let deadline = Date().addingTimeInterval(timeout)
        var last = element.frame.width
        var steady = 0
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 0.2)
            let width = element.frame.width
            steady = abs(width - last) < 0.5 ? steady + 1 : 0
            last = width
            if steady >= 3 { return width }
        }
        XCTFail("pill width never settled")
        return last
    }

    func testDockReorderPersistsAcrossRelaunchAndVoiceOverCanMoveTiles() throws {
        try withShip(chargesJSON: Self.marina, arguments: ["-ryjm.aero.dock-moves"]) { app, ship in
            connect(app, to: ship)
            let groups = app.buttons["Groups"]
            XCTAssertTrue(groups.waitForExistence(timeout: 15))
            expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: groups)
            waitForExpectations(timeout: 5)
            assertDockOrder(["Groups", "Landscape", "Pals", "Seer", "Talk"], in: app)
            drag(groups, onto: app.buttons["Landscape"])
            assertDockOrder(["Landscape", "Groups", "Pals", "Seer", "Talk"], in: app)
            drag(app.buttons["Talk"], by: CGVector(dx: -600, dy: -40))
            assertDockOrder(["Talk", "Landscape", "Groups", "Pals", "Seer"], in: app)
            let moveSeer = element("dock-move-back-seer", in: app)
            XCTAssertTrue(moveSeer.waitForExistence(timeout: 5), "VoiceOver move action was not available\n\(app.debugDescription)")
            XCTAssertEqual(moveSeer.label, "Move left")
            XCTAssertEqual(element("dock-move-forward-talk", in: app).label, "Move right")
            XCTAssertFalse(element("dock-move-back-talk", in: app).exists)
            XCTAssertFalse(element("dock-move-forward-seer", in: app).exists)
            moveSeer.tap()
            assertDockOrder(["Talk", "Landscape", "Groups", "Seer", "Pals"], in: app)
            app.terminate()
            let again = XCUIApplication()
            again.launchArguments = ["-ryjm.aero.dock-moves"]
            again.launch()
            XCTAssertTrue(again.buttons["Seer"].waitForExistence(timeout: 15))
            assertDockOrder(["Talk", "Landscape", "Groups", "Seer", "Pals"], in: again)
            XCTAssertEqual(element("dock-move-forward-seer", in: again).label, "Move right")
            element("dock-move-forward-seer", in: again).tap()
            assertDockOrder(["Talk", "Landscape", "Groups", "Pals", "Seer"], in: again)
            if element("ship-switcher", in: again).isHittable {
                openShipPanel(again)
                element("home-disconnect", in: again).tap()
                XCTAssertTrue(element("ship-url", in: again).waitForExistence(timeout: 10))
            }
            again.terminate()
        }
    }

    func testDockMovesStayOnTheDockWhileTheAppListReordersEveryApp() throws {
        try withShip(chargesJSON: Self.marina, arguments: ["-ryjm.aero.dock-moves"]) { app, ship in
            connect(app, to: ship)
            let groups = app.buttons["Groups"]
            XCTAssertTrue(groups.waitForExistence(timeout: 15))
            expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: groups)
            waitForExpectations(timeout: 5)
            assertDockOrder(["Groups", "Landscape", "Pals", "Seer", "Talk"], in: app)
            XCTAssertTrue(element("dock-move-back-talk", in: app).exists)
            XCTAssertFalse(element("dock-move-forward-talk", in: app).exists, "The last dock tile must not trade places with an app that is off the dock")
            XCTAssertFalse(element("dock-move-back-terminal", in: app).exists)
            drag(groups, by: CGVector(dx: 600, dy: 0))
            assertDockOrder(["Landscape", "Pals", "Seer", "Talk", "Groups"], in: app)
            element("dock-toggle", in: app).tap()
            let terminal = app.buttons["Terminal"]
            XCTAssertTrue(terminal.waitForExistence(timeout: 5))
            reveal(terminal, in: app)
            let talk = app.buttons["Talk"]
            XCTAssertEqual(element("dock-move-forward-groups", in: app).label, "Move down")
            XCTAssertEqual(element("dock-move-back-terminal", in: app).label, "Move up")
            drag(terminal, onto: talk)
            revealAbove(app.buttons["Landscape"], in: app)
            assertListOrder(["Landscape", "Pals", "Seer", "Terminal", "Talk"], in: app)
            let move = element("dock-move-back-terminal", in: app)
            reveal(move, in: app)
            move.tap()
            revealAbove(app.buttons["Landscape"], in: app)
            assertListOrder(["Landscape", "Pals", "Terminal", "Seer", "Talk"], in: app)
            closeApps(in: app)
            assertDockOrder(["Landscape", "Pals", "Terminal", "Seer", "Talk"], in: app)
        }
    }

    func testDockDragFollowsTheFingerRightToLeft() throws {
        try withShip(chargesJSON: Self.marina, arguments: ["-AppleTextDirection", "YES", "-NSForceRightToLeftWritingDirection", "YES"]) { app, ship in
            connect(app, to: ship)
            let groups = app.buttons["Groups"]
            XCTAssertTrue(groups.waitForExistence(timeout: 15))
            expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: groups)
            waitForExpectations(timeout: 5)
            assertDockOrder(["Groups", "Landscape", "Pals", "Seer", "Talk"], in: app, rightToLeft: true)
            drag(groups, onto: app.buttons["Pals"])
            assertDockOrder(["Landscape", "Pals", "Groups", "Seer", "Talk"], in: app, rightToLeft: true)
        }
    }

    func testDraggingARowIntoTheDockSectionPutsItOnTheDock() throws {
        try withShip(chargesJSON: Self.marina, arguments: ["-ryjm.aero.dock-moves"]) { app, ship in
            connect(app, to: ship)
            XCTAssertTrue(app.buttons["Groups"].waitForExistence(timeout: 15))
            assertDockOrder(["Groups", "Landscape", "Pals", "Seer", "Talk"], in: app)
            element("dock-toggle", in: app).tap()
            XCTAssertTrue(element("dock-section-dock", in: app).waitForExistence(timeout: 5))
            XCTAssertTrue(element("dock-section-more", in: app).exists)
            let terminal = element("dock-app-terminal", in: app)
            let seer = element("dock-app-seer", in: app)
            try arrangePanelDrag(terminal, onto: seer, in: app)
            let viewport = app.scrollViews.firstMatch.frame.intersection(app.frame)
            for row in [terminal, seer] {
                XCTAssertTrue(row.isHittable)
                XCTAssertGreaterThan(row.frame.midY, viewport.minY + 70)
                XCTAssertLessThan(row.frame.midY, viewport.maxY - 70)
            }
            drag(terminal, onto: seer)
            closeApps(in: app)
            assertDockOrder(["Groups", "Landscape", "Pals", "Terminal", "Seer"], in: app)
            XCTAssertFalse(element("dock-app-talk", in: app).exists)
            element("dock-toggle", in: app).tap()
            let remove = element("dock-move-undock-terminal", in: app)
            reveal(remove, in: app)
            XCTAssertEqual(remove.label, "Remove from dock")
            remove.tap()
            closeApps(in: app)
            assertDockOrder(["Groups", "Landscape", "Pals", "Seer", "Talk"], in: app)
            XCTAssertFalse(element("dock-app-terminal", in: app).exists)
            element("dock-toggle", in: app).tap()
            let add = element("dock-move-dock-terminal", in: app)
            reveal(add, in: app)
            XCTAssertEqual(add.label, "Add to dock")
            add.tap()
            closeApps(in: app)
            assertDockOrder(["Groups", "Landscape", "Pals", "Seer", "Terminal"], in: app)
            XCTAssertFalse(element("dock-app-talk", in: app).exists)
        }
    }

    func testPanelScrollsOverRowsWithoutReorderingAndStillOpensOnTap() throws {
        try withShip(chargesJSON: Self.quay) { app, ship in
            connect(app, to: ship)
            XCTAssertTrue(app.buttons["Groups"].waitForExistence(timeout: 15))
            assertDockOrder(["Groups", "Landscape", "Pals", "Seer", "Talk"], in: app)
            element("dock-toggle", in: app).tap()
            let groups = element("dock-app-groups", in: app)
            XCTAssertTrue(groups.waitForExistence(timeout: 5))
            let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "dock-app-"))
            let originalOrder = rows.allElementsBoundByIndex.map(\.identifier)
            for velocity in [XCUIGestureVelocity(700), XCUIGestureVelocity(150)] {
                for _ in 0..<3 where !groups.isHittable {
                    app.scrollViews.firstMatch.swipeDown(velocity: .fast)
                }
                XCTAssertTrue(groups.isHittable)
                try waitForSettledFrame(of: groups)
                let before = groups.frame.minY
                let scroll = app.scrollViews.firstMatch
                let viewport = scroll.frame.intersection(app.frame)
                let start = scroll.coordinate(withNormalizedOffset: .zero)
                    .withOffset(CGVector(dx: viewport.midX - scroll.frame.minX, dy: viewport.midY - scroll.frame.minY))
                start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -120)), withVelocity: velocity, thenHoldForDuration: 0.1)
                let deadline = Date().addingTimeInterval(5)
                while groups.frame.minY >= before - 60, Date() < deadline {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.2))
                }
                XCTAssertLessThan(groups.frame.minY, before - 60)
                XCTAssertFalse(element("ship-web", in: app).exists)
                XCTAssertFalse(element("seer-screen", in: app).exists)
                XCTAssertEqual(rows.allElementsBoundByIndex.map(\.identifier), originalOrder)
            }
            let seer = element("dock-app-seer", in: app)
            revealAbove(seer, in: app)
            XCTAssertTrue(seer.isHittable)
            seer.tap()
            XCTAssertTrue(element("seer-screen", in: app).waitForExistence(timeout: 10))
        }
    }

    func testPanelAutoscrollsWhileDraggingNearTheEdge() throws {
        try withShip(chargesJSON: Self.quay) { app, ship in
            connect(app, to: ship)
            XCTAssertTrue(app.buttons["Groups"].waitForExistence(timeout: 15))
            assertDockOrder(["Groups", "Landscape", "Pals", "Seer", "Talk"], in: app)
            element("dock-toggle", in: app).tap()
            let row = element("dock-app-tool-m", in: app)
            reveal(row, in: app)
            for _ in 0..<3 where element("dock-app-talk", in: app).isHittable {
                app.swipeUp(velocity: .slow)
            }
            XCTAssertFalse(element("dock-app-groups", in: app).isHittable)
            XCTAssertFalse(element("dock-app-talk", in: app).isHittable)
            XCTAssertTrue(row.isHittable)
            try waitForSettledFrame(of: row)
            let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "dock-app-"))
            let originalOrder = rows.allElementsBoundByIndex.map(\.identifier)
            let originalIndex = try XCTUnwrap(originalOrder.firstIndex(of: "dock-app-tool-m"))
            XCTAssertEqual(originalOrder.count, 20)
            let header = element("dock-section-dock", in: app)
            XCTAssertFalse(header.isHittable)
            let scroll = app.scrollViews.firstMatch
            let viewport = scroll.frame.intersection(app.frame)
            let start = row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let edge = scroll.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: viewport.midX - scroll.frame.minX, dy: viewport.minY + 12 - scroll.frame.minY))
            start.press(forDuration: 0.9, thenDragTo: edge, withVelocity: 900, thenHoldForDuration: 6)
            XCTAssertTrue(header.waitForExistence(timeout: 2))
            XCTAssertTrue(header.isHittable, "The Dock header did not scroll into view during the edge drag")
            let deadline = Date().addingTimeInterval(8)
            var moved = false
            while Date() < deadline {
                let order = rows.allElementsBoundByIndex.map(\.identifier)
                if let index = order.firstIndex(of: "dock-app-tool-m"), order.count == originalOrder.count, index <= originalIndex - 3 {
                    moved = true
                    break
                }
                Thread.sleep(forTimeInterval: 0.2)
            }
            XCTAssertTrue(moved, "The dragged app did not move at least three rows above its original position")
        }
    }

    private func arrangePanelDrag(_ tile: XCUIElement, onto target: XCUIElement, in app: XCUIApplication) throws {
        let scroll = app.scrollViews.firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 5))
        for _ in 0..<12 {
            let safe = scroll.frame.intersection(app.frame).insetBy(dx: 0, dy: 80)
            if tile.isHittable, target.isHittable, safe.contains(tile.frame), safe.contains(target.frame) {
                try waitForSettledFrame(of: tile)
                let settled = scroll.frame.intersection(app.frame).insetBy(dx: 0, dy: 80)
                if tile.isHittable, target.isHittable, settled.contains(tile.frame), settled.contains(target.frame) { return }
                continue
            }
            let distance = tile.frame.union(target.frame).midY - safe.midY
            let step = max(-140, min(140, distance))
            if abs(step) < 1 {
                Thread.sleep(forTimeInterval: 0.2)
                continue
            }
            let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -step)), withVelocity: 400, thenHoldForDuration: 0.1)
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTFail("The source and target rows did not fit outside the panel's autoscroll bands")
    }

    private func closeApps(in app: XCUIApplication) {
        let close = element("dock-toggle", in: app)
        revealAbove(close, in: app)
        close.tap()
    }

    private func revealAbove(_ element: XCUIElement, in app: XCUIApplication) {
        var tries = 0
        while !element.isHittable, tries < 12 {
            app.swipeDown(velocity: .slow)
            tries += 1
        }
        XCTAssertTrue(element.isHittable, "\(element) stayed off screen")
    }

    private func drag(_ tile: XCUIElement, onto target: XCUIElement) {
        let start = tile.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.9, thenDragTo: end, withVelocity: 240, thenHoldForDuration: 0.3)
    }

    private func drag(_ tile: XCUIElement, by offset: CGVector) {
        let start = tile.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.9, thenDragTo: start.withOffset(offset), withVelocity: 400, thenHoldForDuration: 0.3)
    }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        var tries = 0
        while !element.isHittable, tries < 10 {
            app.swipeUp(velocity: .slow)
            tries += 1
        }
        XCTAssertTrue(element.isHittable, "\(element) stayed off screen")
    }

    private func assertDockOrder(
        _ titles: [String],
        in app: XCUIApplication,
        rightToLeft: Bool = false,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        assertOrder(titles, in: app, file: file, line: line) { first, second in
            rightToLeft ? first.frame.maxX > second.frame.maxX + 1 : first.frame.minX + 1 < second.frame.minX
        }
    }

    private func assertListOrder(
        _ titles: [String],
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        assertOrder(titles, in: app, file: file, line: line) { first, second in
            first.frame.minY + 1 < second.frame.minY
        }
    }

    private func assertOrder(
        _ titles: [String],
        in app: XCUIApplication,
        file: StaticString,
        line: UInt,
        precedes: (XCUIElement, XCUIElement) -> Bool
    ) {
        let deadline = Date().addingTimeInterval(8)
        var matched = false
        while Date() < deadline {
            let buttons = titles.map { app.buttons[$0] }
            let bounds = app.frame
            let ready = buttons.allSatisfy { $0.exists && !$0.frame.isEmpty && bounds.contains($0.frame) }
            if ready, zip(buttons, buttons.dropFirst()).allSatisfy(precedes) {
                matched = true
                break
            }
            Thread.sleep(forTimeInterval: 0.15)
        }
        XCTAssertTrue(matched, "Order \(titles) was \(titles.map { "\($0) \(app.buttons[$0].frame)" })", file: file, line: line)
    }

    func testSignOutBoardsTheOtherSavedShip() throws {
        try withTwoShips { app, zod, nec in
            connect(app, to: zod)
            openShipPanel(app)
            element("ship-add", in: app).tap()
            connect(app, to: nec)
            openShipPanel(app)
            element("home-disconnect", in: app).tap()
            assertFace(element("ship-switcher", in: app), label: "~zod")
            XCTAssertTrue(app.buttons["Groups"].waitForExistence(timeout: 10))
            XCTAssertFalse(app.buttons["Pals"].exists)
            XCTAssertFalse(element("ship-url", in: app).exists)
        }
    }

    private func shipRows(in app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "ship-row-"))
    }

    private func withTwoShips(body: (XCUIApplication, FakeSeerShip, FakeSeerShip) throws -> Void) throws {
        let zodCharges = #"{"initial":{"groups":{"title":"Groups","color":"0xee.ee.ee","href":{"site":"/apps/groups"},"chad":{"site":null}},"seer":{"title":"Seer","color":"0x35.5f.8a","href":{"site":"/apps/seer"},"chad":{"site":null}},"talk":{"title":"Talk","color":"0x3d.4e.5c","href":{"site":"/apps/talk"},"chad":{"site":null}}}}"#
        let necCharges = #"{"initial":{"pals":{"title":"Pals","color":"0x35.5f.8a","href":{"site":"/apps/pals"},"chad":{"site":null}},"terminal":{"title":"Terminal","color":"0x1a.1a.1a","href":{"site":"/apps/terminal"},"chad":{"site":null}}}}"#
        let zod = try FakeSeerShip(shipName: "~zod", chargesJSON: zodCharges)
        defer { zod.stop() }
        let nec = try FakeSeerShip(shipName: "~nec", chargesJSON: necCharges)
        defer { nec.stop() }
        let app = launchIsolatedApp()
        defer {
            app.terminate()
            XCTAssertEqual(zod.pokeCount, 0)
            XCTAssertEqual(nec.pokeCount, 0)
        }
        try body(app, zod, nec)
    }

    private static let viewportPages = #"{"initial":{"#
        + #""cover":{"title":"Cover","color":"0x08.34.3a","href":{"site":"/apps/cover"},"chad":{"site":null}},"#
        + #""plain":{"title":"Plain","color":"0xf4.f1.ea","href":{"site":"/apps/plain"},"chad":{"site":null}},"#
        + #""form":{"title":"Form","color":"0xff.ff.ff","href":{"site":"/apps/form"},"chad":{"site":null}}}}"#

    private static let harbor = #"{"initial":{"#
        + #""seer":{"title":"Seer","color":"0x35.5f.8a","href":{"site":"/apps/seer"},"chad":{"site":null}},"#
        + #""groups":{"title":"Groups","color":"0xee.ee.ee","href":{"site":"/apps/groups"},"chad":{"site":null}},"#
        + #""talk":{"title":"Talk","color":"0x3d.4e.5c","href":{"site":"/apps/talk"},"chad":{"site":null}},"#
        + #""terminal":{"title":"Terminal","color":"0x1a.1a.1a","href":{"site":"/apps/terminal"},"chad":{"site":null}}}}"#

    private static let wharf = #"{"initial":{"#
        + #""seer":{"title":"Seer","color":"0x35.5f.8a","href":{"site":"/apps/seer"},"chad":{"site":null}},"#
        + #""held":{"title":"Held","color":"0x7a.4e.9c","href":{"site":"/apps/held"},"chad":{"site":null}},"#
        + #""late":{"title":"Late","color":"0xc4.6b.3d","href":{"site":"/apps/late"},"chad":{"site":null}},"#
        + #""talk":{"title":"Talk","color":"0x3d.4e.5c","href":{"site":"/apps/talk"},"chad":{"site":null}}}}"#

    private static let voyage = #"{"initial":{"#
        + #""seer":{"title":"Seer","color":"0x35.5f.8a","href":{"site":"/apps/seer"},"chad":{"site":null}},"#
        + #""slow":{"title":"Slow","color":"0x2f.6b.4f","href":{"site":"/apps/slow"},"chad":{"site":null}},"#
        + #""trip":{"title":"Trip","color":"0x8a.3d.35","href":{"site":"/apps/trip"},"chad":{"site":null}}}}"#

    private static let marina = #"{"initial":{"#
        + #""seer":{"title":"Seer","color":"0x35.5f.8a","href":{"site":"/apps/seer"},"chad":{"site":null}},"#
        + #""groups":{"title":"Groups","color":"0xee.ee.ee","href":{"site":"/apps/groups"},"chad":{"site":null}},"#
        + #""landscape":{"title":"Landscape","color":"0xd6.e4.d1","href":{"site":"/apps/landscape"},"chad":{"site":null}},"#
        + #""pals":{"title":"Pals","color":"0xf2.c1.4e","href":{"site":"/apps/pals"},"chad":{"site":null}},"#
        + #""talk":{"title":"Talk","color":"0x3d.4e.5c","href":{"site":"/apps/talk"},"chad":{"site":null}},"#
        + #""terminal":{"title":"Terminal","color":"0x1a.1a.1a","href":{"site":"/apps/terminal"},"chad":{"site":null}},"#
        + #""weather":{"title":"Weather","color":"0x35.5f.8a","href":{"site":"/apps/weather"},"chad":{"site":null}}}}"#

    private static let quay: String = {
        let tools = Array("abcdefghijklmno").map { ("tool-\($0)", "Tool \(String($0).uppercased())") }
        let entries = [("groups", "Groups"), ("landscape", "Landscape"), ("pals", "Pals"), ("seer", "Seer"), ("talk", "Talk")] + tools
        let apps = entries.map { desk, title in
            "\"\(desk)\":{\"title\":\"\(title)\",\"color\":\"0x35.5f.8a\",\"href\":{\"site\":\"/apps/\(desk)\"},\"chad\":{\"site\":null}}"
        }
        return "{\"initial\":{\(apps.joined(separator: ","))}}"
    }()

    private func launchIsolatedApp(arguments: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ryjm.aero.ship", "", "-ryjm.aero.fleet", ""] + arguments
        app.launch()
        return app
    }

    private func withShip(
        minVersion: String = "1.0.0",
        reviewCount: Int = 3,
        stacksJSON: String = FakeSeerShip.stacks,
        chargesJSON: String = FakeSeerShip.charges,
        arguments: [String] = [],
        body: (XCUIApplication, FakeSeerShip) throws -> Void
    ) throws {
        let ship = try FakeSeerShip(minVersion: minVersion, reviewCount: reviewCount, stacksJSON: stacksJSON, chargesJSON: chargesJSON)
        let app = launchIsolatedApp(arguments: arguments)
        defer {
            if element("ship-switcher", in: app).isHittable {
                openShipPanel(app)
                element("home-disconnect", in: app).tap()
                XCTAssertTrue(element("ship-url", in: app).waitForExistence(timeout: 10))
            }
            app.terminate()
            ship.stop()
            XCTAssertEqual(ship.pokeCount, 0, "Browsing and web fallback must never send a poke")
        }
        try body(app, ship)
    }

    private func connect(_ app: XCUIApplication, to ship: FakeSeerShip, file: StaticString = #filePath, line: UInt = #line) {
        connectToFakeShip(app, to: ship, file: file, line: line)
    }

    private func auditOverMovingWater(_ app: XCUIApplication) throws {
        var flagged = false
        try audit(app) { issue in
            print("AUDIT", issue.auditType.rawValue, issue.compactDescription, issue.element?.identifier ?? "", issue.element?.label ?? "", issue.element.map { "\($0.frame)" } ?? "")
            guard issue.element == nil else { return false }
            flagged = true
            return true
        }
        guard flagged else { return }
        Thread.sleep(forTimeInterval: 1)
        try audit(app) { issue in
            print("AUDIT", issue.auditType.rawValue, issue.compactDescription, issue.element?.identifier ?? "", issue.element?.label ?? "", issue.element.map { "\($0.frame)" } ?? "")
            return false
        }
    }

    private func waitForSettledFrame(of element: XCUIElement) throws {
        var last = element.frame
        for _ in 0..<20 {
            Thread.sleep(forTimeInterval: 0.25)
            let next = element.frame
            if next == last, element.isHittable { return }
            last = next
        }
        XCTFail("\(element) never settled")
    }

    private func returnToApps(_ app: XCUIApplication) {
        let back = element("chrome-back", in: app)
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertEqual(back.label, "Apps")
        back.tap()
        XCTAssertTrue(element("ship-switcher", in: app).waitForExistence(timeout: 10))
    }

    private func backInSeer(_ app: XCUIApplication) {
        let back = element("chrome-back", in: app)
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertEqual(back.label, "Back to Seer")
        back.tap()
    }

    private func edgeSwipe(_ app: XCUIApplication) {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.55))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.55)))
    }

    private func openShipPanel(_ app: XCUIApplication) {
        let pill = element("ship-switcher", in: app)
        XCTAssertTrue(pill.waitForExistence(timeout: 5))
        pill.tap()
        XCTAssertTrue(element("ship-switcher-dismiss", in: app).waitForExistence(timeout: 5))
    }

    private func assertViewportEdges(
        _ app: XCUIApplication,
        top topPrefix: String,
        bottom bottomPrefix: String,
        insetsFollowTheObstruction: Bool,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let island = element("chrome-island", in: app)
        XCTAssertTrue(island.waitForExistence(timeout: 10), file: file, line: line)
        let web = element("ship-web", in: app)
        XCTAssertTrue(web.waitForExistence(timeout: 10), file: file, line: line)
        let top = waitForWebMarker(topPrefix, in: app, file: file, line: line)
        let bottom = waitForWebMarker(bottomPrefix, in: app, file: file, line: line)
        let clearance = island.frame.minY > 40 ? CGFloat(20) : 0
        let deadline = Date().addingTimeInterval(10)
        var settled = false
        while Date() < deadline {
            if viewportSettled(app, web: web, island: island, top: top, bottom: bottom, clearance: clearance, insetsFollowTheObstruction: insetsFollowTheObstruction) {
                settled = true
                break
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
        XCTAssertTrue(settled, "\(top.label) \(top.frame) / \(bottom.label) \(bottom.frame) island \(island.frame) web \(web.frame)", file: file, line: line)
        XCTAssertTrue(top.isHittable, file: file, line: line)
        XCTAssertTrue(bottom.isHittable, file: file, line: line)
        XCTAssertGreaterThanOrEqual(top.frame.minX, -0.5, file: file, line: line)
        XCTAssertLessThanOrEqual(top.frame.maxX, app.frame.maxX + 0.5, file: file, line: line)
        XCTAssertGreaterThanOrEqual(bottom.frame.minX, -0.5, file: file, line: line)
        XCTAssertLessThanOrEqual(bottom.frame.maxX, app.frame.maxX + 0.5, file: file, line: line)
    }

    private func viewportSettled(
        _ app: XCUIApplication,
        web: XCUIElement,
        island: XCUIElement,
        top: XCUIElement,
        bottom: XCUIElement,
        clearance: CGFloat,
        insetsFollowTheObstruction: Bool
    ) -> Bool {
        guard web.frame.minY < island.frame.minY, web.frame.maxY >= app.frame.maxY - 1 else { return false }
        guard top.isHittable, bottom.isHittable else { return false }
        guard top.frame.minY >= island.frame.maxY - 0.5, top.frame.minY <= island.frame.maxY + 36 else { return false }
        guard bottom.frame.maxY <= app.frame.maxY - clearance, bottom.frame.minY >= island.frame.maxY else { return false }
        guard let reportedTop = Self.points(in: top.label), let reportedBottom = Self.points(in: bottom.label) else { return false }
        if insetsFollowTheObstruction {
            let expectedTop = island.frame.maxY - web.frame.minY
            return abs(reportedTop - expectedTop) <= 16 && reportedBottom >= clearance
        }
        return reportedTop == 0 && reportedBottom == 0
    }

    private func waitForWebMarker(
        _ prefix: String,
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> XCUIElement {
        let deadline = Date().addingTimeInterval(10)
        let query = NSPredicate(format: "label BEGINSWITH %@", prefix)
        while Date() < deadline {
            for kind in [app.webViews.buttons, app.webViews.staticTexts] {
                let marker = kind.matching(query).firstMatch
                if marker.exists, marker.label.contains("px") { return marker }
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
        let marker = app.webViews.descendants(matching: .any).matching(query).firstMatch
        XCTAssertTrue(marker.exists, "No web marker beginning with \(prefix)", file: file, line: line)
        return marker
    }

    private static func points(in label: String) -> CGFloat? {
        guard let token = label.split(separator: " ").last else { return nil }
        let number = token.hasSuffix("px") ? token.dropLast(2) : token[...]
        return Double(number).map { CGFloat($0) }
    }

    private func openIsland(_ app: XCUIApplication) {
        let island = element("chrome-island", in: app)
        XCTAssertTrue(island.waitForExistence(timeout: 5))
        island.tap()
        XCTAssertTrue(element("chrome-island-dismiss", in: app).waitForExistence(timeout: 5))
    }

    private func audit(_ app: XCUIApplication, _ handler: @escaping (XCUIAccessibilityAuditIssue) throws -> Bool) throws {
        do {
            try app.performAccessibilityAudit(for: .all, handler)
        } catch let error as NSError where error.domain == "com.apple.xcode.xctest.accessibilityAudit" && error.code == -56 {
            try app.performAccessibilityAudit(for: .all, handler)
        }
    }

    private func auditSeer(_ app: XCUIApplication) throws {
        try audit(app) { issue in
            print("AUDIT", issue.auditType.rawValue, issue.compactDescription, issue.element?.identifier ?? "", issue.element?.label ?? "", issue.element.map { "\($0.frame)" } ?? "")
            return false
        }
    }

    private func topBand(of element: XCUIElement) -> Data? {
        guard let image = element.screenshot().image.cgImage,
              let band = image.cropping(to: CGRect(x: 0, y: 0, width: image.width, height: image.height / 4)) else {
            return nil
        }
        return UIImage(cgImage: band).pngData()
    }

    private func assertFace(
        _ face: XCUIElement,
        label: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(face.waitForExistence(timeout: 5), file: file, line: line)
        let matches = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label == %@", label),
            object: face
        )
        XCTAssertEqual(XCTWaiter.wait(for: [matches], timeout: 5), .completed, file: file, line: line)
        XCTAssertEqual(face.label, label, file: file, line: line)
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }
}

@MainActor
func waitForAppearance(_ appearance: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    let probe = app.descendants(matching: .any).matching(identifier: "aero-appearance").firstMatch
    let resolved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", appearance), object: probe)
    XCTAssertEqual(XCTWaiter.wait(for: [resolved], timeout: 10), .completed, "The app never reported the \(appearance) colour scheme", file: file, line: line)
}

@MainActor
func connectToFakeShip(_ app: XCUIApplication, to ship: FakeSeerShip, expectedApp: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
    func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }
    let address = element("ship-url")
    XCTAssertTrue(address.waitForExistence(timeout: 10), file: file, line: line)
    address.tap()
    if let current = address.value as? String, current.hasPrefix("http"), !current.isEmpty {
        address.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
    }
    address.typeText(ship.url.absoluteString)
    let code = element("access-code")
    code.tap()
    code.typeText(ship.code)
    app.buttons["Connect"].tap()
    let face = element("ship-switcher")
    XCTAssertTrue(face.waitForExistence(timeout: 15), file: file, line: line)
    let matches = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", ship.shipName), object: face)
    XCTAssertEqual(XCTWaiter.wait(for: [matches], timeout: 15), .completed, file: file, line: line)
    XCTAssertEqual(face.label, ship.shipName, file: file, line: line)
    XCTAssertTrue(app.buttons[expectedApp ?? (ship.shipName == "~nec" ? "Pals" : "Seer")].waitForExistence(timeout: 15), file: file, line: line)
}
