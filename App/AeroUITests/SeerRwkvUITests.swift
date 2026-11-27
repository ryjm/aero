import CryptoKit
import XCTest

extension SeerUITests {
    private static let predictionsPath = "/apps/seer/actions/rwkv-predictions"

    private func installPredictionModel(on ship: FakeSeerShip) -> FakeRwkv {
        var model = FakeRwkv(predicting: [
            .init(owner: ship.shipName, stack: "urbit-basics", item: "nock", recall: 0.64),
            .init(owner: ship.shipName, stack: "urbit-basics", item: "gall", recall: 0.12),
            .init(owner: ship.shipName, stack: "hoon-runes", item: "bartis", recall: 0.81),
        ])
        model.answer(owner: ship.shipName, stack: "hoon-runes", item: "bartis", grade: "good", kind: "learn")
        model.answer(owner: ship.shipName, stack: "urbit-basics", item: "gall", grade: "again", kind: "learn")
        model.answer(owner: ship.shipName, stack: "urbit-basics", item: "nock", grade: "hard", kind: "learn")
        ship.seer.enableRwkv(model)
        return model
    }

    @objc func testBundledRwkvLoaderMatchesPinnedDeskSHA256() throws {
        let desk = FakeSeerAgent(stacksJSON: FakeSeerShip.library, our: "~zod")
        let reply = try XCTUnwrap(desk.handle(method: "GET", target: "/apps/seer/rwkv-loader.js", body: Data()))
        XCTAssertEqual(reply.status, 200)
        let digest = SHA256.hash(data: reply.body).map { String(format: "%02x", $0) }.joined()
        // srrs 47720e2, desk/lib/web/rwkv-loader.js
        XCTAssertEqual(digest, "813137e834ba39501ded56667698283726db7b4232c6a0b0670e6d3b0b6d007b")
    }

    @objc func testTheShipsRwkvLoaderReordersTheReviewAndRunsAgainAfterAGrade() throws {
        try withShip(reviewCount: 8, stacksJSON: FakeSeerShip.library) { app, ship in
            let model = installPredictionModel(on: ship)
            ship.setPage(Self.predictionsPath, .held)
            openSeer(app, due: 8)
            element("seer-start-review", in: app).tap()
            let front = element("seer-card-front", in: app)
            assertFace(front, label: "What does |= produce?")
            waitFor(ship.isHolding(Self.predictionsPath), "The first prediction batch never arrived")
            XCTAssertEqual(ship.seer.acceptedPredictions, 0)
            ship.setPage(Self.predictionsPath, nil)
            assertFace(front, label: "What does Gall run?")
            let gall = "~zod|urbit-basics|gall"
            let shown = try XCTUnwrap(ship.seer.shownAt(gall), "The accepted head was not rendered")
            try assertPrediction(on: ship, model: model, count: 1, head: 3, milliseconds: "1800000002000", accepted: true)
            XCTAssertEqual(ship.seer.acceptedPredictions, 1)

            ship.setPage(Self.predictionsPath, .held)
            app.buttons["Show answer"].tap()
            assertFace(element("seer-card-back", in: app), label: "Userspace agents: state machines that answer pokes, watches and scries.")
            let good = element("seer-grade-good", in: app)
            waitFor(good.exists && good.isEnabled, "The rendered Gall card never became gradable")
            good.tap()
            assertFace(front, label: "What does |= produce?")
            waitFor(ship.isHolding(Self.predictionsPath), "No prediction batch arrived for the new revlog head")
            XCTAssertEqual(ship.requestCount(Self.predictionsPath), 2)
            XCTAssertEqual(ship.seer.acceptedPredictions, 1)
            let grades = ship.seer.revlog
            XCTAssertEqual(grades.count, 1)
            let grade = try XCTUnwrap(grades.first)
            XCTAssertEqual(grade.key, gall)
            XCTAssertEqual(grade.answer, "good")
            XCTAssertEqual(grade.shownAt, shown)
            XCTAssertLessThan(grade.shownAt, grade.answeredAt)
            XCTAssertNil(ship.seer.shownAt(gall), "The answer must consume the original render stamp")

            // This fixed engine still scores Gall lowest. +rwkv-queue considers all owned
            // cards, including the just-graded card that is no longer in the SM-2 queue.
            ship.setPage(Self.predictionsPath, nil)
            assertFace(front, label: "What does Gall run?")
            XCTAssertGreaterThan(try XCTUnwrap(ship.seer.shownAt(gall)), grade.answeredAt)
            try assertPrediction(on: ship, model: model, count: 2, head: 4, milliseconds: "1800000003000", accepted: true)
            XCTAssertEqual(ship.seer.acceptedPredictions, 2)
        }
    }

