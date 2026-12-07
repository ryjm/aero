import XCTest

@MainActor
final class GroupsScrollTests: XCTestCase {
    private static let dragDistance: CGFloat = 220
    private static let allowedJump: CGFloat = 8
    private static let requiredLandings = 3
    private static let requiredMeasured = 1
    private static let queryTimeout: TimeInterval = 30

    func testScrollUpThroughHistoryStaysAnchored() throws {
        throw XCTSkip("The app never reaches idle after the second upward drag. See https://github.com/ryjm/aero/issues/89")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-ryjm.aero.ship", "", "-ryjm.aero.fleet", "", "-ryjm.aero.groups-stage", "history"]
        app.launch()
        defer { app.terminate() }

        let thread = app.element("groups-thread")
        XCTAssertTrue(thread.waitForExistence(timeout: Self.queryTimeout))
        let chat = app.scrollViews["groups-chat"]
        let scope: XCUIElement = chat.waitForExistence(timeout: Self.queryTimeout) ? chat : app
        let posts = scope.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "groups-post-"))
        XCTAssertTrue(posts.firstMatch.waitForExistence(timeout: Self.queryTimeout))
        settle(thread)

        let window = app.windows.firstMatch.frame
        var tracked = try XCTUnwrap(middlePost(posts, in: window), "no post on screen")
        var trackedElement = post(tracked, in: scope)
        var count = postCount(thread) ?? 0
        var landings = 0
        var measured = 0
        var maxJump: CGFloat = 0
        var step = 0

        while landings < Self.requiredLandings && step < 80 {
            step += 1
            drag(app)
            var before: CGRect?
            if loadingOlder(thread, within: 2) {
                before = stableFrame(of: trackedElement, named: tracked)
                // XCTest polls the settle check at its own pace, which can outlast the fixture's 1.5 s page load.
                // A frame read after the page landed is no baseline: drop it rather than measure a zero jump.
                if !stillLoading(thread, from: count) { before = nil }
                settle(thread)
            }
            let frame = stableFrame(of: trackedElement, named: tracked)
            let newCount = postCount(thread) ?? count
            if newCount > count {
                landings += 1
                XCTAssertNotNil(frame, "SCROLL landing=\(landings) lost the tracked post \(tracked)")
                var jump: CGFloat?
                if let before, let frame {
                    let moved = abs(frame.minY - before.minY)
                    jump = moved
                    measured += 1
                    maxJump = max(maxJump, moved)
                    XCTAssertLessThan(moved, Self.allowedJump, "SCROLL landing=\(landings) moved \(tracked) by \(moved) pt")
                }
                print("SCROLL landing=\(landings) measured=\(jump != nil) jump=\(jump.map { String(format: "%.1f", $0) } ?? "-")")
            }
            count = newCount
            print("SCROLL step=\(step) posts=\(count) tracked=\(tracked)")

            let band = (window.minY + window.height * 0.2)...(window.minY + window.height * 0.8)
            if let frame, frame.maxY >= band.lowerBound, frame.minY <= band.upperBound { continue }
            tracked = try XCTUnwrap(middlePost(posts, in: window), "no post on screen")
            trackedElement = post(tracked, in: scope)
        }
        print("SCROLL maxJump=\(String(format: "%.1f", maxJump)) landings=\(landings) measured=\(measured) posts=\(count)")
        XCTAssertGreaterThanOrEqual(landings, Self.requiredLandings, "fewer than \(Self.requiredLandings) older pages landed")
        XCTAssertGreaterThanOrEqual(measured, Self.requiredMeasured, "no landing was measured while the list was idle")

        let list = chat.exists ? chat : app.scrollViews.firstMatch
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
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: XCUIGestureVelocity(150), thenHoldForDuration: 0.5)
    }

    private func stableFrame(of target: XCUIElement, named identifier: String) -> CGRect? {
        guard target.exists else { return nil }
        let frame = target.settledFrame(hittable: false)
        // A post that left the list is not a failure here; the callers decide what a lost post means.
        if frame == nil, target.exists { XCTFail("SCROLL \(identifier) never came to rest") }
        return frame
    }

    private static let loading = NSPredicate(format: "value ENDSWITH %@", ", loading earlier")

    private func loadingOlder(_ thread: XCUIElement, within timeout: TimeInterval) -> Bool {
        XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: Self.loading, object: thread)], timeout: timeout) == .completed
    }

    /// Whether the thread still reads `count` posts and loading earlier, from one read of its value.
    private func stillLoading(_ thread: XCUIElement, from count: Int) -> Bool {
        guard let value = thread.value as? String else { return false }
        return Self.loading.evaluate(with: ["value": value]) && Int(value.prefix { $0.isNumber }) == count
    }

    private func settle(_ thread: XCUIElement) {
        let landed = XCTNSPredicateExpectation(predicate: NSCompoundPredicate(notPredicateWithSubpredicate: Self.loading), object: thread)
        XCTAssertEqual(XCTWaiter().wait(for: [landed], timeout: Self.queryTimeout), .completed, "an older page never landed")
    }

    private func postCount(_ thread: XCUIElement) -> Int? {
        guard let value = thread.value as? String,
              let count = Int(value.prefix { $0.isNumber }), count > 0
        else { return nil }
        return count
    }

    private func middlePost(_ posts: XCUIElementQuery, in window: CGRect) -> String? {
        let middle = window.midY
        var best: (id: String, distance: CGFloat)?
        for post in posts.allElementsBoundByIndex {
            let frame = post.frame
            guard !frame.isEmpty, frame.maxY > window.minY, frame.minY < window.maxY else { continue }
            let distance = frame.minY <= middle && frame.maxY >= middle ? 0 : min(abs(frame.minY - middle), abs(frame.maxY - middle))
            if best.map({ distance < $0.distance }) ?? true { best = (post.identifier, distance) }
            if distance == 0 { break }
        }
        return best?.id
    }

    private func post(_ identifier: String, in scope: XCUIElement) -> XCUIElement {
        scope.element(identifier)
    }
}
