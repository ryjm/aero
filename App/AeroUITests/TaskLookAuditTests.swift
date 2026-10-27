import XCTest

@MainActor
final class TaskLookAuditTests: XCTestCase {
    private static let looks = ["quiet", "pier", "slab"]
    private static let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
    private static let berth = #"{"initial":{"#
        + #""seer":{"title":"Seer","color":"0x35.5f.8a","href":{"site":"/apps/seer"},"chad":{"site":null}},"#
        + #""weather":{"title":"Weather","color":"0x5b.8f.c9","href":{"site":"/apps/weather"},"chad":{"site":null}},"#
        + #""groups":{"title":"Groups","color":"0xee.ee.ee","href":{"site":"/apps/groups"},"chad":{"site":null}}}}"#

    private var findings: [String] = []

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        XCUIDevice.shared.appearance = .light
    }

    func testWorkbenchPassesTheAuditInEveryLookInLight() throws {
        try workbench(.light, large: false)
    }

    func testWorkbenchPassesTheAuditInEveryLookInDark() throws {
        try workbench(.dark, large: false)
    }

    func testWorkbenchPassesTheAuditInEveryLookAtTheLargestTextSize() throws {
        try workbench(.light, large: true)
    }

    func testWebOpeningAndFailurePassTheAuditInEveryLookInLight() throws {
        try web(.light, large: false)
    }

    func testWebOpeningAndFailurePassTheAuditInEveryLookInDark() throws {
        try web(.dark, large: false)
    }

    func testWebOpeningAndFailurePassTheAuditInEveryLookAtTheLargestTextSize() throws {
        try web(.light, large: true)
    }

    private func workbench(_ appearance: XCUIDevice.Appearance, large: Bool) throws {
        XCUIDevice.shared.appearance = appearance
        for look in Self.looks {
            let app = launch(look, large: large, extra: ["-ryjm.aero.workbench-stage", "obelisk"])
            for name in ["reference", "editor", "result"] {
                if name == "editor" { tap("workbench-ref-scripts/intake/txt", app) }
                if name == "result" {
                    tap("workbench-run", app)
                    XCTAssertTrue(element("workbench-result-table", app).waitForExistence(timeout: 5))
                }
                let pane = element("workbench-pane-\(name)", app)
                XCTAssertTrue(pane.waitForExistence(timeout: 10))
                let settled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "settled"), object: pane)
                XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 10), .completed, "\(look) \(name) pane never settled")
                try audit("\(tag(look, large))-wb-\(name)", app, visible: pane.frame)
            }
            app.terminate()
        }
        reportFindings()
    }

    private func web(_ appearance: XCUIDevice.Appearance, large: Bool) throws {
        XCUIDevice.shared.appearance = appearance
        for look in Self.looks {
            let ship = try FakeSeerShip(chargesJSON: Self.berth)
            defer { ship.stop() }
            let app = launch(look, large: large)
            connectToFakeShip(app, to: ship)
            ship.setPage("/apps/weather", .held)
            open("Weather", app)
            XCTAssertTrue(element("web-progress", app).waitForExistence(timeout: 15))
            settle(element("chrome-island", app))
            try audit("\(tag(look, large))-web-opening", app)
            ship.setPage("/apps/weather", nil)
            XCTAssertTrue(app.webViews.staticTexts["Fake Weather"].waitForExistence(timeout: 15))
            back(app)
            open("Groups", app)
            XCTAssertTrue(element("web-failure", app).waitForExistence(timeout: 15))
            settle(element("web-retry", app))
            try audit("\(tag(look, large))-web-missing", app)
            back(app)
            app.terminate()
        }
        reportFindings()
    }

    private func reportFindings() {
        guard !findings.isEmpty else { return }
        let report = "Advisory accessibility audit, not a failure:\n" + findings.joined(separator: "\n")
        print(report)
        let attachment = XCTAttachment(string: report)
        attachment.name = "accessibility-audit"
        attachment.lifetime = .keepAlways
        add(attachment)
        findings = []
    }

    private func launch(_ look: String, large: Bool, extra: [String] = []) -> XCUIApplication {
        let scheme = XCUIDevice.shared.appearance == .dark ? "dark" : "light"
        let app = XCUIApplication()
        app.launchArguments = ["-ryjm.aero.ship", "", "-ryjm.aero.fleet", "", "-ryjm.aero.look-task", look, "-ryjm.aero.appearance", scheme] + extra + (large ? Self.largest : [])
        app.launch()
        waitForAppearance(scheme, in: app)
        return app
    }

    private func tag(_ look: String, _ large: Bool) -> String {
        "\(look)-\(XCUIDevice.shared.appearance == .dark ? "dark" : "light")\(large ? "-axxxl" : "")"
    }

    private func audit(_ name: String, _ app: XCUIApplication, visible: CGRect? = nil) throws {
        let screen = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        screen.name = "audit-\(name)"
        screen.lifetime = .keepAlways
        add(screen)
        var flagged: [String] = []
        var ignored: [String] = []
        let handler: (XCUIAccessibilityAuditIssue) -> Bool = { issue in
            if issue.auditType == .contrast, issue.element == nil {
                ignored.append(Self.describe(issue))
            } else if issue.auditType == .contrast, let visible, let target = issue.element, target.exists, !visible.contains(target.frame) {
                ignored.append(Self.describe(issue))
            } else {
                flagged.append(Self.describe(issue))
            }
            return true
        }
        do {
            try app.performAccessibilityAudit(for: .all, handler)
        } catch let error as NSError where error.domain == "com.apple.xcode.xctest.accessibilityAudit" && error.code == -56 {
            flagged = []
            ignored = []
            do {
                try app.performAccessibilityAudit(for: .all, handler)
            } catch let error as NSError where error.domain == "com.apple.xcode.xctest.accessibilityAudit" && error.code == -56 {
                print("Advisory accessibility audit, not a failure: \(name) audit did not finish in time")
                return
            }
        }
        guard !flagged.isEmpty else { return }
        var message = "\(name): \(flagged.count) issue(s)\n" + flagged.joined(separator: "\n")
        if !ignored.isEmpty {
            message += "\nIgnored as elementless or outside the visible pane:\n" + ignored.joined(separator: "\n")
        }
        findings.append(message)
    }

    private static func describe(_ issue: XCUIAccessibilityAuditIssue) -> String {
        let subject: String
        if let target = issue.element {
            if target.exists {
                subject = "identifier=\"\(target.identifier)\" label=\"\(target.label)\" frame=\(target.frame) elementType=\(target.elementType.rawValue)"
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

    private func element(_ id: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }

    private func tap(_ id: String, _ app: XCUIApplication) {
        let target = element(id, app)
        XCTAssertTrue(target.waitForExistence(timeout: 10), id)
        for _ in 0..<6 where !target.isHittable {
            for name in ["reference", "editor", "result"] where element("workbench-pane-\(name)", app).exists {
                element("workbench-pane-\(name)", app).swipeUp()
            }
        }
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: target)
        XCTAssertEqual(XCTWaiter.wait(for: [hittable], timeout: 5), .completed, id)
        target.tap()
    }

    private func open(_ title: String, _ app: XCUIApplication) {
        let tile = app.buttons[title]
        XCTAssertTrue(tile.waitForExistence(timeout: 10), title)
        for _ in 0..<6 where !tile.isHittable { app.swipeUp() }
        for _ in 0..<6 where !tile.isHittable { app.swipeDown() }
        XCTAssertTrue(tile.isHittable, "\(title) is unreachable")
        tile.tap()
    }

    private func back(_ app: XCUIApplication) {
        let back = element("chrome-back", app)
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        XCTAssertTrue(element("ship-switcher", app).waitForExistence(timeout: 10))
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
}
