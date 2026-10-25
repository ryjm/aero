import XCTest

@MainActor
final class ConnectionAuditTests: XCTestCase {
    func testLightJourney() throws {
        try journey(name: "light", appearance: .light)
    }

    func testDarkJourney() throws {
        try journey(name: "dark", appearance: .dark)
    }

    func testAX5Journey() throws {
        try journey(name: "ax5", appearance: .light, arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
    }

    private func journey(name: String, appearance: XCUIDevice.Appearance, arguments: [String] = []) throws {
        guard ProcessInfo.processInfo.environment["AUDIT_SHOTS"] == "1" else { throw XCTSkip("Set AUDIT_SHOTS=1 to capture connection flows") }
        continueAfterFailure = false
        let first = try FakeSeerShip()
        let second = try FakeSeerShip(shipName: "~nec")
        let app = XCUIApplication()
        app.launchArguments = ["-ryjm.aero.ship", "", "-ryjm.aero.fleet", ""] + arguments
        app.launch()
        XCUIDevice.shared.appearance = appearance
        defer {
            app.terminate()
            first.stop()
            second.stop()
            XCUIDevice.shared.appearance = .light
        }
        XCTAssertTrue(element("ship-url", app).waitForExistence(timeout: 10))
        shot("\(name)-01-first-run", app, settling: app.buttons["Connect"])
        tap(app.buttons["Connect"], app)
        shot("\(name)-02-empty-submit", app, settling: app.buttons["Connect"])
        fill("ship-url", first.url.absoluteString, app)
        fill("access-code", "wrong-code", app)
        tap(app.buttons["Connect"], app)
        let rejected = app.staticTexts["connection-error"]
        XCTAssertTrue(rejected.waitForExistence(timeout: 10))
        shot("\(name)-03-rejected", app, settling: app.buttons["Connect"])
        fill("access-code", first.code, app)
        tap(app.buttons["Connect"], app)
        waitForShip("~zod", app)
        shot("\(name)-04-connected", app, settling: element("ship-switcher", app))
        tap(element("ship-switcher", app), app)
        tap(element("ship-add", app), app)
        XCTAssertTrue(element("ship-url", app).waitForExistence(timeout: 5))
        shot("\(name)-05-add-ship", app, settling: app.buttons["Connect"])
        tap(element("connect-cancel", app), app)
        waitForShip("~zod", app)
        tap(element("ship-switcher", app), app)
        tap(element("ship-add", app), app)
        fill("ship-url", second.url.absoluteString, app)
        fill("access-code", second.code, app)
        tap(app.buttons["Connect"], app)
        waitForShip("~nec", app)
        tap(element("ship-switcher", app), app)
        XCTAssertTrue(element("ship-row-1", app).waitForExistence(timeout: 5))
        shot("\(name)-06-two-ships", app, settling: element("ship-row-0", app))
        tap(element("ship-row-1", app), app)
        waitForShip("~zod", app)
        second.setRejectsLogins(true)
        tap(element("ship-switcher", app), app)
        tap(element("ship-row-1", app), app)
        XCTAssertTrue(element("ship-retry", app).waitForExistence(timeout: 20))
        shot("\(name)-07-rejected-home", app, settling: element("ship-retry", app))
        second.setRejectsLogins(false)
        tap(element("ship-retry", app), app)
        fill("access-code", second.code, app)
        tap(app.buttons["Connect"], app)
        waitForShip("~nec", app)
        tap(element("ship-switcher", app), app)
        tap(element("ship-row-1", app), app)
        waitForShip("~zod", app)
        second.stop()
        tap(element("ship-switcher", app), app)
        tap(element("ship-row-1", app), app)
        XCTAssertTrue(element("ship-retry", app).waitForExistence(timeout: 20))
        shot("\(name)-08-unreachable", app, settling: element("ship-retry", app))
        tap(element("ship-retry", app), app)
        XCTAssertTrue(element("ship-retry", app).waitForExistence(timeout: 20))
        tap(element("ship-switcher", app), app)
        tap(element("ship-row-1", app), app)
        waitForShip("~zod", app)
        shot("\(name)-09-recovered-by-switching", app, settling: element("ship-switcher", app))
        XCTAssertEqual(first.pokeCount + second.pokeCount, 0)
    }

    private func element(_ id: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func fill(_ id: String, _ text: String, _ app: XCUIApplication) {
        let field = element(id, app)
        tap(field, app)
        if let value = field.value as? String, !value.isEmpty, value != field.placeholderValue {
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count))
        }
        field.typeText(text)
    }

    private func tap(_ target: XCUIElement, _ app: XCUIApplication) {
        XCTAssertTrue(target.waitForExistence(timeout: 10))
        target.tap()
    }

    private func waitForShip(_ name: String, _ app: XCUIApplication) {
        let switcher = element("ship-switcher", app)
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND label == %@", name), object: switcher)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 15), .completed)
        XCTAssertTrue(app.buttons["Seer"].waitForExistence(timeout: 15))
    }

    private func shot(_ name: String, _ app: XCUIApplication, settling target: XCUIElement) {
        var previous = target.frame
        var unchanged = 0
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let frame = target.frame
            unchanged = frame == previous ? unchanged + 1 : 0
            previous = frame
            return unchanged >= 2
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 10), .completed)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
