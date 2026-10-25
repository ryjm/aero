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
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "http://127.0.0.1:1".count))
        app.typeText(ship.url.absoluteString)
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
        second.setRejectsLogins(true)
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
        app.buttons["ship-add"].tap()
        XCTAssertTrue(app.textFields["ship-url"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["connection-error"].exists)
        app.buttons["connect-cancel"].tap()
        XCTAssertTrue(recovery.waitForExistence(timeout: 10))
        second.setRejectsLogins(false)
        recovery.tap()
        let code = app.secureTextFields["access-code"]
        XCTAssertTrue(code.waitForExistence(timeout: 5))
        code.tap()
        code.typeText(second.code)
        app.buttons["Connect"].tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == '~nec'"), object: app.buttons["ship-switcher"])], timeout: 15), .completed)
        XCTAssertTrue(app.buttons["Seer"].waitForExistence(timeout: 15))
        app.buttons["ship-switcher"].tap()
        app.buttons["ship-row-1"].tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == '~zod'"), object: app.buttons["ship-switcher"])], timeout: 15), .completed)
    }

    func testSavedShipDiscoveryDoesNotEraseAddShipDraft() throws {
        let first = try FakeSeerShip()
        let second = try FakeSeerShip(shipName: "~nec")
        let app = launch()
        defer { app.terminate(); first.stop(); second.stop() }
        connectToFakeShip(app, to: first)
        app.terminate()
        first.setPage("/~/scry/docket/charges.json", .held)
        let subscriptions = first.channelActions.filter { $0.name == "subscribe" && $0.path == "/seertile" }.count
        app.launchArguments = []
        app.launch()
        let waiting = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            first.isHolding("/~/scry/docket/charges.json")
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [waiting], timeout: 15), .completed)
        XCTAssertTrue(app.buttons["ship-switcher"].waitForExistence(timeout: 10))
        app.buttons["ship-switcher"].tap()
        app.buttons["ship-add"].tap()
        let address = app.textFields["ship-url"]
        let code = app.secureTextFields["access-code"]
        XCTAssertTrue(address.waitForExistence(timeout: 5))
        address.tap()
        address.typeText(second.url.absoluteString)
        code.tap()
        code.typeText(second.code)
        first.setPage("/~/scry/docket/charges.json", nil)
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            first.channelActions.filter { $0.name == "subscribe" && $0.path == "/seertile" }.count > subscriptions
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [loaded], timeout: 15), .completed)
        XCTAssertEqual(address.value as? String, second.url.absoluteString)
        XCTAssertNotEqual(code.value as? String, code.placeholderValue)
        XCTAssertEqual((code.value as? String)?.count, second.code.count)
        app.buttons["Connect"].tap()
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == '~nec'"), object: app.buttons["ship-switcher"])], timeout: 15), .completed)
    }

    func testRejectedCodeReturnsKeyboardFocusForCorrection() throws {
        let ship = try FakeSeerShip()
        let app = launch()
        defer { app.terminate(); ship.stop() }
        let address = app.textFields["ship-url"]
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        address.tap()
        address.typeText(ship.url.absoluteString + "\n")
        app.typeText("wrong-code\n")
        XCTAssertTrue(app.staticTexts["connection-error"].waitForExistence(timeout: 15))
        app.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: "wrong-code".count))
        app.typeText(ship.code + "\n")
        XCTAssertTrue(app.buttons["ship-switcher"].waitForExistence(timeout: 15))
    }

    private func launch() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ryjm.aero.ship", "", "-ryjm.aero.fleet", ""]
        app.launch()
        return app
    }
}
