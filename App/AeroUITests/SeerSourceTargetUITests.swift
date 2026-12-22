import XCTest

extension SeerUITests {
    @objc func testStackSourcesWithNoMatchingCardsCannotRemoveAReplacement() throws {
        try withShip(reviewCount: 8, stacksJSON: FakeSeerShip.library) { app, ship in
            let ui = SeerAssistantControls(app: app)
            ship.seer.assistant {
                $0.notes = [
                    .init(id: "reference", label: "Stack reference", scope: .stack(owner: "~zod", stack: "hoon-runes", card: nil)),
                    .init(id: "card", label: "Card note", scope: .stack(owner: "~zod", stack: "hoon-runes", card: "bartis"))
                ]
            }
            openSeer(app, due: 8)
            ui.tap("seer-stack-hoon-runes")
            XCTAssertTrue(ui.element("seer-stack-sources").waitForValue("1", timeout: 10))
            ui.type("no-matching-card\n", into: "seer-search-cards")
            XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "No cards match")).firstMatch.waitForExistence(timeout: 5))
            ui.tap("seer-stack-sources")
            ui.tap("seer-source-reference")
            ui.show(app.buttons["Remove source"].firstMatch).tap()
            XCTAssertTrue(app.navigationBars["Remove source?"].waitForExistence(timeout: 5))
            ship.seer.assistant { $0.notes[0].incarnation += 1 }
            ui.tap("seer-form-confirm")
            XCTAssertTrue(ui.element("seer-form-problem").waitForExistence(timeout: 10), "A stale confirmation must explain that no form was sent")
            XCTAssertTrue(app.navigationBars["Remove source?"].exists)
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
        }
    }
}
