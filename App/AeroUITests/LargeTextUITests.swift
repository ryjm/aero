import XCTest

@MainActor
final class LargeTextUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = [
            "-ryjm.aero.ship", "", "-ryjm.aero.fleet", "", "-ryjm.aero.workbench-stage", "obelisk",
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ]
        app.launch()
    }

    override func tearDown() {
        app?.terminate()
        super.tearDown()
    }

    func testTheIslandKeepsTheAppNameOnOneLine() {
        let island = element("chrome-island")
        XCTAssertTrue(island.waitForExistence(timeout: 10))
        let back = element("chrome-back")
        XCTAssertLessThanOrEqual(island.frame.height, back.frame.height * 1.6, "The island grew to \(island.frame.height) pt")
    }

    func testEditingKeepsLinesOfTheScriptAndRevertInView() {
        open("workbench-ref-scripts/intake/txt")
        let editor = element("workbench-editor")
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        editor.typeText("x")
        let revert = element("workbench-revert")
        XCTAssertTrue(revert.waitForExistence(timeout: 5))
        let reachable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: revert)
        XCTAssertEqual(XCTWaiter.wait(for: [reachable], timeout: 5), .completed, "Revert is hidden while typing")
        scriptShows(lines: 2)
    }

    func testShowInEditorKeepsTheProblemLineInView() {
        open("workbench-ref-scripts/broken/txt")
        let run = element("workbench-run")
        XCTAssertTrue(run.waitForExistence(timeout: 10))
        run.tap()
        let show = app.buttons["Show in editor"]
        XCTAssertTrue(show.waitForExistence(timeout: 10))
        for _ in 0..<6 where !show.isHittable { element("workbench-pane-result").swipeUp() }
        show.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        scriptShows(lines: 2)
    }

    func testTheKeyboardCanBePutAwayToRunTheScript() {
        open("workbench-ref-scripts/intake/txt")
        let editor = element("workbench-editor")
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        let done = app.buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5), "Nothing on screen puts the keyboard away")
        done.tap()
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: keyboard)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 5), .completed)
        let run = element("workbench-run")
        XCTAssertTrue(run.waitForExistence(timeout: 5))
        run.tap()
        XCTAssertTrue(element("workbench-result-table").waitForExistence(timeout: 10))
    }

    private func open(_ id: String) {
        let script = element(id)
        XCTAssertTrue(script.waitForExistence(timeout: 10))
        for _ in 0..<6 where !script.isHittable { element("workbench-pane-reference").swipeUp() }
        script.tap()
    }

    private func scriptShows(lines: Int) {
        let font = UIFontMetrics(forTextStyle: .body).scaledFont(
            for: .monospacedSystemFont(ofSize: 17, weight: .regular),
            compatibleWith: UITraitCollection(preferredContentSizeCategory: .accessibilityExtraExtraExtraLarge)
        )
        let needed = CGFloat(lines) * font.lineHeight + 16
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 5))
        let done = app.buttons["Done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        let header = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element("workbench-header"))
        XCTAssertEqual(XCTWaiter.wait(for: [header], timeout: 5), .completed, "The header stayed while typing")
        let editor = element("workbench-editor").frame
        let pane = element("workbench-pane-editor").frame
        let bottom = min(editor.maxY, pane.maxY, keyboard.frame.minY, done.frame.minY)
        let shown = bottom - max(editor.minY, pane.minY)
        XCTAssertGreaterThanOrEqual(shown, needed, "Only \(shown) pt of the script shows while typing; \(lines) lines need \(needed) pt")
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }
}
