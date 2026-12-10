@Test(.timeLimit(.minutes(1)), arguments: [false, true]) @MainActor
func seerCoalescedFactsCannotRestoreAnInvalidatedProof(_ rename: Bool) async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let renders = await desk.ship.stamps
    let original = try SeerCursor(await desk.ship.stacks).field("pubs").field("practice").value
    let away: JSONValue
    let back: JSONValue
    if rename {
        let renamed = try seerReplacing(original, ["info", "title"], with: .string("Renamed"))
        away = .object(["update-stack": .object(["~zod": .object(["practice": renamed])])])
        back = .object(["update-stack": .object(["~zod": .object(["practice": original])])])
    } else {
        away = .object(["update-review": SeerTestShip.encode([])])
        back = .object(["update-review": SeerTestShip.encode([desk.first])])
    }
    await desk.ship.holdNext(.epoch)
    let write = try #require(desk.grade(.good))
    await desk.ship.waitUntilHeld(.epoch)
    await desk.ship.holdNext(.queue)
    await desk.ship.emitPrimary(away)
    await desk.ship.waitUntilHeld(.queue)
    await desk.ship.emitPrimary(back)
    // The store consumes the second fact while the first fact's ordered read is held.
    try await Task.sleep(for: .milliseconds(100))
    await desk.ship.release(.queue)
    #expect(await desk.store.awaitCurrentSnapshot())
    #expect(desk.store.library.value?.queue == [desk.first])
    #expect(desk.store.library.value?.own[try StackName("practice")]?.title == "Practice")
    await desk.ship.release(.epoch)
    await write.value
    #expect(await desk.ship.posts.isEmpty)
    #expect(await desk.ship.revlog.isEmpty)
    #expect(desk.review.done == 0)
    try await desk.waitForFace(desk.first)
    #expect(await desk.ship.stamps > renders, "the card needs a new render")
    #expect(desk.grade(.good) == nil, "and a new reveal")
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerRevealedCardThatLeftAndReturnedToReviewNeedsANewRender() async throws {
    let desk = try await ReviewDesk()
    defer { desk.running.cancel() }
    try await desk.openAndReveal()
    let renders = await desk.ship.stamps
    await desk.ship.holdNext(.queue)
    await desk.ship.emitPrimary(.object(["update-review": SeerTestShip.encode([])]))
    await desk.ship.waitUntilHeld(.queue)
    await desk.ship.emitPrimary(.object(["update-review": SeerTestShip.encode([desk.first])]))
    try await Task.sleep(for: .milliseconds(100))
    await desk.ship.release(.queue)
    try await desk.waitForFace(desk.first)
    #expect(await desk.ship.stamps == renders + 1)
    #expect(desk.grade(.good) == nil)
    desk.flip()
    desk.clock.settle()
    try await seerUntil { desk.review.canGrade }
    let write = try #require(desk.grade(.good))
    await write.value
    #expect(await desk.ship.revlog.map(\.grade) == [.good])
}

/// After the primary watch ends, a change to the shown card can go unseen. Grading stops until a
