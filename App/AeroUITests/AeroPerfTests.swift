import XCTest

@MainActor
final class AeroPerfTests: XCTestCase {
    private static let subsystem = "ryjm.aero"
    private static let category = "perf"

    private static let fleetCharges = #"{"initial":{"#
        + #""seer":{"title":"Seer","color":"0x35.5f.8a","href":{"site":"/apps/seer"},"chad":{"site":null}},"#
        + #""bundle":{"title":"Bundle","color":"0xd6.e4.d1","href":{"site":"/apps/bundle"},"chad":{"site":null}},"#
        + #""groups":{"title":"Groups","color":"0xee.ee.ee","href":{"site":"/apps/groups"},"chad":{"site":null}},"#
        + #""talk":{"title":"Talk","color":"0x3d.4e.5c","href":{"site":"/apps/talk"},"chad":{"site":null}}}}"#

    private static let longCharges: String = {
        let tools = Array("abcdefghijklmno").map { ("tool-\($0)", "Tool \(String($0).uppercased())") }
        let entries = [("groups", "Groups"), ("landscape", "Landscape"), ("pals", "Pals"), ("seer", "Seer"), ("talk", "Talk")] + tools
        let apps = entries.map { desk, title in
            "\"\(desk)\":{\"title\":\"\(title)\",\"color\":\"0x35.5f.8a\",\"href\":{\"site\":\"/apps/\(desk)\"},\"chad\":{\"site\":null}}"
        }
        return "{\"initial\":{\(apps.joined(separator: ","))}}"
    }()

    private static let necCharges = #"{"initial":{"pals":{"title":"Pals","color":"0x35.5f.8a","href":{"site":"/apps/pals"},"chad":{"site":null}},"terminal":{"title":"Terminal","color":"0x1a.1a.1a","href":{"site":"/apps/terminal"},"chad":{"site":null}}}}"#

    override func setUp() async throws {
        guard Self.enabled else {
            throw XCTSkip("Perf suite runs only with AERO_PERF=1 in the runner environment or an App/AeroUITests/.aero-perf file")
        }
        continueAfterFailure = false
        Self.logLoad("start")
    }

    override func tearDown() async throws {
        if Self.enabled { Self.logLoad("end") }
    }

    private static func logLoad(_ moment: String) {
        var load = [Double](repeating: 0, count: 3)
        let averages = getloadavg(&load, 3) == 3 ? load.map { String(format: "%.2f", $0) }.joined(separator: " ") : "unavailable"
        XCTContext.runActivity(named: "host load \(moment) \(Date().formatted(.iso8601)): \(averages)") { _ in }
    }

    private static var enabled: Bool {
        let marker = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(".aero-perf")
        return ProcessInfo.processInfo.environment["AERO_PERF"] == "1" || FileManager.default.fileExists(atPath: marker.path)
    }

