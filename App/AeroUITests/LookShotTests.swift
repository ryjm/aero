import XCTest

@MainActor
final class LookShotTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        guard ProcessInfo.processInfo.environment["LOOK_SHOT"] == "1" else { throw XCTSkip("LOOK_SHOT is not 1") }
        continueAfterFailure = false
    }

    func testHarborLargestText() throws {
        defer { XCUIDevice.shared.appearance = .light }
        let ship = try FakeSeerShip(shipName: "~mister-dozzod-sampel-palnet", reviewCount: 165, chargesJSON: Self.charges)
        defer { ship.stop() }
        for mode in ["Light", "Dark"] {
            XCUIDevice.shared.appearance = mode == "Dark" ? .dark : .light
            let app = XCUIApplication()
            app.launchArguments = [
                "-ryjm.aero.ship", "", "-ryjm.aero.fleet", "",
                "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"
            ]
            app.launch()
            defer { app.terminate() }
            connectToFakeShip(app, to: ship)
            let pill = app.buttons["ship-switcher"]
            assertSettled(pill)
            shot("harbor-\(mode.lowercased())-largest-home")
            XCTAssertFalse(app.buttons["All apps"].exists)
            let terminal = app.buttons["Terminal"]
            for _ in 0..<6 where !terminal.isHittable { app.swipeUp() }
            assertSettled(terminal)
            shot("harbor-\(mode.lowercased())-largest-apps")
            for _ in 0..<6 where !pill.isHittable { app.swipeDown() }
            openShips(app)
            let row = app.element("ship-row-0")
            assertSettled(row)
            XCTAssertTrue(row.isSelected)
            XCTAssertTrue(row.label.hasPrefix("\(ship.shipName),"))
            shot("harbor-\(mode.lowercased())-largest-ship")
            let signOut = app.element("home-disconnect")
            for _ in 0..<6 where !signOut.isHittable { app.swipeUp() }
            assertSettled(app.element("ship-add"))
            assertSettled(signOut)
            let close = app.element("ship-switcher-dismiss")
            for _ in 0..<6 where !close.isHittable { app.swipeDown() }
            assertSettled(close)
            close.tap()
            XCTAssertTrue(close.waitForAbsence(timeout: 5))
            assertSettled(terminal)
            app.terminate()
        }
        XCTAssertEqual(ship.pokeCount, 0)
    }

    func testHarbor() throws {
        defer { XCUIDevice.shared.appearance = .light }
        let first = try FakeSeerShip(shipName: "~sampel-palnet", reviewCount: 165, chargesJSON: Self.charges)
        defer { first.stop() }
        let second = try FakeSeerShip(shipName: "~mister-dozzod-sampel-palnet", reviewCount: 8, chargesJSON: Self.otherCharges)
        defer { second.stop() }
        for appearance in [XCUIDevice.Appearance.light, .dark] {
            XCUIDevice.shared.appearance = appearance
            let mode = appearance == .dark ? "dark" : "light"
            let app = XCUIApplication()
            app.launchArguments = ["-ryjm.aero.ship", "", "-ryjm.aero.fleet", ""]
            app.launch()
            defer { app.terminate() }
            connectToFakeShip(app, to: first)
            assertSettled(app.buttons["Seer"])
            shot("harbor-\(mode)-home")
            app.buttons["All apps"].tap()
            assertSettled(app.buttons["Close apps"])
            shot("harbor-\(mode)-apps")
            app.buttons["Close apps"].tap()
            openShips(app)
            shot("harbor-\(mode)-ship")
            app.buttons["ship-add"].tap()
            connectToFakeShip(app, to: second, expectedApp: "Pals")
            assertSettled(app.buttons["Pals"])
            shot("harbor-\(mode)-second-home")
            openShips(app)
            shot("harbor-\(mode)-fleet")
            let firstRow = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "\(first.shipName),")).firstMatch
            assertSettled(firstRow)
            firstRow.tap()
            let pill = app.buttons["ship-switcher"]
            let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", first.shipName), object: pill)
            XCTAssertEqual(XCTWaiter.wait(for: [selected], timeout: 10), .completed)
            assertSettled(app.buttons["Seer"])
            XCTAssertFalse(app.buttons["Pals"].exists)
            shot("harbor-\(mode)-returned-home")
            app.terminate()
        }
        XCTAssertEqual(first.pokeCount, 0)
        XCTAssertEqual(second.pokeCount, 0)
    }

    private func openShips(_ app: XCUIApplication) {
        let pill = app.buttons["ship-switcher"]
        assertSettled(pill)
        pill.tap()
        assertSettled(app.buttons["ship-switcher-dismiss"])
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
