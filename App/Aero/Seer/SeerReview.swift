import Foundation
import AeroKit
import Observation

struct SeerReviewFace: Equatable {
    let key: CardKey
    let item: SeerItem
    let stackTitle: String
    let followedOwner: Ship?

    fileprivate init?(_ key: CardKey, in library: SeerLibrary) {
        guard let stack = library.stack(key.stackKey), let item = stack.items[key.item] else { return nil }
        self.key = key
        self.item = item
        stackTitle = stack.title
        followedOwner = key.owner == library.our ? nil : key.owner
    }
}

/// Owned by the module, not the pushed page. Only a matched render can create a gradable face.
@MainActor @Observable
final class SeerReviewSession {
    struct Submission: Equatable {
        let face: SeerReviewFace
        let envelope: SeerEnvelope
        /// The proof generation the grade was admitted under: only an unbroken proof may reopen the back.
        let proof: Int
    }

    enum Page: Equatable {
        case loading, reconciling, empty, missing
        case unavailable(String)
        /// `presentation` names one showing: each render and each flip mints a new one, so equal faces shown at
        /// different times are different pages.
        case card(SeerReviewFace, revealed: Bool, presentation: Int)
        case preparing
        case saving(Submission)
        /// A receipt lookup for an unconfirmed answer; nothing is sent.
        case checking(Submission)
        case unknown(Submission, SeerReceipt?)
        case receiptLimit(SeerReceipt)
    }

    private enum Head: Equatable {
        case empty, missing(CardKey), face(SeerReviewFace)

        init(_ library: SeerLibrary) {
            guard let key = library.queue.first else { self = .empty; return }
            self = SeerReviewFace(key, in: library).map(Self.face) ?? .missing(key)
        }

        /// A followed card can change on its owner's ship without any local fact (A:5354–5364).
        var needsLibrary: Bool {
            switch self {
            case .empty: false
            case .missing: true
            case let .face(face): face.followedOwner != nil
            }
        }
    }

    /// A reveal settles before it accepts a grade, so the press that revealed cannot also grade.
    static let revealInterval = Duration.milliseconds(400)
    static let stopped = "Live updates stopped, so answers are paused. Refresh to reconnect."

    private(set) var page = Page.loading
    private(set) var message: String?
    private(set) var done = 0
    private(set) var remaining = 0
    private(set) var emptyReadFailed = false
    /// Becomes true when the reveal interval ends, so every grade control updates when a grade is accepted.
    private var settled = false
    @ObservationIgnored private weak var store: SeerStore?
    @ObservationIgnored private var reader: Task<Void, Never>?
    @ObservationIgnored private var writer: Task<Void, Never>?
    @ObservationIgnored private var settler: Task<Void, Never>?
    /// The visit of the review screen on display, if one is: an action from another visit has no authority.
    @ObservationIgnored private(set) var visit: UUID?
    @ObservationIgnored private var recovery: Task<SeerWriteResult, Never>?
    @ObservationIgnored private let now: @MainActor () -> ContinuousClock.Instant
    @ObservationIgnored private let pause: @MainActor (Duration) async throws -> Void
    @ObservationIgnored private let settle: @MainActor (Duration) async throws -> Void
    @ObservationIgnored private var gradeAfter: ContinuousClock.Instant?
    @ObservationIgnored private var ended = false
    private var ordered = false
    private var head = Head.empty
    private var renderMismatch = false
    @ObservationIgnored private var proved: SeerReviewFace?
    @ObservationIgnored private var faceGeneration = 0
    /// Advances each time the primary feed reports a fact or a change in what it can see, so a reader can tell
    /// that a delivered fact was consumed.
    @ObservationIgnored private(set) var snapshotRevision = 0
    @ObservationIgnored private var presentations = 0
    /// A ship render showed something other than the library's face for its card: the library is stale (a fact
    /// can be lost, or late while the event stream reconnects), so the next render first reads all of it.
    @ObservationIgnored private var renderDisagreed = false
    /// The back a pending render may reopen after an unsent or refused answer. Any evidence that the head was
    /// another card or other text since then withdraws it, even while no render proves a face.
    @ObservationIgnored private var reopening: (face: SeerReviewFace, proof: Int)?

    init(now: @escaping @MainActor () -> ContinuousClock.Instant = { .now },
         pause: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
         settle: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.now = now
        self.pause = pause
        self.settle = settle
    }

    private var visible: Bool { visit != nil }

    /// What every control shows: true exactly when a grade from the presented card is accepted.
    var canGrade: Bool {
        guard ordered, store?.primaryFeed == .watched, case let .card(face, true, _) = page, proved == face,
              let gradeAfter else { return false }
        return settled || now() >= gradeAfter
    }