    func testColdLaunchToConnectForm() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-ryjm.aero.ship", "", "-ryjm.aero.fleet", ""]
        measure(metrics: [XCTApplicationLaunchMetric(waitUntilResponsive: true)], options: Self.options()) {
            app.launch()
            XCTAssertTrue(element("ship-url", in: app).waitForExistence(timeout: 10))
            app.terminate()
        }
    }

    func testRestoreLaunchToLiveDock() throws {
        let ship = try FakeSeerShip(chargesJSON: Self.fleetCharges)
        defer { ship.stop() }
        let first = isolatedApp()
        connectToFakeShip(first, to: ship)
        first.terminate()
        let app = XCUIApplication()
        let metrics: [any XCTMetric] = [XCTApplicationLaunchMetric(waitUntilResponsive: true), signpost("Board")]
        measure(metrics: metrics, options: Self.options(manualStop: true)) {
            app.launch()
            XCTAssertTrue(app.buttons["Bundle"].waitForExistence(timeout: 15))
            stopMeasuring()
            app.terminate()
        }
    }

    func testOpenWebApp() throws {
        let ship = try FakeSeerShip(chargesJSON: Self.fleetCharges)
        defer { ship.stop() }
        let app = isolatedApp()
        defer { app.terminate() }
        connectToFakeShip(app, to: ship)
        let spans: [any XCTMetric] = ["Open", "Manifest", "Seed", "Unwatch", "WebLoad"].map { signpost($0) }
        let metrics = spans + [XCTMemoryMetric(application: app)]
        measure(metrics: metrics, options: Self.options(manualStop: true)) {
            app.buttons["Bundle"].tap()
            XCTAssertTrue(app.webViews.staticTexts["Fake Bundle"].waitForExistence(timeout: 15))
            stopMeasuring()
            returnHome(app)
        }
    }

    func testFirstWebOpenAfterLaunch() throws {
        let ship = try FakeSeerShip(chargesJSON: Self.fleetCharges)
        defer { ship.stop() }
        let first = isolatedApp()
        connectToFakeShip(first, to: ship)
        first.terminate()
        let app = XCUIApplication()
        let metrics: [any XCTMetric] = [signpost("Open"), signpost("WebLoad")]
        measure(metrics: metrics, options: Self.options(manualStop: true)) {
            app.launch()
            XCTAssertTrue(app.buttons["Bundle"].waitForExistence(timeout: 15))
            app.buttons["Bundle"].tap()
            XCTAssertTrue(app.webViews.staticTexts["Fake Bundle"].waitForExistence(timeout: 15))
            stopMeasuring()
            app.terminate()
        }
    }

    func testRepeatedWebOpensMemory() throws {
        let ship = try FakeSeerShip(chargesJSON: Self.fleetCharges)
        defer { ship.stop() }
        let app = isolatedApp()
        defer { app.terminate() }
        connectToFakeShip(app, to: ship)
        measure(metrics: [XCTMemoryMetric(application: app)], options: Self.options()) {
            for _ in 0..<3 {
                app.buttons["Bundle"].tap()
                XCTAssertTrue(app.webViews.staticTexts["Fake Bundle"].waitForExistence(timeout: 15))
                returnHome(app)
            }
        }
    }

    func testRepeatedWorkbenchOpensMemory() throws {
        let ship = try FakeSeerShip(chargesJSON: FakeSeerShip.workbenchCharges, workbenchRoutes: true)
        defer { ship.stop() }
        let app = isolatedApp()
        defer { app.terminate() }
        connectToFakeShip(app, to: ship, expectedApp: "Obelisk")
        measure(metrics: [XCTMemoryMetric(application: app)], options: Self.options()) {
            for _ in 0..<3 {
                app.buttons["Obelisk"].tap()
                XCTAssertTrue(element("workbench-screen", in: app).waitForExistence(timeout: 10))
                let back = element("chrome-back", in: app)
                XCTAssertTrue(back.waitForExistence(timeout: 5))
                back.tap()
                XCTAssertTrue(app.buttons["Obelisk"].waitForExistence(timeout: 10))
            }
        }
    }

    func testShipSwitch() throws {
        let zod = try FakeSeerShip(shipName: "~zod", chargesJSON: Self.fleetCharges)
        defer { zod.stop() }
        let nec = try FakeSeerShip(shipName: "~nec", chargesJSON: Self.necCharges)
        defer { nec.stop() }
        let app = isolatedApp()
        defer { app.terminate() }
        connectToFakeShip(app, to: zod)
        let pill = element("ship-switcher", in: app)
        pill.tap()
        element("ship-add", in: app).tap()
        connectToFakeShip(app, to: nec)
        var landing = "Bundle"
        let metrics: [any XCTMetric] = [signpost("Leave"), signpost("Board")]
        measure(metrics: metrics, options: Self.options(manualStop: true)) {
            pill.tap()
            let other = element("ship-row-1", in: app)
            XCTAssertTrue(other.waitForExistence(timeout: 5))
            other.tap()
            XCTAssertTrue(app.buttons[landing].waitForExistence(timeout: 15))
            stopMeasuring()
            landing = landing == "Bundle" ? "Pals" : "Bundle"
        }
    }

    func testIdleHome() throws {
        let ship = try FakeSeerShip(chargesJSON: Self.fleetCharges)
        defer { ship.stop() }
        let app = isolatedApp()
        defer { app.terminate() }
        connectToFakeShip(app, to: ship)
        let metrics: [any XCTMetric] = [XCTCPUMetric(application: app), XCTMemoryMetric(application: app)]
        measure(metrics: metrics, options: Self.options()) {
            _ = XCTWaiter.wait(for: [XCTestExpectation(description: "idle window")], timeout: 5)
        }
    }

    func testIdleWebApp() throws {
        let ship = try FakeSeerShip(chargesJSON: Self.fleetCharges)
        defer { ship.stop() }
        let app = isolatedApp()
        defer { app.terminate() }
        connectToFakeShip(app, to: ship)
        app.buttons["Bundle"].tap()
        XCTAssertTrue(app.webViews.staticTexts["Fake Bundle"].waitForExistence(timeout: 15))
        let metrics: [any XCTMetric] = [XCTCPUMetric(application: app), XCTMemoryMetric(application: app)]
        measure(metrics: metrics, options: Self.options()) {
            _ = XCTWaiter.wait(for: [XCTestExpectation(description: "idle window")], timeout: 5)
        }
    }

    func testSeertileBurst() throws {
        let ship = try FakeSeerShip(chargesJSON: Self.fleetCharges)
        defer { ship.stop() }
        let app = isolatedApp()
        defer { app.terminate() }
        connectToFakeShip(app, to: ship)
        let subscribed = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in ship.seertileSubscriptionCount > 0 }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [subscribed], timeout: 10), .completed)
        var burst = 0
        var missed: [Int] = []
        measure(metrics: [XCTCPUMetric(application: app)], options: Self.options()) {
            let base = 1000 * (burst + 1)
            for count in base..<(base + 200) {
                ship.emitReview(count)
            }
            let last = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "\((base + 199).formatted()) cards due in Seer")).firstMatch
            if !last.waitForExistence(timeout: 15) { missed.append(burst) }
            burst += 1
        }
        XCTContext.runActivity(named: "bursts run \(burst), missing the final count \(missed)") { _ in }
        XCTAssertEqual(missed, [])
    }

    func testAppListScroll() throws {
        let ship = try FakeSeerShip(chargesJSON: Self.longCharges)
        defer { ship.stop() }
        let app = isolatedApp()
        defer { app.terminate() }
        connectToFakeShip(app, to: ship, expectedApp: "Groups")
        element("dock-toggle", in: app).tap()
        XCTAssertTrue(element("dock-app-groups", in: app).waitForExistence(timeout: 5))
        let list = app.scrollViews.firstMatch
        measure(metrics: [XCTOSSignpostMetric.scrollDecelerationMetric], options: Self.options()) {
            list.swipeUp(velocity: .fast)
            list.swipeDown(velocity: .fast)
        }
    }

    private static func options(manualStop: Bool = false) -> XCTMeasureOptions {
        let options = XCTMeasureOptions()
        options.iterationCount = 7
        if manualStop { options.invocationOptions = [.manuallyStop] }
        return options
    }

    private func signpost(_ name: String) -> XCTOSSignpostMetric {
        XCTOSSignpostMetric(subsystem: Self.subsystem, category: Self.category, name: name)
    }

    private func isolatedApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ryjm.aero.ship", "", "-ryjm.aero.fleet", ""]
        app.launch()
        return app
    }

    private func returnHome(_ app: XCUIApplication) {
        let back = element("chrome-back", in: app)
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        back.tap()
        XCTAssertTrue(app.buttons["Bundle"].waitForExistence(timeout: 10))
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }
}