    @objc func testRejectedRwkvPredictionsKeepTheRenderedSM2Card() throws {
        try withShip(reviewCount: 8, stacksJSON: FakeSeerShip.library) { app, ship in
            let model = installPredictionModel(on: ship)
            ship.seer.refuse("rwkv-predictions", status: "conflict", reason: "stale-predictions")
            ship.setPage(Self.predictionsPath, .held)
            openSeer(app, due: 8)
            element("seer-start-review", in: app).tap()
            let front = element("seer-card-front", in: app)
            assertFace(front, label: "What does |= produce?")
            waitFor(ship.isHolding(Self.predictionsPath), "The prediction request never reached the desk")
            let renders = ship.requestCount("/apps/seer/review")
            let queueReads = ship.requestCount("/seer/update-review.json")
            ship.setPage(Self.predictionsPath, nil)
            waitFor(ship.predictions.count == 1, "The desk did not return its conflict receipt")
            try assertPrediction(on: ship, model: model, count: 1, head: 3, milliseconds: "1800000002000", accepted: false)
            assertFace(front, label: "What does |= produce?")
            app.buttons["Show answer"].tap()
            assertFace(element("seer-card-back", in: app), label: "A gate: a core with one arm, $, and a sample.\n\n|=  a=@ud  (add a 1) is a function that adds one.")
            let good = element("seer-grade-good", in: app)
            waitFor(good.exists && good.isEnabled, "Prediction rejection must not disable SM-2 review")
            XCTAssertEqual(ship.requestCount(Self.predictionsPath), 1)
            XCTAssertEqual(ship.seer.acceptedPredictions, 0)
            XCTAssertNil(ship.seer.shownAt("~zod|urbit-basics|gall"))
            XCTAssertEqual(ship.requestCount("/apps/seer/review"), renders)
            XCTAssertEqual(ship.requestCount("/seer/update-review.json"), queueReads)

            backInSeer(app)
            let firstConfigs = ship.seer.rwkvConfigs
            XCTAssertEqual(firstConfigs.count, 2)
            let initial = try XCTUnwrap(firstConfigs.first)
            let original = try XCTUnwrap(JSONSerialization.jsonObject(with: initial) as? NSDictionary)
            ship.seer.allow("rwkv-predictions")
            ship.setPage(Self.predictionsPath, .held)
            element("seer-start-review", in: app).tap()
            assertFace(front, label: "What does |= produce?")
            // Same history and clock. The loader reads the config, then native reads it after inference.
            waitFor(ship.seer.rwkvConfigs.count == 4, "Re-entry never reached the final config read")
            for data in ship.seer.rwkvConfigs.dropFirst() {
                let config = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? NSDictionary)
                XCTAssertEqual(config, original, "The refused operation must be recomputed from the identical snapshot")
            }
            app.buttons["Show answer"].tap()
            waitFor(good.exists && good.isEnabled, "The refused operation was sent again and held the grade")
            XCTAssertEqual(ship.requestCount(Self.predictionsPath), 1)
            good.tap()
            waitFor(ship.isHolding(Self.predictionsPath), "No prediction batch arrived for the graded head")
            XCTAssertEqual(ship.requestCount(Self.predictionsPath), 2)
            XCTAssertEqual(ship.seer.revlog.count, 1)
            let grade = try XCTUnwrap(ship.seer.revlog.first)
            XCTAssertEqual(grade.key, "\(ship.shipName)|hoon-runes|bartis")
            XCTAssertEqual(grade.answer, "good")
            ship.setPage(Self.predictionsPath, nil)
            assertFace(front, label: "What does Gall run?")
            try assertPrediction(on: ship, model: model, count: 2, head: 4, milliseconds: "1800000003000", accepted: true)
            XCTAssertEqual(ship.seer.acceptedPredictions, 1)
        }
    }

    /// An older ship grades the card a plain answer names whatever the head is when it arrives, and an accepted batch can
    /// put another card first, so a plain grade waits while a batch is on its way. Here the batch the review sent on
    /// entry is held: Good stays off and says why, and once the ship takes the batch, the card it put first is shown.
    @objc func testPlainGradeWaitsForAHeldPredictionBatch() throws {
        try withShip(reviewCount: 8, stacksJSON: FakeSeerShip.library) { app, ship in
            let model = installPredictionModel(on: ship)
            ship.setPage(Self.predictionsPath, .held)
            openSeer(app, due: 8)
            element("seer-start-review", in: app).tap()
            let front = element("seer-card-front", in: app)
            assertFace(front, label: "What does |= produce?")
            waitFor(ship.isHolding(Self.predictionsPath), "The first prediction batch never arrived")
            app.buttons["Show answer"].tap()
            assertFace(element("seer-card-back", in: app), label: "A gate: a core with one arm, $, and a sample.\n\n|=  a=@ud  (add a 1) is a function that adds one.")
            let good = element("seer-grade-good", in: app)
            let hold = element("seer-grade-library-hold", in: app)
            waitFor(good.exists, "No grades on the back")
            // With no reason shown this waits well past the reveal's settling time, after which only a hold keeps Good off.
            let said = hold.waitForExistence(timeout: 5)
            XCTAssertFalse(good.isEnabled, "A plain grade was offered while the batch could still land")
            XCTAssertTrue(said, "The held grades did not say why")
            XCTAssertEqual(hold.label, "Grading waits while Seer updates your review order. It can change which card comes next.")
            XCTAssertFalse(element("seer-grade-check-predictions", in: app).exists, "A batch on its way offered a recovery action")
            XCTAssertFalse(element("seer-notice", in: app).exists, "A batch on its way posted a notice")
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "review-plain-grade-waits-for-held-batch"
            shot.lifetime = .keepAlways
            add(shot)
            XCTAssertTrue(ship.seer.revlog.isEmpty)

            ship.setPage(Self.predictionsPath, nil)
            assertFace(front, label: "What does Gall run?")
            try assertPrediction(on: ship, model: model, count: 1, head: 3, milliseconds: "1800000002000", accepted: true)
            app.buttons["Show answer"].tap()
            waitFor(good.exists && good.isEnabled, "The card the batch put first never became gradable")
            XCTAssertFalse(hold.exists)
            good.tap()
            waitFor(ship.seer.revlog.count == 1, "The grade was not recorded")
            XCTAssertEqual(ship.seer.revlog.first?.key, "~zod|urbit-basics|gall")
        }
    }

    /// On a ship that checks answers a batch on its way holds no grade: the answer cites the head's revision, and the ship
    /// would refuse it had the batch put another card first.
    @objc func testGradeWhilePredictionIsHeldSilentlyDiscardsTheStaleBatch() throws {
        try withShip(reviewCount: 8, stacksJSON: FakeSeerShip.library) { app, ship in
            let model = installPredictionModel(on: ship)
            ship.seer.checkAnswers()
            ship.setPage(Self.predictionsPath, .held)
            openSeer(app, due: 8)
            element("seer-start-review", in: app).tap()
            let front = element("seer-card-front", in: app)
            assertFace(front, label: "What does |= produce?")
            let firstKey = "~zod|hoon-runes|bartis"
            waitFor(ship.seer.shownAt(firstKey) != nil, "The ship never stamped the rendered card")
            let shown = try XCTUnwrap(ship.seer.shownAt(firstKey))
            waitFor(ship.isHolding(Self.predictionsPath), "The first batch did not reach the ship")

            // Keep the new head from reordering the next card until the stale reply has been observed.
            let config = "/~/scry/seer/rwkv.json"
            ship.setPage(config, .held)
            app.buttons["Show answer"].tap()
            let good = element("seer-grade-good", in: app)
            waitFor(good.exists && good.isEnabled, "The held batch disabled Good")
            @MainActor
            func assertNoPredictionNotice(line: UInt = #line) {
                for id in ["seer-notice", "seer-check-mutation", "seer-stop-waiting", "seer-library-status-details"] {
                    XCTAssertFalse(element(id, in: app).exists, id, line: line)
                }
                XCTAssertFalse(app.progressIndicators["Sending to Seer…"].exists, line: line)
            }
            assertNoPredictionNotice()
            good.tap()
            assertFace(front, label: "What is Nock?")
            XCTAssertEqual(ship.seer.revlog.count, 1)
            let grade = try XCTUnwrap(ship.seer.revlog.first)
            XCTAssertEqual(grade.key, firstKey)
            XCTAssertEqual(grade.shownAt, shown)
            XCTAssertTrue(ship.isHolding(Self.predictionsPath))
            XCTAssertTrue(ship.predictions.isEmpty)
            app.buttons["Show answer"].tap()
            let back = element("seer-card-back", in: app)
            let answer = "A tiny combinator calculus with twelve rules. Every Urbit program compiles to it."
            assertFace(back, label: answer)
            waitFor(good.exists && good.isEnabled, "The next card was locked by the held batch")

            ship.setPage(Self.predictionsPath, nil)
            waitFor(ship.predictions.count == 1, "The desk never rejected the old revlog head")
            waitFor(ship.isHolding(config), "The loader did not start the next head")
            XCTAssertFalse(ship.seer.lookupOperations.contains("rwkv-3-1800000002000"))
            try assertPrediction(on: ship, model: model, count: 1, head: 3, milliseconds: "1800000002000", accepted: false)
            assertNoPredictionNotice()
            assertFace(back, label: answer)
            XCTAssertTrue(good.isEnabled)

            ship.setPage(config, nil)
            waitFor(ship.predictions.count == 2, "No fresh batch arrived after grading")
            try assertPrediction(on: ship, model: model, count: 2, head: 4, milliseconds: "1800000003000", accepted: true)
            XCTAssertEqual(ship.requestCount(Self.predictionsPath), 2, "Only one POST per head is allowed")
        }
    }

    private func assertPrediction(on ship: FakeSeerShip, model: FakeRwkv, count: Int, head: Int, milliseconds: String, accepted: Bool,
                                  file: StaticString = #filePath, line: UInt = #line) throws {
        let operation = "rwkv-\(head)-\(milliseconds)"
        let identity = "idempotency-epoch=%7E2026.11.23..21.00.00&operation-id=\(operation)"
        let encodedRows = "%5B%7B%22owner%22%3A%22%7Ezod%22%2C%22stack%22%3A%22urbit-basics%22%2C%22item%22%3A%22nock%22%2C%22ppm%22%3A640000%7D%2C"
            + "%7B%22owner%22%3A%22%7Ezod%22%2C%22stack%22%3A%22urbit-basics%22%2C%22item%22%3A%22gall%22%2C%22ppm%22%3A120000%7D%2C"
            + "%7B%22owner%22%3A%22%7Ezod%22%2C%22stack%22%3A%22hoon-runes%22%2C%22item%22%3A%22bartis%22%2C%22ppm%22%3A810000%7D%5D"
        let expected = Data("\(identity)&head=\(head)&artifact=\(model.manifest)&predictions=\(encodedRows)".utf8)
        let exchanges = ship.predictions
        XCTAssertEqual(exchanges.count, count, file: file, line: line)
        let exchange = try XCTUnwrap(exchanges.last, file: file, line: line)
        XCTAssertTrue(exchange.wasFormEncoded, file: file, line: line)
        XCTAssertFalse(exchange.fromWebKit, "WebKit must not deliver a mutation", file: file, line: line)
        XCTAssertTrue(exchange.form == expected, "The full encoded form differs", file: file, line: line)
        XCTAssertEqual(exchange.status, accepted ? 200 : 409, file: file, line: line)
        let receipt = try XCTUnwrap(JSONSerialization.jsonObject(with: exchange.receipt) as? NSDictionary, file: file, line: line)
        XCTAssertTrue(receipt["operation_id"] as? String == operation, file: file, line: line)
        XCTAssertTrue(receipt["idempotency_epoch"] as? String == ship.seer.epoch, file: file, line: line)
        XCTAssertEqual(receipt["action"] as? String, "rwkv-predictions", file: file, line: line)
        XCTAssertEqual(receipt["status"] as? String, accepted ? "ok" : "conflict", file: file, line: line)
        XCTAssertEqual(receipt["reason"] as? String, accepted ? "ok" : "stale-predictions", file: file, line: line)
        XCTAssertEqual(receipt["effect"] as? String, "none", file: file, line: line)
        for key in ["before", "after"] {
            XCTAssertEqual((receipt[key] as? [Any])?.count, 0, file: file, line: line)
        }
        let result = try XCTUnwrap(ship.seer.handle(method: "GET", target: "/apps/seer/operation-result?" + identity, body: Data()), file: file, line: line)
        let retained = try XCTUnwrap(JSONSerialization.jsonObject(with: result.body) as? NSDictionary, file: file, line: line)
        XCTAssertTrue(receipt.isEqual(retained), "Lookup differs from the receipt returned by the POST", file: file, line: line)
    }
}
