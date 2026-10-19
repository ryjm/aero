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
            stack.tap()
            let front = element("seer-card-front", in: app)
            XCTAssertTrue(front.waitForExistence(timeout: 10))
            XCTAssertEqual(front.label, "First front")
            front.tap()
            let back = element("seer-card-back", in: app)
            XCTAssertTrue(back.waitForExistence(timeout: 5))
            XCTAssertEqual(back.label, "First back")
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

    private func launchIsolatedApp() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ryjm.aero.ship", ""]
        app.launch()
        return app
    }

    private func withShip(
        minVersion: String = "1.0.0",
        body: (XCUIApplication, FakeSeerShip) throws -> Void
    ) throws {
        let ship = try FakeSeerShip(minVersion: minVersion)
        let app = launchIsolatedApp()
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

    private func returnToApps(_ app: XCUIApplication) {
        let back = app.navigationBars.buttons["Apps"]
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        XCTAssertTrue(app.buttons["Disconnect"].waitForExistence(timeout: 10))
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }
}
