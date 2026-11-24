import Foundation
import AeroKit
import Observation

struct SeerReviewFace: Equatable {
    let key: CardKey
    let item: SeerItem
    let stackTitle: String
    let followedOwner: Ship?

    fileprivate init?(_ key: CardKey, in library: SeerLibrary) {
        guard let stack = library.stack(key.stackKey), let item = stack.item(named: key.item) else { return nil }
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
    }

    enum Page: Equatable {
        case loading, reconciling, empty, missing
        case unavailable(String)
        case card(SeerReviewFace, revealed: Bool)
        case preparing
        case saving(Submission)
        case unknown(Submission, SeerReceipt?)
        case receiptLimit(SeerReceipt)
    }

    private enum Head: Equatable {
        case empty, missing(CardKey), face(SeerReviewFace)

        init(_ library: SeerLibrary) {
            guard let key = library.queue.first else { self = .empty; return }
            self = SeerReviewFace(key, in: library).map(Self.face) ?? .missing(key)
        }
    }

    private(set) var page = Page.loading
    private(set) var message: String?
    private(set) var done = 0
    private(set) var remaining = 0
    private(set) var emptyReadFailed = false
    @ObservationIgnored private weak var store: SeerStore?
    @ObservationIgnored private var reader: Task<Void, Never>?
    @ObservationIgnored private var writer: Task<Void, Never>?
    @ObservationIgnored private var visit: UUID?
    @ObservationIgnored private var recovery: Task<SeerWriteResult, Never>?
    @ObservationIgnored private let now: @MainActor () -> ContinuousClock.Instant
    @ObservationIgnored private let pause: @MainActor (Duration) async throws -> Void
    @ObservationIgnored private var gradeAfter: ContinuousClock.Instant?
    @ObservationIgnored private var ended = false
    private var ordered = false
    private var head = Head.empty
    private var renderMismatch = false
    @ObservationIgnored private var proved: SeerReviewFace?
    @ObservationIgnored private var faceGeneration = 0
    @ObservationIgnored private var snapshotRevision = 0

