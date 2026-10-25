import XCTest

@MainActor
final class WorkbenchShotTests: XCTestCase {
    func testWorkbenchShots() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let directory = environment["WB_SHOT_DIR"], !directory.isEmpty else { throw XCTSkip("WB_SHOT_DIR is not set") }
        let stage = environment["WB_SHOT_APP"] ?? "obelisk"
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ryjm.aero.ship", "", "-ryjm.aero.fleet", "", "-ryjm.aero.workbench-stage", stage]
        let appearance = environment["WB_SHOT_APPEARANCE"].flatMap { $0.isEmpty ? nil : $0 }
        if let appearance {
            guard ["light", "dark"].contains(appearance) else {
                XCTFail("WB_SHOT_APPEARANCE must be light or dark, not \(appearance)")
                return
            }
            app.launchArguments += ["-ryjm.aero.appearance", appearance]
        }
        app.launch()
        defer { app.terminate() }
        if let appearance { waitForAppearance(appearance, in: app) }
        wait("workbench-pane-reference", app)
        shot("reference", directory)
        switch stage {
        case "graph-viz":
            tap("workbench-ref-hello/txt", app)
            wait("workbench-pane-editor", app)
            shot("editor", directory)
            editedShot(app, directory)
            tap("workbench-run", app)
            wait("workbench-result-web", app)
            shot("graphviz-svg", directory)
        case "heathcliff":
            tap("workbench-ref-base", app)
            tap("workbench-ref-base/now/readme/md", app)
            wait("workbench-pane-editor", app)
            shot("editor", directory)
            tapDot(2, app)
            wait("workbench-result-web", app)
            shot("heathcliff-preview", directory)
        default:
            tap("workbench-ref-scripts/intake/txt", app)
            wait("workbench-pane-editor", app)
            shot("editor", directory)
            editedShot(app, directory)
            tap("workbench-run", app)
            wait("workbench-result-table", app)
            shot("result-table", directory)
            tapDot(0, app)
            tap("workbench-ref-scripts/broken/txt", app)
            tap("workbench-run", app)
            wait("workbench-problem", app)
            shot("problem", directory)
            if stage != "solo" {
                tap("workbench-app-graph-viz", app)
                wait("workbench-ref-hello/txt", app)
                shot("app-switch", directory)
                tap("workbench-ref-hello/txt", app)
                tap("workbench-run", app)
                wait("workbench-result-web", app)
                shot("graphviz-svg", directory)
                tap("workbench-app-heathcliff", app)
                tap("workbench-ref-base", app)
                tap("workbench-ref-base/now/readme/md", app)
                tapDot(2, app)
                wait("workbench-result-web", app)
                shot("heathcliff-preview", directory)
            }
        }
    }

    private func editedShot(_ app: XCUIApplication, _ directory: String) {
        tap("workbench-editor", app)
        element("workbench-editor", app).typeText("x")
        wait("workbench-revert", app)
        let revert = element("workbench-revert", app)
        for _ in 0..<6 where !revert.isHittable { element("workbench-pane-editor", app).swipeDown() }
        shot("editor-edited", directory)
        tap("workbench-revert", app)
    }

    private func tapDot(_ index: Int, _ app: XCUIApplication) {
        let control = element("workbench-pane-control", app)
        XCTAssertTrue(control.waitForExistence(timeout: 5))
        control.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1))
            .withOffset(CGVector(dx: CGFloat(index - 1) * 44, dy: -22)).tap()
    }

    private func scrollVisiblePane(_ app: XCUIApplication) {
        for name in ["reference", "editor", "result"] {
            let pane = element("workbench-pane-\(name)", app)
            if pane.exists { pane.swipeUp(); return }
        }
    }

    private func element(_ id: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }
    private func wait(_ id: String, _ app: XCUIApplication) { XCTAssertTrue(element(id, app).waitForExistence(timeout: 5)) }
    private func tap(_ id: String, _ app: XCUIApplication) {
        wait(id, app)
        let target = element(id, app)
        for _ in 0..<6 where !target.isHittable { scrollVisiblePane(app) }
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: target)
        XCTAssertEqual(XCTWaiter.wait(for: [hittable], timeout: 5), .completed)
        target.tap()
    }

    private func shot(_ name: String, _ directory: String) {
        let root = URL(fileURLWithPath: directory)
        let ready = root.appendingPathComponent("\(name).ready")
        let done = root.appendingPathComponent("\(name).done")
        try? FileManager.default.removeItem(at: done)
        XCTAssertTrue(FileManager.default.createFile(atPath: ready.path, contents: Data()))
        let acknowledged = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            FileManager.default.fileExists(atPath: done.path)
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [acknowledged], timeout: 30), .completed)
    }
}