    var canLeaveUnconfirmed: Bool {
        guard case let .unknown(submission, receipt?) = page, submission.envelope.canReplay(after: receipt) else { return false }
        return renderMismatch || (ordered && head != .face(submission.face))
    }

    /// A missing result can be resent only while the primary watch is live: a replay is a send. Without the
    /// watch the page offers to reconnect instead, and Check result stays available.
    var canResend: Bool {
        guard case let .unknown(submission, receipt?) = page, submission.envelope.canReplay(after: receipt) else { return false }
        return store?.primaryFeed == .watched
    }

    /// Restarts the feeds from the page showing an unconfirmed answer. The original envelope stays pending.
    func reconnect(from presented: Page, visit: UUID) {
        guard self.visit == visit, page == presented, !ended, case .unknown = page, let store, store.primaryFeed != .watched else { return }
        store.retry()
    }

    var hasPendingIntent: Bool {
        switch page {
        case .preparing, .saving, .checking, .unknown: true
        default: false
        }
    }

    /// A card still on screen whose render no longer proves it.
    private var lostProof: Bool {
        if case .card = page { return proved == nil }
        return false
    }

    func enter(_ store: SeerStore, visit: UUID) {
        guard !ended, self.visit != visit else { return }
        self.store = store
        self.visit = visit
        if !hasPendingIntent { refresh() }
    }

    func leave(visit: UUID) {
        guard self.visit == visit else { return }
        self.visit = nil
        recovery?.cancel()
        reader?.cancel()
        if !hasPendingIntent {
            page = .loading
            message = nil
            proved = nil
        }
    }

    func endScope() {
        ended = true
        visit = nil
        recovery?.cancel()
        reader?.cancel()
        writer?.cancel()
        settler?.cancel()
        // Cancellation cannot retract an admitted POST.
    }

    /// A primary fact arrived, or the feed may have missed some. The render proof survives only
    /// when `staged` shows the proved face unchanged and, for a review set, still under review.
    /// Otherwise the card needs a new render and reveal, even if a later snapshot compares equal.
    /// The card stays on screen while the fact is reconciled.
    func primaryChanged(_ staged: SeerLibrary?, review members: Set<CardKey>? = nil) {
        func unchanged(_ face: SeerReviewFace) -> Bool {
            staged.flatMap({ SeerReviewFace(face.key, in: $0) }) == face && members?.contains(face.key) != false
        }
        if let reopening, !unchanged(reopening.face) { self.reopening = nil }
        if let proved, !unchanged(proved) {
            self.proved = nil
            faceGeneration += 1
        }
        snapshotRevision += 1
        ordered = false
        guard visible, !ended, !hasPendingIntent else { return }
        switch page {
        case .card, .empty, .receiptLimit: return
        default: break
        }
        reader?.cancel()
        page = .reconciling
    }

    /// The primary watch ended for good. Grading waits for a reconnect and a new render; a card,
    /// or a read that was in progress, gives way to a page whose Refresh reconnects.
    func primaryStopped() {
        primaryChanged(nil)
        guard visible, !ended, !hasPendingIntent else { return }
        switch page {
        case .empty, .missing, .unavailable, .receiptLimit: return
        default:
            reader?.cancel()
            page = .unavailable(Self.stopped)
        }
    }

    func snapshotFailed(_ reason: String) {
        ordered = false
        proved = nil
        reopening = nil
        faceGeneration += 1
        guard visible, !hasPendingIntent else { return }
        switch page {
        case .receiptLimit: break
        case .empty: emptyReadFailed = true
        default:
            reader?.cancel()
            page = .unavailable(reason)
        }
    }

    func libraryChanged(_ library: SeerLibrary) {
        guard !ended else { return }
        remaining = library.queue.count
        ordered = true
        let next = Head(library)
        if head != next {
            head = next
            proved = nil
            faceGeneration += 1
        } else if page != .reconciling, !lostProof {
            return
        }
        guard visible, !hasPendingIntent, page != .loading else { return }
        if case .receiptLimit = page { return }
        readHead(refreshQueue: false)
    }

    /// An ordered reply that a later fact superseded never becomes the head, but it is evidence about the
    /// head while it was read: if it shows another card, or the proved card changed, the render no longer
    /// proves the face, even when the next reply restores the same order. Nor may a pending render reopen
    /// a back it shows changed or gone.
    func orderedReplySuperseded(_ library: SeerLibrary) {
        let shown = Head(library)
        if let reopening, shown != .face(reopening.face) { self.reopening = nil }
        guard let proved, shown != .face(proved) else { return }
        self.proved = nil
        faceGeneration += 1
    }

