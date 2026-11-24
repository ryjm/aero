import Foundation
import Testing
@testable import Aero
@testable import AeroKit

private func queue() throws -> [CardKey] {
    [try seerCard("~zod", "practice", "first"), try seerCard("~zod", "practice", "second"), try seerCard("~nec", "remote", "third")]
}

@Test(.timeLimit(.minutes(1)))
func seerSessionGradesOnlyAStampedRevealedHead() throws {
    let cards = try queue()
    var session = SeerReviewSession()
    #expect(session.isLoading)
    session.load(cards)
    #expect(session.head == cards[0])
    #expect(session.needsStamp)
    session.reveal()
    let early = session.grade(.good, operation: .fresh())
    #expect(early == nil, "the ship has not rendered this head")
    session.stamp(cards[0])
    #expect(!session.needsStamp)
    session.toggle()
    session.toggle()
    #expect(session.revealed)
    let graded = session.grade(.good, operation: SeerOperationID(rawValue: "a"))
    let attempt = try #require(graded)
    #expect(attempt.card == cards[0])
    #expect(attempt.grade == .good)
    #expect(session.head == cards[1], "the predicted next card shows at once")
    #expect(!session.revealed)
    #expect(!session.needsStamp, "the answer's page renders the next head itself")
    session.reveal()
    #expect(!session.canGrade, "the predicted head waits for the ship")
}

@Test(.timeLimit(.minutes(1)))
func seerSessionFollowsTheShipsNextHead() throws {
    let cards = try queue()
    var session = SeerReviewSession()
    session.load(cards)
    session.stamp(cards[0])
    session.reveal()
    let graded = session.grade(.again, operation: .fresh())
    let attempt = try #require(graded)
    session.answered(attempt, queue: [cards[2], cards[1]])
    #expect(session.head == cards[2])
    #expect(session.stamped == cards[2])
    #expect(session.done == 1)
    #expect(session.tally == "1 down · 2 to go")
    #expect(session.progress == 1.0 / 3.0)
    session.reveal()
    #expect(session.canGrade)
}

@Test(.timeLimit(.minutes(1)))
func seerSessionKeepsTheFlipWhenThePredictionHolds() throws {
    let cards = try queue()
    var session = SeerReviewSession()
    session.load(cards)
    session.stamp(cards[0])
    session.reveal()
    let graded = session.grade(.easy, operation: .fresh())
    let attempt = try #require(graded)
    session.reveal()
    session.answered(attempt, queue: Array(cards.dropFirst()))
    #expect(session.head == cards[1])
    #expect(session.revealed)
    #expect(session.canGrade)
}

@Test(.timeLimit(.minutes(1)))
func seerSessionWithoutAFreshQueueStampsThePredictedHead() throws {
    let cards = try queue()
    var session = SeerReviewSession()
    session.load(cards)
    session.stamp(cards[0])
    session.reveal()
    let graded = session.grade(.good, operation: .fresh())
    let attempt = try #require(graded)
    session.answered(attempt, queue: nil)
    #expect(session.head == cards[1])
    #expect(session.needsStamp)
}

@Test(.timeLimit(.minutes(1)))
func seerSessionRefusalPutsTheCardBackWithTheMessage() throws {
    let cards = try queue()
    var session = SeerReviewSession()
    session.load(cards)
    session.stamp(cards[0])
    session.reveal()
    let graded = session.grade(.hard, operation: .fresh())
    let attempt = try #require(graded)
    session.refused(attempt, message: "No")
    #expect(session.head == cards[0])
    #expect(session.revealed)
    #expect(session.canGrade)
    #expect(session.remaining == 3)
    #expect(session.done == 0)
    #expect(session.problem == .refused(attempt, "No"))
    session.dismissProblem()
    #expect(session.problem == nil)
}

@Test(.timeLimit(.minutes(1)))
func seerSessionUnconfirmedGradeIsResentWithTheSameOperation() throws {
    let cards = try queue()
    var session = SeerReviewSession()
    session.load(cards)
    session.stamp(cards[0])
    session.reveal()
    let graded = session.grade(.good, operation: SeerOperationID(rawValue: "keep"))
    let attempt = try #require(graded)
    session.unconfirmed(attempt)
    #expect(session.head == cards[0])
    #expect(!session.canGrade, "another grade could run twice")
    let second = session.grade(.easy, operation: .fresh())
    #expect(second == nil)
    let retried = session.retry()
    let resent = try #require(retried)
    #expect(resent == attempt)
    #expect(session.head == cards[1])
    session.answered(resent, queue: Array(cards.dropFirst()))
    #expect(session.done == 1)
    #expect(session.problem == nil)
}

@Test(.timeLimit(.minutes(1)))
func seerSessionEmptiesIntoCompletion() throws {
    let card = try seerCard("~zod", "practice", "first")
    var session = SeerReviewSession()
    session.load([])
    #expect(session.isEmpty)
    #expect(session.head == nil)
    #expect(!session.needsStamp)
    session.load([card])
    session.stamp(card)
    session.reveal()
    let graded = session.grade(.good, operation: .fresh())
    let attempt = try #require(graded)
    session.answered(attempt, queue: [])
    #expect(session.isEmpty)
    #expect(session.completion == "1 card reviewed. Missed cards return here in moments.")
    #expect(session.progress == 1)
}

@Test(.timeLimit(.minutes(1)))
func seerSessionReorderedQueueNeedsANewStamp() throws {
    let cards = try queue()
    var session = SeerReviewSession()
    session.load(cards)
    session.stamp(cards[0])
    session.reveal()
    session.load([cards[1], cards[0]])
    #expect(session.head == cards[1])
    #expect(!session.revealed)
    #expect(session.needsStamp)
    session.stamp(cards[0])
    #expect(session.needsStamp, "a stamp for another card does not count")
}
