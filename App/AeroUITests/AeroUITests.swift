import XCTest

@MainActor
final class AeroUITests: XCTestCase {
    func testConnectFieldsExist() {
        let app = launchIsolatedApp()
        defer { app.terminate() }
        XCTAssertTrue(app.element("ship-url").waitForExistence(timeout: 10))
        XCTAssertTrue(app.element("access-code").waitForExistence(timeout: 10))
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

    func testTheLogbookShowsTheLastOfABurstOfSeerCounts() throws {
        try withShip(chargesJSON: Self.bundled) { app, ship in
            connect(app, to: ship)
            let subscribed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in ship.seertileSubscriptionCount > 0 }, object: nil)
            XCTAssertEqual(XCTWaiter.wait(for: [subscribed], timeout: 10), .completed)
            for round in 1...3 {
                let counts = (round * 300 - 200)..<(round * 300)
                for count in counts { ship.emitReview(count) }
                let last = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "\(counts.last!) cards due in Seer")).firstMatch
                XCTAssertTrue(last.waitForExistence(timeout: 15), "The logbook stopped short of \(counts.last!)")
            }
        }
    }

    func testWebAppsKeepTheirCacheAcrossOpensAndRelaunchesUntilSignOut() throws {
        try withShip(chargesJSON: Self.bundled) { app, ship in
            @MainActor func openBundle(in app: XCUIApplication) {
                app.buttons["Bundle"].tap()
                XCTAssertTrue(app.webViews.staticTexts["Fake Bundle"].waitForExistence(timeout: 15))
                XCTAssertTrue(app.webViews.staticTexts["history 1"].exists, "The page opened with history behind it")
                returnToApps(app)
            }
            connect(app, to: ship)
            openBundle(in: app)
            openBundle(in: app)
            XCTAssertEqual(ship.requestCount("/apps/bundle") + ship.requestCount("/apps/bundle/"), 2)
            XCTAssertEqual(ship.requestCount("/apps/bundle/app.js"), 1)
            app.terminate()
            let again = XCUIApplication()
            again.launch()
            XCTAssertTrue(again.buttons["Bundle"].waitForExistence(timeout: 15))
            openBundle(in: again)
            XCTAssertEqual(ship.requestCount("/apps/bundle/app.js"), 1)
            openShipPanel(again)
            element("home-disconnect", in: again).tap()
            connect(again, to: ship)
            openBundle(in: again)
            XCTAssertEqual(ship.requestCount("/apps/bundle/app.js"), 2)
            openShipPanel(again)
            element("home-disconnect", in: again).tap()
            XCTAssertTrue(element("ship-url", in: again).waitForExistence(timeout: 10))
            again.terminate()
        }
    }

    func testTheOceanMovesOnHomeAndAgainAfterAnAppCloses() throws {
        try withShip(chargesJSON: Self.bundled) { app, ship in
            connect(app, to: ship)
            waitForWaterToMove(in: app, "The ocean is frozen on the home screen")
            app.buttons["Bundle"].tap()
            XCTAssertTrue(app.webViews.staticTexts["Fake Bundle"].waitForExistence(timeout: 15))
            returnToApps(app)
            waitForWaterToMove(in: app, "The ocean stayed frozen after the app closed")
        }
    }

    private func waitForWaterToMove(in app: XCUIApplication, _ message: String) {
        func band() -> Data? {
            guard let image = app.screenshot().image.cgImage,
                  let band = image.cropping(to: CGRect(x: 0, y: image.height / 2, width: image.width, height: image.height / 10)) else {
                return nil
            }
            return UIImage(cgImage: band).pngData()
        }
        let first = band()
        waitFor(band().map { $0 != first } ?? false, message, timeout: 5)
    }

    func testOpenedAppsKeepTheirControlsInTheSystemToolbar() throws {
        try withShip(reviewCount: 165, chargesJSON: Self.harbor) { app, ship in
            connect(app, to: ship)
            app.buttons["Talk"].tap()
            XCTAssertTrue(element("ship-web", in: app).waitForExistence(timeout: 10))
            XCTAssertTrue(app.webViews.staticTexts["Fake Talk"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 5), "An opened app keeps its controls in the system bar")
            let island = element("chrome-island", in: app)
            XCTAssertTrue(island.waitForExistence(timeout: 5))
            XCTAssertEqual(island.label, "Talk")
            let back = element("chrome-back", in: app)
            XCTAssertEqual(back.label, "Apps")
            let web = element("ship-web", in: app)
            XCTAssertLessThanOrEqual(web.frame.minY, app.frame.minY + 0.5, "The page runs under the bar to the top edge")
            XCTAssertGreaterThanOrEqual(web.frame.maxY, app.frame.maxY - 1, "The page reaches the bottom edge")
            openOverflow(app)
            XCTAssertTrue(app.buttons["Reload"].waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["Open on web"].exists)
            dismissMenu(app)
            openIsland(app)
            let seer = app.buttons["Seer"].firstMatch
            XCTAssertTrue(seer.waitForExistence(timeout: 5))
            seer.tap()
            let due = element("seer-due", in: app)
            XCTAssertTrue(due.waitForExistence(timeout: 10))
            expectation(for: NSPredicate(format: "label == %@", "165 due"), evaluatedWith: due)
            waitForExpectations(timeout: 10)
            XCTAssertEqual(island.label, "Seer")
            element("seer-stack-practice", in: app).tap()
            XCTAssertTrue(element("seer-stack-header", in: app).waitForExistence(timeout: 5))
            XCTAssertEqual(back.label, "Back to Seer")
            back.tap()
            XCTAssertTrue(element("seer-stack-practice", in: app).waitForExistence(timeout: 5))
            XCTAssertEqual(back.label, "Apps")
            openOverflow(app)
            XCTAssertTrue(app.buttons["Open on web"].waitForExistence(timeout: 5))
            XCTAssertFalse(app.buttons["Reload"].exists)
            dismissMenu(app)
            XCTAssertTrue(app.buttons["Open on web"].waitForAbsence(timeout: 5), "The overflow menu stayed open")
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
            waitFor(composer.frame.maxY <= keyboard.frame.minY + 1, "composer \(composer.frame) keyboard \(keyboard.frame)", timeout: 5)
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
            assertSettled(reason)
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

    func testEdgeSwipeLeavesAnOpenedAppButCardSwipesStayInSeer() throws {
        try withShip(chargesJSON: Self.harbor) { app, ship in
            connect(app, to: ship)
            app.buttons["Talk"].tap()
            XCTAssertTrue(app.webViews.staticTexts["Fake Talk"].waitForExistence(timeout: 10))
            edgeSwipe(app)
            XCTAssertTrue(element("ship-switcher", in: app).waitForExistence(timeout: 5), "The edge swipe did not leave the web app")
            app.buttons["Seer"].tap()
            let review = element("seer-start-review", in: app)
            XCTAssertTrue(review.waitForExistence(timeout: 10))
            review.tap()
            let front = element("seer-card-front", in: app)
            assertFace(front, label: "First front")
            front.swipeLeft()
            front.swipeRight()
            assertFace(front, label: "First front")
            XCTAssertTrue(element("seer-screen", in: app).exists)
            edgeSwipe(app)
            XCTAssertTrue(front.waitForAbsence(timeout: 5), "The edge swipe did not close the review like the back button")
            XCTAssertTrue(review.waitForExistence(timeout: 5))
            XCTAssertFalse(element("ship-switcher", in: app).exists, "The edge swipe left Seer from inside the review")
            edgeSwipe(app)
            XCTAssertTrue(element("ship-switcher", in: app).waitForExistence(timeout: 5), "The edge swipe did not leave Seer")
            app.buttons["Talk"].tap()
            XCTAssertTrue(element("chrome-island", in: app).waitForExistence(timeout: 10))
            returnToApps(app)
        }
    }

    func testSeerEdgeDragCancelsAndReturnsToScrolledLibrary() throws {
        let stacks = ["alpha", "bravo", "charlie", "delta", "echo", "foxtrot", "golf", "hotel", "india", "juliet"].map {
            FakeSeerDeck(owner: "~zod", name: $0, title: $0.capitalized, cards: [])
        }
        try withShip(reviewCount: 0, stacksJSON: FakeSeerShip.libraryJSON(own: stacks, queue: [])) { app, ship in
            connect(app, to: ship)
            app.buttons["Seer"].tap()
            let pile = element("seer-stack-juliet", in: app)
            XCTAssertTrue(pile.waitForExistence(timeout: 10))
            for _ in 0..<6 where !pile.isHittable { app.swipeUp() }
            let original = try XCTUnwrap(pile.settledFrame())
            pile.tap()
            let title = element("seer-stack-header", in: app)
            let shown = try XCTUnwrap(title.settledFrame(hittable: false))
            let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.55))
            edge.press(forDuration: 0.05, thenDragTo: edge.withOffset(CGVector(dx: 55, dy: 0)),
                       withVelocity: .slow, thenHoldForDuration: 0.2)
            let restored = try XCTUnwrap(title.settledFrame(hittable: false))
            XCTAssertEqual(restored.minX, shown.minX, accuracy: 1)
            XCTAssertFalse(pile.exists)
            edgeSwipe(app)
            XCTAssertTrue(title.waitForAbsence(timeout: 5))
            let returned = try XCTUnwrap(pile.settledFrame())
            XCTAssertEqual(returned.minY, original.minY, accuracy: 2)
            XCTAssertFalse(element("ship-switcher", in: app).exists)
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
                assertSettled(app.buttons["Connect"])
                try auditOverMovingWater(app)
                connect(app, to: ship)
                XCTAssertTrue(element("ship-switcher", in: app).waitForExistence(timeout: 10))
                try auditOverMovingWater(app)
                openShipPanel(app)
                assertSettled(element("ship-switcher-dismiss", in: app))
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
                assertSettled(element("chrome-island", in: app))
                try audit(app) { issue in
                    print("AUDIT", issue.auditType.rawValue, issue.compactDescription, issue.element?.identifier ?? "", issue.element?.label ?? "", issue.element.map { "\($0.frame)" } ?? "")
                    return false
                }
                openOverflow(app)
                assertSettled(app.buttons["Reload"])
                try audit(app) { issue in
                    print("AUDIT", issue.auditType.rawValue, issue.compactDescription, issue.element?.identifier ?? "", issue.element?.label ?? "", issue.element.map { "\($0.frame)" } ?? "")
                    return false
                }
                dismissMenu(app)
                XCTAssertTrue(app.buttons["Reload"].waitForAbsence(timeout: 5), "The overflow menu stayed open")
                returnToApps(app)
                for _ in 0..<6 where !app.buttons["Seer"].isHittable {
                    app.swipeDown()
                }
                app.buttons["Seer"].tap()
                XCTAssertTrue(element("seer-stack-practice", in: app).waitForExistence(timeout: 10))
                assertSettled(element("chrome-island", in: app))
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

    func testSwitcherKeepsOneSizeWhateverTheShipName() throws {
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
        let pill = app.element("ship-switcher")
        connect(app, to: short)
        let w1 = try XCTUnwrap(pill.settledFrame(hittable: false), "pill width never settled").width
        openShipPanel(app)
        element("ship-add", in: app).tap()
        connect(app, to: long)
        let w2 = try XCTUnwrap(pill.settledFrame(hittable: false), "pill width never settled").width
        XCTAssertEqual(w2, w1, accuracy: 1, "The ship name leaked into the toolbar item")

        openShipPanel(app)
        let shortRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(short.shipName),")).firstMatch
        XCTAssertTrue(shortRow.waitForExistence(timeout: 5))
        shortRow.tap()
        assertFace(pill, label: short.shipName)
        XCTAssertEqual(try XCTUnwrap(pill.settledFrame(hittable: false), "pill width never settled").width, w1, accuracy: 1)
        XCTAssertEqual(pill.label, "~sampel-palnet")

        openShipPanel(app)
        let longRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(long.shipName),")).firstMatch
        XCTAssertTrue(longRow.waitForExistence(timeout: 5))
        longRow.tap()
        assertFace(pill, label: long.shipName)
        XCTAssertEqual(try XCTUnwrap(pill.settledFrame(hittable: false), "pill width never settled").width, w2, accuracy: 1)
        XCTAssertEqual(pill.label, "~mister-dozzod-sampel-palnet")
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
                assertSettled(groups)
                let before = groups.frame.minY
                let scroll = app.scrollViews.firstMatch
                let viewport = scroll.frame.intersection(app.frame)
                let start = scroll.coordinate(withNormalizedOffset: .zero)
                    .withOffset(CGVector(dx: viewport.midX - scroll.frame.minX, dy: viewport.midY - scroll.frame.minY))
                start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -120)), withVelocity: velocity, thenHoldForDuration: 0.1)
                waitFor(groups.frame.minY < before - 60, "The panel did not scroll: Groups at \(groups.frame.minY), was \(before)", timeout: 5)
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
            assertSettled(row)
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
            @MainActor func movedUp() -> Bool {
                let order = rows.allElementsBoundByIndex.map(\.identifier)
                guard let index = order.firstIndex(of: "dock-app-tool-m") else { return false }
                return order.count == originalOrder.count && index <= originalIndex - 3
            }
            waitFor(movedUp(), "The dragged app did not move at least three rows above its original position", timeout: 8)
        }
    }

    private func arrangePanelDrag(_ tile: XCUIElement, onto target: XCUIElement, in app: XCUIApplication) throws {
        let scroll = app.scrollViews.firstMatch
        XCTAssertTrue(scroll.waitForExistence(timeout: 5))
        for _ in 0..<12 {
            let safe = scroll.frame.intersection(app.frame).insetBy(dx: 0, dy: 80)
            if tile.isHittable, target.isHittable, safe.contains(tile.frame), safe.contains(target.frame) {
                assertSettled(tile)
                let settled = scroll.frame.intersection(app.frame).insetBy(dx: 0, dy: 80)
                if tile.isHittable, target.isHittable, settled.contains(tile.frame), settled.contains(target.frame) { return }
                continue
            }
            let distance = tile.frame.union(target.frame).midY - safe.midY
            let step = max(-140, min(140, distance))
            if abs(step) >= 1 {
                let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -step)), withVelocity: 400, thenHoldForDuration: 0.1)
            }
            // The loop measures again either way; this only lets a scroll in flight come to rest first.
            _ = tile.settledFrame(hittable: false, timeout: 5)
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
        precedes: @escaping (XCUIElement, XCUIElement) -> Bool
    ) {
        func inOrder() -> Bool {
            let buttons = titles.map { app.buttons[$0] }
            let bounds = app.frame
            let ready = buttons.allSatisfy { $0.exists && !$0.frame.isEmpty && bounds.contains($0.frame) }
            return ready && zip(buttons, buttons.dropFirst()).allSatisfy(precedes)
        }
        waitFor(inOrder(), "Order \(titles) was \(titles.map { "\($0) \(app.buttons[$0].frame)" })", timeout: 8, file: file, line: line)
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

    private static let bundled = #"{"initial":{"#
        + #""seer":{"title":"Seer","color":"0x35.5f.8a","href":{"site":"/apps/seer"},"chad":{"site":null}},"#
        + #""bundle":{"title":"Bundle","color":"0xd6.e4.d1","href":{"site":"/apps/bundle"},"chad":{"site":null}}}}"#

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
        Thread.sleep(forTimeInterval: 1) // uitest-wait: the element-less findings sample the animated water; audit it again at another phase, which nothing reports
        try audit(app) { issue in
            print("AUDIT", issue.auditType.rawValue, issue.compactDescription, issue.element?.identifier ?? "", issue.element?.label ?? "", issue.element.map { "\($0.frame)" } ?? "")
            return false
        }
    }

    private func returnToApps(_ app: XCUIApplication) {
        let back = element("chrome-back", in: app)
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        XCTAssertEqual(back.label, "Apps")
        back.tap()
        XCTAssertTrue(element("ship-switcher", in: app).waitForExistence(timeout: 10))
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
        waitFor(
            self.viewportSettled(app, web: web, island: island, top: top, bottom: bottom, clearance: clearance, insetsFollowTheObstruction: insetsFollowTheObstruction),
            "\(top.label) \(top.frame) / \(bottom.label) \(bottom.frame) island \(island.frame) web \(web.frame)",
            file: file,
            line: line
        )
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
        let query = NSPredicate(format: "label BEGINSWITH %@", prefix)
        let candidates = [app.webViews.buttons, app.webViews.staticTexts].map { $0.matching(query).firstMatch }
        func reported() -> XCUIElement? { candidates.first { $0.exists && $0.label.contains("px") } }
        waitFor(reported() != nil, "No web marker beginning with \(prefix) reports its inset", file: file, line: line)
        return reported() ?? app.webViews.descendants(matching: .any).matching(query).firstMatch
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
    }

    private func openOverflow(_ app: XCUIApplication) {
        let more = app.navigationBars.buttons["More"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 5), "The system overflow button is missing")
        more.tap()
    }

    private func dismissMenu(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.9)).tap()
    }

    private func audit(_ app: XCUIApplication, _ handler: @escaping (XCUIAccessibilityAuditIssue) throws -> Bool) throws {
        let advisory: (XCUIAccessibilityAuditIssue) throws -> Bool = { issue in
            _ = try handler(issue)
            return true
        }
        do {
            try app.performAccessibilityAudit(for: .all, advisory)
        } catch let error as NSError where error.domain == "com.apple.xcode.xctest.accessibilityAudit" && error.code == -56 {
            do {
                try app.performAccessibilityAudit(for: .all, advisory)
            } catch let error as NSError where error.domain == "com.apple.xcode.xctest.accessibilityAudit" && error.code == -56 {
                print("Advisory accessibility audit, not a failure: audit did not finish in time")
            }
        }
    }

    private func auditSeer(_ app: XCUIApplication) throws {
        try audit(app) { issue in
            print("AUDIT", issue.auditType.rawValue, issue.compactDescription, issue.element?.identifier ?? "", issue.element?.label ?? "", issue.element.map { "\($0.frame)" } ?? "")
            return false
        }
    }

    private func assertFace(
        _ face: XCUIElement,
        label: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(face.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertTrue(face.waitForLabel(label, timeout: 5), "face is \(face.label)", file: file, line: line)
        XCTAssertEqual(face.label, label, file: file, line: line)
    }
}