    /// An ordered read failed while a newer read was already due. The newer read owns what is published, but
    /// the failed read was the reconciliation the proof waited on, so no earlier render proves the face.
    func orderedReadFailed() {
        reopening = nil
        guard proved != nil else { return }
        proved = nil
        faceGeneration += 1
    }

    func refresh() {
        guard !hasPendingIntent else { return }
        if store?.primaryFeed == .stopped { store?.retry() }
        readHead(refreshQueue: true)
    }

    /// The receipt-limit page's way back to the queue; it acts only for the page and visit that showed it.
    func reviewCurrentQueue(from presented: Page, visit: UUID) {
        guard self.visit == visit, page == presented, !ended, case .receiptLimit = page else { return }
        refresh()
    }

    /// `previous` reopens the back only for the face whose grade was admitted under the current proof
    /// generation, and only while no evidence withdrew it: otherwise the learner reveals the card again.
    private func readHead(refreshQueue: Bool, revealing previous: (face: SeerReviewFace, proof: Int)? = nil) {
        guard visible, !ended, let store else { return }
        reader?.cancel()
        page = .loading
        proved = nil
        reopening = previous
        emptyReadFailed = false
        reader = Task {
            if refreshQueue, !(await store.refreshQueue()) {
                if !Task.isCancelled { page = .unavailable(store.readProblem ?? "Could not load the review queue.") }
                return
            }
            guard !Task.isCancelled else { return }
            if head.needsLibrary || renderDisagreed {
                guard await store.refreshLibrary() else {
                    if !Task.isCancelled { page = .unavailable(store.readProblem ?? "Could not load this card.") }
                    return
                }
                renderDisagreed = false
            }
            guard !Task.isCancelled, ordered else { return }
            switch head {
            case .empty: page = .empty
            case .missing: page = .missing
            case let .face(face):
                guard store.primaryFeed != .stopped else {
                    page = .unavailable(Self.stopped)
                    return
                }
                let generation = faceGeneration
                do {
                    let rendered = try await store.client.renderedHead()
                    guard !Task.isCancelled else { return }
                    guard ordered, faceGeneration == generation else {
                        page = .unavailable("The review queue changed. Refresh to see the current card.")
                        return
                    }
                    if rendered == .missing { page = .missing; return }
                    // The render must show this face's text too: a followed card can change under the same key
                    // without a local fact (A:5354–5364), and the page shows what the ship has now.
                    guard rendered.shows(face) else {
                        renderDisagreed = true
                        page = .unavailable("The review queue changed. Refresh to see the current card.")
                        return
                    }
                    proved = face
                    presentations += 1
                    let reopen = reopening.map { $0.face == face && $0.proof == generation } ?? false
                    reopening = nil
                    page = .card(face, revealed: reopen, presentation: presentations)
                } catch {
                    guard !Task.isCancelled else { return }
                    page = .unavailable(SeerStore.describe(error))
                    await store.handleReadError(error)
                }
            }
        }
    }

    func pollWhileEmpty(every interval: Duration = .seconds(5)) async {
        guard let store else { return }
        while visible, page == .empty, !Task.isCancelled {
            do { try await Task.sleep(for: interval) } catch { return }
            guard visible, page == .empty, !Task.isCancelled else { return }
            let refreshed = await store.refreshQueue()
            guard !Task.isCancelled else { return }
            emptyReadFailed = !refreshed
        }
    }

    func flip(from presented: Page, visit: UUID) {
        guard self.visit == visit, page == presented, case let .card(face, revealed, _) = page else { return }
        settler?.cancel()
        settled = false
        if revealed {
            gradeAfter = nil
        } else {
            let after = now() + Self.revealInterval
            gradeAfter = after
            settler = Task {
                do { try await settle(Self.revealInterval) } catch { return }
                if gradeAfter == after { settled = true }
            }
        }
        // Each showing of a side is its own presentation: a control kept from an earlier showing of this back
        // must not grade after the back was hidden and shown again.
        presentations += 1
        page = .card(face, revealed: !revealed, presentation: presentations)
    }

