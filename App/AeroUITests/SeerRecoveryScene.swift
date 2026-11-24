import XCTest

@MainActor
enum SeerRecoveryScene: String {
    case stack, miss, changedMiss, expiry, receiptLimit, unavailable, dangling, homeFailed, stackMissing, empty, complete

    var fixture: (due: Int, library: String) {
        if self == .empty { return (0, FakeSeerShip.libraryJSON(own: [], queue: [])) }
        if self == .dangling { return (1, FakeSeerShip.libraryJSON(own: [], queue: [("~zod", "absent", "gone")])) }
        if self == .complete { return (1, FakeSeerShip.sameNamedStacks) }
        return (3, FakeSeerShip.stacks)
    }

    /// Enter each state through the UI or a ship event, never via launch state.
    func open(in app: XCUIApplication, ship: FakeSeerShip) {
        func target(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }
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
            if self == .miss || self == .changedMiss { ship.seer.returnFormWithoutReceipt() }
            if self == .expiry { ship.seer.expireNextCommand() }
            if self == .receiptLimit { ship.seer.exhaustNextCommand() }
            let hard = target("seer-grade-hard")
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == YES AND enabled == YES AND hittable == YES"), object: hard)
            XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 10), .completed)
            hard.tap()
            if self == .changedMiss {
                XCTAssertTrue(target("seer-resend-original").waitForExistence(timeout: 10))
                ship.deleteStack(named: "practice")
                XCTAssertTrue(target("seer-leave-unconfirmed").waitForExistence(timeout: 10))
            }
        }
        XCTAssertTrue(inventory(in: app)[0].element.waitForExistence(timeout: 10), rawValue)
    }

    func inventory(in app: XCUIApplication) -> [SeerRecoveryAudit.Text] {
        typealias Text = SeerRecoveryAudit.Text
        func text(_ label: String, _ id: String? = nil) -> Text {
            let element = id.map { app.descendants(matching: .any)[$0].firstMatch } ?? app.staticTexts[label].firstMatch
            return Text(label: label, element: element)
        }
        func button(_ label: String, _ id: String) -> Text { Text(label: label, element: app.buttons[id].firstMatch, action: true) }
        let offline = "Seer could not be reached. Check your connection, then try again."
        switch self {
        case .stack:
            return [text("Cards", "seer-cards-heading")]
        case .homeFailed:
            return [text("Seer unavailable", "seer-home-failure"), text(offline, "seer-home-failure-description"), button("Try again", "seer-retry")]
        case .stackMissing:
            return [text("Stack unavailable", "seer-stack-missing"), text("This stack is missing or the link is invalid.", "seer-stack-missing-description")]
        case .unavailable, .dangling:
            let title = self == .dangling ? text("Card unavailable", "seer-card-missing") : text("Review unavailable", "seer-review-unavailable")
            return [title, text(self == .dangling ? "This card is not in the library." : offline, "seer-read-problem"), button("Refresh", "seer-review-retry")]
        case .receiptLimit:
            return [text("Answer not saved", "seer-receipt-limit"),
                    text("Activity history is full, and no saved result is available for this request. Review outstanding tasks before clearing activity history in Settings.", "seer-review-problem"),
                    button("Open Settings", "seer-open-settings"), button("Review current queue", "seer-current-queue")]
        case .miss, .changedMiss, .expiry:
            let title = [text("Answer not confirmed", "seer-review-unknown"), text("First card")]
            if self == .expiry {
                return title + [text("This result belongs to activity history that was cleared. Its outcome cannot be confirmed here. Check the related item before submitting it again.", "seer-review-problem"), button("Review current queue", "seer-current-queue")]
            }
            let changed = self == .changedMiss
            return title + [text(changed ? "The card changed. Your original answer may still be recorded." : "No saved result was found. This does not show whether the action ran. Check the related item before submitting it again.", "seer-review-problem"),
                            button("Check result", "seer-check-result"), changed ? button("Leave unconfirmed", "seer-leave-unconfirmed") : button("Resend Hard", "seer-resend-original")]
        case .empty, .complete:
            return [text(self == .empty ? "Nothing to review" : "Session complete", "seer-review-empty"),
                    text(self == .empty ? "Cards you miss return here on their own." : "1 card reviewed. Missed cards return here in moments."),
                    button("Open library", "seer-open-library"), text("Review")]
        }
    }
}
