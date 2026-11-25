import Vision
import XCTest

/// What VoiceOver would traverse, read from the accessibility tree, and the reader's place across a
/// text size change in one visit. XCUITest cannot move VoiceOver focus or speak; a VoiceOver pass by
/// hand still has to confirm forward and backward traversal, visible focus and one activation.
@MainActor
final class SeerTraversalUITests: XCTestCase {
    private static let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
    private static let backWords = ["Alpha", "Bravo", "Charlie", "Delta", "Echo", "Foxtrot", "Golf",
                                    "Hotel", "India", "Juliet", "Kilo", "Lima", "Mike", "Oscar"]
    private static let frontWords = ["Amber", "Coral", "Ivory", "Olive", "Pearl", "Russet", "Sienna", "Topaz", "Umber"]

    /// One paragraph per word, the word repeated so every wrapped line names its paragraph.
    private static func paragraphs(_ words: [String]) -> String {
        words.map { Array(repeating: $0, count: 8).joined(separator: " ") }.joined(separator: "\n\n")
    }

    private static let longCard = FakeSeerShip.libraryJSON(
        own: [FakeSeerDeck(owner: "~zod", name: "practice", title: "Practice", cards: [
            FakeSeerCard(id: "long", title: "Long card", front: paragraphs(frontWords), back: paragraphs(backWords)),
        ])],
        queue: [("~zod", "practice", "long")]
    )

    /// A short question over the long answer: the test is about the answer's page.
    private static let longAnswer = FakeSeerShip.libraryJSON(
        own: [FakeSeerDeck(owner: "~zod", name: "practice", title: "Practice", cards: [
            FakeSeerCard(id: "long", title: "Long card", front: "Which words follow?", back: paragraphs(backWords)),
        ])],
        queue: [("~zod", "practice", "long")]
    )

    // MARK: VoiceOver order and exposure

    /// On a long answer scrolled to its middle and to its end, the page's elements are exposed in the
    /// order they are displayed, none at a frame displaced far outside the window, none twice: the
    /// answer, its stack, its title, the question, then the grades.
    func testLongAnswerExposesItsElementsInDisplayOrderAtLargestText() throws {
        try withShip(reviewCount: 1, stacksJSON: Self.longAnswer, arguments: Self.largest) { app, _ in
            openSeer(app, due: 1)
            start(app)
            let show = element("seer-show-answer", in: app)
            drive(page(containing: "seer-show-answer", in: app), toReach: show, "long-answer-front")
            show.tap()
            let good = element("seer-grade-good", in: app)
            waitFor(good.exists && good.isEnabled, "The long answer's grades never became ready")
            let viewport = page(containing: "seer-card-back", in: app)
            XCTAssertTrue(viewport.exists)
            let order = ["seer-card-back", "seer-card-origin", "seer-card-title", "seer-card-question",
                         "seer-grade-again", "seer-grade-hard", "seer-grade-good", "seer-grade-easy"]
            // Leave content wholly above and wholly below the viewport.
            drag(viewport)
            drag(viewport)
            try assertTraversal(app, root: viewport, scene: "long-answer-middle", expect: order)
            drive(viewport, toReach: good, "long-answer-back")
            try assertTraversal(app, root: viewport, scene: "long-answer-end", expect: order)
            returnToApps(app)
        }
    }

    /// The receipt-limit page at its top and at its end: heading, both sentences and both actions, in
    /// display order, read from the page's own scroll view.
    func testReceiptLimitExposesHeadingTextAndActionsInDisplayOrderAtLargestText() throws {
        try withShip(reviewCount: 3, stacksJSON: FakeSeerShip.stacks, arguments: Self.largest) { app, ship in
            openSeer(app, due: 3)
            SeerRecoveryScene.receiptLimit.open(in: app, ship: ship)
            let order = ["seer-receipt-limit", "seer-review-problem", "seer-review-problem-2", "seer-open-settings", "seer-current-queue"]
            let viewport = page(containing: "seer-receipt-limit", in: app)
            try assertTraversal(app, root: viewport, scene: "receipt-limit-top", expect: order)
            drive(viewport, toReach: element("seer-current-queue", in: app), "receipt-limit")
            try assertTraversal(app, root: viewport, scene: "receipt-limit-end", expect: order)
            returnToApps(app)
        }
    }

