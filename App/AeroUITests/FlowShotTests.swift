import XCTest

@MainActor
final class FlowShotTests: XCTestCase {
    private struct Variant {
        let large: Bool
        var arguments: [String] {
            large ? ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] : []
        }
        var name: String {
            (XCUIDevice.shared.appearance == .dark ? "dark" : "light") + (large ? "-ax5" : "")
        }
    }

    private static let variants = [Variant(large: false), Variant(large: true)]

    private static let deck = #"{"initial":{"#
        + #""seer":{"title":"Seer","color":"0x35.5f.8a","href":{"site":"/apps/seer"},"chad":{"site":null}},"#
        + #""talk":{"title":"Talk","color":"0x3d.4e.5c","href":{"site":"/apps/talk"},"chad":{"site":null}},"#
        + #""weather":{"title":"Weather","color":"0x5b.8f.c9","href":{"site":"/apps/weather"},"chad":{"site":null}},"#
        + #""groups":{"title":"Groups","color":"0xee.ee.ee","href":{"site":"/apps/groups"},"chad":{"site":null}},"#
        + #""landscape":{"title":"Landscape","color":"0xd6.e4.d1","href":{"site":"/apps/landscape"},"chad":{"site":null}},"#
        + #""pals":{"title":"Pals","color":"0xf2.c1.4e","href":{"site":"/apps/pals"},"chad":{"site":null}},"#
        + #""terminal":{"title":"Terminal","color":"0x1a.1a.1a","href":{"site":"/apps/terminal"},"chad":{"site":null}}}}"#

    private var variant = variants[0]

    func testHomeDockIslandAndWebShots() throws {
        continueAfterFailure = false
        for variant in Self.variants {
            self.variant = variant
            let ship = try FakeSeerShip(chargesJSON: Self.deck)
            defer { ship.stop() }
            let app = XCUIApplication()
            app.launchArguments = ["-ryjm.aero.ship", "", "-ryjm.aero.fleet", ""] + variant.arguments
            app.launch()
            defer { app.terminate() }
            connectToFakeShip(app, to: ship)
            settle(element("ship-switcher", app))
            shot("home", app, tree: true)
            if variant.large {
                reveal(app.buttons["Terminal"], app)
                shot("home-scrolled", app)
                for _ in 0..<8 where !app.buttons["Seer"].isHittable { app.swipeDown() }
            } else {
                app.buttons["All apps"].tap()
                settle(app.buttons["Close apps"])
                shot("apps-panel", app, tree: true)
                app.buttons["Close apps"].tap()
                settle(app.buttons["All apps"])
            }

            open("Talk", app)
            XCTAssertTrue(app.webViews.staticTexts["Fake Talk"].waitForExistence(timeout: 10))
            settle(element("chrome-island", app))
            shot("web-talk", app, tree: true)
            openIsland(app)
            shot("island-web", app, tree: true)
            closeIsland(app)
            back(app)

            ship.setPage("/apps/weather", .held)
            open("Weather", app)
            settle(element("chrome-island", app))
            XCTAssertTrue(element("web-progress", app).waitForExistence(timeout: 10))
            shot("web-held", app, tree: true)
            ship.setPage("/apps/weather", nil)
            XCTAssertTrue(app.webViews.staticTexts["Fake Weather"].waitForExistence(timeout: 10))
            app.webViews.links["Forecast"].tap()
            XCTAssertTrue(app.webViews.staticTexts["Fake Forecast"].waitForExistence(timeout: 10))
            shot("web-deeper", app, tree: true)
            element("chrome-back", app).tap()
            XCTAssertTrue(app.webViews.staticTexts["Fake Weather"].waitForExistence(timeout: 10))
            settle(element("chrome-back", app))
            shot("web-deeper-back", app)
            ship.setPage("/apps/weather/forecast", .dropped)
            app.webViews.links["Forecast"].tap()
            XCTAssertTrue(element("web-failure", app).waitForExistence(timeout: 15))
            settle(element("web-retry", app))
            shot("web-link-dropped", app, tree: true)
            ship.setPage("/apps/weather/forecast", nil)
            element("chrome-back", app).tap()
            let uncovered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element("web-failure", app))
            XCTAssertEqual(XCTWaiter.wait(for: [uncovered], timeout: 10), .completed, "back left the failed link over the page")
            back(app)

            ship.setPage("/apps/weather", .dropped)
            open("Weather", app)
            settle(element("chrome-island", app))
            XCTAssertTrue(element("web-failure", app).waitForExistence(timeout: 15))
            shot("web-dropped", app, tree: true)
            ship.setPage("/apps/weather", nil)
            back(app)

            open("Groups", app)
            settle(element("chrome-island", app))
            XCTAssertTrue(element("web-failure", app).waitForExistence(timeout: 10))
            shot("web-missing", app, tree: true)
            back(app)

            open("Seer", app)
            XCTAssertTrue(element("seer-stack-practice", app).waitForExistence(timeout: 10))
            settle(element("chrome-island", app))
            shot("native-seer", app)
            openIsland(app)
            shot("island-native", app, tree: true)
            closeIsland(app)
            back(app)
        }
    }

    func testWorkbenchShots() throws {
        continueAfterFailure = false
        for variant in Self.variants {
            self.variant = variant
            let app = XCUIApplication()
            app.launchArguments = ["-ryjm.aero.ship", "", "-ryjm.aero.fleet", "", "-ryjm.aero.workbench-stage", "obelisk"] + variant.arguments
            app.launch()
            defer { app.terminate() }
            settled("reference", app)
            shot("wb-reference", app, tree: true)
            tap("workbench-ref-scripts/intake/txt", app)
            settled("editor", app)
            shot("wb-editor", app, tree: true)
            tap("workbench-editor", app)
            element("workbench-editor", app).typeText("x")
            XCTAssertTrue(element("workbench-revert", app).waitForExistence(timeout: 5))
            shot("wb-editor-typing", app)
            tap("workbench-revert", app)
            app.buttons["Done"].tap()
            tap("workbench-run", app)
            XCTAssertTrue(element("workbench-result-table", app).waitForExistence(timeout: 5))
            settled("result", app)
            shot("wb-result-table", app, tree: true)
            selectPane(0, app)
            settled("reference", app)
            tap("workbench-ref-scripts/broken/txt", app)
            settled("editor", app)
            tap("workbench-run", app)
            XCTAssertTrue(element("workbench-problem", app).waitForExistence(timeout: 5))
            settled("result", app)
            shot("wb-problem", app, tree: true)
            app.buttons["Show in editor"].tap()
            settled("editor", app)
            shot("wb-show-in-editor", app)
            dismissKeyboard(app)
            openIsland(app)
            shot("wb-island", app, tree: true)
            closeIsland(app)
            swipeModule(to: "graph-viz", app)
            XCTAssertTrue(element("workbench-ref-hello/txt", app).waitForExistence(timeout: 5))
            settled("reference", app)
            shot("wb-graphviz-files", app)
            tap("workbench-ref-hello/txt", app)
            settled("editor", app)
            tap("workbench-run", app)
            XCTAssertTrue(element("workbench-result-web", app).waitForExistence(timeout: 5))
            settled("result", app)
            shot("wb-graphviz-svg", app)
            swipeModule(to: "heathcliff", app)
            tap("workbench-ref-base", app)
            tap("workbench-ref-base/now/readme/md", app)
            settled("editor", app)
            shot("wb-heathcliff-source", app)
            selectPane(2, app)
            XCTAssertTrue(element("workbench-result-web", app).waitForExistence(timeout: 5))
            settled("result", app)
            shot("wb-heathcliff-preview", app)
        }
    }

    private func shot(_ name: String, _ app: XCUIApplication, tree: Bool = false) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = "\(variant.name)-\(name)"
        image.lifetime = .keepAlways
        add(image)
        guard tree, !variant.name.hasPrefix("dark") else { return }
        let text = XCTAttachment(string: app.debugDescription)
        text.name = "\(variant.name)-\(name)-tree"
        text.lifetime = .keepAlways
        add(text)
    }

    private func open(_ title: String, _ app: XCUIApplication) {
        let button = app.buttons[title]
        let toggle = app.buttons["All apps"]
        if !button.exists, toggle.exists {
            toggle.tap()
            settle(app.buttons["Close apps"])
        }
        reveal(button, app)
        button.tap()
        XCTAssertTrue(element("chrome-back", app).waitForExistence(timeout: 10))
    }

    private func back(_ app: XCUIApplication) {
        let back = element("chrome-back", app)
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        let left = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: back)
        XCTAssertEqual(XCTWaiter.wait(for: [left], timeout: 10), .completed, "back never left the app")
        settle(element("ship-switcher", app), hittable: false)
    }

    private func reveal(_ target: XCUIElement, _ app: XCUIApplication) {
        XCTAssertTrue(target.waitForExistence(timeout: 10))
        for _ in 0..<8 where !target.isHittable {
            if target.frame.midY > app.frame.midY { app.swipeUp() } else { app.swipeDown() }
        }
        XCTAssertTrue(target.isHittable)
    }

    private func openIsland(_ app: XCUIApplication) {
        let island = element("chrome-island", app)
        XCTAssertTrue(island.waitForExistence(timeout: 5))
        island.tap()
        Thread.sleep(forTimeInterval: 0.5)
    }

    private func dismissKeyboard(_ app: XCUIApplication) {
        let keyboard = app.keyboards.firstMatch
        guard keyboard.exists else { return }
        app.buttons["Done"].tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: keyboard)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 5), .completed, "the keyboard stayed up")
    }

    private func closeIsland(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.9)).tap()
        settle(element("chrome-island", app))
    }

    private func swipeModule(to id: String, _ app: XCUIApplication) {
        let tile = element("workbench-app-\(id)", app)
        XCTAssertTrue(tile.waitForExistence(timeout: 5))
        let header = element("workbench-header", app)
        settle(header)
        let chosen = NSPredicate(format: "selected == true")
        if XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: chosen, object: tile)], timeout: 1) == .completed { return }
        var attempts = 0
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline {
            header.swipeLeft()
            attempts += 1
            if XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: chosen, object: tile)], timeout: 5) == .completed {
                if attempts > 1 { XCTContext.runActivity(named: "header swipe to \(id) took \(attempts) tries") { _ in } }
                return
            }
        }
        XCTFail("header swipe never reached \(id)")
    }

    private func settle(_ target: XCUIElement, hittable: Bool = true) {
        let ready = NSPredicate(format: hittable ? "exists == true AND hittable == true" : "exists == true")
        let settled = XCTNSPredicateExpectation(predicate: ready, object: target)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 10), .completed, "\(target) never settled")
    }

    private func settled(_ pane: String, _ app: XCUIApplication) {
        let target = element("workbench-pane-\(pane)", app)
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "settled"), object: target)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed, "\(pane) never settled")
    }

    private func selectPane(_ index: Int, _ app: XCUIApplication) {
        let control = element("workbench-pane-control", app)
        XCTAssertTrue(control.waitForExistence(timeout: 5))
        let selected = NSPredicate(format: "value == %@", "page \(index + 1) of 3")
        for _ in 0..<3 {
            tapPane(index, strip: PaneStrip(accessibilitySize: variant.large), in: app)
            let moved = XCTNSPredicateExpectation(predicate: selected, object: control)
            if XCTWaiter.wait(for: [moved], timeout: 2) == .completed { return }
        }
        XCTFail("pane \(index) never selected")
    }

    private func tap(_ id: String, _ app: XCUIApplication) {
        let target = element(id, app)
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        for _ in 0..<6 where !target.isHittable {
            guard let pane = visiblePane(app) else { break }
            if target.frame.midY > pane.frame.midY { pane.swipeUp() } else { pane.swipeDown() }
        }
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: target)
        XCTAssertEqual(XCTWaiter.wait(for: [hittable], timeout: 5), .completed, "\(id) is not hittable")
        target.tap()
    }

    private func visiblePane(_ app: XCUIApplication) -> XCUIElement? {
        ["reference", "editor", "result"].map { element("workbench-pane-\($0)", app) }.first { $0.exists }
    }
}
