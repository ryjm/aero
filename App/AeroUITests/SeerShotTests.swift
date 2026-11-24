import XCTest

/// Captures Seer's screens in light and dark against the fake ship. Set `SEER_SHOT_DIR` in the runner environment (`TEST_RUNNER_SEER_SHOT_DIR` for xcodebuild); a host-side watcher answers each `<name>.ready` with `xcrun simctl io <device> screenshot <name>.png` and `<name>.done`.
@MainActor
final class SeerShotTests: XCTestCase {
    private var directory = ""

    override func setUpWithError() throws {
        guard let directory = ProcessInfo.processInfo.environment["SEER_SHOT_DIR"], !directory.isEmpty else {
            throw XCTSkip("SEER_SHOT_DIR is not set")
        }
        self.directory = directory
        continueAfterFailure = false
    }

    func testLibraryEditingSurfaces() throws {
        let deck = FakeSeerShip.libraryJSON(
            own: [FakeSeerDeck(owner: "~zod", name: "my-notes", title: "Field notes", cards: [
                FakeSeerCard(id: "waning", title: "Waning moon", front: "Which side is lit?", back: "Look for the western edge.")
            ])], followed: [FakeSeerDeck(owner: "~nec", name: "night-sky", title: "Field notes", cards: [
                FakeSeerCard(id: "new-moon", title: "New moon", front: "Where is the Moon?", back: "Between the Earth and Sun.", box: 3)
            ])], queue: [])
        try appearances { scheme, large, suffix in
            try session(scheme, large: large, reviewCount: 0, stacksJSON: deck) { app, ship in
                @MainActor func show(_ id: String) -> XCUIElement {
                    let target = element(id, app)
                    for _ in 0..<8 where !target.isHittable { app.swipeUp() }
                    XCTAssertTrue(target.isHittable, "Cannot reach \(id) at \(suffix)")
                    return target
                }
                @MainActor func discardDraft() {
                    app.buttons["Cancel"].tap()
                    let discard = element("seer-discard-draft", app)
                    XCTAssertTrue(discard.waitForExistence(timeout: 5))
                    discard.tap()
                }
                show("seer-new-stack").tap()
                let title = element("seer-new-stack-title", app)
                XCTAssertTrue(title.waitForExistence(timeout: 5))
                title.tap()
                title.typeText("Moon journal")
                XCTAssertEqual(element("seer-new-stack-id", app).value as? String, "moon-journal")
                shot("library-create-\(suffix)")
                discardDraft()

                show("seer-stack-my-notes").tap()
                let header = element("seer-stack-header", app)
                XCTAssertTrue(header.waitForExistence(timeout: 10))
                shot("library-owned-\(suffix)")
                show("seer-add-card").tap()
                XCTAssertTrue(element("seer-card-title", app).waitForExistence(timeout: 5))
                shot("library-add-\(suffix)")
                app.buttons["Cancel"].tap()
                show("seer-card-waning").tap()
                let answer = app.descendants(matching: .any)
                    .matching(NSPredicate(format: "label CONTAINS %@", "western edge")).firstMatch
                var readToEnd = false
                for _ in 0..<8 {
                    if answer.exists {
                        let screen = try SeerAuditEvidence.pixels(XCUIScreen.main.screenshot(), in: app)
                        if let crop = try screen.read(answer.frame.intersection(app.frame)),
                           crop.words.map(\.text).joined(separator: " ").contains("western edge") {
                            readToEnd = true
                            break
                        }
                    }
                    app.swipeUp(velocity: .slow)
                }
                XCTAssertTrue(readToEnd, "Could not scroll the end of the answer clear of search at \(suffix)")
                shot("library-answer-\(suffix)")
                element("chrome-back", app).tap()

                show("seer-follow").tap()
                let owner = element("seer-follow-ship", app)
                XCTAssertTrue(owner.waitForExistence(timeout: 5))
                owner.tap()
                owner.typeText("invalid")
                let id = element("seer-follow-stack", app)
                id.tap()
                id.typeText("night-sky")
                XCTAssertTrue(app.staticTexts["Enter a valid ship name, such as ~nec."].exists)
                XCTAssertTrue(ship.seer.formPosts.isEmpty)
                shot("library-follow-\(suffix)")
                discardDraft()

                show("seer-followed-nec-night-sky").tap()
                let copy = show("seer-copy-stack")
                shot("library-copy-\(suffix)")
                copy.tap()
                XCTAssertTrue(element("seer-confirm-consequence", app).waitForExistence(timeout: 5))
                shot("library-copy-warning-\(suffix)")
                XCTAssertTrue(show("seer-confirm-copy-stack").label.contains("~zod/night-sky"))
                XCTAssertTrue(ship.seer.formPosts.isEmpty, "Opening the confirmation must not write")
            }
        }
    }

