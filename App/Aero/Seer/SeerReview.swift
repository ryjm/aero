import Foundation
import AeroKit
import Observation

struct SeerReviewFace: Equatable {
    let key: CardKey
    let item: SeerItem
    let origin: String

    fileprivate init?(_ key: CardKey, in library: SeerLibrary) {
        guard let stack = library.stack(key.stackKey), let item = stack.items[key.item] else { return nil }
        self.key = key
        self.item = item
        origin = key.owner == library.our ? stack.title : "\(stack.title) · \(key.owner.name)"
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
    @ObservationIgnored private var visible = false
    @ObservationIgnored private var ended = false
    @ObservationIgnored private var head = Head.empty
    @ObservationIgnored private var headRevision = 0

    var hasPendingIntent: Bool {
        switch page {
        case .preparing, .saving, .unknown: true
        default: false
        }
    }

    func enter(_ store: SeerStore) {
        guard !ended else { return }
        self.store = store
        visible = true
        if !hasPendingIntent { refresh() }
    }

    func leave() {
        visible = false
        reader?.cancel()
        if !hasPendingIntent {
            page = .loading
            message = nil
            done = 0
        }
    }

    func endScope() {
        ended = true
        visible = false
        reader?.cancel()
        writer?.cancel()
        // Cancellation cannot retract an admitted POST.
    }

    /// A primary fact has no ordered head. Invalidate the old proof before
    /// waiting for the snapshot, including an intent still reading its epoch.
    func snapshotInvalidated() {
        headRevision += 1
        guard visible, !ended, !hasPendingIntent, page != .empty else { return }
        reader?.cancel()
        page = .reconciling
    }

    func snapshotFailed(_ reason: String) {
        if page == .reconciling { page = .unavailable(reason) }
        if page == .empty { emptyReadFailed = true }
    }

    func libraryChanged(_ library: SeerLibrary) {
        guard !ended else { return }
        remaining = library.queue.count
        let next = Head(library)
        if head != next {
            head = next
            headRevision += 1
        } else if page != .reconciling {
            return
        }
        guard visible, !hasPendingIntent, page != .loading else { return }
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
            guard !Task.isCancelled else { return }
            switch head {
            case .empty: page = .empty
            case .missing: page = .missing
            case let .face(face):
                let revision = headRevision
                do {
                    let rendered = try await store.client.renderedHead()
                    guard !Task.isCancelled else { return }
                    guard headRevision == revision, rendered == face.key else {
                        page = .unavailable("The review queue changed. Refresh to see the current card.")
                        return
                    }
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

    func flip() {
        guard case let .card(face, revealed) = page else { return }
        page = .card(face, revealed: !revealed)
    }

    @discardableResult
    func grade(_ grade: SeerGrade) -> Task<Void, Never>? {
        guard visible, !ended, case let .card(face, true) = page, let store else { return nil }
        let revision = headRevision
        page = .preparing
        message = nil
        writer = Task {
            do {
                let envelope = try await store.client.prepare(.answer(face.key, grade))
                guard !Task.isCancelled else { return }
                guard revision == headRevision else {
                    await finish(store, message: "The card changed. No answer was sent.")
                    return
                }
                let submission = Submission(face: face, envelope: envelope)
                page = .saving(submission)
                let result = await store.client.perform(envelope) { await self.canResend(revision: revision) }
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
            let refreshed = await store.refreshLibrary()
            guard !Task.isCancelled, !ended else { return }
            guard refreshed, head == .face(submission.face) else {
                message = refreshed ? "The card changed. Check the original result." : store.readProblem
                page = .unknown(submission, receipt)
                return
            }
            let revision = headRevision
            do {
                let rendered = try await store.client.renderedHead()
                guard !Task.isCancelled, !ended else { return }
                guard rendered == submission.face.key, headRevision == revision else {
                    message = "The card changed. Check the original result."
                    page = .unknown(submission, receipt)
                    return
                }
                let result = await store.client.retryMissing(submission.envelope, after: receipt) {
                    await self.canResend(revision: revision)
                }
                await receive(result, for: submission, in: store)
            } catch {
                guard !Task.isCancelled, !ended else { return }
                await store.handleReadError(error)
                message = SeerStore.describe(error)
                page = .unknown(submission, receipt)
            }
        }
        return writer
    }

    private func canResend(revision: Int) -> Bool { !ended && revision == headRevision }

    private func receive(_ result: SeerWriteResult, for submission: Submission, in store: SeerStore) async {
        guard !Task.isCancelled, !ended, page == .saving(submission) else { return }
        switch result {
        case .notSent:
            await finish(store, message: "Answer not sent.", revealing: submission.face)
        case .confirmed:
            done += 1
            await finish(store)
        case let .refused(receipt):
            await finish(store, message: receipt.outcome, revealing: submission.face)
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
