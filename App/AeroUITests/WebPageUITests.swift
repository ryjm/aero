import XCTest

@MainActor
final class WebPageUITests: XCTestCase {
    private static let deck = #"{"initial":{"#
        + #""weather":{"title":"Weather","color":"0x5b.8f.c9","href":{"site":"/apps/weather"},"chad":{"site":null}},"#
        + #""groups":{"title":"Groups","color":"0xee.ee.ee","href":{"site":"/apps/groups"},"chad":{"site":null}},"#
        + #""slow":{"title":"Slow","color":"0x2f.6b.4f","href":{"site":"/apps/slow"},"chad":{"site":null}}}}"#

    private var ship: FakeSeerShip!
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        ship = try FakeSeerShip(chargesJSON: Self.deck)
        app = XCUIApplication()
        app.launchArguments = ["-ryjm.aero.ship", "", "-ryjm.aero.fleet", ""]
        app.launch()
        connectToFakeShip(app, to: ship, expectedApp: "Weather")
    }

    override func tearDown() {
        app?.terminate()
        ship?.stop()
        super.tearDown()
    }

    func testASlowPageShowsProgressUntilItArrives() {
        ship.setPage("/apps/weather", .held)
        app.buttons["Weather"].tap()
        let progress = element("web-progress")
        XCTAssertTrue(progress.waitForExistence(timeout: 10), "A held page shows no progress")
        ship.setPage("/apps/weather", nil)
        XCTAssertTrue(app.webViews.staticTexts["Fake Weather"].waitForExistence(timeout: 10))
        gone(progress, "Progress stayed after the page arrived")
    }

    func testADroppedPageExplainsItselfAndRetryRecovers() {
        ship.setPage("/apps/weather", .dropped)
        app.buttons["Weather"].tap()
        let failure = element("web-failure")
        XCTAssertTrue(failure.waitForExistence(timeout: 15), "A dropped page left no explanation")
        XCTAssertTrue(failure.staticTexts["Couldn't reach your ship."].exists)
        ship.setPage("/apps/weather", nil)
        element("web-retry").tap()
        XCTAssertTrue(app.webViews.staticTexts["Fake Weather"].waitForExistence(timeout: 10))
        gone(failure, "The failure stayed after the retry loaded the page")
    }

    func testAMissingPageNamesTheStatus() {
        app.buttons["Groups"].tap()
        let failure = element("web-failure")
        XCTAssertTrue(failure.waitForExistence(timeout: 10), "A 404 page left no explanation")
        let detail = failure.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "404")).firstMatch
        XCTAssertTrue(detail.exists)
    }

    func testAPageTheShipDoesNotServeSaysWhyAndRetryRecovers() {
        ship.setPage("/apps/weather", .missing)
        app.buttons["Weather"].tap()
        let failure = element("web-failure")
        XCTAssertTrue(failure.waitForExistence(timeout: 15))
        XCTAssertTrue(failure.staticTexts["Your ship has no page here (404)."].exists)
        ship.setPage("/apps/weather", nil)
        element("web-retry").tap()
        XCTAssertTrue(app.webViews.staticTexts["Fake Weather"].waitForExistence(timeout: 15))
        gone(failure, "The failure stayed after the retry loaded the page")
        element("chrome-back").tap()
        XCTAssertTrue(element("ship-switcher").waitForExistence(timeout: 10))
    }

    func testAStoppedShipSaysItCannotBeReachedInsteadOfABlankPage() {
        ship.stop()
        app.buttons["Weather"].tap()
        let failure = element("web-failure")
        XCTAssertTrue(failure.waitForExistence(timeout: 30))
        XCTAssertTrue(failure.staticTexts["Couldn't reach your ship."].exists)
        XCTAssertTrue(element("web-retry").isHittable)
        element("chrome-back").tap()
        XCTAssertTrue(element("ship-switcher").waitForExistence(timeout: 10))
    }

    func testAPageReadsAndTakesTapsWhileAnImageIsStillLoading() {
        ship.setPage("/apps/slow/tide.png", .held)
        app.buttons["Slow"].tap()
        let press = app.webViews.buttons["Press"]
        XCTAssertTrue(press.waitForExistence(timeout: 15))
        gone(element("web-opening"), "The opening cover stayed over a page that can be read")
        let progress = element("web-progress")
        XCTAssertTrue(progress.exists, "Progress ended before the page's image arrived")
        press.tap()
        XCTAssertTrue(app.webViews.buttons["Pressed"].waitForExistence(timeout: 5))
        ship.setPage("/apps/slow/tide.png", nil)
        gone(progress, "Progress stayed after the image arrived")
    }

    func testRetryAfterAFailedHopLoadsTheHopNotThePageBehindIt() {
        app.buttons["Weather"].tap()
        XCTAssertTrue(app.webViews.staticTexts["Fake Weather"].waitForExistence(timeout: 10))
        ship.setPage("/apps/weather/forecast", .dropped)
        app.webViews.links["Forecast"].tap()
        let failure = element("web-failure")
        XCTAssertTrue(failure.waitForExistence(timeout: 15))
        gone(app.webViews.staticTexts["Fake Weather"], "The page behind the failure stays in the accessibility tree")
        ship.setPage("/apps/weather/forecast", nil)
        element("web-retry").tap()
        XCTAssertTrue(app.webViews.staticTexts["Fake Forecast"].waitForExistence(timeout: 15))
        gone(failure, "The failure stayed after the retry loaded the page")
        XCTAssertFalse(app.webViews.staticTexts["Fake Weather"].exists)
    }

    func testBackWalksThePagesHistoryBeforeLeavingTheApp() {
        app.buttons["Weather"].tap()
        XCTAssertTrue(app.webViews.staticTexts["Fake Weather"].waitForExistence(timeout: 10))
        let back = element("chrome-back")
        XCTAssertEqual(back.label, "Apps")
        app.webViews.links["Forecast"].tap()
        XCTAssertTrue(app.webViews.staticTexts["Fake Forecast"].waitForExistence(timeout: 10))
        labelled(back, "Back to Fake Weather")
        back.tap()
        XCTAssertTrue(app.webViews.staticTexts["Fake Weather"].waitForExistence(timeout: 10))
        labelled(back, "Apps")
        back.tap()
        XCTAssertTrue(element("ship-switcher").waitForExistence(timeout: 10))
    }

    func testBackFromALinkThatFailedReturnsToThePageItCovered() {
        app.buttons["Weather"].tap()
        XCTAssertTrue(app.webViews.staticTexts["Fake Weather"].waitForExistence(timeout: 10))
        ship.setPage("/apps/weather/forecast", .dropped)
        app.webViews.links["Forecast"].tap()
        let failure = element("web-failure")
        XCTAssertTrue(failure.waitForExistence(timeout: 15))
        let back = element("chrome-back")
        labelled(back, "Back to Fake Weather")
        back.tap()
        gone(failure, "Back left the failure over the page it covered")
        XCTAssertFalse(element("ship-switcher").exists, "Back left the app instead of returning to the page")
        XCTAssertTrue(app.webViews.staticTexts["Fake Weather"].isHittable)
        labelled(back, "Apps")
    }

    func testARetriedLinkStillWalksBackToThePageItCameFrom() {
        app.buttons["Weather"].tap()
        XCTAssertTrue(app.webViews.staticTexts["Fake Weather"].waitForExistence(timeout: 10))
        ship.setPage("/apps/weather/forecast", .dropped)
        app.webViews.links["Forecast"].tap()
        let failure = element("web-failure")
        XCTAssertTrue(failure.waitForExistence(timeout: 15))
        ship.setPage("/apps/weather/forecast", nil)
        element("web-retry").tap()
        XCTAssertTrue(app.webViews.staticTexts["Fake Forecast"].waitForExistence(timeout: 10))
        gone(failure, "The failure stayed after the retry loaded the page")
        let back = element("chrome-back")
        labelled(back, "Back to Fake Weather")
        back.tap()
        XCTAssertTrue(app.webViews.staticTexts["Fake Weather"].waitForExistence(timeout: 10))
        XCTAssertFalse(element("ship-switcher").exists)
        labelled(back, "Apps")
    }

    func testTheEdgeSwipeWalksThePagesHistoryFirst() {
        app.buttons["Weather"].tap()
        XCTAssertTrue(app.webViews.staticTexts["Fake Weather"].waitForExistence(timeout: 10))
        app.webViews.links["Forecast"].tap()
        XCTAssertTrue(app.webViews.staticTexts["Fake Forecast"].waitForExistence(timeout: 10))
        labelled(element("chrome-back"), "Back to Fake Weather")
        edgeSwipe()
        XCTAssertTrue(app.webViews.staticTexts["Fake Weather"].waitForExistence(timeout: 10), "The edge swipe skipped the page's history")
        XCTAssertFalse(element("ship-switcher").exists)
        labelled(element("chrome-back"), "Apps")
        edgeSwipe()
        XCTAssertTrue(element("ship-switcher").waitForExistence(timeout: 10))
    }

    func testALinkThatOpensANewWindowStaysInTheApp() {
        app.buttons["Weather"].tap()
        let link = app.webViews.links["Forecast in a new tab"]
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        link.tap()
        XCTAssertTrue(app.webViews.staticTexts["Fake Forecast"].waitForExistence(timeout: 10), "A new-window link did nothing")
        labelled(element("chrome-back"), "Back to Fake Weather")
    }

    func testALinkToAnotherSiteOpensInTheBrowser() {
        app.buttons["Weather"].tap()
        let link = app.webViews.links["Elsewhere"]
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        link.tap()
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        XCTAssertTrue(safari.wait(for: .runningForeground, timeout: 15), "Another site loaded inside the ship's app")
        app.activate()
        XCTAssertTrue(app.webViews.staticTexts["Fake Weather"].waitForExistence(timeout: 10))
    }

    func testAPageCanAskForConfirmation() {
        app.buttons["Weather"].tap()
        let clear = app.webViews.buttons["Clear"]
        XCTAssertTrue(clear.waitForExistence(timeout: 10))
        clear.tap()
        let alert = app.alerts["Clear the forecast?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "confirm() showed nothing")
        alert.buttons["OK"].tap()
        XCTAssertTrue(app.webViews.staticTexts["Cleared"].waitForExistence(timeout: 5))
    }

    private func edgeSwipe() {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.005, dy: 0.55))
        start.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.55)))
    }

    private func gone(_ target: XCUIElement, _ message: String) {
        let absent = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: target)
        XCTAssertEqual(XCTWaiter.wait(for: [absent], timeout: 10), .completed, message)
    }

    private func labelled(_ target: XCUIElement, _ label: String) {
        let match = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: target)
        XCTAssertEqual(XCTWaiter.wait(for: [match], timeout: 5), .completed, "back reads \(target.label), not \(label)")
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }
}
