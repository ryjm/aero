import XCTest

@MainActor
final class ForgeShotTests: XCTestCase {
    private static let scenes = ["repos", "repo", "file", "binary", "empty", "failed", "too-large", "not-loaded"]
    private static let largeScenes = ["repos", "repo", "file"]

    func testForgeShots() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let directory = environment["WB_SHOT_DIR"], !directory.isEmpty else { throw XCTSkip("WB_SHOT_DIR is not set") }
        continueAfterFailure = false
        for appearance in ["light", "dark"] {
            for scene in Self.scenes {
                capture(scene, appearance: appearance, large: false, directory: directory)
            }
            for scene in Self.largeScenes {
                capture(scene, appearance: appearance, large: true, directory: directory)
            }
        }
    }

    private func capture(_ scene: String, appearance: String, large: Bool, directory: String) {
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
        settle(ready)
        shot("forge-\(scene)-\(appearance)\(large ? "-ax5" : "")", directory)
    }

    private func readyElement(_ scene: String, _ app: XCUIApplication) -> XCUIElement {
        switch scene {
        case "repos": element("forge-card-aero", app)
        case "repo": app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "forge-node-")).firstMatch
        case "file": element("forge-line-1", app)
        case "empty": element("forge-empty", app)
        case "failed": element("forge-problem", app)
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
