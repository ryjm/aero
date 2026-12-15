import XCTest

extension XCUIApplication {
    @MainActor
    func firstVisiblePost() throws -> XCUIElement {
        let top = element("chrome-back").frame.maxY
        let bottom = element("groups-composer").frame.minY
        var first: XCUIElementSnapshot?
        func visit(_ node: XCUIElementSnapshot) {
            if node.identifier.hasPrefix("groups-post-"), node.frame.maxY > top, node.frame.minY < bottom,
               node.frame.minY < (first?.frame.minY ?? bottom) {
                first = node
            }
            for child in node.children { visit(child) }
        }
        try visit(element("groups-chat").snapshot())
        let id = try XCTUnwrap(first?.identifier, "No visible post")
        return element(id)
    }
}

@MainActor
final class GroupsScrollTests: XCTestCase {
    func testScrollUpThroughHistoryStaysAnchored() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = [
            "-ryjm.aero.ship", "", "-ryjm.aero.fleet", "", "-ryjm.aero.groups-stage", "history",
            "-ryjm.aero.groups-step-history", "YES"
        ]
        app.launch()
        defer { app.terminate() }

        let chat = app.element("groups-chat")
        let thread = app.element("groups-thread")
        let loading = app.element("groups-loading-older")
        assertSettled(chat, hittable: false)
        for page in 1...3 {
            for _ in 0..<12 {
                if loading.exists { break }
                chat.swipeDown(velocity: .fast)
            }
            assertSettled(loading, hittable: false)
            let post = try app.firstVisiblePost()
            let before = try XCTUnwrap(post.settledFrame(hittable: false))
            app.element("groups-live-older").tap()
            XCTAssertTrue(thread.waitForValue("\((page + 1) * 50) posts", timeout: 10))
            let after = try XCTUnwrap(post.settledFrame(hittable: false))
            XCTAssertEqual(before.minY, after.minY, accuracy: 8)
            print("SCROLL landing=\(page) jump=\(abs(after.minY - before.minY))")
        }

        let options = XCTMeasureOptions()
        options.iterationCount = 3
        measure(metrics: [XCTOSSignpostMetric.scrollDecelerationMetric], options: options) {
            chat.swipeDown(velocity: .fast)
            chat.swipeDown(velocity: .fast)
        }
    }
}
