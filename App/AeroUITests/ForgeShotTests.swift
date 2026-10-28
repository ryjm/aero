import XCTest

@MainActor
final class ForgeShotTests: XCTestCase {
    private struct Capture {
        let scene: String
        let reveal: String?

        init(_ scene: String, reveal: String? = nil) {
            self.scene = scene
            self.reveal = reveal
        }

        var name: String { reveal == nil ? scene : "\(scene)-end" }
    }

    private static let captures: [Capture] = [
        Capture("repos"), Capture("repo"), Capture("repo-readme", reveal: "forge-readme-file"), Capture("branches"), Capture("file"), Capture("binary"),
        Capture("empty"), Capture("failed"), Capture("too-large"), Capture("not-loaded"),
        Capture("file-swift"), Capture("file-hoon"), Capture("file-hoon", reveal: "forge-line-100"), Capture("file-wrap"),
        Capture("history"), Capture("history-capped", reveal: "forge-history-capped"),
        Capture("commit"), Capture("commit-pending"),
        Capture("diff"), Capture("diff", reveal: "forge-diff-no-newline"), Capture("diff-withheld"),
        Capture("diff-multi"), Capture("diff-multi", reveal: "forge-diff-hunk-f3-1"),
        Capture("blame"), Capture("blame-truncated"), Capture("blame-collapsed"),
        Capture("branch-list"), Capture("compare"), Capture("compare", reveal: "forge-diff-file-f2"), Capture("compare-same"), Capture("compare-stale"),
        Capture("repo-sync-diverged"), Capture("desk-sheet"),
        Capture("repos-live"), Capture("activity"), Capture("activity-empty"), Capture("activity-failed"),
    ]
    private static let largeScenes = [
        "repos", "repo", "repo-long", "branches", "file", "file-swift", "file-hoon", "history", "diff", "diff-multi", "blame-collapsed",
        "branch-list", "compare", "compare-same", "repo-sync-diverged", "desk-sheet", "repos-live", "activity",
    ]

    func testForgeShots() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let directory = environment["WB_SHOT_DIR"], !directory.isEmpty else { throw XCTSkip("WB_SHOT_DIR is not set") }
        continueAfterFailure = false
        for appearance in ["light", "dark"] {
            for entry in Self.captures {
                capture(entry, appearance: appearance, large: false, directory: directory)
            }
            for scene in Self.largeScenes {
                capture(Capture(scene), appearance: appearance, large: true, directory: directory)
            }
        }
    }

    private func capture(_ capture: Capture, appearance: String, large: Bool, directory: String) {
        let scene = capture.scene
        let app = XCUIApplication()
        app.launchArguments = [
            "-ryjm.aero.ship", "", "-ryjm.aero.fleet", "", "-ryjm.aero.forge-stage", scene, "-ryjm.aero.appearance", appearance,
        ]
        if large {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        }
        app.launch()
        defer { app.terminate() }
        waitForAppearance(appearance, in: app)
        let ready = readyElement(scene, app)
        XCTAssertTrue(ready.waitForExistence(timeout: 10), "\(scene) never showed its ready element")
        if scene == "repos" {
            let landed = [("forge-card-seer", "Grade cards in place"), ("forge-card-aero", "Add ShipRoute")].map { id, subject in
                XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", subject), object: element(id, app))
            }
            XCTAssertEqual(XCTWaiter.wait(for: landed, timeout: 10), .completed, "a repository card never received its last commit")
        }
        if scene == "branch-list" {
            let counted = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label == %@", "3 ahead, 2 behind"), object: element("forge-branch-counts-fix/wake-on-ship-sleep", app)
            )
            XCTAssertEqual(XCTWaiter.wait(for: [counted], timeout: 10), .completed, "the branch counts never landed")
        }
        if scene == "compare" {
            let counted = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "+"), object: element("forge-compare-summary", app))
            XCTAssertEqual(XCTWaiter.wait(for: [counted], timeout: 10), .completed, "the compare never counted its lines")
        }
        if scene == "repos-live" {
            let first = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "~sampel-palnet forked aero, 12 min"), object: ready)
            XCTAssertEqual(XCTWaiter.wait(for: [first], timeout: 10), .completed, "the first event never reached the ticker")
            let center = CFNotificationCenterGetDarwinNotifyCenter()
            CFNotificationCenterPostNotification(center, CFNotificationName("ryjm.aero.forge-stage.next" as CFString), nil, nil, true)
            let arrived = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "~dister-dozzod pushed to seer, now"), object: ready)
            XCTAssertEqual(XCTWaiter.wait(for: [arrived], timeout: 10), .completed, "the second event never reached the ticker")
        }
        if scene == "commit" {
            let counted = [
                ("forge-change-Sources/Kit/Routes.swift", "Sources/Kit/Routes.swift, modified, 6 added, 6 deleted"),
                ("forge-change-.gitignore", ".gitignore, deleted, 0 added, 2 deleted"),
            ].map { id, label in
                XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: element(id, app))
            }
            XCTAssertEqual(XCTWaiter.wait(for: counted, timeout: 10), .completed, "the commit's counts never landed")
        }
        let badge = element("forge-sync", app)
        if scene.hasPrefix("repo-sync") || badge.exists {
            let landed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND label != %@", "Checking the desk"), object: badge)
            XCTAssertEqual(XCTWaiter.wait(for: [landed], timeout: 10), .completed, "the \(scene) sync badge never landed")
        }
        settle(ready)
        if let end = capture.reveal {
            settle(reveal(end, app))
        }
        shot("forge-\(capture.name)-\(appearance)\(large ? "-ax5" : "")", directory)
    }

    private func readyElement(_ scene: String, _ app: XCUIApplication) -> XCUIElement {
        switch scene {
        case "repos": element("forge-card-aero", app)
        case "repos-live": element("forge-ticker", app)
        case "activity": element("forge-activity-row-0v1a", app)
        case "activity-empty": element("forge-activity-empty", app)
        case "activity-failed": element("forge-problem", app)
        case "repo", "repo-readme", "repo-long", "repo-sync-diverged": app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "forge-node-")).firstMatch
        case "branches": element("forge-ref-refs/heads/main", app)
        case "file", "file-swift", "file-hoon", "file-wrap": element("forge-line-1", app)
        case "empty": element("forge-empty", app)
        case "failed": element("forge-problem", app)
        case "history", "history-capped": element("forge-commit-row-a1a1a1a", app)
        case "commit", "commit-pending": element("forge-change-Sources/Kit/Routes.swift", app)
        case "diff", "diff-multi": element("forge-diff-line-1-1", app)
        case "diff-withheld": element("forge-diff-withheld", app)
        case "blame", "blame-collapsed": element("forge-blame-band-1", app)
        case "blame-truncated": element("forge-blame-notice", app)
        case "branch-list": element("forge-branch-row-main", app)
        case "compare": element("forge-commit-row-4e4e4e4", app)
        case "compare-same": element("forge-compare-same", app)
        case "compare-stale": element("forge-compare-summary", app)
        case "desk-sheet": element("forge-desk-sheet-status", app)
        default: element("forge-withheld", app)
        }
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

    private func reveal(_ id: String, _ app: XCUIApplication) -> XCUIElement {
        let target = element(id, app)
        for _ in 0..<40 where !(target.exists && app.frame.contains(target.frame)) {
            app.swipeUp()
        }
        XCTAssertTrue(target.exists && app.frame.contains(target.frame), "\(id) never came on screen")
        return target
    }

    private func element(_ id: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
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
