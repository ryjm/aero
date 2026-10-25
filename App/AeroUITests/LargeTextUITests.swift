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

    func testEditingKeepsTheTextAndItsControlsInView() {
        let script = element("workbench-ref-scripts/intake/txt")
        XCTAssertTrue(script.waitForExistence(timeout: 10))
        for _ in 0..<6 where !script.isHittable { element("workbench-pane-reference").swipeUp() }
        script.tap()
        let editor = element("workbench-editor")
        XCTAssertTrue(editor.waitForExistence(timeout: 10))
        editor.tap()
        editor.typeText("x")
        let revert = element("workbench-revert")
        XCTAssertTrue(revert.waitForExistence(timeout: 5))
        let reachable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: revert)
        XCTAssertEqual(XCTWaiter.wait(for: [reachable], timeout: 5), .completed, "Revert is hidden while typing")
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.exists)
        XCTAssertGreaterThan(keyboard.frame.minY - editor.frame.minY, 88, "Less than two lines of the script show above the keyboard")
    }

    func testTheKeyboardCanBePutAwayToRunTheScript() {
        let script = element("workbench-ref-scripts/intake/txt")
        XCTAssertTrue(script.waitForExistence(timeout: 10))
        for _ in 0..<6 where !script.isHittable { element("workbench-pane-reference").swipeUp() }
        script.tap()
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

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }
}