    private func appearances(_ visit: (String, Bool, String) throws -> Void) rethrows {
        let device = XCUIDevice.shared
        let previous = device.appearance
        defer { device.appearance = previous }
        for scheme in ["light", "dark"] {
            device.appearance = scheme == "dark" ? .dark : .light
            for large in [false, true] {
                try visit(scheme, large, scheme + (large ? "-ax5" : ""))
            }
        }
    }

    func testLibraryAndReviewShots() throws {
        try library("light", large: false)
        try library("dark", large: false)
        try library("light", large: true)
        try library("dark", large: true)
    }

    func testEmptyAndCompletedReviewShots() throws {
        for appearance in ["light", "dark"] {
            try single(appearance)
            try empty(appearance)
        }
    }

    private func library(_ appearance: String, large: Bool) throws {
        let suffix = "\(appearance)\(large ? "-ax5" : "")"
        try session(appearance, large: large, reviewCount: 8, stacksJSON: FakeSeerShip.library) { app, ship in
            let start = element("seer-start-review", app)
            XCTAssertTrue(start.waitForExistence(timeout: 10))
            settle(element("seer-due", app))
            shot("seer-home-\(suffix)")
            if !large {
                app.swipeUp()
                settle(element("seer-stack-hoon-runes", app))
                shot("seer-home-library-\(suffix)")
                app.swipeDown()
                let stack = element("seer-stack-hoon-runes", app)
                for _ in 0..<4 where !stack.isHittable { app.swipeUp() }
                stack.tap()
                let card = element("seer-card-bartis", app)
                XCTAssertTrue(card.waitForExistence(timeout: 10))
                settle(card)
                shot("seer-stack-\(suffix)")
                card.tap()
                settle(card)
                shot("seer-stack-card-\(suffix)")
                element("chrome-back", app).tap()
                let followed = element("seer-followed-sampel-palnet-japanese-kana", app)
                for _ in 0..<6 where !followed.isHittable { app.swipeUp() }
                followed.tap()
                XCTAssertTrue(element("seer-card-ka", app).waitForExistence(timeout: 10))
                settle(element("seer-card-ka", app))
                shot("seer-followed-\(suffix)")
                element("chrome-back", app).tap()
                for _ in 0..<6 where !start.isHittable { app.swipeDown() }
            }
            for _ in 0..<6 where !start.isHittable { app.swipeUp() }
            start.tap()
            let front = element("seer-card-front", app)
            XCTAssertTrue(front.waitForExistence(timeout: 10))
            wait { ship.seer.shownAt("~zod|hoon-runes|bartis") != nil }
            settle(front)
            shot("seer-review-front-\(suffix)")
            app.buttons["Show answer"].tap()
            let back = element("seer-card-back", app)
            XCTAssertTrue(back.waitForExistence(timeout: 5))
            let good = element("seer-grade-good", app)
            wait { good.isEnabled }
            settle(back)
            shot("seer-review-back-\(suffix)")
            guard !large else { return }
            good.tap()
            let next = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", "What is Nock?"), object: front)
            XCTAssertEqual(XCTWaiter.wait(for: [next], timeout: 10), .completed)
            settle(front)
            shot("seer-review-next-\(suffix)")
            ship.seer.refuse("answer", status: "unauthorized", reason: "operator-entrypoint-required")
            app.buttons["Show answer"].tap()
            let hard = element("seer-grade-hard", app)
            wait { hard.isEnabled }
            hard.tap()
            let problem = element("seer-review-problem", app)
            XCTAssertTrue(problem.waitForExistence(timeout: 10))
            settle(problem)
            shot("seer-review-problem-\(suffix)")
        }
    }

