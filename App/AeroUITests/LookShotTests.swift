import XCTest

@MainActor
final class LookShotTests: XCTestCase {
    func testBefore() throws {
        try capture(look: "before")
    }

    func testHarbor() throws {
        try capture(look: "harbor")
    }

    func testPaper() throws {
        try capture(look: "paper")
    }

    func testGlass() throws {
        try capture(look: "glass")
    }

    private func capture(look: String) throws {
        continueAfterFailure = false
        let first = try FakeSeerShip(shipName: "~sampel-palnet", reviewCount: 165, chargesJSON: Self.charges)
        defer { first.stop() }
        let second = try FakeSeerShip(shipName: "~mister-dozzod-sampel-palnet", reviewCount: 8, chargesJSON: Self.otherCharges)
        defer { second.stop() }
        for appearance in [XCUIDevice.Appearance.light, .dark] {
            XCUIDevice.shared.appearance = appearance
            let mode = appearance == .dark ? "dark" : "light"
            let app = XCUIApplication()
            app.launchArguments = ["-ryjm.aero.ship", "", "-ryjm.aero.fleet", "", "-ryjm.aero.look", look]
            app.launch()
            defer { app.terminate() }
            connectToFakeShip(app, to: first)
            settle(app.buttons["Seer"])
            shot("\(look)-\(mode)-home")
            app.buttons["All apps"].tap()
            settle(app.buttons["Close apps"])
            shot("\(look)-\(mode)-apps")
            app.buttons["Close apps"].tap()
            openShips(app)
            shot("\(look)-\(mode)-ship")
            element("ship-add", app).tap()
            connectToFakeShip(app, to: second, expectedApp: "Pals")
            settle(app.buttons["Pals"])
            shot("\(look)-\(mode)-second-home")
            openShips(app)
            shot("\(look)-\(mode)-fleet")
            let firstRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(first.shipName),")).firstMatch
            settle(firstRow)
            firstRow.tap()
            let pill = element("ship-switcher", app)
            let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", first.shipName), object: pill)
            XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 10), .completed)
            settle(app.buttons["Seer"])
            XCTAssertFalse(app.buttons["Pals"].exists)
            shot("\(look)-\(mode)-returned-home")
            app.terminate()
        }
        XCUIDevice.shared.appearance = .light
        XCTAssertEqual(first.pokeCount, 0)
        XCTAssertEqual(second.pokeCount, 0)
    }

    private func element(_ id: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func openShips(_ app: XCUIApplication) {
        let pill = element("ship-switcher", app)
        settle(pill)
        pill.tap()
        settle(element("ship-switcher-dismiss", app))
    }

    private func settle(_ element: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 15))
        var previous = CGRect.null
        var stable = 0
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let frame = element.frame
            stable = element.isHittable && frame == previous ? stable + 1 : 0
            previous = frame
            return stable >= 2
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 10), .completed)
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private static let charges = #"{"initial":{"groups":{"title":"Groups","color":"0xee.ee.ee","href":{"site":"/apps/groups"},"chad":{"site":null}},"seer":{"title":"Seer","color":"0x35.5f.8a","href":{"site":"/apps/seer"},"chad":{"site":null}},"talk":{"title":"Talk","color":"0x3d.4e.5c","href":{"site":"/apps/talk"},"chad":{"site":null}},"terminal":{"title":"Terminal","color":"0x1a.1a.1a","href":{"site":"/apps/terminal"},"chad":{"site":null}}}}"#
    private static let otherCharges = #"{"initial":{"pals":{"title":"Pals","color":"0xf2.c1.4e","href":{"site":"/apps/pals"},"chad":{"site":null}},"terminal":{"title":"Terminal","color":"0x1a.1a.1a","href":{"site":"/apps/terminal"},"chad":{"site":null}}}}"#
}
