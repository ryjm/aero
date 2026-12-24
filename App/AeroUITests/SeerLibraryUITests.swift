import XCTest

extension SeerUITests {
    @objc func testFirstCardCanBeAddedAndReviewedWithoutOpeningAMenu() throws {
        try withShip(reviewCount: 0, stacksJSON: FakeSeerShip.libraryJSON(own: [], queue: [])) { app, ship in
            openSeer(app, due: 0)
            app.element("seer-new-stack").tap()
            let title = app.element("seer-new-stack-title")
            waitFor(title.exists && app.keyboards.firstMatch.exists, "New stack did not focus the name")
            app.typeText("Planets")
            XCTAssertTrue(title.waitForValue("Planets", timeout: 5))
            let confirm = app.element("seer-form-confirm")
            waitFor(confirm.isEnabled, "An ID should be generated for the name")
            confirm.tap()
            let add = app.element("seer-stack-empty")
            waitFor(add.exists && add.isHittable && add.isEnabled, "The empty stack needs a direct Add a card button")
            XCTAssertEqual(add.label, "Add a card")
            XCTAssertFalse(app.element("seer-search-cards").exists)
            XCTAssertFalse(app.element("seer-review-stack").exists)
            add.tap()
            let cardTitle = app.element("seer-card-title")
            waitFor(cardTitle.exists && app.keyboards.firstMatch.exists, "The card title did not receive focus")
            app.typeText("Earth")
            XCTAssertTrue(cardTitle.waitForValue("Earth", timeout: 5))
            let question = app.element("seer-card-front-field")
            question.tap()
            let prompt = "Our home planet?\nThird from the Sun."
            question.typeText(prompt)
            let next = app.element("seer-form-keyboard-action")
            waitFor(next.exists && next.label == "Next", "Question needs a keyboard path to Answer")
            XCTAssertEqual(app.buttons.matching(identifier: "seer-form-keyboard-action").count, 1)
            next.tap()
            waitFor(next.label == "Done", "Answer did not receive focus")
            XCTAssertEqual(app.buttons.matching(identifier: "seer-form-keyboard-action").count, 1)
            app.typeText("Earth")
            next.tap()
            let answer = app.element("seer-card-back-field")
            let id = app.element("seer-card-id")
            waitFor(!app.keyboards.firstMatch.exists && answer.value as? String == "Earth", "Done did not finish the answer")
            XCTAssertEqual(question.value as? String, prompt)
            XCTAssertEqual(id.value as? String, "earth")
            XCTAssertLessThan(question.frame.minY, answer.frame.minY)
            XCTAssertLessThan(answer.frame.minY, id.frame.minY)
            confirm.tap()
            let review = app.element("seer-review-stack")
            waitFor(review.exists && review.isEnabled, "Adding the first card did not expose Review")
            XCTAssertEqual(app.element("seer-card-earth").label, "Earth, Our home planet?")
            XCTAssertEqual(review.label, "Review queue")
            review.tap()
            assertFace(app.element("seer-card-front"), label: prompt)
            XCTAssertFalse(app.element("seer-notice").exists)
            app.element("seer-show-answer").tap()
            let good = app.element("seer-grade-good")
            waitFor(good.exists && good.isEnabled, "The new answer should be gradable")
            good.tap()
            let completed = app.element("seer-review-empty-description")
            waitFor(completed.exists && completed.label == "1 card reviewed.", "The first review did not complete")
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["new-stack", "new-item", "answer"])
            XCTAssertEqual(ship.seer.queueCount, 0)
        }
    }

    @objc func testFilteredStackExplainsWholeStackAndKeepsTheSelectedCardOnReturn() throws {
        try withShip(reviewCount: 8, stacksJSON: FakeSeerShip.library) { app, ship in
            openSeer(app, due: 8)
            openPile("seer-stack-hoon-runes", app: app)
            type("gate\n", into: "seer-search-cards", app: app)
            let heading = app.element("seer-cards-heading")
            waitFor(heading.label == "1 of 6 cards", "Search should show only Gate")
            let row = app.element("seer-card-bartis")
            reveal(row, in: app)
            row.tap()
            waitFor(row.value as? String == "Expanded, due", "Gate did not open")
            let review = app.element("seer-review-stack")
            for _ in 0..<5 where !review.isHittable { app.swipeDown() }
            XCTAssertEqual(review.label, "Add 3 more to review")
            XCTAssertEqual(app.element("seer-review-scope").label, "Adds cards from the whole stack.")
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
            review.tap()
            let tally = app.element("seer-tally")
            waitFor(tally.exists && tally.label == "11 to go", "Review must keep the rest of the queue")
            XCTAssertEqual(ship.seer.queueCount, 11)
            XCTAssertFalse(app.element("seer-notice").exists)
            try assertLastPost(ship, "review-stack", ["stack": "hoon-runes"])
            app.element("chrome-back").tap()
            waitFor(heading.exists && heading.label == "1 of 6 cards", "Returning cleared the filter")
            XCTAssertEqual(app.element("seer-search-cards").value as? String, "gate")
            XCTAssertEqual(row.value as? String, "Expanded, due")
            XCTAssertFalse(app.element("seer-card-barcen").exists)
            XCTAssertEqual(review.label, "Review queue")
            XCTAssertFalse(app.element("seer-review-scope").exists)
            review.tap()
            waitFor(tally.exists && tally.label == "11 to go", "Review queue did not reopen")
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["review-stack"])
        }
    }

    @objc func testExpandedAssistantEdgeOpensTheCardAndChevronClosesOnlyTheRow() throws {
        try withShip(reviewCount: 1, stacksJSON: FakeSeerShip.single) { app, ship in
            openSeer(app, due: 1)
            openPile("seer-stack-practice", app: app)
            let row = app.element("seer-card-only")
            XCTAssertTrue(app.element("seer-stack-sources").waitForValue("0", timeout: 10))
            row.tap()
            let assistant = app.element("seer-card-assistant-only")
            assertSettled(assistant)
            let center = assistant.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            center.withOffset(CGVector(dx: -19, dy: 12)).tap()
            let done = app.element("seer-assistant-done")
            XCTAssertTrue(done.waitForExistence(timeout: 5))
            XCTAssertTrue(app.staticTexts["Only front"].waitForExistence(timeout: 5))
            done.tap()
            assertSettled(assistant)
            assistant.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
                .withOffset(CGVector(dx: -36, dy: 0)).tap()
            waitFor(row.value as? String == "Collapsed, due", "Tapping the chevron should close the row")
            XCTAssertFalse(done.exists)
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
        }
    }

    @objc func testLibraryDuplicateCanBeCorrectedThenCardAndStackDeletesRequireConfirmation() throws {
        let original = FakeSeerDeck(owner: "~zod", name: "practice", title: "Practice", cards: [])
        try withShip(reviewCount: 0, stacksJSON: FakeSeerShip.libraryJSON(own: [original], queue: [])) { app, ship in
            openSeer(app, due: 0)
            element("seer-new-stack", in: app).tap()
            type("Practice", into: "seer-new-stack-title", app: app)
            let id = element("seer-new-stack-id", in: app)
            XCTAssertEqual(id.value as? String, "practice")
            let confirm = element("seer-form-confirm", in: app)
            confirm.tap()
            let problem = element("seer-form-problem", in: app)
            XCTAssertTrue(problem.waitForExistence(timeout: 10))
            XCTAssertTrue(problem.label.contains("A stack already uses this identifier"), problem.label)
            XCTAssertEqual(element("seer-new-stack-title", in: app).value as? String, "Practice")
            replaceAndReturn(id, from: "practice", to: " verbs ", in: app)
            waitFor(!app.keyboards.firstMatch.exists && id.value as? String == "verbs", "Return must finish the stack ID")
            confirm.tap()
            let header = element("seer-stack-header", in: app)
            XCTAssertTrue(header.waitForExistence(timeout: 10))
            XCTAssertEqual(header.label, "Practice, 0 cards")
            XCTAssertEqual(app.element("seer-stack-address").label, "~zod/verbs")
            XCTAssertFalse(app.element("seer-review-stack").exists)
            try assertLastPost(ship, "new-stack", ["name": "verbs", "title": "Practice"])
            app.element("seer-stack-empty").tap()
            type("Ser", into: "seer-card-title", app: app)
            let cardID = element("seer-card-id", in: app)
            reveal(cardID, in: app)
            replaceAndReturn(cardID, from: "ser", to: " ser ", in: app)
            waitFor(!app.keyboards.firstMatch.exists && cardID.value as? String == "ser", "Return must finish the card ID")
            type("To be, for lasting traits", into: "seer-card-front-field", app: app)
            type("ser", into: "seer-card-back-field", app: app)
            let sheetTitle = app.navigationBars["Add a card"]
            let handle = sheetTitle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05))
            handle.press(forDuration: 0.15, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)))
            XCTAssertEqual(element("seer-card-back-field", in: app).value as? String, "ser")
            app.buttons["Cancel"].tap()
            let keep = app.buttons["Keep editing"].firstMatch
            assertSettled(keep, timeout: 5)
            keep.tap()
            XCTAssertTrue(element("seer-card-front-field", in: app).waitForValue("To be, for lasting traits", timeout: 5))
            XCTAssertFalse(ship.seer.formPosts.contains { $0.route == "new-item" })
            confirm.tap()
            let row = element("seer-card-ser", in: app)
            XCTAssertTrue(row.waitForExistence(timeout: 10))
            try assertLastPost(ship, "new-item", ["stack": "verbs", "name": "ser", "title": "Ser", "front": "To be, for lasting traits", "back": "ser"])
            backInSeer(app)
            let pile = element("seer-stack-verbs", in: app)
            waitFor(pile.label.contains("1 due"), "New card did not enter the queue")
            XCTAssertEqual(pile.label, "Practice, 1 card · 1 due")
            XCTAssertEqual(element("seer-stack-practice", in: app).label, "Practice, 0 cards")
            pile.tap()
            let removeCard = element("seer-confirm-delete-card", in: app)
            reveal(row, in: app)
            row.press(forDuration: 1)
            app.buttons["Delete card"].firstMatch.tap()
            XCTAssertTrue(removeCard.waitForExistence(timeout: 5))
            XCTAssertEqual(app.element("seer-confirm-consequence").label, "Delete “Ser”?")
            app.buttons["Cancel"].tap()
            XCTAssertTrue(row.waitForExistence(timeout: 5), "Cancel must restore the same card row")
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["new-stack", "new-stack", "new-item"])
            row.tap()
            selectDelete("ser", app: app)
            XCTAssertTrue(removeCard.waitForExistence(timeout: 5))
            removeCard.tap()
            XCTAssertTrue(element("seer-stack-empty", in: app).waitForExistence(timeout: 10))
            XCTAssertFalse(row.exists)
            try assertLastPost(ship, "delete-item", ["stack": "verbs", "item": "ser"])
            let notice = app.element("seer-notice")
            XCTAssertTrue(notice.waitForLabel("The card was removed from your library.", timeout: 5))
            backInSeer(app)
            let due = element("seer-due", in: app)
            waitFor(due.exists && due.label == "All caught up", "Delete-item sends no tile. Use the refreshed queue")
            XCTAssertEqual(pile.label, "Practice, 0 cards")
            XCTAssertFalse(app.element("seer-start-review").exists)
            XCTAssertTrue(notice.waitForAbsence(timeout: 5))
            assertSettled(pile)
            pile.tap()
            openStackActions(app)
            let removeStack = app.buttons["Delete stack"].firstMatch
            removeStack.tap()
            XCTAssertEqual(app.element("seer-confirm-consequence").label, "Delete “Practice” and its 0 cards?")
            app.buttons["Cancel"].tap()
            XCTAssertTrue(header.exists)
            XCTAssertFalse(ship.seer.formPosts.contains { $0.route == "delete-stack" })
            openStackActions(app)
            removeStack.tap()
            element("seer-confirm-delete-stack", in: app).tap()
            XCTAssertTrue(element("seer-due", in: app).waitForExistence(timeout: 10))
            XCTAssertFalse(pile.exists)
            XCTAssertTrue(element("seer-stack-practice", in: app).exists)
            try assertLastPost(ship, "delete-stack", ["stack": "verbs"])
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["new-stack", "new-stack", "new-item", "delete-item", "delete-stack"])
        }
    }

    @objc func testLibraryExistingDestinationOpensLocalOnlyCardWithoutCopyOrOwnerActions() throws {
        let local = FakeSeerDeck(owner: "~zod", name: "shared", title: "Local", cards: [Self.localOnly])
        let library = FakeSeerShip.libraryJSON(own: [local], followed: [Self.publication], queue: [])
        try withShip(reviewCount: 0, stacksJSON: library) { app, ship in
            openSeer(app, due: 0)
            openPile("seer-followed-nec-shared", app: app)
            let remote = element("seer-card-remote", in: app)
            XCTAssertTrue(remote.waitForExistence(timeout: 5))
            for id in ["seer-stack-actions", "seer-add-card", "seer-review-stack", "seer-delete-stack", "seer-copy-stack"] {
                XCTAssertFalse(element(id, in: app).exists, id)
            }
            try assertAssistantOnlySwipe("remote", in: app)
            remote.press(forDuration: 1)
            XCTAssertFalse(app.buttons["Delete card"].exists)
            XCTAssertFalse(app.buttons["Review next"].exists)
            element("seer-open-local-stack", in: app).tap()
            XCTAssertTrue(element("seer-card-mine", in: app).waitForExistence(timeout: 5))
            XCTAssertFalse(remote.exists)
            XCTAssertTrue(element("seer-stack-address", in: app).label.contains("~zod/shared"))
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
        }
    }

    @objc func testLibraryCopyNamesDestinationAndWarnsBeforeReplacingConcurrentStack() throws {
        let library = FakeSeerShip.libraryJSON(own: [], followed: [Self.publication], queue: [])
        try withShip(reviewCount: 0, stacksJSON: library) { app, ship in
            openSeer(app, due: 0)
            openPile("seer-followed-nec-shared", app: app)
            let copy = element("seer-copy-stack", in: app)
            copy.tap()
            let confirm = element("seer-confirm-copy-stack", in: app)
            XCTAssertTrue(confirm.waitForExistence(timeout: 5))
            XCTAssertTrue(confirm.label.contains("~zod/shared"))
            let warning = element("seer-confirm-consequence", in: app)
            XCTAssertEqual(warning.label, "Copy ~nec/shared to ~zod/shared? If a stack appears there first, the copy replaces it.")
            app.buttons["Cancel"].tap()
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
            copy.tap()
            XCTAssertTrue(confirm.waitForExistence(timeout: 5))
            let route = "/apps/seer/actions/copy-stack"
            ship.setPage(route, .held)
            defer { ship.setPage(route, nil) }
            confirm.tap()
            waitFor(ship.isHolding(route), "Confirmed POST never reached the delivery gate")
            ship.seer.createLocalDestination(FakeSeerDeck(owner: "~zod", name: "shared", title: "Racing writer", cards: [Self.localOnly]))
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
            ship.setPage(route, nil)
            let local = element("seer-open-local-stack", in: app)
            XCTAssertTrue(local.waitForExistence(timeout: 10))
            XCTAssertFalse(copy.exists)
            local.tap()
            let row = element("seer-card-remote", in: app)
            XCTAssertTrue(row.waitForExistence(timeout: 5))
            XCTAssertFalse(element("seer-card-mine", in: app).exists, "The desk replaces the destination; it does not merge local-only cards")
            XCTAssertTrue(element("seer-stack-address", in: app).label.contains("~zod/shared"))
            row.tap()
            let next = Date(timeIntervalSince1970: 1_763_000_000 + 9 * 86_400)
            let schedule = app.element("seer-card-schedule-remote")
            XCTAssertTrue(schedule.waitForExistence(timeout: 5))
            XCTAssertEqual(schedule.label, "Next review " + next.formatted(date: .abbreviated, time: .shortened))
            assertExpandedFace(app.element("seer-card-prompt-remote"), label: "Question", value: "Published question")
            assertExpandedFace(app.element("seer-card-answer-remote"), label: "Answer", value: "Published answer")
            try assertLastPost(ship, "copy-stack", ["owner": "~nec", "stack": "shared"])
            XCTAssertEqual(ship.seer.formPosts.count, 1)
            let stacks = try snapshot(ship.seer)
            let own = try XCTUnwrap((stacks["pubs"] as? [String: [String: Any]])?["shared"])
            let item = try XCTUnwrap((own["items"] as? [String: [String: Any]])?["remote"])
            XCTAssertEqual((own["info"] as? [String: Any])?["owner"] as? String, "~zod")
            XCTAssertEqual((item["content"] as? [String: Any])?["author"] as? String, "~zod")
            XCTAssertEqual(item["learn"] as? [String: String], ["box": "4", "interval": "~d9", "ease": ".2.1"])
            XCTAssertEqual(item["last-review"] as? Int64, 1_763_000_000_000)
        }
    }

    @objc func testLibraryQueuedPublicationCannotBeCopiedEvenWhenGlobalQueueIsEmpty() throws {
        var queued = Self.publication
        queued.queuedIDs = ["remote"]
        try withShip(reviewCount: 0, stacksJSON: FakeSeerShip.libraryJSON(own: [], followed: [queued], queue: [])) { app, ship in
            openSeer(app, due: 0)
            openPile("seer-followed-nec-shared", app: app)
            let reason = element("seer-copy-queued", in: app)
            XCTAssertTrue(reason.waitForExistence(timeout: 5))
            for fact in ["~nec/shared", "~zod/shared", "queued", "stay due"] {
                XCTAssertTrue(reason.label.localizedCaseInsensitiveContains(fact), reason.label)
            }
            XCTAssertFalse(element("seer-copy-stack", in: app).exists)
            XCTAssertFalse(element("seer-open-local-stack", in: app).exists)
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
        }
    }

    @objc func testFakeSeerAgentKeepsPublisherQueueIdentityAfterCopyAndGrade() throws {
        var followed = Self.publication
        followed.queuedIDs = ["remote"]
        let agent = FakeSeerAgent(stacksJSON: FakeSeerShip.libraryJSON(own: [], followed: [followed], queue: []), our: "~zod")
        func post(_ route: String, operation: String, fields: String) throws -> FakeSeerAgent.Reply {
            let form = "idempotency-epoch=\(agent.epoch)&operation-id=\(operation)&\(fields)"
            return try XCTUnwrap(agent.handle(method: "POST", target: "/apps/seer/actions/" + route, body: Data(form.utf8)))
        }
        let copy = try post("copy-stack", operation: "copy", fields: "owner=~nec&stack=shared")
        XCTAssertEqual(copy.status, 200)
        XCTAssertNil(copy.tile)
        let root = try snapshot(agent)
        let stack = try XCTUnwrap((root["pubs"] as? [String: [String: Any]])?["shared"])
        for (map, author) in [("items", "~zod"), ("review-items", "~nec")] {
            let item = try XCTUnwrap((stack[map] as? [String: [String: Any]])?["remote"])
            XCTAssertEqual((item["content"] as? [String: Any])?["author"] as? String, author)
            XCTAssertEqual(item["learn"] as? [String: String], ["box": "4", "interval": "~d9", "ease": ".2.1"])
            XCTAssertEqual(item["last-review"] as? Int64, 1_763_000_000_000)
        }
        let queue = [["who": "~nec", "stack": "shared", "item": "remote"]]
        XCTAssertEqual(root["review"] as? [[String: String]], queue)
        _ = try post("answer", operation: "grade", fields: "owner=~nec&stack=shared&item=remote&answer=good")
        XCTAssertEqual(agent.revlog.map(\.key), ["~nec|shared|remote"])
        XCTAssertEqual(try snapshot(agent)["review"] as? [[String: String]], queue)
        XCTAssertEqual(try post("unimplemented", operation: "unknown", fields: "stack=shared").status, 404)
    }

    @objc func testFakeSeerAgentReceiptsForMissingStackOnAddAndMissingCardOnDelete() throws {
        let deck = FakeSeerDeck(owner: "~zod", name: "practice", title: "Practice", cards: [Self.localOnly])
        let library = FakeSeerShip.libraryJSON(own: [deck], queue: [("~zod", "practice", "mine")])
        let agent = FakeSeerAgent(stacksJSON: library, our: "~zod")
        let before = try snapshot(agent) as NSDictionary
        for (route, fields, status, reason) in [
            ("new-item", "stack=absent&name=first&title=First&front=Question&back=Answer", "blocked", "action-not-applicable"),
            ("delete-item", "stack=practice&item=absent", "ok", "ok")
        ] {
            let identity = "idempotency-epoch=\(agent.epoch)&operation-id=\(route)"
            let post = try XCTUnwrap(agent.handle(method: "POST", target: "/apps/seer/actions/\(route)", body: Data("\(identity)&\(fields)".utf8)))
            XCTAssertEqual(post.status, 200)
            let lookup = try XCTUnwrap(agent.handle(method: "GET", target: "/apps/seer/operation-result?\(identity)", body: Data()))
            XCTAssertEqual(lookup.status, 200)
            let receipt = try XCTUnwrap(JSONSerialization.jsonObject(with: lookup.body) as? [String: Any])
            XCTAssertEqual(receipt["idempotency_epoch"] as? String, agent.epoch)
            XCTAssertEqual(receipt["operation_id"] as? String, route)
            XCTAssertEqual(receipt["action"] as? String, route)
            XCTAssertEqual(receipt["status"] as? String, status)
            XCTAssertEqual(receipt["reason"] as? String, reason)
            XCTAssertEqual(receipt["effect"] as? String, "none")
            XCTAssertEqual(try snapshot(agent) as NSDictionary, before, "The existing stack, card and queue must be unchanged")
        }
    }

    @objc func testFollowAddressKeepsConflictsAndRestoresInvalidDraft() throws {
        try withShip(reviewCount: 0, stacksJSON: FakeSeerShip.libraryJSON(own: [], queue: [])) { app, ship in
            openSeer(app, due: 0)
            app.element("seer-follow").tap()
            let owner = app.element("seer-follow-ship")
            let stack = app.element("seer-follow-stack")
            let confirm = app.element("seer-form-confirm")
            waitFor(owner.exists && app.keyboards.firstMatch.exists, "Ship did not receive focus")
            app.typeText("~nec/night-sky")
            app.typeText("\n")
            waitFor(owner.value as? String == "~nec" && stack.value as? String == "night-sky",
                    "A complete follow address must populate both fields")
            XCTAssertTrue(confirm.isEnabled)
            replaceAndReturn(owner, from: "~nec", to: "~bud/planets", in: app)
            XCTAssertEqual(stack.value as? String, "night-sky")
            XCTAssertFalse(confirm.isEnabled)
            let conflict = labelContaining("different stack ID", app: app)
            XCTAssertTrue(conflict.waitForExistence(timeout: 5))
            app.buttons["Cancel"].tap()
            let keep = app.buttons["Keep editing"]
            assertSettled(keep, timeout: 5)
            XCTAssertEqual(app.element("seer-confirm-title").label, "Discard draft?")
            XCTAssertFalse(app.element("seer-confirm-consequence").exists)
            keep.tap()
            waitFor(owner.exists && owner.isHittable && conflict.exists && app.keyboards.firstMatch.exists,
                    "Keep editing must restore the invalid draft and keyboard")
            XCTAssertEqual(owner.value as? String, "~bud/planets")
            XCTAssertEqual(stack.value as? String, "night-sky")
            app.buttons["Cancel"].tap()
            let discard = app.element("seer-discard-draft")
            assertSettled(discard)
            XCTAssertEqual(discard.label, "Discard draft")
            discard.tap()
            waitFor(!owner.exists && !discard.exists && app.element("seer-follow").isHittable, "Discard draft must close the form")
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
        }
    }

    @objc func testLibraryRecoveredFollowWaitsForPublisherAndReadsImportedHash() throws {
        let local = FakeSeerDeck(owner: "~zod", name: "own", title: "My cards", cards: [Self.localOnly])
        try withShip(reviewCount: 0, stacksJSON: FakeSeerShip.libraryJSON(own: [local], queue: [])) { app, ship in
            connectToFakeShip(app, to: ship)
            let path = "/seer/stacks.json"
            ship.setPage(path, .serverError)
            app.buttons["Seer"].tap()
            let retry = element("seer-retry", in: app)
            XCTAssertTrue(retry.waitForExistence(timeout: 10))
            ship.setPage(path, nil)
            retry.tap()
            let follow = element("seer-follow", in: app)
            XCTAssertTrue(follow.waitForExistence(timeout: 10))
            reveal(follow, in: app)
            follow.tap()
            type("!!", into: "seer-follow-ship", app: app)
            type("spanish", into: "seer-follow-stack", app: app)
            let confirm = element("seer-form-confirm", in: app)
            confirm.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            XCTAssertTrue(ship.seer.formPosts.isEmpty, "Invalid input must not dispatch a form")
            XCTAssertTrue(labelContaining("Enter a valid ship name", app: app).exists)
            let owner = element("seer-follow-ship", in: app)
            replaceAndReturn(owner, from: "!!", to: "nec", in: app)
            XCTAssertEqual(element("seer-follow-stack", in: app).value as? String, "spanish")
            confirm.tap()
            let notice = element("seer-notice", in: app)
            waitFor(notice.exists && notice.label.contains("requested") && notice.label.contains("Shared"),
                    "A Follow receipt must direct the learner to Shared without claiming the stack has arrived")
            try assertLastPost(ship, "import", ["stack": "spanish", "ship": "~nec"])
            let shared = element("seer-followed-nec-spanish", in: app)
            XCTAssertFalse(shared.exists, "Acceptance is not a populated subscription")
            XCTAssertTrue(element("seer-stack-own", in: app).exists)
            waitFor(ship.primarySubscriptionCount == 1 && ship.seertileSubscriptionCount == 1, "Feeds were not restored after Retry")
            let hash = "0v5-q3les-klmn1-ljt4k"
            let card = FakeSeerCard(id: hash, title: "Imported note", front: "One imported question", back: "One imported answer")
            XCTAssertTrue(ship.deliverPublication(FakeSeerDeck(owner: "~nec", name: "spanish", title: "Spanish", cards: [card])))
            XCTAssertTrue(shared.waitForExistence(timeout: 10), "Delayed add-stack did not reach Shared without a manual refresh")
            XCTAssertTrue(element("seer-stack-own", in: app).exists, "The imported ID must not make the owned library unreadable")
            reveal(shared, in: app)
            shared.tap()
            let search = element("seer-search-cards", in: app)
            search.tap()
            search.typeText("q3les")
            XCTAssertTrue(element("seer-card-\(hash)", in: app).waitForExistence(timeout: 5))
            XCTAssertEqual(element("seer-cards-heading", in: app).label, "1 of 1 card")
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["import"])
            search.typeText("\n")
            let copy = element("seer-copy-stack", in: app)
            copy.tap()
            let approve = element("seer-confirm-copy-stack", in: app)
            XCTAssertTrue(approve.waitForExistence(timeout: 5))
            XCTAssertTrue(approve.label.contains("~zod/spanish"))
            approve.tap()
            let openLocal = element("seer-open-local-stack", in: app)
            XCTAssertTrue(openLocal.waitForExistence(timeout: 10))
            openLocal.tap()
            XCTAssertTrue(element("seer-card-\(hash)", in: app).waitForExistence(timeout: 5))
            XCTAssertTrue(element("seer-stack-address", in: app).label.contains("~zod/spanish"))
            XCTAssertTrue(labelContaining("Read-only card.", app: app).exists)
            element("seer-card-\(hash)", in: app).tap()
            assertExpandedFace(app.element("seer-card-answer-\(hash)"), label: "Answer", value: "One imported answer")
            XCTAssertFalse(app.element("seer-review-stack").exists, "No card in this stack can be graded")
            openStackActions(app)
            XCTAssertTrue(app.buttons["Add a card"].exists)
            try assertLastPost(ship, "copy-stack", ["owner": "~nec", "stack": "spanish"])
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["import", "copy-stack"])
        }
    }

    @objc func testLibrarySearchMatchesDistinctFieldsAndClearRestoresBothRows() throws {
        let accent = FakeSeerCard(id: "raven", title: "Café", front: "Copper spoon", back: "Violet scarf")
        let stack = FakeSeerDeck(owner: "~zod", name: "words", title: "Words", cards: [accent, Self.localOnly])
        try withShip(reviewCount: 0, stacksJSON: FakeSeerShip.libraryJSON(own: [stack], queue: [])) { app, _ in
            openSeer(app, due: 0)
            let pile = element("seer-stack-words", in: app)
            XCTAssertEqual(pile.label, "Words, 2 cards")
            pile.tap()
            let row = element("seer-card-raven", in: app)
            let other = element("seer-card-mine", in: app)
            let search = element("seer-search-cards", in: app)
            XCTAssertTrue(search.waitForExistence(timeout: 5))
            search.tap()
            let heading = element("seer-cards-heading", in: app)
            for term in ["CAFE", "copper", "VIOLET", "raven", "absent"] {
                search.typeText(term)
                let count = term == "absent" ? 0 : 1
                if count == 0 {
                    XCTAssertTrue(heading.waitForAbsence(timeout: 5))
                    XCTAssertTrue(app.staticTexts["No cards match “absent”."].exists)
                } else {
                    waitFor(heading.label == "1 of 2 cards", "Incorrect search count for \(term)")
                }
                XCTAssertEqual(row.exists, count == 1)
                XCTAssertFalse(other.exists)
                element("seer-clear-card-search", in: app).tap()
                waitFor(heading.label == "Cards", "Clear did not restore the full list")
                XCTAssertTrue(row.exists)
                XCTAssertTrue(other.exists)
            }
        }
    }

    @objc func testLibraryRaiseAndReviewStackExtendTheGlobalQueueWithoutReplacingItsHead() throws {
        try withShip(reviewCount: 1, stacksJSON: Self.queueLibrary) { app, ship in
            openSeer(app, due: 1)
            openPile("seer-stack-words", app: app)
            let row = element("seer-card-raven", in: app)
            reveal(row, in: app)
            row.press(forDuration: 1)
            app.buttons["Review next"].firstMatch.tap()
            waitFor(ship.seer.queueCount == 2, "Raise did not add exactly one card")
            try assertLastPost(ship, "raise-item", ["stack": "words", "item": "raven"])
            XCTAssertEqual(try queue(ship), ["~zod/head/first", "~zod/words/raven"])
            let review = app.element("seer-review-stack")
            waitFor(review.exists && review.isEnabled, "Review must be available")
            XCTAssertEqual(review.label, "Add 1 more to review")
            review.tap()
            assertFace(element("seer-card-front", in: app), label: "Ship-selected head")
            try assertLastPost(ship, "review-stack", ["stack": "words"])
            XCTAssertEqual(try queue(ship), ["~zod/head/first", "~zod/words/mine", "~zod/words/raven"])
            XCTAssertEqual(element("seer-tally", in: app).label, "3 to go")
        }
    }

    @objc func testLibraryExpandedCardCanQueueWithoutASwipe() throws {
        try withShip(reviewCount: 1, stacksJSON: Self.queueLibrary) { app, ship in
            openSeer(app, due: 1)
            openPile("seer-stack-words", app: app)
            let row = element("seer-card-raven", in: app)
            reveal(row, in: app)
            row.tap()
            XCTAssertTrue(app.element("seer-card-schedule-raven").waitForLabel("New", timeout: 5))
            let raise = app.buttons["seer-raise-raven"]
            let menu = app.element("seer-card-actions-raven")
            reveal(raise, in: app)
            XCTAssertTrue(raise.isEnabled && menu.isEnabled)
            XCTAssertFalse(app.element("seer-delete-raven").exists)
            let lookup = "/apps/seer/operation-result"
            ship.setPage(lookup, .held)
            defer { ship.setPage(lookup, nil) }
            raise.tap()
            waitFor(ship.isHolding(lookup), "The raise must be waiting for its receipt")
            XCTAssertEqual(element("seer-card-commands-raven", in: app).label, "Bird")
            for (button, action) in [(raise, "Review next"), (menu, "Card actions")] {
                XCTAssertTrue(button.exists, "The expanded \(action) command disappeared")
                XCTAssertFalse(button.isEnabled)
                XCTAssertEqual(button.label, action)
            }
            ship.setPage(lookup, nil)
            waitFor(raise.exists && menu.exists && raise.isEnabled && menu.isEnabled,
                    "The same expanded commands must reopen after the result")
            waitFor(ship.seer.queueCount == 2, "The visible action did not queue the card")
            try assertLastPost(ship, "raise-item", ["stack": "words", "item": "raven"])
            XCTAssertEqual(try queue(ship), ["~zod/head/first", "~zod/words/raven"])
            XCTAssertEqual(ship.seer.formPosts.count, 1)
        }
    }

    @objc func testLibraryImportedStackIDsRemainBrowsableWithoutFormActions() throws {
        let own = FakeSeerDeck(owner: "~zod", name: "2024-spanish", title: "Spanish", cards: [Self.localOnly])
        let followed = FakeSeerDeck(owner: "~nec", name: "2025-spanish", title: "Spanish", cards: [Self.localOnly])
        try withShip(reviewCount: 0, stacksJSON: FakeSeerShip.libraryJSON(own: [own], followed: [followed], queue: [])) { app, ship in
            openSeer(app, due: 0)
            openPile("seer-stack-2024-spanish", app: app)
            let menu = element("seer-stack-actions", in: app)
            XCTAssertTrue(menu.exists)
            XCTAssertFalse(menu.isEnabled)
            XCTAssertTrue(element("seer-imported-stack-read-only", in: app).label.contains("read-only"))
            let card = element("seer-card-mine", in: app)
            try assertAssistantOnlySwipe("mine", in: app)
            card.tap()
            assertExpandedFace(app.element("seer-card-answer-mine"), label: "Answer", value: "Local answer")
            XCTAssertFalse(element("seer-raise-mine", in: app).exists)
            XCTAssertFalse(element("seer-delete-mine", in: app).exists)
            backInSeer(app)
            openPile("seer-followed-nec-2025-spanish", app: app)
            let copy = element("seer-copy-stack", in: app)
            XCTAssertTrue(copy.exists)
            XCTAssertFalse(copy.isEnabled)
            XCTAssertEqual(element("seer-copy-explanation", in: app).label, "This imported stack ID cannot be copied.")
            card.tap()
            assertExpandedFace(app.element("seer-card-answer-mine"), label: "Answer", value: "Local answer")
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
        }
    }

    @objc func testLibraryCopyExplainsUnverifiedSourceAndRecoversAfterReload() throws {
        let source = Self.publication.encoded()
        var failed = source
        failed["info"] = ["Build failed"]
        let subscriptions = ["nec": ["shared": source, "failed": failed], "bud": ["wrong-owner": source]]
        let library: [String: Any] = ["pubs": [String: Any](), "subs": subscriptions, "review": [[String: String]]()]
        let json = try JSONSerialization.data(withJSONObject: library)
        try withShip(reviewCount: 0, stacksJSON: String(decoding: json, as: UTF8.self)) { app, ship in
            openSeer(app, due: 0)
            let copy = element("seer-copy-stack", in: app)
            let reason = element("seer-copy-explanation", in: app)
            for (id, message) in [("seer-followed-nec-failed", "This stack failed to build and cannot be copied."),
                                  ("seer-followed-bud-wrong-owner", "The stack owner does not match the publisher.")] {
                openPile(id, app: app)
                XCTAssertTrue(copy.exists)
                XCTAssertFalse(copy.isEnabled)
                XCTAssertEqual(reason.label, message)
                backInSeer(app)
            }
            ship.setPage("/seer/stacks.json", .serverError)
            openPile("seer-followed-nec-shared", app: app)
            waitFor(reason.exists && reason.label == "Reload the library before copying.", "Missing read failure explanation")
            XCTAssertFalse(copy.isEnabled)
            ship.setPage("/seer/stacks.json", nil)
            element("seer-reload-library", in: app).tap()
            waitFor(copy.isEnabled && reason.label == "Copy destination: ~zod/shared", "Reload did not restore Copy")
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
        }
    }

    @objc func testLibraryHeldReviewStackDoesNotNavigateOrEnableWritesOnAnotherStack() throws {
        try withShip(reviewCount: 1, stacksJSON: Self.queueLibrary) { app, ship in
            openSeer(app, due: 1)
            openPile("seer-stack-words", app: app)
            let lookup = "/apps/seer/operation-result"
            ship.setPage(lookup, .held)
            defer { ship.setPage(lookup, nil) }
            let review = app.element("seer-review-stack")
            waitFor(review.exists && review.isEnabled, "Review must be available")
            XCTAssertEqual(review.label, "Add all 2 cards to review")
            XCTAssertFalse(app.element("seer-review-scope").exists)
            review.tap()
            waitFor(ship.isHolding(lookup), "Receipt was not held after the POST")
            backInSeer(app)
            openPile("seer-stack-head", app: app)
            let actions = element("seer-stack-actions", in: app)
            XCTAssertFalse(actions.isEnabled)
            XCTAssertFalse(app.buttons["Delete stack"].exists)
            try assertAssistantOnlySwipe("first", in: app)
            ship.setPage(lookup, nil)
            waitFor(actions.exists && actions.isEnabled, "Should remain on the second stack with controls unlocked")
            XCTAssertTrue(element("seer-stack-address", in: app).label.contains("~zod/head"))
            XCTAssertFalse(element("seer-card-front", in: app).exists)
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["review-stack"])
            backInSeer(app)
            XCTAssertTrue(element("seer-stack-words", in: app).label.contains("2 due"))
        }
    }

    @objc func testLibraryUnknownMutationChecksOriginalReceiptWithoutRepeatingWrite() throws {
        try withShip(reviewCount: 1, stacksJSON: Self.queueLibrary) { app, ship in
            openSeer(app, due: 1)
            openPile("seer-stack-words", app: app)
            ship.seer.mismatchReceipt(true)
            let review = app.element("seer-review-stack")
            waitFor(review.exists && review.isEnabled, "Review must be available")
            review.tap()
            let check = element("seer-check-mutation", in: app)
            XCTAssertTrue(check.waitForExistence(timeout: 10))
            backInSeer(app)
            openPile("seer-stack-head", app: app)
            XCTAssertTrue(check.exists)
            let actions = element("seer-stack-actions", in: app)
            XCTAssertFalse(actions.isEnabled)
            let operation = try XCTUnwrap(ship.seer.formPosts.first?.fields["operation-id"])
            let baseline = ship.seer.lookupOperations.count
            ship.seer.mismatchReceipt(false)
            check.tap()
            waitFor(!check.exists && actions.isEnabled, "Confirmed receipt did not unlock the current stack")
            XCTAssertGreaterThan(ship.seer.lookupOperations.count, baseline)
            XCTAssertEqual(Set(ship.seer.lookupOperations), [operation])
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["review-stack"])
            XCTAssertTrue(element("seer-stack-address", in: app).label.contains("~zod/head"))
        }
    }

    @objc func testLibraryConfirmedCreateWithFailedReadReloadsWithoutPostingAgain() throws {
        try withShip { app, ship in
            openSeer(app, due: 3)
            element("seer-new-stack", in: app).tap()
            type("Flowers", into: "seer-new-stack-title", app: app)
            ship.setPage("/seer/stacks.json", .serverError)
            element("seer-form-confirm", in: app).tap()
            let reload = element("seer-reload-library", in: app)
            XCTAssertTrue(reload.waitForExistence(timeout: 10))
            XCTAssertTrue(element("seer-due", in: app).exists)
            XCTAssertFalse(element("seer-stack-missing", in: app).exists)
            let form = element("seer-form-confirm", in: app)
            waitFor(!form.exists, "A confirmed write must dismiss the form, not invite another POST")
            let reads = ship.stacksRequestCount
            ship.setPage("/seer/stacks.json", nil)
            reload.tap()
            waitFor(ship.stacksRequestCount > reads && !reload.exists, "Reload did not restore the snapshot")
            openPile("seer-stack-flowers", app: app)
            XCTAssertTrue(element("seer-stack-address", in: app).label.contains("~zod/flowers"))
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["new-stack"])
        }
    }

    @objc func testLibraryDeleteFactDoesNotClaimDeletionBeforeReceiptAndFailedReadDoesNotStrandStack() throws {
        try withShip { app, ship in
            openSeer(app, due: 3)
            openPile("seer-stack-practice", app: app)
            let lookup = holdStackDelete(app, ship: ship)
            defer { ship.setPage(lookup, nil) }
            let unlisted = element("seer-stack-unlisted", in: app)
            XCTAssertTrue(unlisted.waitForExistence(timeout: 10), "The delete fact must not be presented as a broken link")
            XCTAssertEqual(unlisted.label, "Stack no longer listed")
            XCTAssertFalse(element("seer-stack-missing", in: app).exists)
            XCTAssertFalse(element("seer-due", in: app).exists, "A fact alone must not pop the stack")
            ship.setPage("/seer/stacks.json", .serverError)
            ship.setPage(lookup, nil)
            XCTAssertTrue(element("seer-due", in: app).waitForExistence(timeout: 10))
            XCTAssertTrue(element("seer-reload-library", in: app).exists)
            XCTAssertFalse(element("seer-stack-missing", in: app).exists)
            try assertLastPost(ship, "delete-stack", ["stack": "practice"])
            XCTAssertEqual(ship.seer.formPosts.count, 1)
        }
    }

    @objc func testLibraryHeldDeleteCannotPopAnotherStack() throws {
        try withShip { app, ship in
            openSeer(app, due: 3)
            openPile("seer-stack-practice", app: app)
            let lookup = holdStackDelete(app, ship: ship)
            defer { ship.setPage(lookup, nil) }
            XCTAssertTrue(element("seer-stack-unlisted", in: app).waitForExistence(timeout: 10))
            backInSeer(app)
            openPile("seer-stack-secondary", app: app)
            let actions = element("seer-stack-actions", in: app)
            XCTAssertFalse(actions.isEnabled)
            ship.setPage(lookup, nil)
            waitFor(actions.exists && actions.isEnabled, "The confirmed delete popped a later stack")
            XCTAssertTrue(element("seer-stack-address", in: app).label.contains("~zod/secondary"))
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["delete-stack"])
        }
    }

    private func holdStackDelete(_ app: XCUIApplication, ship: FakeSeerShip) -> String {
        let lookup = "/apps/seer/operation-result"
        ship.setPage(lookup, .held)
        openStackActions(app)
        app.buttons["Delete stack"].firstMatch.tap()
        element("seer-confirm-delete-stack", in: app).tap()
        waitFor(ship.isHolding(lookup), "Delete receipt was not held")
        return lookup
    }

    @objc func testLibraryMissingStackCanReloadAndReturnToLibrary() throws {
        try withShip { app, ship in
            openSeer(app, due: 3)
            openPile("seer-stack-practice", app: app)
            ship.deleteStack(named: "practice")
            let missing = element("seer-stack-missing", in: app)
            XCTAssertTrue(missing.waitForExistence(timeout: 10))
            let baseline = ship.stacksRequestCount
            element("seer-reload-library", in: app).tap()
            waitFor(ship.stacksRequestCount > baseline, "Missing stack has no GET recovery")
            XCTAssertTrue(missing.exists)
            backInSeer(app)
            XCTAssertTrue(element("seer-stack-secondary", in: app).waitForExistence(timeout: 5))
            XCTAssertFalse(element("seer-stack-practice", in: app).exists)
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
        }
    }

    @objc func testLibraryDeleteConfirmationDeletesNothingOnceTheCardIsMadeAgain() throws {
        try withShip(reviewCount: 1, stacksJSON: Self.queueLibrary) { app, ship in
            openSeer(app, due: 1)
            openPile("seer-stack-words", app: app)
            let row = element("seer-card-raven", in: app)
            reveal(row, in: app)
            row.tap()
            selectDelete("raven", app: app)
            let confirm = element("seer-confirm-delete-card", in: app)
            XCTAssertTrue(confirm.waitForExistence(timeout: 5))
            waitFor(confirm.isEnabled, "The confirmation must start enabled")
            ship.replaceCard(stack: "words", with: FakeSeerCard(id: "raven", title: "Crow", front: "Grey bird", back: "Crow"))
            waitFor(!confirm.isEnabled, "Confirm must stop once the card it names is replaced")
            XCTAssertTrue(labelContaining("This card changed since you chose it.", app: app).exists)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "library-delete-replaced-card"
            shot.lifetime = .keepAlways
            add(shot)
            confirm.tap()
            app.buttons["Cancel"].tap()
            waitFor(!confirm.exists, "Cancel must close the confirmation")
            XCTAssertTrue(labelContaining("Crow", app: app).waitForExistence(timeout: 5))
            XCTAssertTrue(ship.seer.formPosts.isEmpty, "No delete may be sent for a card made again under its ID")
        }
    }

    @objc func testLibraryDeleteConfirmationDeletesNothingOnceTheCardWasGoneThoughAnEqualOneIsBack() throws {
        try withShip(reviewCount: 1, stacksJSON: Self.queueLibrary) { app, ship in
            openSeer(app, due: 1)
            openPile("seer-stack-words", app: app)
            let row = element("seer-card-raven", in: app)
            reveal(row, in: app)
            row.tap()
            selectDelete("raven", app: app)
            let confirm = element("seer-confirm-delete-card", in: app)
            XCTAssertTrue(confirm.waitForExistence(timeout: 5))
            waitFor(confirm.isEnabled, "The confirmation must start enabled")
            ship.replaceCard(stack: "words", with: Self.raven)
            waitFor(!confirm.isEnabled, "Confirm must stop once the card it names was gone, even with an equal card back")
            XCTAssertTrue(labelContaining("This card changed since you chose it.", app: app).exists)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "library-delete-card-gone-and-back"
            shot.lifetime = .keepAlways
            add(shot)
            confirm.tap()
            app.buttons["Cancel"].tap()
            waitFor(!confirm.exists, "Cancel must close the confirmation")
            XCTAssertTrue(element("seer-card-raven", in: app).waitForExistence(timeout: 5), "The card back under its ID stays listed")
            XCTAssertTrue(ship.seer.formPosts.isEmpty, "No delete may be sent for a card seen gone since it was chosen")
        }
    }

    @objc func testLibraryDeleteStackConfirmationDeletesNothingOnceTheStackIsMadeAgain() throws {
        try withShip(reviewCount: 1, stacksJSON: Self.queueLibrary) { app, ship in
            openSeer(app, due: 1)
            openPile("seer-stack-words", app: app)
            openStackActions(app)
            app.buttons["Delete stack"].firstMatch.tap()
            let confirm = element("seer-confirm-delete-stack", in: app)
            XCTAssertTrue(confirm.waitForExistence(timeout: 5))
            waitFor(confirm.isEnabled, "The confirmation must start enabled")
            XCTAssertEqual(app.element("seer-confirm-consequence").label, "Delete “Words” and its 2 cards?")
            ship.remakeStack(FakeSeerDeck(owner: "~zod", name: "words", title: "Other words", cards: [
                FakeSeerCard(id: "crow", title: "Crow", front: "Grey bird", back: "Crow"),
            ]))
            waitFor(!confirm.isEnabled, "Confirm must stop once the stack it names is made again")
            XCTAssertTrue(labelContaining("This stack was deleted and made again since you chose it.", app: app).exists)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "library-delete-stack-made-again"
            shot.lifetime = .keepAlways
            add(shot)
            confirm.tap()
            app.buttons["Cancel"].tap()
            waitFor(!confirm.exists, "Cancel must close the confirmation")
            XCTAssertTrue(element("seer-card-crow", in: app).waitForExistence(timeout: 5))
            XCTAssertTrue(ship.seer.formPosts.isEmpty, "No delete may be sent for a stack made again under its name")
        }
    }

    @objc func testLibraryCommandsOnAPageStillShowingAStackMadeAgainSendNothing() throws {
        try withShip(reviewCount: 1, stacksJSON: Self.queueLibrary) { app, ship in
            openSeer(app, due: 1)
            openPile("seer-stack-words", app: app)
            let read = "/seer/update-review.json"
            ship.setPage(read, .held)
            defer { ship.setPage(read, nil) }
            ship.remakeStack(FakeSeerDeck(owner: "~zod", name: "words", title: "Other words", cards: [
                FakeSeerCard(id: "crow", title: "Crow", front: "Grey bird", back: "Crow"),
            ]))
            waitFor(ship.isHolding(read), "The read after the other device's facts was not held")
            XCTAssertTrue(element("seer-card-raven", in: app).exists, "The page still shows the old stack")
            openStackActions(app)
            app.buttons["Delete stack"].firstMatch.tap()
            let confirm = element("seer-confirm-delete-stack", in: app)
            XCTAssertTrue(confirm.waitForExistence(timeout: 5))
            waitFor(!confirm.isEnabled, "Delete stack opened on the page still showing the old stack must stop")
            XCTAssertTrue(labelContaining("This stack was deleted and made again since you chose it.", app: app).exists)
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "library-old-page-delete-stack"
            shot.lifetime = .keepAlways
            add(shot)
            app.buttons["Cancel"].tap()
            waitFor(!confirm.exists, "Cancel must close the confirmation")
            let review = app.element("seer-review-stack")
            waitFor(review.exists && review.isEnabled, "Review must be available")
            review.tap()
            ship.setPage(read, nil)
            XCTAssertTrue(labelContaining("Not sent. This stack was deleted and made again since you chose it.", app: app).waitForExistence(timeout: 10))
            XCTAssertTrue(element("seer-card-crow", in: app).waitForExistence(timeout: 10))
            XCTAssertTrue(ship.seer.formPosts.isEmpty, "Nothing may be sent from the page still showing the old stack")
            openStackActions(app)
            app.buttons["Delete stack"].firstMatch.tap()
            XCTAssertTrue(confirm.waitForExistence(timeout: 5))
            waitFor(confirm.isEnabled, "Delete stack opened on the stack shown now must go")
            confirm.tap()
            waitFor(ship.seer.formPosts.map(\.route) == ["delete-stack"], "The stack shown now was not deleted")
            waitFor(ship.seer.ownStack("words") == nil && !self.element("seer-card-crow", in: app).exists, "The deleted stack is still shown")
        }
    }

    @objc func testLibraryCommandsStayOffAPublishersDueCardInACopiedStack() throws {
        try withShip(reviewCount: 1, stacksJSON: FakeSeerShip.sameNamedStacks) { app, ship in
            openSeer(app, due: 1)
            openPile("seer-stack-shared", app: app)
            let note = element("seer-card-unavailable-remote", in: app)
            XCTAssertTrue(note.waitForExistence(timeout: 5))
            XCTAssertEqual(note.label, "~nec/shared/remote is due under this card’s ID. Queueing or deleting this card would take it out of your review queue.")
            XCTAssertEqual(element("seer-review-stack-unavailable", in: app).label,
                           "~nec/shared/remote is due in this stack. Adding this stack would remove it from your review queue.")
            let remote = element("seer-card-remote", in: app)
            reveal(remote, in: app)
            assertSettled(remote)
            XCTAssertEqual(remote.value as? String, "Collapsed")
            remote.press(forDuration: 1)
            XCTAssertTrue(remote.waitForValue("Expanded", timeout: 5), "The protected row should expand on release")
            assertSettled(remote)
            XCTAssertFalse(app.buttons["Delete card"].exists)
            XCTAssertFalse(app.buttons["Review next"].exists)
            remote.tap()
            XCTAssertTrue(remote.waitForValue("Collapsed", timeout: 5))
            assertSettled(remote)
            remote.tap()
            XCTAssertTrue(remote.waitForValue("Expanded", timeout: 5))
            assertExpandedFace(app.element("seer-card-prompt-remote"), label: "Question", value: "Forked prompt")
            XCTAssertFalse(element("seer-raise-remote", in: app).exists)
            XCTAssertFalse(element("seer-delete-remote", in: app).exists)
            let assistant = app.element("seer-card-assistant-remote")
            assertSettled(assistant)
            XCTAssertTrue(assistant.isEnabled, "The card can still be opened in Assistant")
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "library-publisher-slot-card"
            shot.lifetime = .keepAlways
            add(shot)
            let local = element("seer-card-local", in: app)
            reveal(local, in: app)
            local.tap()
            let raiseLocal = element("seer-raise-local", in: app)
            XCTAssertTrue(raiseLocal.waitForExistence(timeout: 5))
            XCTAssertTrue(app.element("seer-card-actions-local").exists)
            XCTAssertFalse(app.element("seer-card-actions-remote").exists)
            XCTAssertFalse(app.element("seer-review-stack").exists)
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
        }
    }

    @objc func testReviewExplainsGradesHeldByAnUnconfirmedLibraryChangeUntilItsResult() throws {
        try withShip { app, ship in
            openSeer(app, due: 3)
            openPile("seer-stack-secondary", app: app)
            let row = element("seer-card-third", in: app)
            reveal(row, in: app)
            row.tap()
            let raise = element("seer-raise-third", in: app)
            reveal(raise, in: app)
            ship.seer.mismatchReceipt(true)
            raise.tap()
            XCTAssertTrue(element("seer-check-mutation", in: app).waitForExistence(timeout: 10))
            backInSeer(app)
            element("seer-start-review", in: app).tap()
            assertFace(element("seer-card-front", in: app), label: "First front")
            app.buttons["Show answer"].tap()
            assertFace(element("seer-card-back", in: app), label: "First back")
            let hold = element("seer-grade-library-hold", in: app)
            XCTAssertTrue(hold.waitForExistence(timeout: 10))
            XCTAssertEqual(hold.label, "Grading waits for your last library change. Seer can’t tell whether it ran, and if it did, another card may come first. Check its result to go on.")
            let good = element("seer-grade-good", in: app)
            XCTAssertFalse(good.isEnabled)
            app.typeKey("3", modifierFlags: [])
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["raise-item"])
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "review-library-hold"
            shot.lifetime = .keepAlways
            add(shot)
            ship.seer.mismatchReceipt(false)
            element("seer-grade-check-library", in: app).tap()
            waitFor(!hold.exists, "The change's result must release the grades")
            waitFor(good.isEnabled, "Good is not ready after the result")
            good.tap()
            assertFace(element("seer-card-front", in: app), label: "Second front")
            XCTAssertEqual(ship.seer.revlog.map(\.key), ["~zod|practice|first"])
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["raise-item", "answer"])
            let original = try XCTUnwrap(ship.seer.formPosts.first?.fields["operation-id"])
            XCTAssertEqual(Set(ship.seer.lookupOperations).subtracting([try XCTUnwrap(ship.seer.formPosts.last?.fields["operation-id"])]), [original])
        }
    }

    private static let localOnly = FakeSeerCard(id: "mine", title: "Local card", front: "Local prompt", back: "Local answer")
    private static let publication = FakeSeerDeck(owner: "~nec", name: "shared", title: "Published", cards: [
        FakeSeerCard(id: "remote", title: "Published card", front: "Published question", back: "Published answer",
                     box: 4, interval: "~d9", ease: ".2.1", lastReview: 1_763_000_000_000)
    ])
    private static let raven = FakeSeerCard(id: "raven", title: "Bird", front: "Black bird", back: "Raven")
    private static let queueLibrary = FakeSeerShip.libraryJSON(own: [
        FakeSeerDeck(owner: "~zod", name: "head", title: "Head", cards: [
            FakeSeerCard(id: "first", title: "First", front: "Ship-selected head", back: "First answer")
        ]),
        FakeSeerDeck(owner: "~zod", name: "words", title: "Words", cards: [localOnly, raven])
    ], queue: [("~zod", "head", "first")])

    private func assertLastPost(_ ship: FakeSeerShip, _ route: String, _ fields: [String: String],
                                file: StaticString = #filePath, line: UInt = #line) throws {
        let post = try XCTUnwrap(ship.seer.formPosts.last, file: file, line: line)
        XCTAssertEqual(post.route, route, file: file, line: line)
        var application = post.fields
        let operation = try XCTUnwrap(application.removeValue(forKey: "operation-id"), file: file, line: line)
        XCTAssertFalse(operation.isEmpty, file: file, line: line)
        XCTAssertEqual(application.removeValue(forKey: "idempotency-epoch"), ship.seer.epoch, file: file, line: line)
        XCTAssertEqual(application, fields, file: file, line: line)
    }

    private func snapshot(_ agent: FakeSeerAgent) throws -> [String: Any] {
        let reply = try XCTUnwrap(agent.handle(method: "GET", target: "/seer/stacks.json", body: Data()))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: reply.body) as? [String: Any])
    }

    private func queue(_ ship: FakeSeerShip) throws -> [String] {
        let entries = try XCTUnwrap(snapshot(ship.seer)["review"] as? [[String: String]])
        return try entries.map { row in
            try ["who", "stack", "item"].map { try XCTUnwrap(row[$0]) }.joined(separator: "/")
        }
    }

    private func assertExpandedFace(_ face: XCUIElement, label: String, value: String,
                                    file: StaticString = #filePath, line: UInt = #line) {
        assertFace(face, label: label, file: file, line: line)
        XCTAssertTrue(face.waitForValue(value, timeout: 5), file: file, line: line)
    }

    private func replaceAndReturn(_ field: XCUIElement, from original: String, to replacement: String, in app: XCUIApplication,
                                  file: StaticString = #filePath, line: UInt = #line) {
        assertSettled(field, file: file, line: line)
        XCTAssertEqual(field.value as? String, original, file: file, line: line)
        field.tap()
        waitFor(app.keyboards.firstMatch.exists, "Editing \(field.identifier) needs the keyboard", file: file, line: line)
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: original.count))
        waitFor((field.value as? String ?? "").isEmpty, "Could not clear \(field.identifier)", file: file, line: line)
        field.typeText(replacement)
        XCTAssertTrue(field.waitForValue(replacement, timeout: 5), file: file, line: line)
        field.typeText("\n")
    }

    private func type(_ text: String, into id: String, app: XCUIApplication) {
        let field = element(id, in: app)
        XCTAssertTrue(field.waitForExistence(timeout: 5), id)
        field.tap()
        field.typeText(text)
    }

    private func openPile(_ id: String, app: XCUIApplication) {
        let pile = element(id, in: app)
        reveal(pile, in: app)
        pile.tap()
        XCTAssertTrue(element("seer-stack-header", in: app).waitForExistence(timeout: 10))
    }

    private func assertAssistantOnlySwipe(_ id: String, in app: XCUIApplication) throws {
        let row = app.element("seer-card-\(id)")
        let assistant = app.element("seer-swipe-assistant-\(id)")
        reveal(row, in: app)
        let frame = try XCTUnwrap(row.settledFrame())
        XCTAssertFalse(assistant.exists)
        row.swipeLeft()
        assertSettled(assistant)
        XCTAssertEqual(assistant.label, "Card assistant")
        XCTAssertFalse(app.element("seer-swipe-raise-\(id)").exists)
        XCTAssertFalse(app.buttons["Review next"].exists)
        XCTAssertFalse(app.buttons["Delete"].exists)
        XCTAssertFalse(app.buttons["Delete card"].exists)

        let origin = app.coordinate(withNormalizedOffset: .zero)
        let start = origin.withOffset(CGVector(dx: frame.minX + frame.width * 0.1, dy: frame.midY))
        let end = origin.withOffset(CGVector(dx: frame.maxX - frame.width * 0.1, dy: frame.midY))
        start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: 0)
        let restored = try XCTUnwrap(row.settledFrame())
        XCTAssertEqual(restored.minX, frame.minX, accuracy: 1)
        XCTAssertFalse(assistant.exists)
        XCTAssertFalse(app.buttons["Review next"].exists)
    }

    private func selectDelete(_ id: String, app: XCUIApplication) {
        let menu = app.element("seer-card-actions-\(id)")
        reveal(menu, in: app)
        XCTAssertFalse(app.element("seer-delete-\(id)").exists)
        menu.tap()
        let delete = app.buttons["Delete card"].firstMatch
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
    }

    private func openStackActions(_ app: XCUIApplication) {
        let actions = element("seer-stack-actions", in: app)
        waitFor(actions.exists && actions.isEnabled, "Stack actions are not available")
        for _ in 0..<6 where !actions.isHittable { app.swipeDown() }
        actions.tap()
    }

    private func reveal(_ item: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<6 where !item.isHittable { app.swipeUp() }
        XCTAssertTrue(item.isHittable, item.description)
    }

    private func labelContaining(_ text: String, app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch
    }
}
