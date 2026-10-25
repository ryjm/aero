import XCTest

@MainActor
final class WorkbenchUITests: XCTestCase {
    func testNativeWorkbenchHeaderCyclesResolvedChargesAndSkipsMissing() throws {
        let ship = try FakeSeerShip(chargesJSON: FakeSeerShip.workbenchCharges, workbenchRoutes: true)
        defer { ship.stop() }
        let app = launch(stage: "")
        defer { app.terminate() }
        connectToFakeShip(app, to: ship, expectedApp: "Obelisk")
        app.buttons["Obelisk"].tap()
        XCTAssertTrue(element("workbench-screen", app).waitForExistence(timeout: 10))
        for id in ["obelisk", "graph-viz"] {
            XCTAssertTrue(element("workbench-app-\(id)", app).waitForExistence(timeout: 10))
        }
        let expected = ["/apps/obelisk/aero.json": 1, "/apps/graph-viz/aero.json": 1, "/heathcliff/aero.json": 1]
        func selected(_ graph: Bool) {
            currentApp(graph ? "graph-viz" : "obelisk", title: graph ? "Graph Viz" : "Obelisk", app)
            let label = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label == %@", graph ? "Graph Viz Files" : "Obelisk Schema"),
                object: element("workbench-pane-control", app)
            )
            XCTAssertEqual(XCTWaiter.wait(for: [label], timeout: 5), .completed)
            XCTAssertFalse(element("workbench-app-heathcliff", app).exists)
            XCTAssertEqual(ship.manifestRequestCounts, expected)
        }
        selected(false)
        for forward in [true, false, true, false] {
            for graph in [true, false] {
                let header = element("workbench-header", app)
                if forward { header.swipeLeft() } else { header.swipeRight() }
                selected(graph)
            }
        }
        tap("workbench-app-graph-viz", app)
        selected(true)
        tap("workbench-app-obelisk", app)
        selected(false)
    }

    func testPaneRingSixStepsBothWaysAndDotJump() {
        let app = launch()
        defer { app.terminate() }
        pane("reference", app)
        let forward = ["editor", "result", "reference", "editor", "result", "reference"]
        var current = "reference"
        for next in forward {
            swipe(current, forward: true, app)
            pane(next, app)
            current = next
        }
        for next in ["result", "editor", "reference", "result", "editor", "reference"] {
            swipe(current, forward: false, app)
            pane(next, app)
            current = next
        }
        tapDot(2, app)
        pane("result", app)
        tapDot(0, app)
        pane("reference", app)
    }

    func testRunProblemAndShowInEditor() {
        let app = launch()
        defer { app.terminate() }
        tap("workbench-ref-scripts/intake/txt", app)
        pane("editor", app)
        tap("workbench-run", app)
        pane("result", app)
        XCTAssertTrue(element("workbench-result-table", app).waitForExistence(timeout: 5))
        tapDot(0, app)
        tap("workbench-ref-scripts/broken/txt", app)
        tap("workbench-run", app)
        XCTAssertTrue(element("workbench-problem", app).waitForExistence(timeout: 5))
        app.buttons["Show in editor"].tap()
        pane("editor", app)
        XCTAssertTrue(app.staticTexts["Line 3, column 9"].waitForExistence(timeout: 5))
    }

    func testAppRingRetainsResultAndIslandTitleFollows() {
        let app = launch()
        defer { app.terminate() }
        tap("workbench-ref-scripts/intake/txt", app)
        tap("workbench-run", app)
        XCTAssertTrue(element("workbench-result-table", app).waitForExistence(timeout: 5))
        for (id, title) in [("graph-viz", "Graph Viz"), ("heathcliff", "Heathcliff")] {
            element("workbench-header", app).swipeLeft()
            currentApp(id, title: title, app)
            pane("reference", app)
        }
        for (id, title) in [("graph-viz", "Graph Viz"), ("obelisk", "Obelisk")] {
            element("workbench-header", app).swipeRight()
            currentApp(id, title: title, app)
        }
        pane("result", app)
        XCTAssertTrue(element("workbench-result-table", app).waitForExistence(timeout: 5))
    }

    func testGraphAndHeathcliffPreview() {
        let app = launch()
        defer { app.terminate() }
        tap("workbench-app-graph-viz", app)
        tap("workbench-ref-hello/txt", app)
        settled("editor", app)
        tap("workbench-run", app)
        settled("result", app)
        XCTAssertTrue(element("workbench-result-web", app).waitForExistence(timeout: 5))
        tap("workbench-app-heathcliff", app)
        tap("workbench-ref-base", app)
        tap("workbench-ref-base/now/readme/md", app)
        pane("editor", app)
        XCTAssertTrue(app.staticTexts["Read-only"].exists)
        tapDot(2, app)
        settled("result", app)
        XCTAssertTrue(element("workbench-result-web", app).waitForExistence(timeout: 5))
    }

    func testSoloHasNoAppTiles() {
        let app = launch(stage: "solo")
        defer { app.terminate() }
        pane("reference", app)
        for id in ["obelisk", "graph-viz", "heathcliff"] { XCTAssertFalse(element("workbench-app-\(id)", app).exists) }
        element("workbench-header", app).swipeLeft()
        let switched = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", "Obelisk"), object: element("chrome-island", app))
        XCTAssertEqual(XCTWaiter.wait(for: [switched], timeout: 3), .timedOut)
        for id in ["obelisk", "graph-viz", "heathcliff"] { XCTAssertFalse(element("workbench-app-\(id)", app).exists) }
        settled("reference", app)
        XCTAssertEqual(element("chrome-island", app).label, "Obelisk")
    }

    func testPaneControlAdjustsBothWays() {
        let app = launch()
        defer { app.terminate() }
        pane("reference", app)
        let control = element("workbench-pane-control", app)
        XCTAssertEqual(control.label, "Obelisk Schema")
        XCTAssertEqual(control.value as? String, "page 1 of 3")
        control.swipeUp()
        pane("editor", app)
        XCTAssertEqual(control.value as? String, "page 2 of 3")
        control.swipeDown()
        pane("reference", app)
    }

    func testReducedMotionStillPagesBothWays() {
        let app = launch(arguments: ["-ryjm.aero.workbench-reduce-motion", "YES"])
        defer { app.terminate() }
        pane("reference", app)
        swipe("reference", forward: true, app)
        pane("editor", app)
        swipe("editor", forward: true, app)
        pane("result", app)
        swipe("result", forward: false, app)
        pane("editor", app)
        tapDot(0, app)
        pane("reference", app)
    }

    func testEditorKeepsStraightQuotes() {
        let app = launch()
        defer { app.terminate() }
        tap("workbench-ref-scripts/intake/txt", app)
        pane("editor", app)
        let editor = element("workbench-editor", app)
        editor.tap()
        editor.typeText("'x'")
        let value = editor.value as? String ?? ""
        XCTAssertTrue(value.contains("'x'"))
        XCTAssertFalse(value.contains("’"))
    }

    func testEditedOpenCanCancelOrDiscard() {
        let app = launch()
        defer { app.terminate() }
        tap("workbench-ref-scripts/intake/txt", app)
        let editor = element("workbench-editor", app)
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        editor.typeText("x")
        tapDot(0, app)
        tap("workbench-ref-scripts/broken/txt", app)
        XCTAssertTrue(app.buttons["Keep Editing"].waitForExistence(timeout: 5))
        app.buttons["Keep Editing"].tap()
        pane("reference", app)
        tap("workbench-ref-scripts/broken/txt", app)
        XCTAssertTrue(app.buttons["Discard"].waitForExistence(timeout: 5))
        app.buttons["Discard"].tap()
        pane("editor", app)
        let title = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "broken txt"), object: element("workbench-document-title", app))
        XCTAssertEqual(XCTWaiter.wait(for: [title], timeout: 5), .completed)
    }

    func testLightAccessibility() throws {
        XCUIDevice.shared.appearance = .light
        try audit(appearance: "light")
    }
    func testDarkAccessibility() throws {
        XCUIDevice.shared.appearance = .dark
        defer { XCUIDevice.shared.appearance = .light }
        try audit(appearance: "dark")
    }
    func testLargestTextAccessibility() throws {
        try audit(appearance: "light", arguments: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
    }

    private func audit(appearance: String, arguments: [String] = []) throws {
        let app = launch(arguments: ["-ryjm.aero.appearance", appearance] + arguments)
        defer { app.terminate() }
        waitForAppearance(appearance, in: app)
        for name in ["reference", "editor", "result"] {
            if name == "editor" { tap("workbench-ref-scripts/intake/txt", app) }
            if name == "result" {
                tap("workbench-run", app)
                XCTAssertTrue(element("workbench-result-table", app).waitForExistence(timeout: 5))
            }
            pane(name, app)
            settled(name, app)
            let visibleFrame = element("workbench-pane-\(name)", app).frame
            var findings: [String] = []
            var ignored: [String] = []
            try app.performAccessibilityAudit { issue in
                if issue.auditType == .contrast, issue.element == nil {
                    ignored.append(Self.describe(issue))
                } else if issue.auditType == .contrast, let target = issue.element, target.exists, !visibleFrame.contains(target.frame) {
                    ignored.append(Self.describe(issue))
                } else {
                    findings.append(Self.describe(issue))
                }
                return true
            }
            guard !findings.isEmpty else { continue }
            let screen = app.screenshot()
            let shot = XCTAttachment(screenshot: screen)
            shot.name = "audit-\(name)-pane"
            shot.lifetime = .keepAlways
            add(shot)
            var message = "Accessibility audit of the \(name) pane found \(findings.count) issue(s):\n" + findings.joined(separator: "\n")
            if !ignored.isEmpty {
                message += "\nIgnored as elementless or outside the visible pane (\(visibleFrame)):\n" + ignored.joined(separator: "\n")
            }
            XCTFail(message)
        }
    }

    private static func describe(_ issue: XCUIAccessibilityAuditIssue) -> String {
        let subject: String
        if let target = issue.element {
            if target.exists {
                subject = "identifier=\"\(target.identifier)\" label=\"\(target.label)\" frame=\(target.frame) elementType=\(name(of: target.elementType))"
            } else {
                subject = "element no longer exists"
            }
        } else {
            subject = "no element"
        }
        return "- [\(name(of: issue.auditType))] \(issue.compactDescription) | \(issue.detailedDescription) | \(subject)"
    }

    private static func name(of type: XCUIAccessibilityAuditType) -> String {
        let names: [(XCUIAccessibilityAuditType, String)] = [
            (.contrast, "contrast"), (.elementDetection, "elementDetection"), (.hitRegion, "hitRegion"),
            (.sufficientElementDescription, "sufficientElementDescription"), (.dynamicType, "dynamicType"),
            (.textClipped, "textClipped"), (.trait, "trait"),
        ]
        let matched = names.filter { type.contains($0.0) }.map(\.1)
        return matched.isEmpty ? "auditType \(type.rawValue)" : matched.joined(separator: ",")
    }

    private static func name(of type: XCUIElement.ElementType) -> String {
        switch type {
        case .staticText: "staticText"
        case .button: "button"
        case .other: "other"
        case .image: "image"
        case .cell: "cell"
        case .textView: "textView"
        case .textField: "textField"
        case .scrollView: "scrollView"
        case .table: "table"
        case .webView: "webView"
        case .window: "window"
        default: "elementType \(type.rawValue)"
        }
    }

    private func launch(stage: String = "obelisk", arguments: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ryjm.aero.ship", "", "-ryjm.aero.fleet", "", "-ryjm.aero.workbench-stage", stage] + arguments
        app.launch()
        return app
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

    private func tap(_ id: String, _ app: XCUIApplication) {
        let target = element(id, app)
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        for _ in 0..<6 where !target.isHittable { scrollVisiblePane(app) }
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: target)
        XCTAssertEqual(XCTWaiter.wait(for: [hittable], timeout: 5), .completed)
        target.tap()
    }

    private func pane(_ name: String, _ app: XCUIApplication) {
        XCTAssertTrue(element("workbench-pane-\(name)", app).waitForExistence(timeout: 5))
        for other in ["reference", "editor", "result"] where name != other {
            let absent = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element("workbench-pane-\(other)", app))
            XCTAssertEqual(XCTWaiter.wait(for: [absent], timeout: 5), .completed)
        }
    }

    private func settled(_ name: String, _ app: XCUIApplication) {
        let value = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'settled'"), object: element("workbench-pane-\(name)", app))
        XCTAssertEqual(XCTWaiter.wait(for: [value], timeout: 10), .completed, "The \(name) pane never reported settled")
    }

    private func currentApp(_ id: String, title: String, _ app: XCUIApplication) {
        let value = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: element("workbench-app-\(id)", app))
        XCTAssertEqual(XCTWaiter.wait(for: [value], timeout: 5), .completed)
        let island = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", title), object: element("chrome-island", app))
        XCTAssertEqual(XCTWaiter.wait(for: [island], timeout: 5), .completed)
    }

    private func swipe(_ name: String, forward: Bool, _ app: XCUIApplication) {
        let target = element("workbench-pane-\(name)", app)
        let start = target.coordinate(withNormalizedOffset: CGVector(dx: forward ? 0.85 : 0.15, dy: 0.72))
        let end = target.coordinate(withNormalizedOffset: CGVector(dx: forward ? 0.15 : 0.85, dy: 0.72))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
    }
}
