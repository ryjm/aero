import XCTest

@MainActor
final class FlowShotTests: XCTestCase {
    private struct Variant {
        let name: String
        let appearance: XCUIDevice.Appearance
        let arguments: [String]
        var large: Bool { !arguments.isEmpty }
    }

    private static let variants = [
        Variant(name: "light", appearance: .light, arguments: []),
        Variant(name: "dark", appearance: .dark, arguments: []),
        Variant(name: "ax5", appearance: .light, arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]),
    ]

    private static let deck = #"{"initial":{"#
        + #""seer":{"title":"Seer","color":"0x35.5f.8a","href":{"site":"/apps/seer"},"chad":{"site":null}},"#
        + #""talk":{"title":"Talk","color":"0x3d.4e.5c","href":{"site":"/apps/talk"},"chad":{"site":null}},"#
        + #""weather":{"title":"Weather","color":"0x5b.8f.c9","href":{"site":"/apps/weather"},"chad":{"site":null}},"#
        + #""groups":{"title":"Groups","color":"0xee.ee.ee","href":{"site":"/apps/groups"},"chad":{"site":null}},"#
        + #""landscape":{"title":"Landscape","color":"0xd6.e4.d1","href":{"site":"/apps/landscape"},"chad":{"site":null}},"#
        + #""pals":{"title":"Pals","color":"0xf2.c1.4e","href":{"site":"/apps/pals"},"chad":{"site":null}},"#
        + #""terminal":{"title":"Terminal","color":"0x1a.1a.1a","href":{"site":"/apps/terminal"},"chad":{"site":null}}}}"#

    private var variant = variants[0]

    override func tearDown() {
        XCUIDevice.shared.appearance = .light
        super.tearDown()
    }

    func testHomeDockIslandAndWebShots() throws {
        continueAfterFailure = false
        for variant in Self.variants {
            self.variant = variant
            XCUIDevice.shared.appearance = variant.appearance
            let ship = try FakeSeerShip(chargesJSON: Self.deck)
            defer { ship.stop() }
            let app = XCUIApplication()
            app.launchArguments = ["-ryjm.aero.ship", "", "-ryjm.aero.fleet", ""] + variant.arguments
            app.launch()
            defer { app.terminate() }
            connectToFakeShip(app, to: ship)
            settle(app.buttons["Seer"])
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
            element("chrome-island-dismiss", app).tap()
            back(app)

            ship.setPage("/apps/weather", .held)
            open("Weather", app)
            settle(element("chrome-island", app))
            _ = element("web-progress", app).waitForExistence(timeout: 3)
            shot("web-held", app, tree: true)
            ship.setPage("/apps/weather", nil)
            XCTAssertTrue(app.webViews.staticTexts["Fake Weather"].waitForExistence(timeout: 10))
            app.webViews.links["Forecast"].tap()
            XCTAssertTrue(app.webViews.staticTexts["Fake Forecast"].waitForExistence(timeout: 10))
            shot("web-deeper", app, tree: true)
            element("chrome-back", app).tap()
            _ = app.webViews.staticTexts["Fake Weather"].waitForExistence(timeout: 3)
            shot("web-deeper-back", app)
            if element("chrome-back", app).exists, !element("ship-switcher", app).exists { back(app) }

            ship.setPage("/apps/weather", .dropped)
            open("Weather", app)
            settle(element("chrome-island", app))
            _ = element("web-failure", app).waitForExistence(timeout: 8)
            shot("web-dropped", app, tree: true)
            ship.setPage("/apps/weather", nil)
            back(app)

            open("Groups", app)
            settle(element("chrome-island", app))
            _ = element("web-failure", app).waitForExistence(timeout: 5)
            shot("web-missing", app, tree: true)
            back(app)

            open("Seer", app)
            XCTAssertTrue(element("seer-stack-practice", app).waitForExistence(timeout: 10))
            settle(element("chrome-island", app))
            shot("native-seer", app)
            openIsland(app)
            shot("island-native", app, tree: true)
            element("chrome-island-dismiss", app).tap()
            back(app)
        }
    }

    func testWorkbenchShots() throws {
        continueAfterFailure = false
        for variant in Self.variants {
            self.variant = variant
            XCUIDevice.shared.appearance = variant.appearance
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
            tap("workbench-run", app)
            XCTAssertTrue(element("workbench-result-table", app).waitForExistence(timeout: 5))
            settled("result", app)
            shot("wb-result-table", app, tree: true)
            tapDot(0, app)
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
            openIsland(app)
            shot("wb-island", app, tree: true)
            element("chrome-island-dismiss", app).tap()
            element("workbench-header", app).swipeLeft()
            XCTAssertTrue(element("workbench-ref-hello/txt", app).waitForExistence(timeout: 5))
            settled("reference", app)
            shot("wb-graphviz-files", app)
            tap("workbench-ref-hello/txt", app)
            settled("editor", app)
            tap("workbench-run", app)
            XCTAssertTrue(element("workbench-result-web", app).waitForExistence(timeout: 5))
            settled("result", app)
            shot("wb-graphviz-svg", app)
            element("workbench-header", app).swipeLeft()
            tap("workbench-ref-base", app)
            tap("workbench-ref-base/now/readme/md", app)
            settled("editor", app)
            shot("wb-heathcliff-source", app)
            tapDot(2, app)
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
        guard tree, variant.name != "dark" else { return }
        let text = XCTAttachment(string: app.debugDescription)
        text.name = "\(variant.name)-\(name)-tree"
        text.lifetime = .keepAlways
        add(text)
    }

    private func linger(_ seconds: TimeInterval) {
        let never = XCTNSPredicateExpectation(predicate: NSPredicate(value: false), object: nil)
        _ = XCTWaiter.wait(for: [never], timeout: seconds)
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
        XCTAssertTrue(element("ship-switcher", app).waitForExistence(timeout: 10))
        settle(element("ship-switcher", app))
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
        settle(element("chrome-island-dismiss", app))
    }

    private func settle(_ target: XCUIElement) {
        XCTAssertTrue(target.waitForExistence(timeout: 10))
        var last = target.frame
        for _ in 0..<20 {
            linger(0.25)
            let next = target.frame
            if next == last, target.isHittable { return }
            last = next
        }
        XCTFail("\(target) never settled")
    }

    private func settled(_ pane: String, _ app: XCUIApplication) {
        let target = element("workbench-pane-\(pane)", app)
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "settled"), object: target)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 5), .completed, "\(pane) never settled")
    }

    private func tapDot(_ index: Int, _ app: XCUIApplication) {
        let control = element("workbench-pane-control", app)
        XCTAssertTrue(control.waitForExistence(timeout: 5))
        let selected = NSPredicate(format: "value == %@", "page \(index + 1) of 3")
        for _ in 0..<3 {
            control.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1))
                .withOffset(CGVector(dx: CGFloat(index - 1) * 44, dy: -22)).tap()
            let moved = XCTNSPredicateExpectation(predicate: selected, object: control)
            if XCTWaiter.wait(for: [moved], timeout: 2) == .completed { return }
        }
        XCTFail("dot \(index) never selected its pane")
    }

    private func tap(_ id: String, _ app: XCUIApplication) {
        let target = element(id, app)
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        for _ in 0..<6 where !target.isHittable { visiblePane(app)?.swipeUp() }
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: target)
        XCTAssertEqual(XCTWaiter.wait(for: [hittable], timeout: 5), .completed, "\(id) is not hittable")
        target.tap()
    }

    private func visiblePane(_ app: XCUIApplication) -> XCUIElement? {
        ["reference", "editor", "result"].map { element("workbench-pane-\($0)", app) }.first { $0.exists }
    }

    private func element(_ id: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }
}
