import XCTest

@MainActor
final class GroupsScrollTests: XCTestCase {
    private static let pageSize = 50
    private static let dragDistance: CGFloat = 220
    private static let allowedJump: CGFloat = 8
    private static let requiredLandings = 3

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
        var tracked = try XCTUnwrap(middlePost(posts, in: window), "no post on screen")
        var pages = loadedPages(thread) ?? 1
        var landings = 0
        var maxJump: CGFloat = 0
        var step = 0

        while landings < Self.requiredLandings && step < 80 {
            step += 1
            drag(app)
            var frame = stableFrame(of: tracked, in: app)
            var jump: CGFloat?
            if loading.exists, let before = frame {
                settle(loading)
                let after = stableFrame(of: tracked, in: app)
                XCTAssertNotNil(after, "SCROLL step=\(step) lost the tracked post \(tracked) when a page landed")
                if let after {
                    landings += 1
                    let moved = abs(after.minY - before.minY)
                    jump = moved
                    maxJump = max(maxJump, moved)
                    print("SCROLL landing=\(landings) jump=\(String(format: "%.1f", moved))")
                    XCTAssertLessThan(moved, Self.allowedJump, "SCROLL landing=\(landings) moved \(tracked) by \(moved) pt")
                }
                frame = after
            }
            pages = loadedPages(thread) ?? pages
            print("SCROLL step=\(step) page=\(pages) tracked=\(tracked) landed=\(jump != nil)")

            let band = (window.minY + window.height * 0.2)...(window.minY + window.height * 0.8)
            if let frame, frame.maxY >= band.lowerBound, frame.minY <= band.upperBound { continue }
            tracked = try XCTUnwrap(middlePost(posts, in: window), "no post on screen")
        }
        print("SCROLL maxJump=\(String(format: "%.1f", maxJump)) landings=\(landings) pages=\(pages)")
        XCTAssertGreaterThanOrEqual(landings, Self.requiredLandings, "fewer than \(Self.requiredLandings) older pages were seen landing")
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
        start.press(forDuration: 0.1, thenDragTo: end, withVelocity: XCUIGestureVelocity(150), thenHoldForDuration: 0.5)
    }

    private func stableFrame(of identifier: String, in app: XCUIApplication) -> CGRect? {
        let target = element(identifier, in: app)
        let deadline = Date().addingTimeInterval(10)
        var last: CGRect?
        var since = Date()
        while Date() < deadline {
            guard target.exists else { return nil }
            let frame = target.frame
            if let last, abs(last.minY - frame.minY) < 0.5 {
                if Date().timeIntervalSince(since) >= 0.3 { return frame }
            } else {
                since = Date()
            }
            last = frame
            Thread.sleep(forTimeInterval: 0.05)
        }
        XCTFail("SCROLL \(identifier) never came to rest")
        return last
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

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }
}
