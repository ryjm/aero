import XCTest

@MainActor
final class GroupsNicknameUITests: XCTestCase {
    func testThreadAuthorNicknamePreferenceSurvivesRelaunch() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-ryjm.aero.ship", "", "-ryjm.aero.fleet", "", "-ryjm.aero.groups-stage", "thread",
            "-ryjm.aero.groups-stage-profile", UUID().uuidString
        ]
        app.launch()
        defer { app.terminate() }
        let last = app.element("groups-post-1795545420000")

        assertAuthor("Robin", on: last)
        toggleNicknames(in: app)
        assertAuthor("~sampel-palnet", on: last)

        app.terminate()
        app.launch()
        assertAuthor("~sampel-palnet", on: last)
        toggleNicknames(in: app)
        assertAuthor("Robin", on: last)
    }

    private func assertAuthor(_ name: String, on post: XCUIElement) {
        assertSettled(post)
        waitFor(post.label.hasPrefix("\(name), "), "Expected \(name) as author, got \(post.label)")
        XCTAssertTrue(post.label.contains("night all"), post.label)
    }

    private func toggleNicknames(in app: XCUIApplication) {
        let toggle = app.element("groups-show-nicknames")
        let more = app.navigationBars.buttons["More"].firstMatch
        waitFor((toggle.exists && toggle.isHittable) || (more.exists && more.isHittable), "Cannot reach Show nicknames")
        let inMenu = !toggle.exists || !toggle.isHittable
        if inMenu { more.tap() }
        assertSettled(toggle)
        toggle.tap()
        if inMenu && !toggle.waitForAbsence(timeout: 1) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.7)).tap()
            XCTAssertTrue(toggle.waitForAbsence(timeout: 5))
        }
    }
}
