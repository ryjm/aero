import XCTest

@MainActor
final class TallyUITests: XCTestCase {
    func testNativeAndWebShareTheShipsCount() throws {
        let env = ProcessInfo.processInfo.environment
        guard let port = env["AERO_TALLY_PORT"].flatMap(UInt16.init), let file = env["AERO_TALLY_CODE_FILE"] else {
            throw XCTSkip("Run Examples/Tally/run.py --ui-test with a simulator UDID.")
        }
        let code = try String(contentsOfFile: file, encoding: .utf8)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ryjm.aero.ship", "", "-ryjm.aero.fleet", ""]
        app.launch()
        defer { app.terminate() }
        let address = app.element("ship-url")
        XCTAssertTrue(address.waitForExistence(timeout: 10))
        address.tap()
        address.typeText("http://127.0.0.1:\(port)")
        let password = app.element("access-code")
        password.tap()
        password.typeText(code)
        app.buttons["Connect"].tap()

        let tally = app.element("dock-app-tally")
        assertSettled(tally)
        capture("Apps", app)
        tally.tap()
        let count = app.staticTexts["Count"]
        XCTAssertTrue(count.waitForValue("0", timeout: 15))
        app.buttons["Add 1"].tap()
        XCTAssertTrue(count.waitForValue("1", timeout: 10))
        capture("Native", app)

        app.navigationBars.buttons["More"].firstMatch.tap()
        app.buttons["Open on web"].tap()
        let webAdd = app.webViews.buttons["Add 1"]
        assertSettled(webAdd)
        XCTAssertTrue(app.webViews.staticTexts["1"].exists)
        webAdd.tap()
        XCTAssertTrue(app.webViews.staticTexts["2"].waitForExistence(timeout: 10))
        capture("Web", app)

        app.navigationBars.buttons["More"].firstMatch.tap()
        app.buttons["Apps"].tap()
        assertSettled(tally)
        tally.tap()
        XCTAssertTrue(count.waitForValue("2", timeout: 15))
    }

    private func capture(_ name: String, _ app: XCUIApplication) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }
}
