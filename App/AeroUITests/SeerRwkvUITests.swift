import XCTest

extension SeerUITests {
    private static let predictionsPath = "/apps/seer/actions/rwkv-predictions"

    private func installPredictionModel(on ship: FakeSeerShip) -> FakeRwkv {
        let model = FakeRwkv(predicting: [
            .init(owner: "~zod", stack: "urbit-basics", item: "nock", recall: 0.64),
            .init(owner: "~zod", stack: "urbit-basics", item: "gall", recall: 0.12),
            .init(owner: "~zod", stack: "hoon-runes", item: "bartis", recall: 0.81),
        ])
        ship.seer.enableRwkv(model)
        return model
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
            try assertPrediction(on: ship, model: model, head: 1, milliseconds: "1800000000000", accepted: true)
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
            XCTAssertEqual(grade.shownAt, shown)
            XCTAssertLessThan(grade.shownAt, grade.answeredAt)
            XCTAssertNil(ship.seer.shownAt(gall), "The answer must consume the original render stamp")

            // This fixed engine still scores Gall lowest. +rwkv-queue considers all owned
            // cards, including the just-graded card that is no longer in the SM-2 queue.
            ship.setPage(Self.predictionsPath, nil)
            assertFace(front, label: "What does Gall run?")
            XCTAssertGreaterThan(try XCTUnwrap(ship.seer.shownAt(gall)), grade.answeredAt)
            try assertPrediction(on: ship, model: model, head: 2, milliseconds: "1800000001000", accepted: true)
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
            try assertPrediction(on: ship, model: model, head: 1, milliseconds: "1800000000000", accepted: false)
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
        }
    }

    private func assertPrediction(on ship: FakeSeerShip, model: FakeRwkv, head: Int, milliseconds: String, accepted: Bool,
                                  file: StaticString = #filePath, line: UInt = #line) throws {
        let operation = "rwkv-\(head)-\(milliseconds)"
        let identity = "idempotency-epoch=%7E2026.11.23..21.00.00&operation-id=\(operation)"
        let encodedRows = "%5B%7B%22owner%22%3A%22%7Ezod%22%2C%22stack%22%3A%22urbit-basics%22%2C%22item%22%3A%22nock%22%2C%22ppm%22%3A640000%7D%2C"
            + "%7B%22owner%22%3A%22%7Ezod%22%2C%22stack%22%3A%22urbit-basics%22%2C%22item%22%3A%22gall%22%2C%22ppm%22%3A120000%7D%2C"
            + "%7B%22owner%22%3A%22%7Ezod%22%2C%22stack%22%3A%22hoon-runes%22%2C%22item%22%3A%22bartis%22%2C%22ppm%22%3A810000%7D%5D"
        let expected = Data("\(identity)&head=\(head)&artifact=\(model.manifest)&predictions=\(encodedRows)".utf8)
        let exchanges = ship.predictions
        XCTAssertEqual(exchanges.count, head, file: file, line: line)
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
