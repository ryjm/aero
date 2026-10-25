import XCTest

@MainActor
final class ConnectionFormTests: XCTestCase {
    func testInvalidAddressPreservesCodeAndExplainsCorrection() throws {
        let ship = try FakeSeerShip()
        let app = launch()
        defer { app.terminate(); ship.stop() }
        let address = app.textFields["ship-url"]
        let code = app.secureTextFields["access-code"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        address.tap()
        address.typeText("not-a-url")
        code.tap()
        code.typeText(ship.code)
        app.buttons["Connect"].tap()
        XCTAssertTrue(app.staticTexts["ship-url-error"].waitForExistence(timeout: 5))
        address.tap()
        address.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "not-a-url".count))
        address.typeText(ship.url.absoluteString)
        app.buttons["Connect"].tap()
        XCTAssertTrue(app.buttons["ship-switcher"].waitForExistence(timeout: 15))
    }

    func testEmptyCodeExplainsHowToContinue() throws {
        let ship = try FakeSeerShip()
        let app = launch()
        defer { app.terminate(); ship.stop() }
        let address = app.textFields["ship-url"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        address.tap()
        address.typeText(ship.url.absoluteString)
        app.buttons["Connect"].tap()
        XCTAssertTrue(app.staticTexts["access-code-error"].waitForExistence(timeout: 5))
        let code = app.secureTextFields["access-code"]
        code.tap()
        code.typeText(ship.code)
        app.buttons["Connect"].tap()
        XCTAssertTrue(app.buttons["ship-switcher"].waitForExistence(timeout: 15))
    }

    func testUnreachableShipKeepsCodeForCorrectedAddress() throws {
        let ship = try FakeSeerShip()
        let app = launch()
        defer { app.terminate(); ship.stop() }
        let address = app.textFields["ship-url"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        address.tap()
        address.typeText("http://127.0.0.1:1")
        let code = app.secureTextFields["access-code"]
        code.tap()
        code.typeText(ship.code)
        app.buttons["Connect"].tap()
        XCTAssertTrue(app.staticTexts["connection-error"].waitForExistence(timeout: 15))
        address.tap()
        address.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "http://127.0.0.1:1".count))
        address.typeText(ship.url.absoluteString)
        app.buttons["Connect"].tap()
        XCTAssertTrue(app.buttons["ship-switcher"].waitForExistence(timeout: 15))
    }

    func testKeyboardMovesToCodeAndConnects() throws {
        let ship = try FakeSeerShip()
        let app = launch()
        defer { app.terminate(); ship.stop() }
        let address = app.textFields["ship-url"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        address.tap()
        address.typeText(ship.url.absoluteString + "\n")
        app.typeText(ship.code + "\n")
        XCTAssertTrue(app.buttons["ship-switcher"].waitForExistence(timeout: 15))
    }

    func testRejectedSavedShipCanReturnToSwitcher() throws {
        let first = try FakeSeerShip()
        let second = try FakeSeerShip(shipName: "~nec")
        let app = launch()
        defer { app.terminate(); first.stop(); second.stop() }
        connectToFakeShip(app, to: first)
        app.buttons["ship-switcher"].tap()
        app.buttons["ship-add"].tap()
        connectToFakeShip(app, to: second, expectedApp: "Seer")
        app.buttons["ship-switcher"].tap()
        app.buttons["ship-row-1"].tap()
        let firstReady = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == '~zod'"), object: app.buttons["ship-switcher"])
        XCTAssertEqual(XCTWaiter.wait(for: [firstReady], timeout: 15), .completed)
        second.rejectLogins()
        app.buttons["ship-switcher"].tap()
        app.buttons["ship-row-1"].tap()
        let recovery = app.buttons["ship-retry"]
        XCTAssertTrue(recovery.waitForExistence(timeout: 15))
        recovery.tap()
        XCTAssertTrue(app.buttons["connect-cancel"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.textFields["ship-url"].value as? String, second.url.absoluteString)
        app.buttons["connect-cancel"].tap()
        XCTAssertTrue(app.buttons["ship-switcher"].waitForExistence(timeout: 5))
        app.buttons["ship-switcher"].tap()
        app.buttons["ship-row-1"].tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == '~zod'"), object: app.buttons["ship-switcher"])], timeout: 15), .completed)
    }

    private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ryjm.aero.ship", "", "-ryjm.aero.fleet", ""]
        app.launch()
        return app
    }
}
