import Foundation
import AeroKit
import Observation

struct SeerReviewFace: Equatable {
    let key: CardKey
    let item: SeerItem
    let stackTitle: String
    let followedOwner: Ship?
    var origin: String { followedOwner.map { "\(stackTitle) · \($0.name)" } ?? stackTitle }

    /// Part of the face proof: on a plain desk a slot taken since the render invalidates both admission and replay.
    fileprivate let gradeIsAddressed: Bool

    fileprivate init?(_ key: CardKey, in library: SeerLibrary) {
        guard let stack = library.stack(key.stackKey), let item = stack.item(named: key.item) else { return nil }
        self.key = key
        self.item = item
        stackTitle = stack.title
        followedOwner = key.owner == library.our ? nil : key.owner
        gradeIsAddressed = library.headRevision.checksAnswers || stack.permitsPlainGrade(of: key, row: item, our: library.our)
    }

    fileprivate func permitsPlainGrade(in library: SeerLibrary) -> Bool {
        library.stack(key.stackKey)?.permitsPlainGrade(of: key, row: item, our: library.our) == true
    }
}

extension SeerRenderedHead {
    /// True only when this render is `face` as the learner reads it: the same key, title, origin, box, prompt
    /// and answer. The desk prints the origin as the stack title, followed by ` · ~owner` for a followed stack.
    func shows(_ face: SeerReviewFace) -> Bool {
        let content = face.item.content
        let origin = face.followedOwner.map { "\(face.stackTitle) · \($0.name)" } ?? face.stackTitle
        return self == .card(face.key, SeerRenderedText(title: content.title, origin: origin,
                                                        box: "box \(Self.decimal(face.item.learn.box))",
                                                        front: SeerBody.text(content.front), back: SeerBody.text(content.back)))
    }
}

/// Owned by the module, not the pushed page. Only a presentation proves a gradable face: on an older ship a render
/// that shows it, and on a ship that checks answers the `/seer/stacks.json` response that gave it with its revision.
@MainActor @Observable
final class SeerReviewSession {
    struct Submission: Equatable {
        fileprivate let shown: Proof
        var face: SeerReviewFace { shown.face }
        let envelope: SeerEnvelope
        let generation: Int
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

    fileprivate struct Proof: Equatable {
        let face: SeerReviewFace
        let revision: SeerReviewRevision?

        @MainActor func canCiteRevision(in store: SeerStore) -> Bool {
            revision != nil && store.library.value?.queue.first == face.key
        }
    }

    /// A reveal settles before it accepts a grade, so the press that revealed cannot also grade.
    static let revealInterval = Duration.milliseconds(400)
    static let stopped = "Live updates stopped, so answers are paused. Refresh to reconnect."
    static let cardChanged = "This card changed on your ship. Showing the current card."
    static let checkLost = "Your ship no longer checks answers, so this one can't be confirmed. Its Seer may be an older version."
    static let checkGained = "Your ship now checks answers, so this one won't be sent again. It may still have been recorded."
    static let checkGainedBeforeSend = "Your ship now checks answers. No answer was sent."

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
    private var assistantCover: UUID?
    /// The row lifetime of the snapshot that supplied the rendered face. A later view update must not
    /// substitute the current lifetime for this one, even if a rebuilt stack has identical card text.
    private(set) var assistantRow: SeerChoice?
    /// A visit whose route was left before its screen disappeared: its actions already lack authority, and its
    /// screen's `leave` still resets the page unless a newer visit entered since.
    @ObservationIgnored private var retiredVisit: UUID?
    /// The ship's prediction loader for the visit on display. It runs only while that visit has authority.
    @ObservationIgnored private var rwkv: SeerRwkvRunner?
    @ObservationIgnored private var recovery: Task<SeerWriteResult, Never>?
    @ObservationIgnored private let now: @MainActor () -> ContinuousClock.Instant
    @ObservationIgnored private let pause: @MainActor (Duration) async throws -> Void
    @ObservationIgnored private let settle: @MainActor (Duration) async throws -> Void
    @ObservationIgnored private var gradeAfter: ContinuousClock.Instant?
    @ObservationIgnored private var ended = false
    private var ordered = false
    private var head = Head.empty
    @ObservationIgnored private var queueAtPresentation: [CardKey] = []
    @ObservationIgnored private var possibleArrival = false
    private var replayMismatch = false
    private(set) var shipLostCheck = false
    private(set) var shipGainedCheck = false
    @ObservationIgnored private var proved: Proof?
    /// A presentation whose answer the ship refused because grading it would change another card: the head's row is
    /// missing or names another card, or its review slot holds another card. Every answer to it is refused the same way
    /// until those rows change, so it is not gradable. A change to the card's row, or any answer, gives the card a new
    /// revision; a slot freed with neither keeps this one.
    @ObservationIgnored private var notGradable: Proof?
    @ObservationIgnored private var faceGeneration = 0
    /// Advances each time the primary feed reports a fact or a change in what it can see, so a reader can tell
    /// that a delivered fact was consumed.
    @ObservationIgnored private(set) var snapshotRevision = 0
    @ObservationIgnored private var presentations = 0
    /// A ship render showed something other than the library's face for its card: the library is stale (a fact
    /// can be lost, or late while the event stream reconnects), so the next render first reads all of it.
    @ObservationIgnored private var renderDisagreed = false
    /// The proof whose back a pending render may reopen after an unsent or refused answer, with the generation the
    /// answer was admitted under. Any evidence that the head was another card or other text since then withdraws it,
    /// even while no render proves a face, and only a presentation of the same face at the same revision reopens it.
    @ObservationIgnored private var reopening: (proof: Proof, generation: Int)?