    /// The page's leaves in accessibility order: (a) each starts below or beside the one before, as
    /// displayed, and the expected identifiers appear once each, in this order; (b) no leaf sits far
    /// outside the window or a window's height past its neighbour, as a frame moved 10,000 pt would;
    /// (c) no label is exposed twice at overlapping frames. A leaf without an identifier of its own is
    /// named by its nearest identified ancestor below the page: the card's answer is one text leaf
    /// inside the element that carries `seer-card-back`.
    private func assertTraversal(_ app: XCUIApplication, root page: XCUIElement, scene: String, expect: [String] = []) throws {
        XCTAssertTrue(page.exists, "\(scene): no page")
        var leaves: [(type: XCUIElement.ElementType, id: String, label: String, frame: CGRect)] = []
        func visit(_ node: XCUIElementSnapshot, _ named: String) {
            let id = node.identifier.isEmpty ? named : node.identifier
            if node.children.isEmpty {
                if !node.label.isEmpty || node.elementType == .button {
                    leaves.append((node.elementType, id, node.label, node.frame))
                }
            } else {
                node.children.forEach { visit($0, id) }
            }
        }
        try page.snapshot().children.forEach { visit($0, "") }
        let window = app.frame
        let names = leaves.map { "\($0.id.isEmpty ? $0.label : $0.id) \($0.frame)" }.joined(separator: "\n")
        XCTAssertGreaterThan(leaves.count, 2, "\(scene): no elements exposed\n\(names)")
        let extent = leaves.reduce(window.height * 2) { $0 + $1.frame.height + 40 }
        for leaf in leaves {
            XCTAssertTrue(leaf.frame.maxY > window.minY - extent && leaf.frame.minY < window.maxY + extent,
                          "\(scene): \(leaf.label) exposed far outside the window at \(leaf.frame)\n\(names)")
        }
        for (a, b) in zip(leaves, leaves.dropFirst()) {
            let sameRow = min(a.frame.maxY, b.frame.maxY) - max(a.frame.minY, b.frame.minY) > min(a.frame.height, b.frame.height) / 2
            let after = sameRow ? b.frame.minX >= a.frame.minX - 1 : b.frame.minY >= a.frame.minY - 1
            XCTAssertTrue(after, "\(scene): '\(b.label)' is read after '\(a.label)' but displayed before it\n\(names)")
            XCTAssertLessThanOrEqual(b.frame.minY - a.frame.maxY, window.height,
                                     "\(scene): '\(b.label)' is exposed a screen or more past '\(a.label)'\n\(names)")
        }
        for (i, a) in leaves.enumerated() {
            for b in leaves[(i + 1)...] where a.label == b.label && !a.label.isEmpty {
                XCTAssertFalse(a.frame.intersects(b.frame), "\(scene): '\(a.label)' exposed twice\n\(names)")
            }
        }
        let positions = expect.map { id in leaves.indices.filter { leaves[$0].id == id } }
        for (id, found) in zip(expect, positions) {
            XCTAssertEqual(found.count, 1, "\(scene): \(id) exposed \(found.count) times\n\(names)")
        }
        let firsts = positions.compactMap(\.first)
        XCTAssertEqual(firsts, firsts.sorted(), "\(scene): \(expect) not read in display order\n\(names)")
    }

    // MARK: Reading place across a text size change

