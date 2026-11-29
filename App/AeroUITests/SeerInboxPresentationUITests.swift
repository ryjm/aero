import XCTest

extension SeerUITests {
    @objc func testInboxReturningWorkCannotRestoreAnOldCancelSheet() throws {
        try withShip { app, ship in
            let id = "change-1", epochRead = "/~/scry/seer/agent-context.json"
            ship.seer.assistant { ai in
                ai.inbox.seed()
                ai.inbox.changes[id]?["status"] = "working"
                ai.inbox.changes[id]?["work"] = ["attempt": 1, "execution": "running", "effect": "none"] as [String: Any]
            }
            openSeer(app, due: 3)
            let ui = SeerInboxControls(app: app)
            ui.tap("seer-open-inbox")
            ui.tap("seer-change-" + id)
            ui.tap("seer-cancel-change")
            let confirm = ui.row("seer-form-confirm")
            XCTAssertTrue(confirm.isEnabled)
            ship.seer.assistant { ai in ai.inbox.changes[id]?["prompt"] = "A different request" }
            waitFor(confirm.exists && !confirm.isEnabled, "A sheet stayed live after its heading changed")
            let reads = ship.requestCount(epochRead)
            ship.seer.assistant { ai in ai.inbox.changes[id]?["prompt"] = "Shorten the answers in Hoon runes." }
            // The next poll may already be in flight. Wait for a further poll to start after it publishes.
            waitFor(ship.requestCount(epochRead) >= reads + 2, "The detail did not read the returned request")
            XCTAssertFalse(confirm.isEnabled, "A later presentation revived the first consent")
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
            app.navigationBars.buttons["Cancel"].tap()
            ui.tap("seer-cancel-change")
            XCTAssertTrue(ui.row("seer-confirm-consequence").label.contains("Shorten the answers in Hoon runes."))
            ui.confirm()
            waitFor(ship.seer.formPosts.count == 1, "Fresh confirmation did not cancel the displayed attempt")
            let post = try XCTUnwrap(ship.seer.formPosts.first)
            XCTAssertEqual(post.route, "cancel-work")
            XCTAssertEqual(post.fields["work-id"], id)
            XCTAssertEqual(post.fields["work-kind"], "change")
        }
    }
}