    init(now: @escaping @MainActor () -> ContinuousClock.Instant = { .now },
         pause: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
         settle: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.now = now
        self.pause = pause
        self.settle = settle
    }

    private var visible: Bool { visit != nil }

    func showsAssistantCard(from presented: Page, visit: UUID) -> Bool {
        guard self.visit == visit, page == presented, ordered, store?.primaryAuthority != nil,
              case let .card(face, _, _) = presented, let proved, proved.face == face, head == .face(face) else { return false }
        guard let library = store?.library.value else { return false }
        if library.queue.first != face.key || (library.headRevision == .unknown && hasArrivalWithoutReordering(in: library)) { return true }
        if let revision = proved.revision { return library.headRevision == .read(revision) }
        return library.headRevision == .unsupported
    }

    func coverForAssistant(from presented: Page, visit: UUID) -> Bool {
        guard assistantCover == nil, self.visit == visit, page == presented, ordered else { return false }
        guard showsAssistantCard(from: presented, visit: visit) else {
            // A queue-only read can preserve the face without supplying its revision. Refresh the visible
            // card rather than opening an editor that could never verify this presentation.
            refresh()
            return false
        }
        assistantCover = visit
        return true
    }

    func uncoverAssistant(visit: UUID) {
        guard assistantCover == visit else { return }
        assistantCover = nil
        if proved != nil, store?.settledLibrary == nil { return }
        if self.visit == visit, !showsAssistantCard(from: page, visit: visit) ||
            assistantRow.flatMap({ store?.assistantChoiceIsCurrent($0) }) != true { refresh() }
    }

    var canGrade: Bool {
        guard assistantCover == nil, let store, store.primaryAuthority != nil, case let .card(face, true, _) = page, let proved, proved.face == face,
              face.key.isFormAddressable, face.gradeIsAddressed, libraryHold == nil,
              proved != notGradable, ordered || proved.canCiteRevision(in: store), let gradeAfter else { return false }
        return settled || now() >= gradeAfter
    }

    /// Why the revealed card's grades wait for a library change, while they do.
    var libraryHold: SeerGradeHold? {
        guard let store, case let .card(face, true, _) = page, let proved, proved.face == face else { return nil }
        return store.mutationGradeHold(of: face.key, checked: proved.canCiteRevision(in: store))
    }

    var canLeaveUnconfirmed: Bool {
        guard case let .unknown(submission, receipt?) = page, submission.envelope.canReplay(after: receipt) else { return false }
        return replayMismatch || shipLostCheck || shipGainedCheck || (ordered && head != .face(submission.face))
    }

    /// A missing result can be resent only while the store follows the primary watch live and has read the library
    /// since that watch was established: a replay is a send. Otherwise the page offers to reconnect instead, and
    /// Check result stays available.
    var canResend: Bool {
        guard case let .unknown(submission, receipt?) = page, submission.envelope.canReplay(after: receipt) else { return false }
        return store?.primaryAuthority != nil
    }

