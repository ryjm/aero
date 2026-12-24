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
        tapGroupsAction("groups-show-nicknames", titled: "Show nicknames", in: app)
        assertAuthor("~sampel-palnet", on: last)

        app.terminate()
        app.launch()
        assertAuthor("~sampel-palnet", on: last)
        tapGroupsAction("groups-show-nicknames", titled: "Show nicknames", in: app)
        assertAuthor("Robin", on: last)
    }

    private func assertAuthor(_ name: String, on post: XCUIElement) {
        assertSettled(post)
        waitFor(post.label.hasPrefix("\(name), "), "Expected \(name) as author, got \(post.label)")
        XCTAssertTrue(post.label.contains("night all"), post.label)
    }
}
