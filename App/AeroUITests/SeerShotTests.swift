import XCTest

/// Captures Seer's screens in light and dark against the fake ship. Set `SEER_SHOT_DIR` in the runner environment (`TEST_RUNNER_SEER_SHOT_DIR` for xcodebuild); a host-side watcher answers each `<name>.ready` with `xcrun simctl io <device> screenshot <name>.png` and `<name>.done`.
@MainActor
final class SeerShotTests: XCTestCase {
    private var directory = ""

    override func setUp() async throws {
        guard let directory = ProcessInfo.processInfo.environment["SEER_SHOT_DIR"], !directory.isEmpty else {
            throw XCTSkip("SEER_SHOT_DIR is not set")
        }
        self.directory = directory
        continueAfterFailure = false
    }

    func testLibraryEditingSurfaces() throws {
        var findings: [String] = []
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
                    for _ in 0..<8 where !target.isHittable {
                        if target.exists, target.frame.midY < app.frame.midY { app.swipeDown() } else { app.swipeUp() }
                    }
                    XCTAssertTrue(target.isHittable, "Cannot reach \(id) at \(suffix)")
                    return target
                }
                // A live query for an absent keyboard can retry inside one poll.
                // Read the keyboard and its sheet anchor from one hierarchy instead.
                @MainActor func waitForKeyboard(_ shown: Bool, at id: String, value: String? = nil) {
                    let state = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                        guard let tree = try? app.snapshot() else { return false }
                        var hasKeyboard = false, hasAnchor = false
                        @MainActor func visit(_ node: XCUIElementSnapshot) {
                            if node.elementType == .keyboard { hasKeyboard = true }
                            if node.identifier == id, !node.frame.isEmpty,
                               value == nil || node.value as? String == value { hasAnchor = true }
                            for child in node.children { visit(child) }
                        }
                        visit(tree)
                        return hasAnchor && hasKeyboard == shown
                    }, object: nil)
                    XCTAssertEqual(XCTWaiter.wait(for: [state], timeout: 10), .completed,
                                   "\(suffix): expected \(id) with keyboard \(shown ? "shown" : "hidden")")
                }
                @MainActor func finishEditing(_ field: XCUIElement, value: String) {
                    waitForKeyboard(true, at: field.identifier, value: value)
                    field.typeText("\n")
                    // A swipe to reveal the next field could dismiss the keyboard itself.
                    waitForKeyboard(false, at: "seer-form-confirm")
                }
                @MainActor func audit(_ scene: String, visible target: XCUIElement, value: String? = nil, keyboard: Bool = false) throws {
                    XCTAssertTrue(target.isHittable, "\(scene) must be on screen")
                    waitForKeyboard(keyboard, at: target.identifier, value: value)
                    settle(target)
                    findings += try SeerAuditEvidence.audit(app, scene: "\(scene)-\(suffix)", test: self)
                }
                @MainActor func assertVisibleID(_ field: XCUIElement, _ expected: String) throws {
                    let screen = try SeerAuditEvidence.pixels(XCUIScreen.main.screenshot(), in: app)
                    let crop = try XCTUnwrap(screen.read(field.frame.intersection(app.frame)))
                    let text = crop.words.map(\.text).joined().filter { !$0.isWhitespace }
                    XCTAssertTrue(text.contains(expected), "ID \(expected) not fully visible: \(text)")
                }
                @MainActor func confirmation(_ scene: String, button: String) throws {
                    let consequence = element("seer-confirm-consequence", app)
                    XCTAssertTrue(consequence.waitForExistence(timeout: 5))
                    try audit(scene, visible: consequence)
                    shot("\(scene)-\(suffix)")
                    let action = element(button, app)
                    if !action.isHittable { try audit("\(scene)-action", visible: show(button)) }
                }
                @MainActor func discardDraft(auditing: Bool = false) throws {
                    app.buttons["Cancel"].tap()
                    let discard = app.buttons["Discard draft"]
                    XCTAssertTrue(discard.waitForExistence(timeout: 5))
                    if auditing {
                        settle(discard)
                        XCTAssertTrue(discard.isHittable && app.buttons["Keep editing"].isHittable)
                        findings += try SeerAuditEvidence.audit(app, scene: "library-discard-warning-\(suffix)", test: self)
                        shot("library-discard-warning-\(suffix)")
                    }
                    discard.tap()
                }
                show("seer-new-stack").tap()
                let title = element("seer-new-stack-title", app)
                XCTAssertTrue(title.waitForExistence(timeout: 5))
                title.tap()
                title.typeText("Moon journal")
                XCTAssertEqual(element("seer-new-stack-id", app).value as? String, "moon-journal")
                finishEditing(title, value: "Moon journal")
                try audit("library-create", visible: show("seer-new-stack-id"), value: "moon-journal")
                if large { try assertVisibleID(element("seer-new-stack-id", app), "moon-journal") }
                shot("library-create-\(suffix)")
                try discardDraft(auditing: true)

                show("seer-stack-my-notes").tap()
                let header = element("seer-stack-header", app)
                XCTAssertTrue(header.waitForExistence(timeout: 10))
                shot("library-owned-\(suffix)")
                show("seer-stack-actions").tap()
                app.buttons["Add a card"].firstMatch.tap()
                XCTAssertTrue(element("seer-card-title", app).waitForExistence(timeout: 5))
                let cardTitle = element("seer-card-title", app)
                cardTitle.tap()
                cardTitle.typeText("Autumn equinox")
                finishEditing(cardTitle, value: "Autumn equinox")
                let cardID = show("seer-card-id")
                XCTAssertEqual(cardID.value as? String, "autumn-equinox")
                try audit("library-add", visible: cardID, value: "autumn-equinox")
                if large { try assertVisibleID(cardID, "autumn-equinox") }
                shot("library-add-\(suffix)")
                for field in ["seer-card-front-field", "seer-card-back-field"] {
                    let face = element(field, app)
                    if !face.isHittable { try audit("library-add-\(field)", visible: show(field)) }
                }
                try discardDraft()
                show("seer-stack-actions").tap()
                app.buttons["Delete stack"].firstMatch.tap()
                try confirmation("library-delete-stack-warning", button: "seer-confirm-delete-stack")
                app.buttons["Cancel"].tap()
                show("seer-card-waning").press(forDuration: 1)
                let delete = app.buttons["Delete card"].firstMatch
                XCTAssertTrue(delete.waitForExistence(timeout: 5) && delete.isHittable)
                if scheme == "dark" { shot("library-card-menu-\(suffix)") }
                delete.tap()
                try confirmation("library-delete-card-warning", button: "seer-confirm-delete-card")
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
                try audit("library-follow-empty", visible: owner, keyboard: true)
                shot("library-follow-empty-\(suffix)")
                owner.tap()
                owner.typeText("invalid")
                let id = element("seer-follow-stack", app)
                id.tap()
                id.typeText("night-sky")
                XCTAssertTrue(app.staticTexts["Enter a valid ship name, such as ~nec."].exists)
                XCTAssertTrue(ship.seer.formPosts.isEmpty)
                finishEditing(id, value: "night-sky")
                try audit("library-follow", visible: show("seer-follow-stack"), value: "night-sky")
                shot("library-follow-\(suffix)")
                try discardDraft()

                show("seer-followed-nec-night-sky").tap()
                let copy = show("seer-copy-stack")
                shot("library-copy-\(suffix)")
                copy.tap()
                XCTAssertTrue(element("seer-confirm-consequence", app).waitForExistence(timeout: 5))
                try audit("library-copy-warning", visible: element("seer-confirm-consequence", app))
                shot("library-copy-warning-\(suffix)")
                XCTAssertTrue(show("seer-confirm-copy-stack").label.contains("~zod/night-sky"))
                try audit("library-copy-action", visible: element("seer-confirm-copy-stack", app))
                XCTAssertTrue(ship.seer.formPosts.isEmpty, "Opening the confirmation must not write")
            }
        }
        XCTAssertTrue(findings.isEmpty, findings.joined(separator: "\n"))
    }

    func testLibraryRequestRecoveryAndCardCommandsAtAX5() throws {
        let deck = FakeSeerShip.libraryJSON(
            own: [FakeSeerDeck(owner: "~zod", name: "notes", title: "Notes", cards: [
                FakeSeerCard(id: "moon", title: "Moon", front: "Phase?", back: "Full.")
            ])],
            followed: [FakeSeerDeck(owner: "~nec", name: "stars", title: "Stars", cards: [])],
            queue: [])
        var findings: [String] = []
        try appearances { scheme, large, suffix in
            guard large else { return }
            try session(scheme, large: true, reviewCount: 0, stacksJSON: deck) { app, ship in
                typealias Reading = SeerRecoveryAudit.Text
                // Scrolls toward `id` the way given first and then the other way, as a reader looks for a command:
                // where it lies depends on how far an audit scrolled the page.
                @MainActor func reach(_ id: String, up: Bool = true) -> XCUIElement {
                    let target = element(id, app)
                    for toward in [up, !up] {
                        for _ in 0..<14 where !target.exists || !target.isHittable {
                            if toward { app.swipeUp(velocity: .slow) } else { app.swipeDown(velocity: .slow) }
                        }
                    }
                    XCTAssertTrue(target.isHittable, "\(suffix): cannot reach \(id)")
                    return target
                }
                @MainActor func action(_ label: String, _ id: String) -> Reading {
                    Reading(label: label, element: element(id, app), action: true)
                }
                @MainActor func inspect(_ scene: String, _ inventory: [Reading]) throws {
                    let name = "library-\(scene)-\(suffix)"
                    let journey = SeerRecoveryAudit(app: app, test: self, scene: name)
                    findings += try journey.inspect(inventory).findings
                    shot(name)
                }
                // The notice takes its room from the page and leaves the page where it was scrolled, which can cut a
                // line at the page's top edge. A reader who keeps reading comes to rest on the page's last screen,
                // which cuts none (`SeerCardPageLayout`), and the notice is audited there.
                @MainActor func restAtEnd() {
                    let header = element("seer-stack-header", app)
                    for _ in 0..<8 where header.exists {
                        let before = header.frame
                        app.swipeUp(velocity: .slow)
                        settle(header)
                        if header.frame == before { break }
                    }
                }
                @MainActor func notice(_ scene: String, title: String, reason: String, actions: [Reading]) throws {
                    let details = element("seer-library-status-details", app)
                    waitFor(details.isHittable && details.label == title, "\(scene): the status details never read \(title)")
                    settle(details)
                    restAtEnd()
                    findings += try SeerAuditEvidence.audit(app, scene: "library-\(scene)-summary-\(suffix)", test: self)
                    shot("library-\(scene)-summary-\(suffix)")
                    details.tap()
                    let message = element("seer-notice", app)
                    XCTAssertTrue(message.waitForExistence(timeout: 5))
                    XCTAssertEqual(message.label, reason)
                    settle(actions[0].element)
                    shot("library-\(scene)-actions-\(suffix)")
                    try inspect(scene, actions + [Reading(label: reason, element: message)])
                }

                XCTAssertTrue(element("seer-due", app).waitForExistence(timeout: 10))
                reach("seer-stack-notes").tap()
                let card = reach("seer-card-moon")
                card.tap()
                waitFor(card.value as? String == "Expanded", "The moon card never expanded")
                _ = reach("seer-raise-moon")
                _ = reach("seer-card-actions-moon")
                // Each command speaks what it shows; their group names the card they act on.
                XCTAssertEqual(element("seer-card-commands-moon", app).label, "Moon")
                try inspect("expanded-commands", [
                    action("Review next", "seer-raise-moon"), action("Card actions", "seer-card-actions-moon")
                ])
                ship.seer.mismatchReceipt(true)
                reach("seer-raise-moon", up: false).tap()
                try notice("unknown", title: "Unconfirmed request",
                           reason: "The result does not match this request. Seer cannot tell whether this action ran.",
                           actions: [action("Check result", "seer-check-mutation"), action("Stop waiting", "seer-stop-waiting")])
                let original = try XCTUnwrap(ship.seer.formPosts.first?.fields["operation-id"])
                let lookups = ship.seer.lookupOperations.count
                reach("seer-check-mutation", up: false).tap()
                let stop = element("seer-stop-waiting", app)
                waitFor(ship.seer.lookupOperations.count > lookups && stop.exists && stop.isEnabled, "The check never offered Stop waiting")
                reach("seer-stop-waiting", up: false).tap()
                XCTAssertEqual(Set(ship.seer.lookupOperations), [original])
                XCTAssertEqual(ship.seer.formPosts.map(\.route), ["raise-item"])
                reach("seer-library-dismiss", up: false).tap()
                waitFor(!stop.exists && !app.buttons["Close"].exists, "Dismiss left the check on screen")
                element("chrome-back", app).tap()

                ship.seer.mismatchReceipt(false)
                reach("seer-followed-nec-stars").tap()
                let copy = reach("seer-copy-stack")
                waitFor(copy.isEnabled, "Copy stack never enabled")
                try inspect("followed-copy", [action("Copy to my library", "seer-copy-stack")])
                ship.seer.exhaustNextCommand()
                copy.tap()
                reach("seer-confirm-copy-stack").tap()
                try notice("receipt-limit", title: "Receipt limit",
                           reason: "Not applied. Activity history is full, and no saved result is available for this request. Review outstanding tasks before clearing activity history in Settings.",
                           actions: [action("Open Settings", "seer-library-settings"), action("Dismiss", "seer-library-dismiss")])
                reach("seer-library-settings", up: false).tap()
                XCTAssertTrue(app.webViews.staticTexts["Seer settings"].waitForExistence(timeout: 10))
                XCTAssertEqual(ship.seer.formPosts.map(\.route), ["raise-item", "copy-stack"])
            }
        }
        XCTAssertTrue(findings.isEmpty, findings.joined(separator: "\n"))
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

    func testInboxAppearanceShots() throws {
        try appearances { scheme, large, suffix in
            try session(scheme, large: large, reviewCount: 8, stacksJSON: FakeSeerShip.library, seed: { ship in
                ship.seer.assistant { $0.models = [FakeSeerAI.studyMini]; $0.inbox.seed() }
            }) { app, ship in
                let ui = SeerInboxControls(app: app)
                ui.tap("seer-open-inbox")
                let draft = ui.row("seer-capture-capture-1")
                XCTAssertTrue(draft.label.contains("How gates work"))
                settle(draft)
                shot("seer-inbox-\(suffix)")
                draft.tap()
                let proposal = ui.row("seer-preview-proposal-1-0")
                XCTAssertEqual(proposal.label, "Add card")
                settle(proposal)
                shot("seer-inbox-proposal-\(suffix)")
                ui.back()
                ui.tap("seer-change-change-1")
                let change = ui.row("seer-preview-change-1-0")
                XCTAssertEqual(change.label, "Update card")
                settle(change)
                shot("seer-inbox-change-\(suffix)")
                XCTAssertTrue(ship.seer.formPosts.isEmpty)
            }
        }
    }

    func testSettingsAppearanceShots() throws {
        let library = FakeSeerShip.libraryJSON(own: [], queue: [])
        try appearances { scheme, large, suffix in
            try session(scheme, large: large, reviewCount: 0, stacksJSON: library) { app, ship in
                let settings = app.buttons.matching(identifier: "seer-open-settings").firstMatch
                XCTAssertTrue(app.buttons["seer-new-stack"].waitForExistence(timeout: 10))
                for _ in 0..<10 {
                    if settings.isHittable { break }
                    app.swipeUp()
                }
                XCTAssertTrue(settings.isHittable)
                settings.tap()
                let provider = app.element("seer-account-summary-codex")
                XCTAssertTrue(provider.waitForExistence(timeout: 10))
                for _ in 0..<8 {
                    if provider.isHittable { break }
                    app.swipeUp()
                }
                XCTAssertTrue(provider.isHittable)
                provider.tap()
                let buttonID = "seer-sign-in-codex"
                let signIn = app.buttons.matching(identifier: buttonID).firstMatch
                XCTAssertTrue(signIn.waitForExistence(timeout: 10))
                let viewport = try XCTUnwrap(SeerRecoveryAudit.viewport(app))
                for _ in 0..<8 {
                    let frame = signIn.frame
                    let visible = viewport.frame
                    if !frame.isEmpty && visible.contains(frame) && signIn.isHittable { break }
                    SeerRecoveryAudit.drag(viewport, up: frame.isEmpty || frame.midY >= visible.midY)
                }
                XCTAssertTrue(signIn.isHittable)
                // Sample each fresh tree directly. A live element query can retry its
                // lookup inside a single poll when Form recycles a row.
                @MainActor func buttonFrame(in node: XCUIElementSnapshot) -> CGRect? {
                    if node.elementType == .button && node.identifier == buttonID { return node.frame }
                    for child in node.children {
                        if let frame = buttonFrame(in: child) { return frame }
                    }
                    return nil
                }
                var previous = CGRect.null
                var stable = 0
                let settled = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                    let frame = (try? app.snapshot()).flatMap { buttonFrame(in: $0) } ?? .null
                    stable = !frame.isEmpty && frame == previous ? stable + 1 : 0
                    previous = frame
                    return stable >= 3
                }, object: nil)
                XCTAssertEqual(XCTWaiter.wait(for: [settled], timeout: 20), .completed)
                let caption = signIn.staticTexts.matching(NSPredicate(format: "label == %@", signIn.label)).firstMatch
                let label = caption.exists ? caption : signIn
                let target = try label.snapshot()
                XCTAssertEqual(target.label, "Sign in to Codex")
                let location = try XCTUnwrap(SeerAuditEvidence.location(of: target, tree: try app.snapshot(), bounds: app.frame))
                let pixels = try SeerAuditEvidence.pixels(XCUIScreen.main.screenshot(), in: app)
                let crop = try XCTUnwrap(pixels.contrastEvidence(for: target.label, frame: location.frame, viewport: location.viewport,
                                                                onRejection: { reason in XCTFail(reason) }))
                let current = label.frame
                for (before, after) in [(target.frame.minX, current.minX), (target.frame.minY, current.minY),
                                        (target.frame.maxX, current.maxX), (target.frame.maxY, current.maxY)] {
                    XCTAssertEqual((before * pixels.scale).rounded(), (after * pixels.scale).rounded())
                }
                XCTAssertTrue(signIn.isHittable && location.viewport.contains(target.frame))
                let evidence = XCTAttachment(string: "\(target.label) \(target.frame)\n\(crop.report)")
                evidence.name = "seer-settings-\(suffix)-contrast"
                evidence.lifetime = .keepAlways
                add(evidence)
                shot("seer-settings-\(suffix)")
                XCTAssertTrue(ship.seer.formPosts.isEmpty)
            }
        }
    }

    func testAssistantAndSourcesAppearanceShots() throws {
        try appearances { scheme, large, suffix in
            try session(scheme, large: large, reviewCount: 8, stacksJSON: FakeSeerShip.library) { app, ship in
                let ui = SeerAssistantControls(app: app)
                let saved = "The sample holds the input."
                ship.seer.assistant {
                    $0.models = [FakeSeerAI.studyMini]
                    $0.notes = [.init(id: "gate-notes", label: "Gate notes", scope: .stack(owner: "~zod", stack: "hoon-runes", card: nil),
                                      snapshot: "0xabcd", text: saved, allowed: ["codex"])]
                }
                // Set up settled ship history before presenting the screen. The receipt alone
                // only queues it; the independent provider event publishes the answer.
                let form = "idempotency-epoch=\(ship.seer.epoch)&operation-id=shot-ask&owner=~zod&stack=hoon-runes&item=bartis" +
                    "&return=stack&mode=ask&model=study-mini&question=How+does+a+gate+receive+input%3F" +
                    "&context-gate-notes=1&max-bytes=32768&excerpt-bytes=8192"
                let applied = ship.seer.handle(method: "POST", target: "/apps/seer/actions/ask-card", body: Data(form.utf8))
                XCTAssertEqual(applied?.status, 200)
                let ask = try XCTUnwrap(ship.seer.formPosts.first)
                let question = try ship.seer.acceptedWork("question", for: ask)
                XCTAssertTrue(ship.seer.finishQuestion(question).published)
                ui.tap("seer-stack-hoon-runes")
                ui.openCard("bartis")
                try captureReading("seer-question-answer", text: FakeSeerAI.answer, name: "seer-assistant-\(suffix)", ui: ui)
                ui.tap("seer-assistant-done")
                ui.tap("seer-stack-sources")
                ui.tap("seer-source-gate-notes")
                XCTAssertTrue(ui.element("seer-source-done").waitForExistence(timeout: 5), "Opening a saved source must keep the stack's sources underneath")
                try captureReading("seer-source-saved-text", text: saved, name: "seer-sources-\(suffix)", ui: ui)
                XCTAssertEqual(ship.seer.formPosts.map(\.route), ["ask-card"])
            }
        }
    }

    /// Locate the rendered label by identity, within its own scroll ancestors. Compare
    /// geometry on the screenshot's pixel grid; only OCR and ink from the entire label count.
    private func captureReading(_ id: String, text: String, name: String, ui: SeerAssistantControls) throws {
        let app = ui.app, label = ui.app.staticTexts[id].firstMatch
        ui.show(label)
        XCTAssertEqual(label.label, text)
        let bounds = app.frame
        // Center the text before measuring, including when only its first line was hittable.
        let distance = min(bounds.height * 0.32, max(-bounds.height * 0.32, label.frame.midY - bounds.midY))
        if abs(distance) > bounds.height * 0.12 {
            let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: distance > 0 ? 0.75 : 0.30))
            start.press(forDuration: 0.12, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -distance)), withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        let scale = try SeerAuditEvidence.pixels(XCUIScreen.main.screenshot(), in: app).scale
        func edges(_ frame: CGRect) -> [CGFloat] {
            [frame.minX, frame.minY, frame.maxX, frame.maxY].map { ($0 * scale).rounded() }
        }
        var previous: [CGFloat] = [], stable = 0
        func settledOnPixels() -> Bool {
            let current = edges(label.frame)
            stable = current == previous && label.isHittable ? stable + 1 : 0
            previous = current
            return stable >= 2
        }
        waitFor(settledOnPixels(), "\(id) never held one frame on the pixel grid")
        var matches: [(CGRect, CGRect)] = []
        func visit(_ node: XCUIElementSnapshot, within viewport: CGRect) {
            let clips = [.window, .scrollView, .table, .collectionView, .textView].contains(node.elementType)
            let visible = clips ? viewport.intersection(node.frame) : viewport
            if node.elementType == .staticText && node.identifier == id && node.label == text {
                matches.append((node.frame, visible))
            }
            for child in node.children { visit(child, within: visible) }
        }
        visit(try app.snapshot(), within: bounds)
        XCTAssertEqual(matches.count, 1)
        let (frame, viewport) = try XCTUnwrap(matches.first)
        XCTAssertEqual(edges(frame), previous)
        let image = XCUIScreen.main.screenshot()
        let pixels = try SeerAuditEvidence.pixels(image, in: app)
        let crop = try XCTUnwrap(pixels.contrastEvidence(for: text, frame: frame, viewport: viewport, onRejection: { XCTFail($0) }))
        XCTAssertEqual(edges(label.frame), previous)
        XCTAssertEqual(label.label, text)
        SeerAuditEvidence.attach(image, as: name, to: self)
        let ink = XCTAttachment(string: "\(text) \(frame)\n\(crop.report)")
        ink.name = "\(name)-contrast"
        ink.lifetime = .keepAlways
        add(ink)
        shot(name)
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
            waitFor(ship.seer.shownAt("~zod|hoon-runes|bartis") != nil, "The ship never heard the card was shown")
            settle(front)
            shot("seer-review-front-\(suffix)")
            let show = app.buttons["Show answer"]
            for _ in 0..<6 where !show.isHittable { app.swipeUp() }
            show.tap()
            let back = element("seer-card-back", app)
            XCTAssertTrue(back.waitForExistence(timeout: 5))
            let good = element("seer-grade-good", app)
            waitFor(good.isEnabled, "Good never enabled")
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
            waitFor(hard.isEnabled, "Hard never enabled")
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
            waitFor(easy.isEnabled, "Easy never enabled")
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
        seed: (FakeSeerShip) -> Void = { _ in },
        body: (XCUIApplication, FakeSeerShip) throws -> Void
    ) throws {
        let ship = try FakeSeerShip(reviewCount: reviewCount, stacksJSON: stacksJSON)
        seed(ship)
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

    private func settle(_ target: XCUIElement) {
        // System uptime is monotonic: a wall clock change cannot shorten or stretch the quiet span.
        let uptime = { ProcessInfo.processInfo.systemUptime }
        let settled = FrameStillness.wait(
            until: uptime() + 20,
            now: uptime,
            sleep: { Thread.sleep(forTimeInterval: max(0, $0 - uptime())) }, // uitest-wait: the shots need three quiet seconds on a monotonic clock; SeerShotSettleTests pins the rule on a virtual one
            read: { target.frame }
        )
        XCTAssertTrue(settled, "\(target) did not read one frame across \(FrameStillness.quiet) s within 20 s")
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
}

/// Decides when an element's frame has stopped moving, from reads that can each take seconds on a loaded host.
///
/// The frame counts as settled once reads at least `quiet` seconds apart, from the end of the first read that saw it to the
/// start of the read that confirms it, saw the same frame, with every read between them seeing it too. Motion between two
/// reads is not observed: this is matching observations, not proof that the frame never moved. Any differing read restarts
/// the span. Stillness is measured in time, not in a count of reads: while reads are cheap they run every `gap` seconds; a
/// read expected to end after the span closes is put off until it closes, so slow reads cost two per span instead of
/// starving a fixed count. Times are seconds on a monotonic clock.
@MainActor
private enum FrameStillness {
    static let quiet: TimeInterval = 3
    static let gap: TimeInterval = 0.5

    /// True once reads `quiet` apart have matched, confirmed by a read that ends no later than `deadline`.
    static func wait(until deadline: TimeInterval, now: () -> TimeInterval, sleep: (TimeInterval) -> Void, read: () -> CGRect) -> Bool {
        let first = now()
        var frame = read()
        var since = now()
        var cost = since - first
        while true {
            let soon = now() + gap
            let closes = since + quiet
            let start = soon + cost < closes ? soon : max(soon, closes)
            guard start < deadline else { return false }
            sleep(start) // uitest-wait: the quiet span is measured in time; the caller injects the clock and the sleep
            let began = now()
            let next = read()
            let ended = now()
            cost = ended - began
            if next != frame {
                frame = next
                since = ended
            } else if began >= closes {
                return ended <= deadline
            }
        }
    }
}

/// The settle rule on a virtual clock, against reads as slow as a loaded host makes them and frames that keep moving.
@MainActor
final class SeerShotSettleTests: XCTestCase {
    func testStillFrameSettlesWhenEachReadTakesSeconds() {
        for cost in [4.0, 7.0, 8.0] {
            XCTAssertNotNil(settle(cost: cost) { _ in CGRect(x: 20, y: 300, width: 362, height: 160) }, "\(cost) s reads")
        }
    }

    func testFrameThatKeepsMovingNeverSettles() {
        for cost in [0.05, 1.0, 8.0] {
            XCTAssertNil(settle(cost: cost) { CGRect(x: 20, y: 300 - $0, width: 362, height: 160) }, "\(cost) s reads")
        }
    }

    /// The shots need three quiet seconds; this pins that requirement apart from the constant the rule uses.
    func testFrameSettlesOnlyAQuietSpanAfterItStops() throws {
        for cost in [0.05, 1.0, 4.0] {
            let settled = try XCTUnwrap(settle(cost: cost) { CGRect(x: 20, y: 300 - 10 * min($0, 5), width: 362, height: 160) })
            XCTAssertGreaterThanOrEqual(settled, 5 + 3, "\(cost) s reads")
        }
    }

    func testMoveAndReturnRestartsTheQuietSpan() throws {
        let settled = try XCTUnwrap(settle(cost: 0.05) { CGRect(x: 20, y: (1...1.6).contains($0) ? 290 : 300, width: 362, height: 160) })
        XCTAssertGreaterThanOrEqual(settled, 1.6 + 3)
    }

    func testConfirmationAfterTheDeadlineDoesNotCount() {
        XCTAssertNil(settle(cost: 11) { _ in CGRect(x: 20, y: 300, width: 362, height: 160) })
    }

    /// Runs the rule with a 20 s deadline, each read taking `cost` seconds and seeing the frame halfway through.
    /// Returns the virtual time it settled at, or nil.
    private func settle(cost: TimeInterval, frame: (TimeInterval) -> CGRect) -> TimeInterval? {
        var clock: TimeInterval = 0
        let settled = FrameStillness.wait(
            until: 20,
            now: { clock },
            sleep: { clock = max(clock, $0) },
            read: {
                let seen = frame(clock + cost / 2)
                clock += cost
                return seen
            }
        )
        return settled ? clock : nil
    }
}
