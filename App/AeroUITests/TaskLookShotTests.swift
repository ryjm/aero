import XCTest

@MainActor
final class TaskLookShotTests: XCTestCase {
    private static let looks = ["quiet", "pier", "slab"]
    private static let appearances: [XCUIDevice.Appearance] = [.light, .dark]
    private static let passes: [(String, XCUIDevice.Appearance)] = appearances.flatMap { appearance in
        looks.map { look in (look, appearance) }
    }
    private static let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
    private var size = ""

    private static let harbor = #"{"initial":{"#
        + #""seer":{"title":"Seer","color":"0x35.5f.8a","href":{"site":"/apps/seer"},"chad":{"site":null}},"#
        + #""weather":{"title":"Weather","color":"0x5b.8f.c9","href":{"site":"/apps/weather"},"chad":{"site":null}},"#
        + #""groups":{"title":"Groups","color":"0xee.ee.ee","href":{"site":"/apps/groups"},"chad":{"site":null}},"#
        + #""talk":{"title":"Talk","color":"0x3d.4e.5c","href":{"site":"/apps/talk"},"chad":{"site":null}}}}"#

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        XCUIDevice.shared.appearance = .light
    }

    func testLoginShots() throws {
        guard ProcessInfo.processInfo.environment["AUDIT_SHOTS"] == "1" else { throw XCTSkip("Set AUDIT_SHOTS=1 to capture task looks") }
        for appearance in Self.appearances {
            XCUIDevice.shared.appearance = appearance
            let look = "slab"
            let ship = try FakeSeerShip()
            defer { ship.stop() }
            let app = launch(look)
            let address = element("ship-url", app)
            XCTAssertTrue(address.waitForExistence(timeout: 10))
            settle(app.buttons["Connect"])
            shot(look, "login", app)
            address.tap()
            address.typeText(ship.url.absoluteString)
            let code = element("access-code", app)
            code.tap()
            code.typeText("wrong-code")
            app.buttons["Connect"].tap()
            let reason = app.staticTexts["connection-error"]
            XCTAssertTrue(reason.waitForExistence(timeout: 10))
            focusedOnCode(code, app)
            settle(reason)
            shot(look, "login-rejected", app)
            app.terminate()
        }
    }

    func testWebContainerShots() throws {
        guard ProcessInfo.processInfo.environment["AUDIT_SHOTS"] == "1" else { throw XCTSkip("Set AUDIT_SHOTS=1 to capture task looks") }
        for (look, appearance) in Self.passes {
            XCUIDevice.shared.appearance = appearance
            let ship = try FakeSeerShip(chargesJSON: Self.harbor)
            defer { ship.stop() }
            let app = launch(look)
            connectToFakeShip(app, to: ship)
            app.buttons["Talk"].tap()
            XCTAssertTrue(app.webViews.staticTexts["Fake Talk"].waitForExistence(timeout: 10))
            let island = element("chrome-island", app)
            settle(island)
            shot(look, "web", app)
            island.tap()
            let dismiss = element("chrome-island-dismiss", app)
            XCTAssertTrue(dismiss.waitForExistence(timeout: 5))
            settle(dismiss)
            shot(look, "web-menu", app)
            dismiss.tap()
            back(app)
            app.buttons["Groups"].tap()
            XCTAssertTrue(element("web-failure", app).waitForExistence(timeout: 15))
            settle(element("web-retry", app))
            shot(look, "web-missing", app)
            back(app)
            ship.setPage("/apps/weather", .held)
            app.buttons["Weather"].tap()
            XCTAssertTrue(element("web-progress", app).waitForExistence(timeout: 15))
            settle(element("chrome-island", app))
            shot(look, "web-opening", app)
            ship.setPage("/apps/weather", nil)
            XCTAssertTrue(app.webViews.staticTexts["Fake Weather"].waitForExistence(timeout: 15))
            back(app)
            app.buttons["Seer"].tap()
            XCTAssertTrue(element("seer-due", app).waitForExistence(timeout: 10))
            settle(element("chrome-island", app))
            shot(look, "native", app)
            back(app)
            ship.stop()
            app.buttons["Talk"].tap()
            XCTAssertTrue(element("web-failure", app).waitForExistence(timeout: 30))
            settle(element("web-retry", app))
            shot(look, "web-offline", app)
            back(app)
            forget(app)
            app.terminate()
        }
    }

    func testOfflineShots() throws {
        guard ProcessInfo.processInfo.environment["AUDIT_SHOTS"] == "1" else { throw XCTSkip("Set AUDIT_SHOTS=1 to capture task looks") }
        for appearance in Self.appearances {
            XCUIDevice.shared.appearance = appearance
            let look = "slab"
            let ship = try FakeSeerShip()
            let app = launch(look)
            connectToFakeShip(app, to: ship)
            app.terminate()
            ship.stop()
            let again = XCUIApplication()
            again.launchArguments = ["-ryjm.aero.look-task", look]
            again.launch()
            let retry = element("ship-retry", again)
            XCTAssertTrue(retry.waitForExistence(timeout: 15))
            settle(retry)
            shot(look, "offline-home", again)
            forget(again)
            again.terminate()
        }
    }

    func testWorkbenchShots() throws {
        guard ProcessInfo.processInfo.environment["AUDIT_SHOTS"] == "1" else { throw XCTSkip("Set AUDIT_SHOTS=1 to capture task looks") }
        let workbenchPasses = Self.passes.map { ($0.0, $0.1, false) } + Self.looks.map { ($0, XCUIDevice.Appearance.light, true) }
        for (look, appearance, large) in workbenchPasses {
            XCUIDevice.shared.appearance = appearance
            size = large ? "-axxxl" : ""
            let strip = PaneStrip(look: look, accessibilitySize: large)
            let app = XCUIApplication()
            app.launchArguments = ["-ryjm.aero.ship", "", "-ryjm.aero.fleet", "", "-ryjm.aero.workbench-stage", "obelisk", "-ryjm.aero.look-task", look]
                + (large ? Self.largest : [])
            app.launch()
            settledPane("reference", app)
            shot(look, "wb-reference", app)
            tap("workbench-ref-scripts/intake/txt", app)
            settledPane("editor", app)
            shot(look, "wb-editor", app)
            tap("workbench-editor", app)
            element("workbench-editor", app).typeText("x")
            let revert = element("workbench-revert", app)
            XCTAssertTrue(revert.waitForExistence(timeout: 5))
            let editorPane = element("workbench-pane-editor", app)
            for _ in 0..<6 where !revert.isHittable {
                let top = editorPane.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05))
                top.press(forDuration: 0.05, thenDragTo: top.withOffset(CGVector(dx: 0, dy: 240)))
            }
            settle(revert)
            shot(look, "wb-editor-edited", app)
            if large {
                let keyboard = app.keyboards.firstMatch
                for _ in 0..<3 where keyboard.exists {
                    let top = editorPane.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05))
                    top.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
                }
                let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: keyboard)
                XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 5), .completed, "keyboard stayed up")
            }
            tapPane(0, strip: strip, in: app)
            settledPane("reference", app)
            tap("workbench-ref-scripts/broken/txt", app)
            let discard = app.buttons["Discard"]
            XCTAssertTrue(discard.waitForExistence(timeout: 5))
            settle(discard)
            shot(look, "wb-discard", app)
            discard.tap()
            settledPane("editor", app)
            tap("workbench-run", app)
            XCTAssertTrue(element("workbench-problem", app).waitForExistence(timeout: 5))
            settledPane("result", app)
            shot(look, "wb-problem", app)
            tapPane(0, strip: strip, in: app)
            settledPane("reference", app)
            tap("workbench-ref-scripts/intake/txt", app)
            settledPane("editor", app)
            tap("workbench-run", app)
            XCTAssertTrue(element("workbench-result-table", app).waitForExistence(timeout: 5))
            settledPane("result", app)
            shot(look, "wb-result-table", app)
            tap("workbench-app-graph-viz", app)
            settledPane("reference", app)
            shot(look, "wb-graphviz-files", app)
            tap("workbench-ref-hello/txt", app)
            settledPane("editor", app)
            tap("workbench-run", app)
            XCTAssertTrue(element("workbench-result-web", app).waitForExistence(timeout: 5))
            settledPane("result", app)
            shot(look, "wb-graphviz-svg", app)
            tap("workbench-app-heathcliff", app)
            settledPane("reference", app)
            tap("workbench-ref-base", app)
            tap("workbench-ref-base/now/readme/md", app)
            settledPane("editor", app)
            shot(look, "wb-heathcliff-source", app)
            tapPane(2, strip: strip, in: app)
            XCTAssertTrue(element("workbench-result-web", app).waitForExistence(timeout: 5))
            settledPane("result", app)
            shot(look, "wb-heathcliff-preview", app)
            element("chrome-island", app).tap()
            let dismiss = element("chrome-island-dismiss", app)
            XCTAssertTrue(dismiss.waitForExistence(timeout: 5))
            settle(dismiss)
            shot(look, "wb-menu", app)
            app.terminate()
        }
    }

    private func launch(_ look: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ryjm.aero.ship", "", "-ryjm.aero.fleet", "", "-ryjm.aero.look-task", look]
        app.launch()
        return app
    }

    private func shot(_ look: String, _ surface: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = "\(look)-\(XCUIDevice.shared.appearance == .dark ? "dark" : "light")\(size)-\(surface)"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func element(_ id: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func settle(_ target: XCUIElement) {
        XCTAssertTrue(target.waitForExistence(timeout: 10))
        var last = target.frame
        var stable = 0
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline, stable < 3 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            let next = target.frame
            stable = next == last && target.isHittable ? stable + 1 : 0
            last = next
        }
        XCTAssertEqual(stable, 3, "\(target) never settled")
    }

    private func settledPane(_ name: String, _ app: XCUIApplication) {
        let pane = element("workbench-pane-\(name)", app)
        XCTAssertTrue(pane.waitForExistence(timeout: 10))
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "settled"), object: pane)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 10), .completed, "pane \(name) never settled")
    }

    private func tap(_ id: String, _ app: XCUIApplication) {
        let target = element(id, app)
        XCTAssertTrue(target.waitForExistence(timeout: 10), id)
        for _ in 0..<6 where !target.isHittable { scrollVisiblePane(app) }
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: target)
        XCTAssertEqual(XCTWaiter.wait(for: [hittable], timeout: 5), .completed, id)
        target.tap()
    }

    private func scrollVisiblePane(_ app: XCUIApplication) {
        for name in ["reference", "editor", "result"] {
            let pane = element("workbench-pane-\(name)", app)
            if pane.exists { pane.swipeUp(); return }
        }
    }

    private func focusedOnCode(_ code: XCUIElement, _ app: XCUIApplication) {
        let focused = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hasKeyboardFocus == true"), object: code)
        let keyboard = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true"), object: app.keyboards.firstMatch)
        XCTAssertEqual(XCTWaiter.wait(for: [focused, keyboard], timeout: 10), .completed, "a rejected code did not return focus to the code field")
    }

    private func back(_ app: XCUIApplication) {
        let back = element("chrome-back", app)
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        XCTAssertTrue(element("ship-switcher", app).waitForExistence(timeout: 10))
        settle(element("ship-switcher", app))
    }

    private func forget(_ app: XCUIApplication) {
        let pill = element("ship-switcher", app)
        guard pill.waitForExistence(timeout: 5), pill.isHittable else { return }
        pill.tap()
        let disconnect = element("home-disconnect", app)
        XCTAssertTrue(disconnect.waitForExistence(timeout: 5))
        disconnect.tap()
        XCTAssertTrue(element("ship-url", app).waitForExistence(timeout: 10))
    }
}
