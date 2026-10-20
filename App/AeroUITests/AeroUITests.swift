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
            app.navigationBars.buttons["Seer"].tap()
            XCTAssertTrue(stack.waitForExistence(timeout: 5))
            expectation(for: liveCount, evaluatedWith: due)
            waitForExpectations(timeout: 10)
            stack.tap()
            XCTAssertTrue(front.waitForExistence(timeout: 5))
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
            app.navigationBars.buttons["Seer"].tap()
            XCTAssertTrue(stack.waitForExistence(timeout: 5))
            expectation(for: NSPredicate(format: "label == %@", "\(updatedCount) due"), evaluatedWith: due)
            waitForExpectations(timeout: 10)
            XCTAssertEqual(ship.stacksRequestCount, 1)
            XCTAssertEqual(ship.channelActions.filter {
                $0.name == "subscribe" && $0.app == "seer" && $0.path == "/seertile"
            }.count, 1)
            returnToApps(app)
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
            app.navigationBars.buttons["Seer"].tap()
            XCTAssertTrue(secondStack.waitForExistence(timeout: 5))
            secondStack.tap()
            assertFace(front, label: "Third front")
            app.navigationBars.buttons["Seer"].tap()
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
            app.navigationBars.buttons["Seer"].tap()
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
            app.navigationBars.buttons["Seer"].tap()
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
            app.navigationBars.buttons["Seer"].tap()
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
            app.navigationBars.buttons["Seer"].tap()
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

    func testHomeLeadsWithTheShipAndListsEveryAppAsAButton() throws {
        try withShip(chargesJSON: Self.harbor) { app, ship in
            connect(app, to: ship)
            XCTAssertTrue(app.staticTexts["~zod"].waitForExistence(timeout: 10))
            XCTAssertTrue(app.staticTexts["~zod"].isHittable)
            for title in ["Groups", "Seer", "Talk", "Terminal"] {
                XCTAssertTrue(app.buttons[title].exists, "\(title) is not a button")
            }
            XCTAssertLessThan(app.buttons["Groups"].frame.minY, app.buttons["Seer"].frame.minY)
            XCTAssertLessThan(app.buttons["Seer"].frame.minY, app.buttons["Talk"].frame.minY)
            XCTAssertTrue(app.buttons["Disconnect"].isHittable)
            app.buttons["Talk"].tap()
            XCTAssertTrue(element("ship-web", in: app).waitForExistence(timeout: 10))
            returnToApps(app)
            XCTAssertTrue(app.staticTexts["~zod"].waitForExistence(timeout: 5))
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
            let reason = app.staticTexts["That code was rejected."]
            XCTAssertTrue(reason.waitForExistence(timeout: 10))
            XCTAssertEqual(address.value as? String, ship.url.absoluteString)
            if app.keyboards.firstMatch.exists {
                app.typeText("\n")
            }
            let keyboardGone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.keyboards.firstMatch)
            XCTAssertEqual(XCTWaiter().wait(for: [keyboardGone], timeout: 5), .completed)
            try waitForSettledFrame(of: reason)
            try app.performAccessibilityAudit()
        }
    }

    func testConnectAndHomePassTheAuditInLightDarkAndLargestText() throws {
        let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        for (appearance, arguments) in [(XCUIDevice.Appearance.light, []), (.dark, []), (.light, largest)] {
            XCUIDevice.shared.appearance = appearance
            defer { XCUIDevice.shared.appearance = .light }
            try withShip(chargesJSON: Self.harbor, arguments: arguments) { app, ship in
                XCTAssertTrue(element("ship-url", in: app).waitForExistence(timeout: 10))
                try app.performAccessibilityAudit()
                connect(app, to: ship)
                XCTAssertTrue(app.staticTexts["~zod"].waitForExistence(timeout: 10))
                try app.performAccessibilityAudit { issue in
                    issue.auditType == .dynamicType && issue.element?.identifier == "home-disconnect"
                }
                if !arguments.isEmpty {
                    let terminal = app.buttons["Terminal"]
                    for _ in 0..<6 where !terminal.isHittable {
                        app.swipeUp()
                    }
                    XCTAssertTrue(terminal.isHittable, "The last app is unreachable at the largest text size")
                }
            }
        }
    }

    private static let harbor = #"{"initial":{"#
        + #""seer":{"title":"Seer","color":"0x35.5f.8a","href":{"site":"/apps/seer"},"chad":{"site":null}},"#
        + #""groups":{"title":"Groups","color":"0xee.ee.ee","href":{"site":"/apps/groups"},"chad":{"site":null}},"#
        + #""talk":{"title":"Talk","color":"0x3d.4e.5c","href":{"site":"/apps/talk"},"chad":{"site":null}},"#
        + #""terminal":{"title":"Terminal","color":"0x1a.1a.1a","href":{"site":"/apps/terminal"},"chad":{"site":null}}}}"#

    private func launchIsolatedApp(arguments: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ryjm.aero.ship", ""] + arguments
        app.launch()
        return app
    }

    private func withShip(
        minVersion: String = "1.0.0",
        stacksJSON: String = FakeSeerShip.stacks,
        chargesJSON: String = FakeSeerShip.charges,
        arguments: [String] = [],
        body: (XCUIApplication, FakeSeerShip) throws -> Void
    ) throws {
        let ship = try FakeSeerShip(minVersion: minVersion, stacksJSON: stacksJSON, chargesJSON: chargesJSON)
        let app = launchIsolatedApp(arguments: arguments)
        defer {
            if app.buttons["Disconnect"].isHittable {
                app.buttons["Disconnect"].tap()
                XCTAssertTrue(element("ship-url", in: app).waitForExistence(timeout: 10))
            }
            app.terminate()
            ship.stop()
            XCTAssertEqual(ship.pokeCount, 0, "Browsing and web fallback must never send a poke")
        }
        try body(app, ship)
    }

    private func connect(_ app: XCUIApplication, to ship: FakeSeerShip) {
        let address = element("ship-url", in: app)
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        address.tap()
        address.typeText(ship.url.absoluteString)
        let code = element("access-code", in: app)
        code.tap()
        code.typeText(ship.code)
        app.buttons["Connect"].tap()
        XCTAssertTrue(app.buttons["Seer"].waitForExistence(timeout: 15))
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
        let back = app.navigationBars.buttons["Apps"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        XCTAssertTrue(app.buttons["Disconnect"].waitForExistence(timeout: 10))
    }

    private func auditSeer(_ app: XCUIApplication) throws {
        try app.performAccessibilityAudit { issue in
            guard issue.auditType == .dynamicType,
                  let element = issue.element,
                  element.elementType == .button else { return false }
            return ["seer-toolbar-web", "seer-toolbar-back"].contains(element.identifier)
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