    /// Restarts the feeds from the page showing an unconfirmed answer. The original envelope stays pending.
    func reconnect(from presented: Page, visit: UUID) {
        guard self.visit == visit, page == presented, !ended, case .unknown = page, let store, store.primaryAuthority == nil else { return }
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
        rwkv?.stop()
        self.store = store
        self.visit = visit
        assistantCover = nil
        retiredVisit = nil
        if !hasPendingIntent { refresh() }
        // The loader runs for this visit only: a route change or `leave` retires the visit, and the runner with it.
        rwkv = store.webPage.map { SeerRwkvRunner(webPage: $0, visit: visit) }
        rwkv?.request(in: store)
    }

    func leave(visit: UUID) {
        if self.visit == visit {
            self.visit = nil
            rwkv?.stop()
            rwkv = nil
            recovery?.cancel()
            reader?.cancel()
        } else {
            guard retiredVisit == visit else { return }
        }
        retiredVisit = nil
        if !hasPendingIntent {
            page = .loading
            message = nil
            proved = nil
        }
    }

    /// The route changes before the outgoing screen disappears, and a callback that screen retains (Hard,
    /// Resend) would still carry this visit. Retire its authority in the route-changing turn; the page stays as
    /// it is while the screen animates out, until that screen's `leave`. A write already admitted keeps its
    /// receipt recovery, as with `leave`.
    func leaveRoute() {
        guard let visit else { return }
        retiredVisit = visit
        self.visit = nil
        rwkv?.stop()
        rwkv = nil
        recovery?.cancel()
        reader?.cancel()
    }

    func endScope() {
        ended = true
        visit = nil
        rwkv?.stop()
        rwkv = nil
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
            guard let staged, members?.contains(face.key) != false, SeerReviewFace(face.key, in: staged) == face else { return false }
            return staged.queue.first == face.key || face.permitsPlainGrade(in: staged)
        }
        if let reopening, !unchanged(reopening.proof.face) { self.reopening = nil }
        if let proved, !unchanged(proved.face) {
            self.proved = nil
            faceGeneration += 1
        }
        possibleArrival = members?.isSubset(of: queueAtPresentation) != true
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

    private func hasArrivalWithoutReordering(in library: SeerLibrary) -> Bool {
        let previous = Set(queueAtPresentation)
        let current = Set(library.queue)
        guard !current.isSubset(of: previous) else { return false }
        return library.queue.filter(previous.contains) == queueAtPresentation.filter(current.contains)
    }

    private func reviewHead(in library: SeerLibrary) -> Head {
        guard let proved, proved != notGradable, proved.face.key.isFormAddressable, library.queue.first != proved.face.key,
              library.headRevision.checksAnswers == (proved.revision != nil),
              library.queue.contains(proved.face.key), hasArrivalWithoutReordering(in: library),
              SeerReviewFace(proved.face.key, in: library) == proved.face,
              proved.face.permitsPlainGrade(in: library) else { return Head(library) }
        return .face(proved.face)
    }

