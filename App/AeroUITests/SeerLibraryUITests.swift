import XCTest

extension SeerUITests {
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
            id.tap()
            id.typeKey("a", modifierFlags: .command)
            id.typeText(" verbs \n")
            waitFor(!app.keyboards.firstMatch.exists && id.value as? String == "verbs", "Return must finish the stack ID")
            confirm.tap()
            let header = element("seer-stack-header", in: app)
            XCTAssertTrue(header.waitForExistence(timeout: 10))
            XCTAssertTrue(header.label.contains("~zod/verbs"), header.label)
            openStackActions(app)
            XCTAssertFalse(app.buttons["Start review"].exists)
            try assertLastPost(ship, "new-stack", ["name": "verbs", "title": "Practice"])
            app.buttons["Add a card"].firstMatch.tap()
            type("Ser", into: "seer-card-title", app: app)
            let cardID = element("seer-card-id", in: app)
            cardID.tap()
            cardID.typeKey("a", modifierFlags: .command)
            cardID.typeText(" ser \n")
            waitFor(!app.keyboards.firstMatch.exists && cardID.value as? String == "ser", "Return must finish the card ID")
            type("To be, for lasting traits", into: "seer-card-front-field", app: app)
            type("ser", into: "seer-card-back-field", app: app)
            let sheetTitle = app.navigationBars["Add a card"]
            let handle = sheetTitle.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.05))
            handle.press(forDuration: 0.15, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85)))
            XCTAssertEqual(element("seer-card-back-field", in: app).value as? String, "ser")
            app.buttons["Cancel"].tap()
            let keep = app.buttons["Keep editing"].firstMatch
            XCTAssertTrue(keep.waitForExistence(timeout: 5))
            keep.tap()
            XCTAssertEqual(element("seer-card-front-field", in: app).value as? String, "To be, for lasting traits")
            XCTAssertFalse(ship.seer.formPosts.contains { $0.route == "new-item" })
            confirm.tap()
            let row = element("seer-card-ser", in: app)
            XCTAssertTrue(row.waitForExistence(timeout: 10))
            try assertLastPost(ship, "new-item", ["stack": "verbs", "name": "ser", "title": "Ser", "front": "To be, for lasting traits", "back": "ser"])
            backInSeer(app)
            let pile = element("seer-stack-verbs", in: app)
            waitFor(pile.label.contains("1 due"), "New card did not enter the queue")
            XCTAssertTrue(pile.label.contains("~zod/verbs"))
            XCTAssertTrue(element("seer-stack-practice", in: app).label.contains("~zod/practice"))
            pile.tap()
            let removeCard = element("seer-confirm-delete-card", in: app)
            reveal(row, in: app)
            // The stack page is one scrolling column, not a list: a long press offers the card's commands.
            row.press(forDuration: 1)
            app.buttons["Delete card"].firstMatch.tap()
            XCTAssertTrue(removeCard.waitForExistence(timeout: 5))
            XCTAssertTrue(labelContaining("~zod/verbs/ser", app: app).exists)
            app.buttons["Cancel"].tap()
            XCTAssertTrue(row.waitForExistence(timeout: 5), "Cancel must restore the same card row")
            XCTAssertEqual(ship.seer.formPosts.map(\.route), ["new-stack", "new-stack", "new-item"])
            row.tap()
            let delete = element("seer-delete-ser", in: app)
            reveal(delete, in: app)
            delete.tap()
            XCTAssertTrue(removeCard.waitForExistence(timeout: 5))
            removeCard.tap()
            XCTAssertTrue(element("seer-stack-empty", in: app).waitForExistence(timeout: 10))
            XCTAssertFalse(row.exists)
            try assertLastPost(ship, "delete-item", ["stack": "verbs", "item": "ser"])
            backInSeer(app)
            let due = element("seer-due", in: app)
            waitFor(due.label == "0 due", "Delete-item sends no tile; use the refreshed queue")
            XCTAssertTrue(pile.label.contains("0 cards"))
            XCTAssertTrue(pile.label.contains("0 due"))
            element("seer-start-review", in: app).tap()
            XCTAssertTrue(element("seer-review-empty", in: app).waitForExistence(timeout: 10))
            element("seer-open-library", in: app).tap()
            pile.tap()
            openStackActions(app)
            let removeStack = app.buttons["Delete stack"].firstMatch
            removeStack.tap()
            XCTAssertTrue(element("seer-confirm-consequence", in: app).label.contains("~zod/verbs"))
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
            remote.swipeLeft()
            XCTAssertFalse(app.buttons["Delete"].exists)
            remote.swipeRight()
            XCTAssertFalse(app.buttons["Review next"].exists)
            remote.press(forDuration: 1)
            XCTAssertFalse(app.buttons["Delete card"].exists)
            XCTAssertFalse(app.buttons["Review next"].exists)
            element("seer-open-local-stack", in: app).tap()
            XCTAssertTrue(element("seer-card-mine", in: app).waitForExistence(timeout: 5))
            XCTAssertFalse(remote.exists)
            XCTAssertTrue(element("seer-stack-header", in: app).label.contains("~zod/shared"))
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
            for fact in ["~nec/shared", "~zod/shared", "created", "before", "replace", "cards"] {
                XCTAssertTrue(warning.label.localizedCaseInsensitiveContains(fact), warning.label)
            }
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
            XCTAssertTrue(element("seer-stack-header", in: app).label.contains("~zod/shared"))
            row.tap()
            for text in ["Published question", "Published answer", "Box 4"] {
                XCTAssertTrue(labelContaining(text, app: app).waitForExistence(timeout: 5), text)
            }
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

    // Checks the fake only. desk/app/seer.hoon:852–864,2826–2839,2888–2892 is the source for this behavior.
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
            owner.tap()
            owner.typeKey("a", modifierFlags: .command)
            owner.typeText("nec")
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
            XCTAssertEqual(element("seer-cards-heading", in: app).label, "1 of 1 cards")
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
            XCTAssertTrue(element("seer-stack-header", in: app).label.contains("~zod/spanish"))
            XCTAssertTrue(labelContaining("This imported ID cannot be used", app: app).exists)
            element("seer-card-\(hash)", in: app).tap()
            XCTAssertTrue(labelContaining("One imported answer", app: app).waitForExistence(timeout: 5))
            openStackActions(app)
            XCTAssertTrue(app.buttons["Add a card"].exists)
            XCTAssertFalse(app.buttons["Start review"].exists, "No card in this stack can be graded")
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
            XCTAssertTrue(pile.label.contains("2 cards"))
            XCTAssertTrue(pile.label.contains("0 due"))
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
                waitFor(heading.label == "\(count) of 2 cards", "Incorrect search count for \(term)")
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
            openStackActions(app)
            app.buttons["Start review"].firstMatch.tap()
            assertFace(element("seer-card-front", in: app), label: "Ship-selected head")
            try assertLastPost(ship, "review-stack", ["stack": "words"])
            // The desk keeps no queue position: `review` lists our stacks, then each stack's review items, in map order
            // (`sm2-reviews`), so `head` stays first and the stack's `mine` comes before the raised `raven`.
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
            let raise = app.buttons["seer-raise-raven"]
            let delete = app.buttons["seer-delete-raven"]
            reveal(raise, in: app)
            XCTAssertTrue(raise.isEnabled && delete.isEnabled)
            let lookup = "/apps/seer/operation-result"
            ship.setPage(lookup, .held)
            defer { ship.setPage(lookup, nil) }
            raise.tap()
            waitFor(ship.isHolding(lookup), "The raise must be waiting for its receipt")
            // Each command speaks what it shows; their group names the card they act on.
            XCTAssertEqual(element("seer-card-commands-raven", in: app).label, "Bird")
            for (button, action) in [(raise, "Review next"), (delete, "Delete")] {
                XCTAssertTrue(button.exists, "The expanded \(action) command disappeared")
                XCTAssertFalse(button.isEnabled)
                XCTAssertEqual(button.label, action)
            }
            ship.setPage(lookup, nil)
            waitFor(raise.exists && delete.exists && raise.isEnabled && delete.isEnabled,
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
            card.swipeLeft()
            XCTAssertFalse(app.buttons["Delete"].exists)
            card.swipeRight()
            XCTAssertFalse(app.buttons["Review next"].exists)
            card.tap()
            XCTAssertTrue(labelContaining("Local answer", app: app).waitForExistence(timeout: 5))
            XCTAssertFalse(element("seer-raise-mine", in: app).exists)
            XCTAssertFalse(element("seer-delete-mine", in: app).exists)
            backInSeer(app)
            openPile("seer-followed-nec-2025-spanish", app: app)
            let copy = element("seer-copy-stack", in: app)
            XCTAssertTrue(copy.exists)
            XCTAssertFalse(copy.isEnabled)
            XCTAssertEqual(element("seer-copy-explanation", in: app).label, "This imported stack ID cannot be copied.")
            card.tap()
            XCTAssertTrue(labelContaining("Local answer", app: app).waitForExistence(timeout: 5))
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
            openStackActions(app)
            app.buttons["Start review"].firstMatch.tap()
            waitFor(ship.isHolding(lookup), "Receipt was not held after the POST")
            backInSeer(app)
            openPile("seer-stack-head", app: app)
            let actions = element("seer-stack-actions", in: app)
            XCTAssertFalse(actions.isEnabled)
            XCTAssertFalse(app.buttons["Delete stack"].exists)
            let row = element("seer-card-first", in: app)
            row.swipeLeft()
            XCTAssertFalse(app.buttons["Delete"].exists)
            row.swipeRight()
            XCTAssertFalse(app.buttons["Review next"].exists)
            ship.setPage(lookup, nil)
            waitFor(actions.exists && actions.isEnabled, "Should remain on the second stack with controls unlocked")
            XCTAssertTrue(element("seer-stack-header", in: app).label.contains("~zod/head"))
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
            openStackActions(app)
            app.buttons["Start review"].firstMatch.tap()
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
            XCTAssertTrue(element("seer-stack-header", in: app).label.contains("~zod/head"))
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
            XCTAssertTrue(element("seer-stack-header", in: app).label.contains("~zod/flowers"))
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
            XCTAssertTrue(element("seer-stack-header", in: app).label.contains("~zod/secondary"))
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

    /// The delete a learner confirms is for the card they chose. When another device deletes it and makes a new card
    /// under its ID while the confirmation is open, Confirm stops and says why, and nothing is sent.
    @objc func testLibraryDeleteConfirmationDeletesNothingOnceTheCardIsMadeAgain() throws {
        try withShip(reviewCount: 1, stacksJSON: Self.queueLibrary) { app, ship in
            openSeer(app, due: 1)
            openPile("seer-stack-words", app: app)
            let row = element("seer-card-raven", in: app)
            reveal(row, in: app)
            row.tap()
            let delete = element("seer-delete-raven", in: app)
            reveal(delete, in: app)
            delete.tap()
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

    /// A card seen gone is gone for the confirmation that named it, even once another device brings an equal card back
    /// under its ID, as copying the same publication again does: Confirm stops, says why, and nothing is sent.
    @objc func testLibraryDeleteConfirmationDeletesNothingOnceTheCardWasGoneThoughAnEqualOneIsBack() throws {
        try withShip(reviewCount: 1, stacksJSON: Self.queueLibrary) { app, ship in
            openSeer(app, due: 1)
            openPile("seer-stack-words", app: app)
            let row = element("seer-card-raven", in: app)
            reveal(row, in: app)
            row.tap()
            let delete = element("seer-delete-raven", in: app)
            reveal(delete, in: app)
            delete.tap()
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

    /// Delete stack is for the stack it was opened on. When another device deletes that stack and makes another under its
    /// name while the confirmation is open, Confirm stops, says why, and nothing is sent: the new stack keeps its card.
    @objc func testLibraryDeleteStackConfirmationDeletesNothingOnceTheStackIsMadeAgain() throws {
        try withShip(reviewCount: 1, stacksJSON: Self.queueLibrary) { app, ship in
            openSeer(app, due: 1)
            openPile("seer-stack-words", app: app)
            openStackActions(app)
            app.buttons["Delete stack"].firstMatch.tap()
            let confirm = element("seer-confirm-delete-stack", in: app)
            XCTAssertTrue(confirm.waitForExistence(timeout: 5))
            waitFor(confirm.isEnabled, "The confirmation must start enabled")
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

    /// The stack page's commands stand for the stack it shows. Another device deletes the stack and makes another under
    /// its name, and the read that would show the new one is held: the page still shows the old stack, so Delete stack
    /// opened there stops and says why, and Start review taken there sends nothing. Once the page shows the new stack,
    /// Delete stack deletes it.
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
            openStackActions(app)
            app.buttons["Start review"].firstMatch.tap()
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

    /// Our copy of ~nec's stack keeps ~nec's due card in the review slot under our card's ID. Queueing or deleting our
    /// card, or Start review, would take ~nec's card out of the queue: none is offered there, and the page says why.
    @objc func testLibraryCommandsStayOffAPublishersDueCardInACopiedStack() throws {
        try withShip(reviewCount: 1, stacksJSON: FakeSeerShip.sameNamedStacks) { app, ship in
            openSeer(app, due: 1)
            openPile("seer-stack-shared", app: app)
            let note = element("seer-card-unavailable-remote", in: app)
            XCTAssertTrue(note.waitForExistence(timeout: 5))
            XCTAssertEqual(note.label, "~nec/shared/remote is due under this card’s ID. Queueing or deleting this card would take it out of your review queue.")
            XCTAssertEqual(element("seer-review-stack-unavailable", in: app).label,
                           "~nec/shared/remote is due in this stack. Start review would take it out of your review queue.")
            let remote = element("seer-card-remote", in: app)
            reveal(remote, in: app)
            remote.press(forDuration: 1)
            XCTAssertFalse(app.buttons["Delete card"].exists)
            XCTAssertFalse(app.buttons["Review next"].exists)
            XCTAssertTrue(remote.isHittable, "A long press on this protected row must leave its disclosure available")
            remote.tap()
            XCTAssertTrue(labelContaining("Forked prompt", app: app).waitForExistence(timeout: 5))
            XCTAssertFalse(element("seer-raise-remote", in: app).exists)
            XCTAssertFalse(element("seer-delete-remote", in: app).exists)
            XCTAssertTrue(element("seer-card-assistant-remote", in: app).exists, "The card can still be opened in Assistant")
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "library-publisher-slot-card"
            shot.lifetime = .keepAlways
            add(shot)
            // Our own card in the same stack keeps both commands.
            let local = element("seer-card-local", in: app)
            reveal(local, in: app)
            local.tap()
            let raiseLocal = element("seer-raise-local", in: app)
            XCTAssertTrue(raiseLocal.waitForExistence(timeout: 5))
            XCTAssertTrue(element("seer-delete-local", in: app).exists)
            openStackActions(app)
            let start = app.buttons["Start review"].firstMatch
            XCTAssertTrue(start.waitForExistence(timeout: 5))
            XCTAssertFalse(start.isEnabled)
            XCTAssertTrue(ship.seer.formPosts.isEmpty)
        }
    }

    /// An older ship grades the card a plain answer names whatever the head is when it arrives, and a library change whose
    /// outcome is unknown can still arrive and move the head. The review keeps the grades off, says why, and offers to
    /// check the change's result; once that result is in, the card grades.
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
