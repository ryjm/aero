import Foundation
import AeroKit

/// One review session, as the web's review page runs it: the ship's queue decides which card is shown, only its head can be graded, and the ship must have rendered that head first so the answer logs when it was shown.
struct SeerReviewSession: Equatable, Sendable {
    struct Attempt: Equatable, Sendable {
        let card: CardKey
        let grade: SeerGrade
        let operation: SeerOperationID
    }

    enum Problem: Equatable, Sendable {
        /// The ship answered with a receipt that is not `ok`.
        case refused(Attempt, String)
        /// The ship could not be reached; the attempt may have run. Resending it is safe.
        case unconfirmed(Attempt)
    }

    private(set) var queue: [CardKey]?
    private(set) var head: CardKey?
    private(set) var stamped: CardKey?
    private(set) var revealed = false
    private(set) var sending: Attempt?
    private(set) var problem: Problem?
    private(set) var done = 0

    var isLoading: Bool { queue == nil }
    var remaining: Int { queue?.count ?? 0 }
    var isEmpty: Bool { queue?.isEmpty == true }

    /// The head may be graded once the ship has rendered it, the answer is showing, and no other grade is in flight or unresolved.
    var canGrade: Bool {
        guard let head, head == stamped, revealed, sending == nil else { return false }
        if case .unconfirmed? = problem { return false }
        return true
    }

    /// The shown card has not been rendered by the ship. A grade in flight renders the next head itself.
    var needsStamp: Bool { head != nil && head != stamped && sending == nil }

    /// The ship's queue, read at the start of the session or after it changed under us.
    mutating func load(_ queue: [CardKey]) {
        guard sending == nil else { return }
        self.queue = queue
        if head != queue.first {
            head = queue.first
            revealed = false
        }
    }

    /// The ship rendered the review page while this card was its head.
    mutating func stamp(_ card: CardKey) {
        guard card == head else { return }
        stamped = card
    }

    mutating func toggle() {
        guard head != nil else { return }
        revealed.toggle()
    }

    mutating func reveal() {
        guard head != nil else { return }
        revealed = true
    }

    /// Starts a grade of the head. The card leaves at once and the card the queue predicts next is shown, but cannot be graded until the ship confirms it is the head.
    mutating func grade(_ grade: SeerGrade, operation: SeerOperationID) -> Attempt? {
        guard canGrade, let head, var queue else { return nil }
        let attempt = Attempt(card: head, grade: grade, operation: operation)
        sending = attempt
        problem = nil
        queue.removeAll { $0 == head }
        self.queue = queue
        self.head = queue.first
        revealed = false
        return attempt
    }

    /// Resends an attempt the ship never confirmed, with the same operation id.
    mutating func retry() -> Attempt? {
        guard case let .unconfirmed(attempt)? = problem, sending == nil else { return nil }
        problem = nil
        sending = attempt
        queue?.removeAll { $0 == attempt.card }
        head = queue?.first
        revealed = false
        return attempt
    }

    /// The ship accepted the grade and answered with the next page, which rendered and stamped its new head. Without a fresh queue the predicted head stays, unstamped, until the ship renders it.
    mutating func answered(_ attempt: Attempt, queue: [CardKey]?) {
        guard sending == attempt else { return }
        sending = nil
        done += 1
        guard let queue else {
            stamped = nil
            return
        }
        self.queue = queue
        if head != queue.first {
            head = queue.first
            revealed = false
        }
        stamped = head
    }

    mutating func refused(_ attempt: Attempt, message: String) {
        restore(attempt)
        problem = .refused(attempt, message)
    }

    mutating func unconfirmed(_ attempt: Attempt) {
        restore(attempt)
        problem = .unconfirmed(attempt)
    }

    mutating func dismissProblem() {
        if case .refused? = problem { problem = nil }
    }

    private mutating func restore(_ attempt: Attempt) {
        guard sending == attempt else { return }
        sending = nil
        if var queue, !queue.contains(attempt.card) {
            queue.insert(attempt.card, at: 0)
            self.queue = queue
        }
        head = attempt.card
        stamped = attempt.card
        revealed = true
    }

    /// The tally line the web page shows: "3 down · 12 to go".
    var tally: String {
        let left = "\(remaining) to go"
        return done > 0 ? "\(done) down · \(left)" : left
    }

    /// Progress across this session, as the web computes it: done over done plus left.
    var progress: Double? {
        let total = done + remaining
        guard total > 0 else { return nil }
        return Double(done) / Double(total)
    }

    /// The web's session-complete line.
    var completion: String {
        "\(done) \(done == 1 ? "card" : "cards") reviewed. Missed cards return here in moments."
    }
}