    @discardableResult
    func grade(_ grade: SeerGrade, from presented: Page, visit: UUID) -> Task<Void, Never>? {
        guard self.visit == visit, page == presented, canGrade, case let .card(face, true, _) = page,
              let gradeAfter, now() >= gradeAfter, let store else { return nil }
        renderMismatch = false
        let generation = faceGeneration
        page = .preparing
        message = nil
        writer = Task {
            do {
                let envelope = try await store.client.prepare(.answer(face.key, grade))
                guard !Task.isCancelled else { return }
                // Read the order again, even with a live watch: the ship orders the queue when it is read, and
                // an RWKV prediction that expires falls back to SM-2 order without any fact (S:871–886,
                // A:5492–5513). No local fact reports a followed card's edits either (A:5354–5364), so a
                // followed face is read from its owner's current copy.
                let current = face.followedOwner == nil ? await store.refreshQueue() : await store.refreshLibrary()
                guard !Task.isCancelled else { return }
                guard current else {
                    await finish(store, message: "Answer not sent. \(store.readProblem ?? "The current queue could not be confirmed.")")
                    return
                }
                guard store.primaryFeed == .watched else {
                    await finish(store, message: "Live updates were interrupted. No answer was sent.")
                    return
                }
                guard ordered, generation == faceGeneration, proved == face, head == .face(face) else {
                    await finish(store, message: "The card changed. No answer was sent.")
                    return
                }
                // The order does not show the card's content. While the event stream is down or reconnecting,
                // a fact can be lost or late, and the ship can have changed the shown card's text, origin or
                // box before these reads (A:789–798, 2813–2819). Its current render must show this face.
                let rendered = try await store.client.renderedHead()
                guard !Task.isCancelled else { return }
                guard store.primaryFeed == .watched else {
                    await finish(store, message: "Live updates were interrupted. No answer was sent.")
                    return
                }
                guard ordered, generation == faceGeneration, proved == face, head == .face(face), rendered.shows(face) else {
                    if !rendered.shows(face) {
                        if present(rendered, in: store) {
                            message = "The card changed. No answer was sent."
                            return
                        }
                        renderDisagreed = true
                    }
                    await finish(store, message: "The card changed. No answer was sent.")
                    return
                }
                let submission = Submission(face: face, envelope: envelope, proof: generation)
                page = .saving(submission)
                let result = await store.client.perform(envelope) { await self.proveReplay(submission, in: store) }
                await receive(result, for: submission, in: store)
            } catch {
                guard !Task.isCancelled else { return }
                page = .loading
                await store.handleReadError(error)
                guard !Task.isCancelled else { return }
                await finish(store, message: "Answer not sent. \(SeerStore.describe(error))", revealing: (face, generation))
            }
        }
        return writer
    }

    /// Recovery actions act only on the page and visit that displayed them.
    func checkResult(from presented: Page, visit: UUID) {
        guard self.visit == visit, page == presented, !ended, case let .unknown(submission, _) = page, let store else { return }
        message = nil
        page = .checking(submission)
        writer = Task {
            let result = await store.client.lookup(submission.envelope)
            await receive(result, for: submission, in: store)
        }
    }

    @discardableResult
    func resendMissingGrade(from presented: Page, visit: UUID) -> Task<Void, Never>? {
        guard self.visit == visit, page == presented, !ended, canResend, !canLeaveUnconfirmed,
              case let .unknown(submission, receipt?) = page,
              let store else { return nil }
        page = .saving(submission)
        message = nil
        writer = Task {
            let result = await store.client.retryMissing(submission.envelope, after: receipt) {
                await self.proveReplay(submission, in: store)
            }
            await receive(result, for: submission, in: store)
        }
        return writer
    }

    /// A miss proves nothing about the current card. Check the resolved face and a ship render *after*
    /// the receipt GET, for both kinds of replay. A replay is a send: like the first one it needs the
    /// live primary watch. Checking the result does not.
    private func proveReplay(_ submission: Submission, in store: SeerStore) async -> Bool {
        guard !Task.isCancelled, !ended else { return false }
        guard store.primaryFeed == .watched else {
            message = "Live updates were interrupted, so the answer was not sent again."
            return false
        }
        guard await store.refreshLibrary() else {
            if !Task.isCancelled, !ended { message = store.readProblem }
            return false
        }
        guard !Task.isCancelled, !ended else { return false }
        guard ordered, head == .face(submission.face) else {
            message = "The card changed. Check the original result."
            return false
        }
        let revision = snapshotRevision
        let generation = faceGeneration
        do {
            let rendered = try await store.client.renderedHead()
            guard !ended, !Task.isCancelled, ordered, revision == snapshotRevision, generation == faceGeneration else { return false }
            guard store.primaryFeed == .watched else {
                message = "Live updates were interrupted, so the answer was not sent again."
                return false
            }
            // The same key with other text is another card: the ship can import an edit to a followed card
            // between the read and this render without a local fact (A:5354–5364).
            renderMismatch = !rendered.shows(submission.face)
            if renderMismatch, visible, present(rendered, in: store) {
                message = "The card changed. The original answer may still be recorded. It was not counted here."
                return false
            }
            if renderMismatch { renderDisagreed = true }
            if renderMismatch { message = "The card changed. Check the original result." }
            return !renderMismatch
        } catch {
            guard !ended, !Task.isCancelled else { return false }
            message = SeerStore.describe(error)
            await store.handleReadError(error)
            return false
        }
    }