    private func single(_ appearance: String) throws {
        let json = FakeSeerShip.libraryJSON(
            own: [FakeSeerDeck(owner: "~zod", name: "urbit-basics", title: "Urbit basics", cards: [
                FakeSeerCard(id: "arvo", title: "Arvo", front: "What is Arvo?", back: "Urbit's operating system: a pure function from an event and the current state to effects and a new state."),
            ])],
            queue: [("~zod", "urbit-basics", "arvo")]
        )
        try session(appearance, large: false, reviewCount: 1, stacksJSON: json) { app, ship in
            element("seer-start-review", app).tap()
            XCTAssertTrue(element("seer-card-front", app).waitForExistence(timeout: 10))
            app.buttons["Show answer"].tap()
            let easy = element("seer-grade-easy", app)
            wait { easy.isEnabled }
            easy.tap()
            let done = element("seer-review-empty", app)
            XCTAssertTrue(done.waitForExistence(timeout: 10))
            settle(done)
            shot("seer-review-complete-\(appearance)")
        }
    }

    private func empty(_ appearance: String) throws {
        let json = FakeSeerShip.libraryJSON(
            own: [FakeSeerDeck(owner: "~zod", name: "urbit-basics", title: "Urbit basics", cards: [
                FakeSeerCard(id: "arvo", title: "Arvo", front: "What is Arvo?", back: "Urbit's operating system.", box: 3, interval: "~d4", lastReview: 1_763_700_000_000),
            ])],
            queue: []
        )
        try session(appearance, large: false, reviewCount: 0, stacksJSON: json) { app, _ in
            let start = element("seer-start-review", app)
            XCTAssertTrue(start.waitForExistence(timeout: 10))
            settle(start)
            shot("seer-home-empty-\(appearance)")
            start.tap()
            let empty = element("seer-review-empty", app)
            XCTAssertTrue(empty.waitForExistence(timeout: 10))
            settle(empty)
            shot("seer-review-empty-\(appearance)")
        }
    }

    private func session(
        _ appearance: String, large: Bool, reviewCount: Int, stacksJSON: String,
        body: (XCUIApplication, FakeSeerShip) throws -> Void
    ) throws {
        let ship = try FakeSeerShip(reviewCount: reviewCount, stacksJSON: stacksJSON)
        let app = XCUIApplication()
        app.launchArguments = ["-ryjm.aero.ship", "", "-ryjm.aero.fleet", "", "-ryjm.aero.appearance", appearance]
        if large { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launch()
        defer {
            app.terminate()
            ship.stop()
        }
        waitForAppearance(appearance, in: app)
        connectToFakeShip(app, to: ship)
        app.buttons["Seer"].tap()
        XCTAssertTrue(element("seer-screen", app).waitForExistence(timeout: 10))
        try body(app, ship)
    }

    private func wait(_ condition: @escaping () -> Bool) {
        let met = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [met], timeout: 10), .completed)
    }

    private func settle(_ target: XCUIElement) {
        var previous = CGRect.null
        var stable = 0
        let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let frame = target.frame
            stable = frame == previous ? stable + 1 : 0
            previous = frame
            return stable >= 3
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 20), .completed)
    }

    private func shot(_ name: String) {
        let root = URL(fileURLWithPath: directory)
        let ready = root.appendingPathComponent("\(name).ready")
        let done = root.appendingPathComponent("\(name).done")
        try? FileManager.default.removeItem(at: done)
        XCTAssertTrue(FileManager.default.createFile(atPath: ready.path, contents: Data()))
        let acknowledged = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            FileManager.default.fileExists(atPath: done.path)
        }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [acknowledged], timeout: 30), .completed, "no screenshot for \(name)")
    }

    private func element(_ id: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: id).firstMatch
    }
}