    /// Regular size: the front and then the back are scrolled to different middle paragraphs. The
    /// system text size goes to the largest accessibility size and back while the visit stays open.
    /// The accessibility layout shows the back's paragraph, the regular layout returns to it exactly,
    /// and flipping to the front shows the front's own paragraph.
    func testEachCardSideKeepsItsParagraphAcrossATextSizeRoundTrip() throws {
        try restoreTextSizeAfterward()
        setSystemTextSize(largest: false)
        try withShip(reviewCount: 1, stacksJSON: Self.longCard) { app, _ in
            openSeer(app, due: 1)
            start(app)
            let front = element("seer-card-front", in: app)
            XCTAssertTrue(front.waitForExistence(timeout: 10))
            let frontPlace = try scrollCard(app, words: Self.frontWords, toTopWithin: 3...5)
            element("seer-show-answer", in: app).tap()
            XCTAssertTrue(element("seer-card-back", in: app).waitForExistence(timeout: 10))
            try waitForTop(app, words: Self.backWords, toBe: Self.backWords[0], "The back opened at the front's offset, not its own top")
            let backPlace = try scrollCard(app, words: Self.backWords, toTopWithin: 7...10)
            let tally = element("seer-tally", in: app)
            let regular = tally.frame.height

            setSystemTextSize(largest: true, returningTo: app)
            waitFor(tally.frame.height > regular * 1.5, "The app never took the largest text size")
            try waitForVisible(app, words: Self.backWords, backPlace, "The accessibility layout lost the back's paragraph")
            XCTAssertFalse(try visibleParagraphs(app, words: Self.backWords).contains(Self.backWords[0]),
                           "The accessibility layout started at the top")

            setSystemTextSize(largest: false, returningTo: app)
            waitFor(tally.frame.height < regular * 1.2, "The app never returned to the regular text size")
            try waitForTop(app, words: Self.backWords, toBe: backPlace, "The regular layout did not return to the back's paragraph")

            element("seer-card-back", in: app).tap()
            XCTAssertTrue(front.waitForExistence(timeout: 10))
            try waitForTop(app, words: Self.frontWords, toBe: frontPlace, "The front lost its own paragraph")
            returnToApps(app)
        }
    }

    /// A recovery page scrolled to its last action at the largest size keeps that action in view
    /// through a change to the regular size, where the page fits, and back.
    func testRecoveryActionStaysInViewAcrossATextSizeRoundTrip() throws {
        try restoreTextSizeAfterward()
        setSystemTextSize(largest: false)
        try withShip(reviewCount: 3, stacksJSON: FakeSeerShip.stacks) { app, ship in
            openSeer(app, due: 3)
            SeerRecoveryScene.receiptLimit.open(in: app, ship: ship)
            let heading = element("seer-receipt-limit", in: app)
            let regular = heading.frame.height
            setSystemTextSize(largest: true, returningTo: app)
            waitFor(heading.frame.height > regular * 1.5, "The app never took the largest text size")
            let queue = element("seer-current-queue", in: app)
            let viewport = app.scrollViews.firstMatch
            waitFor(!queue.isHittable, "The receipt-limit page fits at the largest size; nothing to keep")
            for _ in 0..<12 where !queue.isHittable { drag(viewport) }
            XCTAssertTrue(queue.isHittable, "Review current queue never came into reach")

            setSystemTextSize(largest: false, returningTo: app)
            waitFor(heading.frame.height < regular * 1.2, "The app never returned to the regular text size")
            XCTAssertTrue(queue.isHittable)

            setSystemTextSize(largest: true, returningTo: app)
            waitFor(heading.frame.height > regular * 1.5, "The app never took the largest text size again")
            waitFor(queue.isHittable, "The page came back without Review current queue in view")
            XCTAssertFalse(heading.isHittable, "The page came back at its top")
            returnToApps(app)
        }
    }