    /// The desk stamps the review page's head as shown on its first render, until that card is answered
    /// (A:1727–1745, 2847–2859). A check render that shows another card has stamped it, so that card is
    /// presented from this very response, front first, without another render: its recorded shown time is
    /// then a real presentation. This needs the visit, and the library's face for that key with exactly the
    /// rendered text; otherwise nothing is presented and the caller's recovery applies.
    private func present(_ rendered: SeerRenderedHead, in store: SeerStore) -> Bool {
        guard visible, !ended, case let .card(key, _) = rendered, let library = store.library.value,
              let shown = SeerReviewFace(key, in: library), rendered.shows(shown) else { return false }
        head = .face(shown)
        faceGeneration += 1
        proved = shown
        reopening = nil
        renderMismatch = false
        presentations += 1
        page = .card(shown, revealed: false, presentation: presentations)
        return true
    }

    private func awaiting(_ submission: Submission) -> Bool {
        page == .saving(submission) || page == .checking(submission)
    }

    private func receive(_ initial: SeerWriteResult, for submission: Submission, in store: SeerStore) async {
        guard !Task.isCancelled, !ended, awaiting(submission) else { return }
        var result = initial
        if result == .lookupUnavailable, let visit {
            let retry = Task<SeerWriteResult, Never> {
                for delay in [Duration.milliseconds(250), .milliseconds(500), .seconds(1)] {
                    do { try await pause(delay) } catch { break }
                    guard !Task.isCancelled, self.visit == visit else { break }
                    let lookup = await store.client.lookup(submission.envelope)
                    if lookup != .lookupUnavailable { return lookup }
                }
                return .unknown(nil)
            }
            recovery = retry
            result = await retry.value
            recovery = nil
            guard !Task.isCancelled, !ended, awaiting(submission) else { return }
        }
        switch result {
        case .notSent:
            await finish(store, message: "Answer not sent.", revealing: (submission.face, submission.proof))
        case .confirmed:
            done += 1
            await finish(store)
        case let .refused(receipt):
            await finish(store, message: receipt.outcome, revealing: (submission.face, submission.proof))
        case let .receiptLimit(receipt):
            page = .receiptLimit(receipt)
            await store.finishDeferredHandoff()
        case .lookupUnavailable:
            page = .unknown(submission, nil)
        case let .unknown(receipt):
            page = .unknown(submission, receipt)
            if receipt?.isExpired == true { _ = await store.refreshLibrary() }
        }
    }

    /// A retired receipt cannot reappear. The learner reviews the ship's current state;
    /// this neither resends the retired operation nor counts it as a completed grade.
    func reviewAfterExpiry(from presented: Page, visit: UUID) {
        guard self.visit == visit, page == presented, !ended, case let .unknown(_, receipt) = page,
              receipt?.isExpired == true, let store else { return }
        page = .loading
        writer = Task { await finish(store) }
    }

    func leaveUnconfirmed(from presented: Page, visit: UUID) {
        guard self.visit == visit, page == presented, !ended, canLeaveUnconfirmed, let store else { return }
        page = .loading
        writer = Task { await finish(store, message: "The original answer may still be recorded. It was not counted here.") }
    }

    private func finish(_ store: SeerStore, message: String? = nil, revealing face: (face: SeerReviewFace, proof: Int)? = nil) async {
        guard !ended, !Task.isCancelled else { return }
        self.message = message
        page = .loading
        await store.finishDeferredHandoff()
        guard !ended, !Task.isCancelled else { return }
        if visible {
            readHead(refreshQueue: true, revealing: face)
        } else {
            _ = await store.refreshQueue()
        }
    }

    func dismissMessage() { message = nil }

    var tally: String { done == 0 ? "\(remaining) to go" : "\(done) down · \(remaining) to go" }

    var progress: Double? {
        let total = done + remaining
        return total > 0 ? Double(done) / Double(total) : nil
    }

    var completion: String {
        "\(done) \(done == 1 ? "card" : "cards") reviewed. Missed cards return here in moments."
    }
}
