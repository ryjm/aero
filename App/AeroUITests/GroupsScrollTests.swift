import XCTest

@MainActor
final class GroupsScrollTests: XCTestCase {
    private static let pageSize = 50
    private static let dragDistance: CGFloat = 220
    private static let allowedJump: CGFloat = 8

    func testScrollUpThroughHistoryStaysAnchored() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ryjm.aero.ship", "", "-ryjm.aero.fleet", "", "-ryjm.aero.groups-stage", "history"]
        app.launch()
        defer { app.terminate() }

        let thread = element("groups-thread", in: app)
        XCTAssertTrue(thread.waitForExistence(timeout: 15))
        let posts = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "groups-post-"))
        XCTAssertTrue(posts.firstMatch.waitForExistence(timeout: 15))
        let loading = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Loading earlier posts")).firstMatch
        settle(loading)

        let window = app.windows.firstMatch.frame
        var tracked = try XCTUnwrap(visiblePost(posts, in: window), "no post in the middle of the screen")
        var pages = loadedPages(thread) ?? 1
        var seen = 0
        var baseline: [CGFloat] = []
        var maxJump: CGFloat = 0
        var step = 0

        while pages < 4 && step < 80 {
            step += 1
            let before = element(tracked, in: app).frame.minY
            drag(app)
            let observed = settle(loading)
            if observed { seen += 1 }
            let landedPages = loadedPages(thread) ?? (1 + seen)
            let landed = landedPages > pages
            pages = landedPages

            let target = element(tracked, in: app)
            XCTAssertTrue(target.exists, "SCROLL step=\(step) page=\(pages) lost the tracked post \(tracked)")
            let delta = target.frame.minY - before
            if !landed && !observed && baseline.count < 3 && pages == 1 {
                baseline.append(delta)
            }
            let expected = median(baseline) ?? delta
            let jump = abs(delta - expected)
            maxJump = max(maxJump, jump)
            print("SCROLL step=\(step) page=\(pages) tracked=\(tracked) jump=\(String(format: "%.1f", jump))")
            XCTAssertLessThan(jump, Self.allowedJump, "SCROLL step=\(step) page=\(pages) moved \(delta) pt for a drag that moves \(expected) pt")

            if target.frame.minY > window.minY + window.height * 0.7 {
                tracked = try XCTUnwrap(visiblePost(posts, in: window), "no post in the middle of the screen")
            }
        }
        print("SCROLL maxJump=\(String(format: "%.1f", maxJump)) pages=\(pages)")
        XCTAssertGreaterThanOrEqual(pages, 4, "fewer than three older pages landed")
        XCTAssertLessThan(maxJump, Self.allowedJump)

        let list = app.scrollViews.firstMatch
        guard list.exists else { return }
        let options = XCTMeasureOptions()
        options.iterationCount = 3
        measure(metrics: [XCTOSSignpostMetric.scrollDecelerationMetric], options: options) {
            list.swipeDown(velocity: .fast)
            list.swipeDown(velocity: .fast)
        }
        print("SCROLL hitch ratio is reported above as the Scroll Deceleration Hitch Time Ratio measurement")
    }

    private func drag(_ app: XCUIApplication) {
        let start = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        let end = start.withOffset(CGVector(dx: 0, dy: Self.dragDistance))
        start.press(forDuration: 0.05, thenDragTo: end, withVelocity: XCUIGestureVelocity(400), thenHoldForDuration: 0.3)
    }

    @discardableResult
    private func settle(_ loading: XCUIElement) -> Bool {
        guard loading.exists else { return false }
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: loading)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 15), .completed, "an older page never landed")
        return true
    }

    private func loadedPages(_ thread: XCUIElement) -> Int? {
        guard let value = thread.value as? String,
              let count = Int(value.prefix { $0.isNumber }), count > 0
        else { return nil }
        return (count + Self.pageSize - 1) / Self.pageSize
    }

    private func visiblePost(_ posts: XCUIElementQuery, in window: CGRect) -> String? {
        let top = window.minY + window.height * 0.3
        let bottom = window.minY + window.height * 0.6
        for post in posts.allElementsBoundByIndex {
            let frame = post.frame
            if frame.minY >= top && frame.minY <= bottom { return post.identifier }
        }
        return nil
    }

    private func median(_ values: [CGFloat]) -> CGFloat? {
        guard !values.isEmpty else { return nil }
        return values.sorted()[values.count / 2]
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }
}
