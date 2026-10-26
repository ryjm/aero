import XCTest

@MainActor
final class ForgeUITests: XCTestCase {
    func testForgeOpensNativelyFromTheFakeShip() throws {
        let ship = try FakeSeerShip(chargesJSON: FakeSeerShip.urgitCharges, urgitRoutes: true)
        defer { ship.stop() }
        let app = launch()
        defer { app.terminate() }
        connectToFakeShip(app, to: ship, expectedApp: "Forge")
        app.buttons["Forge"].tap()
        XCTAssertTrue(element("forge-repos", app).waitForExistence(timeout: 10))
        XCTAssertTrue(element("forge-card-aero", app).waitForExistence(timeout: 10))
        XCTAssertTrue(element("forge-card-scratch", app).exists)
        XCTAssertFalse(element("ship-web", app).exists)
        XCTAssertEqual(ship.manifestRequestCounts, ["/apps/urgit/aero.json": 1])
        XCTAssertEqual(ship.requestCount("/apps/urgit/api/repositories"), 1)
        XCTAssertEqual(ship.pokeCount, 0)
    }

    func testStageJourney() {
        let app = launch(scene: "repos")
        defer { app.terminate() }
        tap("forge-card-aero", app)
        XCTAssertTrue(element("forge-repo", app).waitForExistence(timeout: 10))
        tap("forge-node-Sources", app)
        tap("forge-node-Sources/App", app)
        tap("forge-node-Sources/App/Main.swift", app)
        XCTAssertTrue(element("forge-file", app).waitForExistence(timeout: 10))
        let line = element("forge-line-1", app)
        XCTAssertTrue(line.waitForExistence(timeout: 10))
        XCTAssertTrue(line.label.hasPrefix("import AeroKit"), "first line reads \(line.label)")
        for title in ["App", "Sources", "aero", "Forge"] {
            back(to: title, app)
        }
        XCTAssertTrue(element("forge-repos", app).waitForExistence(timeout: 10))
        XCTAssertTrue(element("forge-card-aero", app).waitForExistence(timeout: 10))
        XCTAssertEqual(element("chrome-back", app).label, "Apps")
    }

    func testLargeTextKeepsRowsReadable() {
        let app = launch(scene: "repo", arguments: [
            "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL",
        ])
        defer { app.terminate() }
        let sheet = element("forge-repo", app)
        XCTAssertTrue(sheet.waitForExistence(timeout: 10))
        XCTAssertTrue(nodeRows(app).firstMatch.waitForExistence(timeout: 10))
        let rows = nodeRows(app).allElementsBoundByIndex
        XCTAssertFalse(rows.isEmpty)
        for row in rows {
            XCTAssertGreaterThanOrEqual(row.frame.height, 44, "\(row.identifier) is \(row.frame.height) pt tall")
            XCTAssertGreaterThanOrEqual(row.frame.minX, app.frame.minX, "\(row.identifier) leaks off the left edge")
            XCTAssertLessThanOrEqual(row.frame.maxX, app.frame.maxX, "\(row.identifier) leaks off the right edge")
        }
        let branch = element("forge-branch", app)
        XCTAssertTrue(branch.exists)
        XCTAssertTrue(sheet.frame.contains(branch.frame), "the branch pill left its card: \(branch.frame) outside \(sheet.frame)")
        XCTAssertLessThanOrEqual(branch.frame.maxX, app.frame.maxX)
    }

    func testAccessibilityAudit() throws {
        for (scene, ready) in [("repos", "forge-card-aero"), ("repo", "forge-node-Sources"), ("file", "forge-line-1")] {
            let app = launch(scene: scene)
            defer { app.terminate() }
            let target = element(ready, app)
            XCTAssertTrue(target.waitForExistence(timeout: 10))
            if scene == "repos" {
                waitForCards(app)
                settle(target)
            }
            try audit(app)
        }
    }

    private func waitForCards(_ app: XCUIApplication) {
        let landed = [("forge-card-seer", "Grade cards in place"), ("forge-card-aero", "Add ShipRoute")].map { id, subject in
            XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", subject), object: element(id, app))
        }
        XCTAssertEqual(XCTWaiter.wait(for: landed, timeout: 10), .completed, "a repository card never received its last commit")
    }

    private func settle(_ target: XCUIElement) {
        var previous = CGRect.null
        var stable = 0
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let frame = target.frame
            stable = frame == previous ? stable + 1 : 0
            previous = frame
            return stable >= 2
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 20), .completed)
    }

    private func launch(scene: String? = nil, arguments: [String] = []) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ryjm.aero.ship", "", "-ryjm.aero.fleet", ""]
        if let scene { app.launchArguments += ["-ryjm.aero.forge-stage", scene] }
        app.launchArguments += arguments
        app.launch()
        return app
    }

    private func audit(_ app: XCUIApplication) throws {
        let handler: (XCUIAccessibilityAuditIssue) throws -> Bool = { issue in
            print("AUDIT", issue.auditType.rawValue, issue.compactDescription, issue.element?.identifier ?? "", issue.element?.label ?? "", issue.element.map { "\($0.frame)" } ?? "")
            return false
        }
        do {
            try app.performAccessibilityAudit(for: .all, handler)
        } catch let error as NSError where error.domain == "com.apple.xcode.xctest.accessibilityAudit" && error.code == -56 {
            try app.performAccessibilityAudit(for: .all, handler)
        }
    }

    private func back(to title: String, _ app: XCUIApplication) {
        let back = element("chrome-back", app)
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        let labelled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "Back to \(title)"), object: back)
        XCTAssertEqual(XCTWaiter.wait(for: [labelled], timeout: 5), .completed, "back reads \(back.label), not Back to \(title)")
        back.tap()
    }

    private func tap(_ id: String, _ app: XCUIApplication) {
        let target = element(id, app)
        XCTAssertTrue(target.waitForExistence(timeout: 10))
        for _ in 0..<6 where !target.isHittable { app.swipeUp() }
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: target)
        XCTAssertEqual(XCTWaiter.wait(for: [hittable], timeout: 5), .completed, "\(id) is not hittable")
        target.tap()
    }

    private func element(_ id: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func nodeRows(_ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "forge-node-"))
    }
}