    init(now: @escaping @MainActor () -> ContinuousClock.Instant = { .now },
         pause: @escaping @MainActor (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) {
        self.now = now
        self.pause = pause
    }

    private var visible: Bool { visit != nil }

    var canGrade: Bool {
        guard ordered, case let .card(face, true) = page, face.key.item.isFormAddressable,
              store?.mutationPending == false else { return false }
        return proved == face
    }

    var canLeaveUnconfirmed: Bool {
        guard case let .unknown(submission, receipt?) = page, submission.envelope.canReplay(after: receipt) else { return false }
        return renderMismatch || (ordered && head != .face(submission.face))
    }

    var hasPendingIntent: Bool {
        switch page {
        case .preparing, .saving, .unknown: true
        default: false
        }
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
        // Cancellation cannot retract an admitted POST.
    }

    /// Keep the card on screen while an unordered fact is reconciled. A
    /// successful snapshot can reuse its render only if the entire face agrees.
    func snapshotInvalidated() {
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

    func snapshotFailed(_ reason: String) {
        ordered = false
        proved = nil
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
        } else if page != .reconciling {
            return
        }
        guard visible, !hasPendingIntent, page != .loading else { return }
        if case .receiptLimit = page { return }
        readHead(refreshQueue: false)
    }

    func refresh() {
        guard !hasPendingIntent else { return }
        readHead(refreshQueue: true)
    }

    private func readHead(refreshQueue: Bool, revealing previous: SeerReviewFace? = nil) {
        guard visible, !ended, let store else { return }
        reader?.cancel()
        page = .loading
        proved = nil
        emptyReadFailed = false
        reader = Task {
            if refreshQueue, !(await store.refreshQueue()) {
                if !Task.isCancelled { page = .unavailable(store.readProblem ?? "Could not load the review queue.") }
                return
            }
            guard !Task.isCancelled else { return }
            if case .missing = head, !(await store.refreshLibrary()) {
                if !Task.isCancelled { page = .unavailable(store.readProblem ?? "Could not load this card.") }
                return
            }
            guard !Task.isCancelled, ordered else { return }
            switch head {
            case .empty: page = .empty
            case .missing: page = .missing
            case let .face(face):
                let generation = faceGeneration
                do {
                    let rendered = try await store.client.renderedHead()
                    guard !Task.isCancelled else { return }
                    guard ordered, faceGeneration == generation else {
                        page = .unavailable("The review queue changed. Refresh to see the current card.")
                        return
                    }
                    if rendered == .missing { page = .missing; return }
                    guard rendered == .card(face.key) else {
                        page = .unavailable("The review queue changed. Refresh to see the current card.")
                        return
                    }
                    proved = face
                    page = .card(face, revealed: face == previous)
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
        guard self.visit == visit, page == presented, case let .card(face, revealed) = page else { return }
        gradeAfter = revealed ? nil : now() + .milliseconds(400)
        page = .card(face, revealed: !revealed)
    }

    @discardableResult
    func grade(_ grade: SeerGrade, from presented: Page, visit: UUID) -> Task<Void, Never>? {
        guard self.visit == visit, page == presented, canGrade, case let .card(face, true) = page,
              let gradeAfter, now() >= gradeAfter, let store else { return nil }
        renderMismatch = false
        let generation = faceGeneration
        page = .preparing
        message = nil
        writer = Task {
            do {
                let envelope = try await store.client.prepare(.answer(face.key, grade))
                guard !Task.isCancelled else { return }
                guard await store.awaitCurrentSnapshot() else {
                    await finish(store, message: "Answer not sent. \(store.readProblem ?? "The current queue could not be confirmed.")")
                    return
                }
                guard !Task.isCancelled else { return }
                guard ordered, generation == faceGeneration, proved == face, head == .face(face) else {
                    await finish(store, message: "The card changed. No answer was sent.")
                    return
                }
                let submission = Submission(face: face, envelope: envelope)
                page = .saving(submission)
                let result = await store.client.perform(envelope) { await self.proveReplay(submission, in: store) }
                await receive(result, for: submission, in: store)
            } catch {
                guard !Task.isCancelled else { return }
                page = .loading
                await store.handleReadError(error)
                guard !Task.isCancelled else { return }
                await finish(store, message: "Answer not sent. \(SeerStore.describe(error))", revealing: face)
            }
        }
        return writer
    }

    func checkResult() {
        guard visible, !ended, case let .unknown(submission, _) = page, let store else { return }
        message = nil
        page = .saving(submission)
        writer = Task {
            let result = await store.client.lookup(submission.envelope)
            await receive(result, for: submission, in: store)
        }
    }

    @discardableResult
    func resendMissingGrade() -> Task<Void, Never>? {
        guard visible, !ended, case let .unknown(submission, receipt?) = page,
              submission.envelope.canReplay(after: receipt), let store else { return nil }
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

    /// A miss proves nothing about the current card. Check the resolved face
    /// and a ship render *after* the receipt GET, for both kinds of replay.
    private func proveReplay(_ submission: Submission, in store: SeerStore) async -> Bool {
        guard !Task.isCancelled, !ended else { return false }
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
            renderMismatch = rendered != .card(submission.face.key)
            if renderMismatch { message = "The card changed. Check the original result." }
            return !renderMismatch
        } catch {
            guard !ended, !Task.isCancelled else { return false }
            message = SeerStore.describe(error)
            await store.handleReadError(error)
            return false
        }
    }

    private func receive(_ initial: SeerWriteResult, for submission: Submission, in store: SeerStore) async {
        guard !Task.isCancelled, !ended, page == .saving(submission) else { return }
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
            guard !Task.isCancelled, !ended, page == .saving(submission) else { return }
        }
        switch result {
        case .notSent:
            await finish(store, message: "Answer not sent.", revealing: submission.face)
        case .confirmed:
            done += 1
            await finish(store)
        case let .refused(receipt):
            await finish(store, message: receipt.outcome, revealing: submission.face)
        case let .postRejected(problem):
            await finish(store, message: problem.message, revealing: submission.face)
        case let .lookupFailed(problem):
            message = problem.message
            page = .unknown(submission, nil)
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
    func reviewAfterExpiry() {
        guard visible, !ended, case let .unknown(_, receipt) = page, receipt?.isExpired == true,
              let store else { return }
        page = .loading
        writer = Task { await finish(store) }
    }

    func leaveUnconfirmed() {
        guard visible, !ended, canLeaveUnconfirmed, let store else { return }
        page = .loading
        writer = Task { await finish(store, message: "The original answer may still be recorded. It was not counted here.") }
    }

    private func finish(_ store: SeerStore, message: String? = nil, revealing face: SeerReviewFace? = nil) async {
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