    func libraryChanged(_ library: SeerLibrary) {
        guard !ended else { return }
        noteCheck(library)
        remaining = library.queue.count
        ordered = true
        possibleArrival = false
        let next = reviewHead(in: library)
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

    /// A superseded reply cannot publish, but a change to the presented card or its eligibility
    /// still invalidates the render, even if the next reply restores the same order.
    func orderedReplySuperseded(_ library: SeerLibrary) {
        noteCheck(library)
        let shown = reviewHead(in: library)
        if let reopening, shown != .face(reopening.proof.face) { self.reopening = nil }
        guard let proved, shown != .face(proved.face) else { return }
        self.proved = nil
        faceGeneration += 1
    }

    private func noteCheck(_ library: SeerLibrary) {
        switch page {
        case let .saving(submission), let .checking(submission), let .unknown(submission, _):
            guard submission.envelope.action.headRevision == nil else { return }
            if submission.shown.revision == nil, library.headRevision.checksAnswers { shipGainedCheck = true }
            if submission.shown.revision != nil, !library.headRevision.checksAnswers { shipLostCheck = true }
        default: break
        }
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

    /// `previous` reopens the back only for the proof (face and revision) whose grade was admitted under the current
    /// proof generation, and only while no evidence withdrew it: otherwise the learner reveals the card again.
    private func readHead(refreshQueue: Bool, revealing previous: (proof: Proof, generation: Int)? = nil) {
        // A render stamps a shown time even on a ship that checks answers. Never render a new head behind the sheet.
        guard visible, assistantCover == nil, !ended, let store else { return }
        reader?.cancel()
        page = .loading
        proved = nil
        reopening = previous
        emptyReadFailed = false
        reader = Task {
            // A ship that checks answers takes the revision its `/seer/stacks.json` returns with the head, so the face
            // and that revision are read together, from one response. An older ship's face is proved by its render.
            if let current = store.library.value?.headRevision, current.checksAnswers {
                if refreshQueue || current == .unknown {
                    guard await store.refreshLibrary() else {
                        if !Task.isCancelled { page = .unavailable(store.readProblem ?? "Could not load this card.") }
                        return
                    }
                }
            } else {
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
                let chosen = store.choice(of: face.key.stackKey, row: face.item)
                do {
                    switch store.library.value?.headRevision ?? .unknown {
                    case let .read(revision?):
                        // The render stamps the head as shown, for the time its answer logs. Which card it shows
                        // proves nothing here: the ship checks the card and its revision when the answer arrives.
                        try await store.client.renderReview()
                        guard !Task.isCancelled else { return }
                        // A read published while the page rendered (a reconnected tile's, say) can have put another
                        // card at the head, or this one at another revision: this face is not the head as read now.
                        // The current head is presented instead, from its own full read, front first.
                        guard faceGeneration == generation, head == .face(face), store.library.value?.headRevision == .read(revision) else {
                            readHead(refreshQueue: false)
                            return
                        }
                        present(Proof(face: face, revision: revision), generation: generation, chosen: chosen)
                    case .unsupported:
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
                        present(Proof(face: face, revision: nil), generation: generation, chosen: chosen)
                    case .read(nil), .unknown:
                        // A fact or a queue read changed the library after the response that read its head.
                        page = .unavailable("The review queue changed. Refresh to see the current card.")
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                    page = .unavailable(SeerStore.describe(error))
                    await store.handleReadError(error)
                }
            }
        }
    }

    private func present(_ proof: Proof, generation: Int, chosen: SeerChoice) {
        assistantRow = chosen
        queueAtPresentation = store?.library.value?.queue ?? []
        proved = proof
        presentations += 1
        // An answer admitted under another revision of this face was to another card, as far as the ship is concerned.
        let reopen = reopening.map { $0.proof == proof && $0.generation == generation } ?? false
        reopening = nil
        page = .card(proof.face, revealed: reopen, presentation: presentations)
    }

    func pollWhileEmpty(every interval: Duration = .seconds(5)) async {
        guard let store, let visit else { return }
        while self.visit == visit, page == .empty, !Task.isCancelled {
            do { try await Task.sleep(for: interval) } catch { return }
            guard self.visit == visit, page == .empty, !Task.isCancelled else { return }
            let refreshed = await store.refreshQueue()
            guard self.visit == visit else { return }
            // A changed head can cancel the empty-view timer as this read completes.
            // The render still belongs to this visit; the runner checks its own lifetime.
            if refreshed { rwkv?.request(in: store) }
            guard !Task.isCancelled else { return }
            emptyReadFailed = !refreshed
        }
    }

    func flip(from presented: Page, visit: UUID) {
        guard assistantCover == nil, self.visit == visit, page == presented, case let .card(face, revealed, _) = page else { return }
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
              let gradeAfter, now() >= gradeAfter, let store, let shown = proved, let admitted = store.primaryAuthority else { return nil }
        replayMismatch = false
        shipLostCheck = false
        shipGainedCheck = false
        let generation = faceGeneration
        page = .preparing
        message = nil
        writer = Task {
            do {
                try Task.checkCancellation()
                let epoch = try await store.client.currentEpoch()
                guard !Task.isCancelled else { return }
                let orderPending = ordered ? store.settledLibrary == nil : possibleArrival
                let needsLibrary = shown.revision == nil || (proved == shown && (orderPending || !shown.canCiteRevision(in: store)))
                if needsLibrary {
                    // Read the whole library again, even with a live watch: the ship orders the queue when it is read,
                    // and an RWKV prediction that expires falls back to SM-2 order without any fact (S:871–886,
                    // A:5492–5513). While the event stream is down or reconnecting a fact can be lost or late, and no
                    // local fact reports a followed card's edits (A:789–798, 2813–2819, 5354–5364). `/seer/stacks.json`
                    // carries the desk's order (`all-reviews`) with our stacks and followed copies (A:1058–1060,
                    // 5436–5469), so an equal face is the card's current key, text, box, stack title and owner. Unlike
                    // the review page's render, this read stamps no card as shown (A:1727–1745): validation shows nothing.
                    let current = await store.refreshLibrary()
                    guard !Task.isCancelled else { return }
                    guard current else {
                        await finish(store, message: "Answer not sent. \(store.readProblem ?? "The current queue could not be confirmed.")")
                        return
                    }
                }
                // The form is sent under the primary watch it was admitted under, as this store follows it: refused
                // unsent once that watch is not live here, or was interrupted, rebound or replaced since, even while the
                // transport holds a live watch of that name. The transport's own fence still refuses it once it knows
                // the watch is not live, even before this store hears of the loss.
                guard store.primaryAuthority == admitted else {
                    await finish(store, message: "Live updates were interrupted. No answer was sent.")
                    return
                }
                let revision = !needsLibrary || shown.canCiteRevision(in: store) ? shown.revision : nil
                if revision == nil {
                    if shown.revision == nil, store.library.value?.headRevision != .unsupported {
                        await finish(store, message: Self.checkGainedBeforeSend)
                        return
                    }
                    guard permitsPlainGrade(shown, generation: generation, in: store) else {
                        await finish(store, message: "The card changed. No answer was sent.")
                        return
                    }
                }
                if let hold = store.mutationGradeHold(of: face.key, checked: revision != nil) {
                    await finish(store, message: hold.reason, revealing: (shown, generation))
                    return
                }
                let envelope = try SeerEnvelope(action: .answer(face.key, grade, headRevision: revision), epoch: epoch)
                var submission = Submission(shown: shown, envelope: envelope, generation: generation)
                var result = await send(submission, under: admitted, in: store)
                if revision != nil, case let .cardChanged(receipt) = result, receipt.reason == "review-head-moved",
                   await canGradeAfterArrival(submission, visit: visit, under: admitted, in: store) {
                    store.history.settleAnswer(envelope, with: result)
                    let plain = try SeerEnvelope(action: .answer(face.key, grade), epoch: epoch)
                    submission = Submission(shown: shown, envelope: plain, generation: generation)
                    result = await send(submission, under: admitted, in: store)
                }
                await receive(result, for: submission, in: store)
            } catch {
                guard !Task.isCancelled else { return }
                page = .loading
                await store.handleReadError(error)
                guard !Task.isCancelled else { return }
                await finish(store, message: "Answer not sent. \(SeerStore.describe(error))", revealing: (shown, generation))
            }
        }
        return writer
    }

    private func permitsPlainGrade(_ shown: Proof, generation: Int, in store: SeerStore) -> Bool {
        guard ordered, proved == shown, generation == faceGeneration, let library = store.library.value,
              shown.face.permitsPlainGrade(in: library) else { return false }
        if let revision = shown.revision {
            guard case let .read(current?) = library.headRevision else { return false }
            return library.queue.first != shown.face.key || current == revision
        }
        return library.headRevision == .unsupported
    }

    private func canGradeAfterArrival(_ submission: Submission, visit: UUID, under admitted: SeerStore.PrimaryAuthority,
                                      in store: SeerStore) async -> Bool {
        guard self.visit == visit, proved == submission.shown, store.primaryAuthority == admitted,
              await store.refreshLibrary(), !Task.isCancelled, self.visit == visit, store.primaryAuthority == admitted else { return false }
        return !submission.shown.canCiteRevision(in: store)
            && permitsPlainGrade(submission.shown, generation: submission.generation, in: store)
            && store.mutationGradeHold(of: submission.face.key, checked: false) == nil
    }

    private func send(_ submission: Submission, under admitted: SeerStore.PrimaryAuthority, in store: SeerStore) async -> SeerWriteResult {
        page = .saving(submission)
        store.history.recordAnswer(submission.envelope)
        return await store.client.perform(submission.envelope, whileLive: admitted.watch) {
            await self.proveReplay(submission, under: admitted, in: store)
        }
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
              let store, let admitted = store.primaryAuthority else { return nil }
        page = .saving(submission)
        message = nil
        writer = Task {
            let result = await store.client.retryMissing(submission.envelope, after: receipt, whileLive: admitted.watch) {
                await self.proveReplay(submission, under: admitted, in: store)
            }
            await receive(result, for: submission, in: store)
        }
        return writer
    }

    private func proveReplay(_ submission: Submission, under admitted: SeerStore.PrimaryAuthority, in store: SeerStore) async -> Bool {
        guard !Task.isCancelled, !ended else { return false }
        guard store.primaryAuthority == admitted else {
            message = "Live updates were interrupted, so the answer was not sent again."
            return false
        }
        if let hold = store.history.retirementHold {
            message = hold.reason
            return false
        }
        if submission.envelope.action.headRevision != nil { return true }
        guard await store.refreshLibrary() else {
            if !Task.isCancelled, !ended { message = store.readProblem }
            return false
        }
        guard !Task.isCancelled, !ended else { return false }
        guard store.primaryAuthority == admitted else {
            message = "Live updates were interrupted, so the answer was not sent again."
            return false
        }
        guard !shipGainedCheck, !shipLostCheck, let library = store.library.value else { return false }
        if submission.shown.revision != nil, !permitsPlainGrade(submission.shown, generation: submission.generation, in: store) {
            replayMismatch = true
            return false
        }
        guard ordered, head == .face(submission.face), submission.face.permitsPlainGrade(in: library) else {
            // The same key can now show other text or clear another card's slot, even without a local fact.
            if ordered, case let .face(shown) = head, shown.key == submission.face.key { replayMismatch = true }
            message = "The card changed. Check the original result."
            return false
        }
        if let hold = store.mutationGradeHold(of: submission.face.key, checked: false) {
            message = hold.reason
            return false
        }
        return true
    }

    private func awaiting(_ submission: Submission) -> Bool {
        page == .saving(submission) || page == .checking(submission)
    }

    private func receive(_ initial: SeerWriteResult, for submission: Submission, in store: SeerStore) async {
        store.history.settleAnswer(submission.envelope, with: initial)
        guard !Task.isCancelled, !ended, awaiting(submission) else { return }
        var result = initial
        if case let .checkLost(lookup) = result {
            // The answer stays unconfirmed under its own operation: it is never sent to another route, nor again in
            // other bytes. The learner may leave it, and the next card's own read decides how that card is graded.
            shipLostCheck = true
            result = lookup
        }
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
            store.history.settleAnswer(submission.envelope, with: result)
            recovery = nil
            guard !Task.isCancelled, !ended, awaiting(submission) else { return }
        }
        switch result {
        case .notSent:
            await finish(store, message: "Answer not sent.", revealing: (submission.shown, submission.generation))
        case .confirmed:
            done += 1
            rwkv?.request(in: store)
            await finish(store)
        case let .refused(receipt):
            let reason = receipt.status == "unauthorized" ? "Grade not saved. This session lacks permission." : receipt.outcome
            await finish(store, message: reason, revealing: (submission.shown, submission.generation))
        case .cardChanged:
            // Nothing was recorded and the operation stays refused: show the ship's current card. The back is not
            // reopened, since the revision it was shown with is stale.
            await finish(store, message: Self.cardChanged)
        case let .cardNotGradable(receipt):
            // The card stays in view in the ship's words, front first, and is not offered for grading at this revision.
            notGradable = submission.shown
            await finish(store, message: receipt.outcome)
        case let .receiptLimit(receipt):
            page = .receiptLimit(receipt)
            await store.finishDeferredHandoff()
        case .lookupUnavailable, .checkLost:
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
        guard self.visit == visit, page == presented, !ended, canLeaveUnconfirmed, case .unknown = page,
              let store else { return }
        page = .loading
        writer = Task { await finish(store, message: "The original answer may still be recorded. It was not counted here.") }
    }

    private func finish(_ store: SeerStore, message: String? = nil, revealing previous: (proof: Proof, generation: Int)? = nil) async {
        guard !ended, !Task.isCancelled else { return }
        self.message = message
        if let previous, let visit, proved == previous.proof, store.library.value?.queue.first != previous.proof.face.key,
           await store.refreshLibrary(), !Task.isCancelled, self.visit == visit, store.primaryAuthority != nil,
           permitsPlainGrade(previous.proof, generation: previous.generation, in: store) {
            presentations += 1
            page = .card(previous.proof.face, revealed: true, presentation: presentations)
            await store.finishDeferredHandoff()
            return
        }
        page = .loading
        await store.finishDeferredHandoff()
        guard !ended, !Task.isCancelled else { return }
        if visible {
            readHead(refreshQueue: true, revealing: previous)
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
        "\(done) \(done == 1 ? "card" : "cards") reviewed."
    }
}