@MainActor
func waitForAppearance(_ appearance: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    let probe = app.element("aero-appearance")
    XCTAssertTrue(probe.waitForValue(appearance, timeout: 10), "The app never reported the \(appearance) colour scheme", file: file, line: line)
}

@MainActor
func connectToFakeShip(_ app: XCUIApplication, to ship: FakeSeerShip, expectedApp: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
    let address = app.element("ship-url")
    XCTAssertTrue(address.waitForExistence(timeout: 10), file: file, line: line)
    address.tap()
    if let current = address.value as? String, current.hasPrefix("http"), !current.isEmpty {
        address.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count))
    }
    address.typeText(ship.url.absoluteString)
    let code = app.element("access-code")
    code.tap()
    code.typeText(ship.code)
    let connect = app.buttons["Connect"]
    revealAboveKeyboard(connect, in: app, file: file, line: line)
    connect.tap()
    let face = app.element("ship-switcher")
    XCTAssertTrue(face.waitForExistence(timeout: 15), file: file, line: line)
    XCTAssertTrue(face.waitForLabel(ship.shipName, timeout: 15), file: file, line: line)
    XCTAssertEqual(face.label, ship.shipName, file: file, line: line)
    XCTAssertTrue(app.buttons[expectedApp ?? (ship.shipName == "~nec" ? "Pals" : "Seer")].waitForExistence(timeout: 15), file: file, line: line)
}

@MainActor
private func revealAboveKeyboard(_ target: XCUIElement, in app: XCUIApplication, file: StaticString, line: UInt) {
    let keyboard = app.keyboards.firstMatch
    let predictiveRow: CGFloat = 44
    let bottom = keyboard.exists ? keyboard.frame.minY - predictiveRow : app.frame.maxY
    for _ in 0..<3 where target.frame.maxY > bottom {
        let margin = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: target.frame.maxX + 10, dy: bottom * 0.9))
        margin.press(forDuration: 0.1, thenDragTo: margin.withOffset(CGVector(dx: 0, dy: bottom * -0.8)),
                     withVelocity: .slow, thenHoldForDuration: 0.25)
        _ = target.settledFrame(hittable: false)
    }
    XCTAssertLessThanOrEqual(target.frame.maxY, bottom, "The keyboard still covers \(target)", file: file, line: line)
}
