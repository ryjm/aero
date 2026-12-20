import XCTest

@MainActor
enum SeerRecoveryScene: String {
    case stack, miss, changedMiss, expiry, receiptLimit, unavailable, dangling, homeFailed, stackMissing, empty, complete

    var fixture: (due: Int, library: String) {
        if self == .empty {
            let deck = FakeSeerDeck(owner: "~zod", name: "practice", title: "Practice", cards: [])
            return (0, FakeSeerShip.libraryJSON(own: [deck], queue: []))
        }
        if self == .dangling { return (1, FakeSeerShip.dangling) }
        if self == .complete { return (1, FakeSeerShip.single) }
        return (3, FakeSeerShip.stacks)
    }

    /// Enter each state through the UI or a ship event, never via launch state.
    func open(in app: XCUIApplication, ship: FakeSeerShip) {
        func target(_ id: String) -> XCUIElement { app.element(id) }
        func tap(_ id: String) {
            let control = target(id)
            let viewport = SeerRecoveryAudit.viewport(app)
            for _ in 0..<12 where !control.isHittable { viewport?.swipeUp() }
            XCTAssertTrue(control.isHittable, "\(rawValue): unreachable \(id)")
            XCTAssertTrue(control.isEnabled, "\(rawValue): disabled \(id)")
            control.tap()
        }
        switch self {
        case .homeFailed:
            ship.setPage("/seer/stacks.json", .serverError)
            app.buttons["Seer"].tap()
        case .stack, .stackMissing:
            tap("seer-stack-practice")
            XCTAssertTrue(target("seer-stack-header").waitForExistence(timeout: 10))
            if self == .stackMissing { ship.deleteStack(named: "practice") }
        default:
            if self == .unavailable { ship.setPage("/apps/seer/review", .serverError) }
            tap("seer-start-review")
            if [.empty, .unavailable, .dangling].contains(self) { break }
            XCTAssertTrue(target("seer-card-front").waitForExistence(timeout: 10))
            tap("seer-show-answer")
            if self == .miss { ship.seer.returnFormWithoutReceipt() }
            if self == .changedMiss { ship.seer.missNextCommandChangingHead() }
            if self == .expiry { ship.seer.expireNextCommand() }
            if self == .receiptLimit { ship.seer.exhaustNextCommand() }
            // At accessibility sizes the grades scroll after the card.
            let hard = target("seer-grade-hard")
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == YES AND enabled == YES"), object: hard)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
            tap("seer-grade-hard")
        }
        XCTAssertTrue(expected(in: app)[0].element.waitForExistence(timeout: 10), rawValue)
    }

    /// The fixed inventory and the page in which every other text and button is
    /// discovered as it appears: an unexpected string is read and measured too,
    /// never skipped. Only a stack row, whose identifier and displayed parts the
    /// fixture fixes, is read as its parts, and each such row must be shown;
    /// every other node is spelled exactly.
    func inventory(in app: XCUIApplication) -> SeerRecoveryAudit.Inventory {
        let page = app.element("seer-screen")
        XCTAssertTrue(page.exists, "\(rawValue): no page to discover text in")
        return SeerRecoveryAudit.Inventory(expected: expected(in: app), page: "seer-screen", combined: combined, symbols: symbols)
    }

    /// The practice stack's header, its count and owner over its address, and the card rows of
    /// `FakeSeerShip.stacks`' practice stack, both queued: a title over `name · due`.
    private var combined: [SeerRecoveryAudit.Combined] {
        guard self == .stack else { return [] }
        return [.init(id: "seer-stack-header", parts: ["2 cards · owned by ~zod", "~zod/practice"]),
                .init(id: "seer-card-first", parts: ["First card", "first · due"]),
                .init(id: "seer-card-second", parts: ["Second card", "second · due"])]
    }

    private var symbols: Set<String> {
        self == .stack ? ["seer-stack-actions"] : []
    }

    private func expected(in app: XCUIApplication) -> [SeerRecoveryAudit.Text] {
        typealias Text = SeerRecoveryAudit.Text
        func text(_ label: String, _ id: String? = nil) -> Text {
            let element = app.staticTexts.matching(NSPredicate(format: "label == %@", label))
            let match = id.map { element.matching(identifier: $0).firstMatch } ?? element.firstMatch
            return Text(label: label, element: match)
        }
        func button(_ label: String, _ id: String) -> Text { Text(label: label, element: app.buttons[id].firstMatch, action: true) }
        // Spell the expected complete message independently of the app. A
        // missing sentence is a missing reading, even when its cell is lazy.
        func message(_ sentences: [String], _ id: String) -> [Text] {
            sentences.enumerated().map { i, sentence in text(sentence, i == 0 ? id : "\(id)-\(i + 1)") }
        }
        let offline = ["Seer could not be reached.", "Check your connection, then try again."]
        switch self {
        case .stack:
            return [button("Review queue", "seer-review-stack"), text("Cards", "seer-cards-heading")]
        case .homeFailed:
            return [text("Seer unavailable", "seer-home-failure")] + message(offline, "seer-home-failure-description") + [button("Try again", "seer-retry")]
        case .stackMissing:
            return [text("Stack unavailable", "seer-stack-missing"), text("This stack is missing or the link is invalid.", "seer-stack-missing-description")]
        case .unavailable, .dangling:
            let title = self == .dangling ? text("Card unavailable", "seer-card-missing") : text("Review unavailable", "seer-review-unavailable")
            return [title] + message(self == .dangling ? ["This card is not in the library."] : offline, "seer-read-problem") + [button("Refresh", "seer-review-retry")]
        case .receiptLimit:
            return [text("Answer not saved", "seer-receipt-limit")]
                + message(["Activity history is full, and no saved result is available for this request.",
                           "Review outstanding tasks before clearing activity history in Settings."], "seer-review-problem")
                + [button("Open Settings", "seer-open-settings"), button("Review current queue", "seer-current-queue")]
        case .miss, .changedMiss, .expiry:
            let title = [text("Answer not confirmed", "seer-review-unknown"), text("First card")]
            if self == .expiry {
                return title + message(["This result belongs to activity history that was cleared.", "Its outcome cannot be confirmed here.",
                                        "Check the related item before submitting it again."], "seer-review-problem")
                    + [button("Review current queue", "seer-current-queue")]
            }
            let changed = self == .changedMiss
            return title + message(changed ? ["The card changed.", "Your original answer may still be recorded."]
                                          : ["No saved result was found.", "This does not show whether the action ran.",
                                             "Check the related item before submitting it again."], "seer-review-problem")
                + [button("Check result", "seer-check-result"), changed ? button("Leave unconfirmed", "seer-leave-unconfirmed") : button("Resend Hard", "seer-resend-original")]
        case .empty, .complete:
            return [text(self == .empty ? "Nothing to review" : "Session complete", "seer-review-empty")]
                + message(self == .empty ? ["Cards you miss return here on their own."] : ["1 card reviewed."],
                          "seer-review-empty-description")
                + [button("Open library", "seer-open-library"), text("Review")]
        }
    }
}