    /// Drags the card until its top paragraph is one of `range`, and returns that paragraph.
    private func scrollCard(_ app: XCUIApplication, words: [String], toTopWithin range: ClosedRange<Int>) throws -> String {
        let viewport = app.scrollViews.firstMatch
        XCTAssertTrue(viewport.exists)
        for _ in 0..<12 {
            if let top = try visibleParagraphs(app, words: words).first, let index = words.firstIndex(of: top) {
                if range.contains(index) { return top }
                if index > range.upperBound { break }
            }
            let from = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
            let to = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
            from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        let seen = try visibleParagraphs(app, words: words)
        XCTFail("The card never stopped with a paragraph in \(range) at its top: \(seen)")
        return ""
    }

    private func waitForTop(_ app: XCUIApplication, words: [String], toBe expected: String, _ message: String) throws {
        var seen: [String] = []
        for _ in 0..<10 {
            seen = try visibleParagraphs(app, words: words)
            if seen.first == expected { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTFail("\(message): expected \(expected) at the top, saw \(seen)")
    }

    private func waitForVisible(_ app: XCUIApplication, words: [String], _ expected: String, _ message: String) throws {
        var seen: [String] = []
        for _ in 0..<10 {
            seen = try visibleParagraphs(app, words: words)
            if seen.contains(expected) { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.5))
        }
        XCTFail("\(message): expected \(expected), saw \(seen)")
    }

    /// The paragraphs read on screen inside the scroll viewport, top first.
    private func visibleParagraphs(_ app: XCUIApplication, words: [String]) throws -> [String] {
        let viewport = app.scrollViews.firstMatch.frame.intersection(app.frame)
        let image = try XCTUnwrap(XCUIScreen.main.screenshot().image.cgImage)
        let scale = CGFloat(image.width) / app.frame.width
        let pixels = CGRect(x: viewport.minX * scale, y: viewport.minY * scale, width: viewport.width * scale, height: viewport.height * scale)
        let crop = try XCTUnwrap(image.cropping(to: pixels.integral))
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: crop, options: [:]).perform([request])
        let lines = (request.results ?? []).sorted { $0.boundingBox.maxY > $1.boundingBox.maxY }
        var found: [String] = []
        for line in lines {
            guard let text = line.topCandidates(1).first?.string else { continue }
            for word in words where text.localizedCaseInsensitiveContains(word) && !found.contains(word) {
                found.append(word)
            }
        }
        return found
    }

    /// The system text size as Larger Text shows it.
    private struct TextSize {
        let larger: Bool
        let position: CGFloat
    }

    /// Reads the system text size before a test changes it, and puts exactly that back
    /// afterward, also when the test fails part way.
    private func restoreTextSizeAfterward() throws {
        var initial: TextSize?
        inLargerText { toggle, slider in
            initial = TextSize(larger: (toggle.value as? String) == "1", position: slider.normalizedSliderPosition)
        }
        let size = try XCTUnwrap(initial, "The text size to restore was never read")
        addTeardownBlock { @MainActor [self] in setSystemTextSize(size) }
    }

    /// The app is launched without a size argument, so it follows.
    private func setSystemTextSize(largest: Bool, returningTo app: XCUIApplication? = nil) {
        setSystemTextSize(TextSize(larger: largest, position: largest ? 1 : 0.5), returningTo: app)
    }

    private func setSystemTextSize(_ size: TextSize, returningTo app: XCUIApplication? = nil) {
        inLargerText(returningTo: app) { toggle, slider in
            let on = { (toggle.value as? String) == "1" }
            if on() != size.larger {
                let inner = toggle.switches.firstMatch
                (inner.exists ? inner : toggle).tap()
                if on() != size.larger { toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap() }
            }
            XCTAssertEqual(on(), size.larger, "Larger Accessibility Sizes did not switch")
            slider.adjust(toNormalizedSliderPosition: size.position)
            // Within half the finest step: 12 sizes with Larger Accessibility Sizes on.
            XCTAssertEqual(slider.normalizedSliderPosition, size.position, accuracy: 1 / 22, "The text size slider did not move there")
        }
    }

    /// Opens Settings > Accessibility > Display & Text Size > Larger Text, hands its switch and slider
    /// to `body`, then returns to `app`, whose visit stays open in the background.
    private func inLargerText(returningTo app: XCUIApplication? = nil, _ body: (_ toggle: XCUIElement, _ slider: XCUIElement) -> Void) {
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()
        let toggle = settings.switches["Larger Accessibility Sizes"]
        func row(_ label: String) -> XCUIElement {
            settings.cells.containing(NSPredicate(format: "label == %@", label)).firstMatch
        }
        for _ in 0..<16 where !toggle.exists {
            let rows = ["Larger Text", "Display & Text Size", "Accessibility"].map(row)
            if let next = rows.first(where: { $0.exists && $0.isHittable }) {
                next.tap()
            } else if rows.contains(where: \.exists) {
                settings.swipeUp()
            } else if settings.navigationBars.buttons.firstMatch.isHittable {
                // Settings reopened on another page.
                settings.navigationBars.buttons.firstMatch.tap()
            } else {
                settings.swipeUp()
            }
        }
        let slider = settings.sliders.firstMatch
        if toggle.waitForExistence(timeout: 5), slider.waitForExistence(timeout: 5) {
            body(toggle, slider)
        } else {
            XCTFail("Settings never showed Larger Text with its switch and slider")
        }
        settings.terminate()
        if let app {
            app.activate()
            XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        }
    }

    // MARK: Journey helpers, as in SeerUITests

    private var currentShip: FakeSeerShip?

    private func withShip(reviewCount: Int, stacksJSON: String, arguments: [String] = [],
                          body: (XCUIApplication, FakeSeerShip) throws -> Void) throws {
        continueAfterFailure = false
        let ship = try FakeSeerShip(minVersion: "1.0.0", reviewCount: reviewCount, stacksJSON: stacksJSON)
        currentShip = ship
        let app = XCUIApplication()
        app.launchArguments = ["-ryjm.aero.ship", "", "-ryjm.aero.fleet", ""] + arguments
        app.launch()
        defer {
            if element("ship-switcher", in: app).isHittable {
                element("ship-switcher", in: app).tap()
                let disconnect = element("home-disconnect", in: app)
                if disconnect.waitForExistence(timeout: 5) {
                    disconnect.tap()
                    XCTAssertTrue(element("ship-url", in: app).waitForExistence(timeout: 10))
                }
            }
            app.terminate()
            ship.stop()
            currentShip = nil
        }
        try body(app, ship)
    }

    private func openSeer(_ app: XCUIApplication, due: Int) {
        connectToFakeShip(app, to: currentShip!)
        app.buttons["Seer"].tap()
        XCTAssertTrue(element("seer-screen", in: app).waitForExistence(timeout: 10))
        let count = element("seer-due", in: app)
        XCTAssertTrue(count.waitForExistence(timeout: 10))
        waitFor(count.label == "\(due) due", "The due count never reached \(due): \(count.label)")
    }

    private func start(_ app: XCUIApplication) {
        let start = element("seer-start-review", in: app)
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        for _ in 0..<4 where !start.isHittable { app.swipeUp() }
        start.tap()
        XCTAssertTrue(element("seer-card-front", in: app).waitForExistence(timeout: 10))
    }

    /// The innermost scroll view holding `identifier`: the page a finger drags and VoiceOver reads.
    private func page(containing identifier: String, in app: XCUIApplication) -> XCUIElement {
        XCTAssertTrue(element(identifier, in: app).waitForExistence(timeout: 10), "\(identifier) does not exist")
        let pages = app.scrollViews.containing(.any, identifier: identifier).allElementsBoundByIndex
        let area = { (page: XCUIElement) in page.frame.width * page.frame.height }
        return pages.min { area($0) < area($1) } ?? app.scrollViews.firstMatch
    }

    /// Drags `page` until `control` is in reach. A drag that leaves the control's frame where it was
    /// means the page stopped short of it, which fails here rather than counting as one more try.
    private func drive(_ page: XCUIElement, toReach control: XCUIElement, _ scene: String) {
        XCTAssertTrue(control.waitForExistence(timeout: 10), "\(scene): \(control.identifier) does not exist")
        var frame = control.frame
        var drags = 0
        while !control.isHittable, drags < 100 {
            drag(page)
            drags += 1
            guard control.frame != frame else { break }
            frame = control.frame
        }
        XCTAssertTrue(control.isHittable, "\(scene): \(control.identifier) never came into reach; after \(drags) drags it stopped at \(control.frame) in \(page.frame)")
    }

    /// Drag the content up by about half the viewport, slowly, so it stops where the finger does.
    private func drag(_ viewport: XCUIElement) {
        let from = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.78))
        let to = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.32))
        from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.2)
    }

    private func returnToApps(_ app: XCUIApplication) {
        let back = element("chrome-back", in: app)
        XCTAssertTrue(back.waitForExistence(timeout: 5))
        for _ in 0..<4 where back.label != "Apps" { back.tap() }
        XCTAssertEqual(back.label, "Apps")
        back.tap()
        XCTAssertTrue(element("ship-switcher", in: app).waitForExistence(timeout: 10))
    }

    private func waitFor(_ condition: @autoclosure @escaping () -> Bool, _ message: String, timeout: TimeInterval = 10) {
        let met = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [met], timeout: timeout), .completed, message)
    }

    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }
}
