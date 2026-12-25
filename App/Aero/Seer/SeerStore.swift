import Foundation
import AeroKit
import Observation

enum SeerLoad<Value: Equatable & Sendable>: Equatable, Sendable {
    case loading
    case loaded(Value)
    case failed(String)

    var value: Value? {
        if case let .loaded(value) = self { return value }
        return nil
    }
}

/// Both snapshots and primary facts use one reader. A queue read must never
/// publish over a newer library, or stand in for a failed full snapshot.
@MainActor @Observable
final class SeerStore {
    let client: SeerClient
    let review: SeerReviewSession
    let history: SeerWriteHistory
    private(set) var library: SeerLoad<SeerLibrary> = .loading
    private(set) var due: Int?
    private(set) var readProblem: String?
    private(set) var feedProblem: String?
    private(set) var retryID = 0
    /// Grading needs a live primary watch: without one, a change to the shown card can go unseen.
    private(set) var primaryFeed = PrimaryFeed.connecting
    /// The primary subscription the current consumer follows, while one does. A form names it so the session
    /// refuses it unsent once that watch is not live: `primaryFeed` learns of a loss only when its event is consumed.
    @ObservationIgnored private(set) var primaryWatch: Subscription.ID?
    /// Advances with every change to the primary watch as this store follows it: established, rebound, interrupted,
    /// withdrawn or ended. A rebound watch keeps its subscription but is a new generation of it.
    @ObservationIgnored private var primaryGeneration = 0
    /// The generation whose own full read has been published: facts lost before that watch was established are in it.
    @ObservationIgnored private var reconciledGeneration: Int?

    enum PrimaryFeed { case connecting, watched, stopped }

    /// One generation of the primary watch, live as this store follows it and reconciled by a full read made under it.
    /// A send is admitted under one and goes out only while it is still the store's current one: the transport's own
    /// fence says only that the subscription is live, not that this store has heard so.
    struct PrimaryAuthority: Equatable, Sendable {
        let watch: Subscription.ID
        fileprivate let generation: Int
    }

    var primaryAuthority: PrimaryAuthority? {
        guard primaryFeed == .watched, let primaryWatch, reconciledGeneration == primaryGeneration else { return nil }
        return PrimaryAuthority(watch: primaryWatch, generation: primaryGeneration)
    }

    private let mutations = SeerLibraryMutations()
    /// What the store has seen of our stacks and cards and of the stacks we follow: a library command goes only for the
    /// lifetime it was chosen in.
    private let lineage = SeerLineage()

    var contentRevision: Int { mutations.contentRevision }
    var mutationPending: Bool { mutations.pending }
    var mutationUnknown: Bool { mutations.unknown }
    var unconfirmedActivity: (operation: SeerOperationID, epoch: SeerEpoch)? { mutations.unconfirmedActivity }
    var unknownAssistantOperation: SeerOperationID? { mutations.unknownAssistantOperation }
    var unknownInboxOperation: SeerOperationID? { mutations.unknownInboxOperation }
    var hasOutstandingAssistantOrInboxForm: Bool { history.forms.contains { $0.isAssistant || $0.isInbox } }
    var inboxWaitsForPreviousForm: Bool { !mutationPending && !history.forms.isEmpty }
    var inboxActionsDisabled: Bool { libraryActionsDisabled || !history.forms.isEmpty }
    var assistantWaitsForPreviousForm: Bool { !mutationPending && !history.forms.isEmpty }
    var assistantActionsDisabled: Bool { libraryActionsDisabled || !history.forms.isEmpty }
    var mutationMessage: String? { mutations.message }
    var pendingMutationAnnouncement: String? {
        guard !mutationFormPresented, !mutations.outcomePresented, mutations.outcomeMessage != nil else { return nil }
        return mutations.message
    }
    func didPresentMutationOutcome() { mutations.outcomePresented = true }
    func enterReview() { mutations.enterReview() }
    func showSharing(in sources: [SeerSource]) { mutations.showSharing(in: sources) }
    func showAcceptedQuestion(in questions: [SeerQuestion]) -> String? { mutations.showQuestion(in: questions) }
    /// What holds a grade of `card`: a library change (`SeerLibraryMutations.gradeHold`), or, for a plain grade, a
    /// prediction batch that can still reach the ship (`predictions`).
    func mutationGradeHold(of card: CardKey, checked: Bool) -> SeerGradeHold? {
        if let hold = history.retirementHold { return hold }
        if let hold = mutations.gradeHold(of: card, checked: checked) { return hold }
        guard !checked else { return nil }
        // An approval may have been forwarded by an earlier native open. Like any form that can move the head, it holds a
        // checked grade only while it is sent (`SeerLibraryMutations.gradeHold`); the ship refuses that grade if the head moved.
        if history.forms.contains(where: { $0.isInbox && $0.holdsGrades }) { return .unconfirmed }
        if history.forms.contains(where: { $0.editCard == card }) || history.providerEdits[card] != nil { return .assistantEdit }
        switch predictions {
        case .idle: return nil
        case .sending: return .predictionsSending
        case .unconfirmed: return .predictionsUnconfirmed
        }
    }
    var mutationNeedsSettings: Bool { mutations.needsSettings }
    var mutationFormPresented = false
    var mutationSheets: [UUID] = []

    private enum Feed: String { case tile = "/seertile", primary = "/seer-primary" }
    private enum Read { case predictions, queue, library }
    private enum Handoff { case native, deferred, opened }

    @ObservationIgnored private let openWeb: @MainActor () async -> Void
    @ObservationIgnored let webPage: NativeWebPage?
    @ObservationIgnored private var handoff: Handoff = .native
    @ObservationIgnored private var ended = false
    @ObservationIgnored private var reader: Task<Void, Never>?
    private var predictionDelivery: Task<Void, Never>?
    @ObservationIgnored private var pending: Read?
    @ObservationIgnored private var needsFullRetry = false
    @ObservationIgnored private var activeRead: Read?
    @ObservationIgnored private var staged: SeerLibrary?
    @ObservationIgnored private var tileRevision = 0
    @ObservationIgnored private var primaryGap: Int?
    @ObservationIgnored private var waiters: [CheckedContinuation<Bool, Never>] = []

    init(client: SeerClient, review: SeerReviewSession = SeerReviewSession(), history: SeerWriteHistory = SeerWriteHistory(),
         webPage: NativeWebPage? = nil, openWeb: @escaping @MainActor () async -> Void) {
        self.review = review
        self.client = client
        self.history = history
        self.openWeb = openWeb
        self.webPage = webPage
    }

    var our: Ship { client.our }

    var libraryWritesInScope: Bool { !ended && handoff == .native }
    var acceptsLibraryWrites: Bool { libraryWritesInScope && !review.hasPendingIntent && !mutations.requiresReload }

    /// The stack, or the card row in it, as the library last published has it: what a page shows now, whatever the
    /// store has heard since (`SeerLineage.publish`). A page takes this when it shows the stack, and its commands carry it.
    func choice(of stack: StackKey, row: SeerItem? = nil) -> SeerChoice { lineage.choice(of: stack, row: row) }
    /// One of our stacks, or a card row in it.
    func choice(of stack: StackName, row: SeerItem? = nil) -> SeerChoice { choice(of: StackKey(owner: our, name: stack), row: row) }

    /// Why `action`, chosen as `chosen`, must not go to the ship as `library` has it, or nil: the library refuses it
    /// (`SeerLibraryMutations.refusal`), or the stack or card the learner chose was seen gone or replaced since.
    func refusal(of action: SeerAction, chosen: SeerChoice?, in library: SeerLibrary) -> String? {
        SeerLibraryMutations.refusal(of: action, shown: chosen?.row, in: library) ?? chosen.flatMap { lineage.problem(with: $0) }
    }

    func assistantChoiceIsCurrent(_ chosen: SeerChoice) -> Bool {
        guard let stack = settledLibrary?.stack(chosen.stack), case let .built(info) = stack.header,
              info.owner == chosen.stack.owner, lineage.problem(with: chosen) == nil else { return false }
        guard let row = chosen.row else { return true }
        return stack.item(named: row.name) == row && stack.queueKey(of: row) == CardKey(owner: chosen.stack.owner, stack: chosen.stack.name, item: row.name)
    }

    /// `chosen` is the stack, or card, the learner chose the command on: a command goes only while the library still
    /// holds that stack in that lifetime and, for a card, that row. Without one, the stack the form names as the library
    /// last published has it.
    @discardableResult
    func submit(_ action: SeerAction, chosen: SeerChoice? = nil) -> Task<SeerMutationOutcome, Never>? {
        // A library sheet navigates or discards its draft on confirmation. Never give it a retirement receipt.
        guard !libraryActionsDisabled else { return nil }
        if case .settings = action { return nil }
        if case .assistant = action { return nil }
        if case .inbox = action { return nil }
        return mutations.submit(action, chosen: chosen ?? action.chosenStack(our: our).map { choice(of: $0) }, in: self)
    }

    @discardableResult
    func submit(_ action: SeerSettingsAction, for choice: SeerSettingsChoice,
                while stillShown: @escaping @MainActor () -> Bool = { true }) -> Task<SeerMutationOutcome, Never>? {
        guard acceptsLibraryWrites, !hasOutstandingAssistantOrInboxForm, stillShown(), choice.allows(action) else { return nil }
        return mutations.submit(.settings(action), chosen: nil, settingsChoice: choice, stillShown: stillShown, in: self)
    }

    @discardableResult
    func submit(_ action: SeerAssistantAction, for choice: SeerAssistantChoice,
                while stillShown: @escaping @MainActor () -> Bool) -> Task<SeerMutationOutcome, Never>? {
        guard !assistantActionsDisabled, choice.revision == contentRevision, stillShown() else { return nil }
        return mutations.submit(.assistant(action), chosen: choice.chosen, assistantChoice: choice, stillShown: stillShown, in: self)
    }

    @discardableResult
    func submitInbox(_ action: SeerAction, for choice: SeerInboxChoice,
                     while stillShown: @escaping @MainActor () -> Bool) -> Task<SeerMutationOutcome, Never>? {
        guard action.isInboxCommand, !inboxActionsDisabled, choice.revision == contentRevision, stillShown() else { return nil }
        return mutations.submit(action, chosen: nil, inboxChoice: choice, stillShown: stillShown, in: self)
    }

    @discardableResult
    func checkPreviousInboxRequest() -> Task<SeerMutationOutcome, Never>? {
        guard !ended, handoff != .opened, let previous = history.forms.first(where: \.isInbox) ?? history.forms.first else { return nil }
        return mutations.checkPrevious(previous, in: self)
    }

    @discardableResult
    func checkAssistantRequest() -> Task<SeerMutationOutcome, Never>? {
        guard !ended, handoff != .opened, let previous = history.forms.first else { return nil }
        return mutations.checkPrevious(previous, in: self)
    }

    /// A receipt settles delivery, not the provider job. An edit that still names this card can change its face
    /// after a plain answer's last read. Read all its questions, then the library; neither read stamps or grades.
    func checkAssistantEdit(of card: CardKey) async {
        if let form = history.forms.first(where: { $0.editCard == card }) {
            _ = await mutations.checkPrevious(form, in: self)?.value
        }
        guard !ended, let operation = history.providerEdits[card],
              let questions = try? await client.questions(about: card),
              questions.allSatisfy({ $0.mode != "edit" || $0.status == "answered" || $0.status == "failed" }),
              await refreshLibrary(), !ended, history.providerEdits[card] == operation else { return }
        history.providerEdits[card] = nil
    }

    /// A prediction batch the store sent that can still reach the ship: `sending` while it is sent and its receipt read,
    /// `unconfirmed` once its outcome stays unknown. Accepted, it makes the ship serve its order while fresh
    /// (`+all-reviews`, desk `31c3f8f`, `app/seer.hoon:2977–2985,5563–5567`), which can put another card first, and a ship
    /// that does not check answers grades the card a plain answer names whatever the head is when it arrives. So a plain
    /// grade waits for it until a receipt settles it, as for a library change that can move the head (`mutationGradeHold`).
    /// It is never sent again.
    enum PredictionsState: Equatable { case idle, sending, unconfirmed }
    var predictions: PredictionsState {
        guard history.batch != nil else { return .idle }
        return predictionDelivery == nil ? .unconfirmed : .sending
    }

    var predictionOutstanding: Bool { predictionDelivery != nil || history.batch != nil }

    func canPredict(from visit: UUID) -> Bool {
        !Task.isCancelled && libraryWritesInScope && review.visit == visit && webPage?.isCurrent() != false &&
            history.retirementHold == nil && !mutations.sendingInboxApproval && !history.forms.contains { $0.isInbox && $0.holdsGrades }
    }

    /// A review visit supplies inference; the module owns its single delivery.
    /// Neither the POST nor a missing receipt creates a learner intent.
    ///
    /// A plain answer that can still reach the ship grades the card it names whatever the head is when it arrives, and an
    /// accepted batch can put another card first. So no batch goes while an answer is pending, and none until a lookup,
    /// which sends nothing, settles each plain answer the learner left unconfirmed, as for a library change that can move
    /// the head (`SeerLibraryMutations`). A batch not sent is dropped; the loader runs again on the review's next request.
    func submitPredictions(_ batch: SeerPredictionBatch, from visit: UUID) -> Task<Void, Never>? {
        guard canPredict(from: visit), predictionDelivery == nil, history.batch == nil, !review.hasPendingIntent else { return nil }
        let delivery = Task {
            defer { predictionDelivery = nil }
            for answer in history.plainAnswers {
                let result = await client.lookup(answer)
                guard SeerLibraryMutations.settles(result) else { return }
                history.forgetPlainAnswer(answer)
                guard canPredict(from: visit) else { return }
            }
            guard let envelope = try? await client.prepare(.rwkvPredictions(batch)),
                  (try? await client.predictionsMatch(batch)) == true,
                  canPredict(from: visit), history.batch == nil, !review.hasPendingIntent, history.plainAnswers.isEmpty else { return }
            // No suspension between these checks, reserving the pair, and admission to the once-only send.
            guard history.dispatched[batch.epoch, default: []].insert(batch.operation).inserted else { return }
            history.batch = (envelope, answered: false)
            await settle(envelope, await client.deliver(predictions: envelope))
        }
        predictionDelivery = delivery
        return delivery
    }

    /// Reads the original receipt of the prediction batch whose outcome is unknown. Nothing is sent.
    @discardableResult
    func checkPredictions() -> Task<Void, Never>? {
        guard !ended, handoff != .opened, predictionDelivery == nil, let (envelope, answered) = history.batch else { return nil }
        let check = Task {
            defer { predictionDelivery = nil }
            let read = try? await client.readReceipt(envelope)
            await settle(envelope, read.flatMap { SeerClient.delivery(after: $0, answered: answered) } ?? .unknown(answered: answered))
        }
        predictionDelivery = check
        return check
    }

    private func settle(_ envelope: SeerEnvelope, _ delivery: SeerPredictionDelivery) async {
        // A lookup from a previous open may finish after another open settled the batch and sent the next one.
        func stillHeld() -> Bool {
            history.batch?.envelope.epoch == envelope.epoch && history.batch?.envelope.operation == envelope.operation
        }
        guard stillHeld() else { return }
        switch delivery {
        case .notSent:
            history.dispatched[envelope.epoch]?.remove(envelope.operation)
        case .settled: break
        case let .unknown(answered):
            if answered { history.batch?.answered = true }
            return
        case .accepted:
            // The ship serves the batch's order now: read it before a plain grade goes. The read is optional ordering.
            if !Task.isCancelled, !ended {
                let ready = await awaitCurrentSnapshot()
                if (ready && settledLibrary != nil) || (handoff == .deferred && library.value != nil) {
                    _ = await refresh(.predictions)
                }
            }
            guard stillHeld() else { return }
        }
        history.batch = nil
        await finishDeferredHandoff()
    }

    @discardableResult
    func checkMutation() -> Task<SeerMutationOutcome, Never>? {
        guard !ended, handoff != .opened else { return nil }
        return mutations.check(in: self)
    }

    func stopWaitingForMutation() {
        guard mutations.stopWaiting() else { return }
        enqueue(.library)
        if handoff == .deferred { Task { await finishDeferredHandoff() } }
    }

    private var hasRequiredRead: Bool {
        activeRead == .library || activeRead == .queue || pending == .library || pending == .queue
    }

    /// A known primary change may still be waiting for its ordered read.
    var settledLibrary: SeerLibrary? {
        guard !ended, handoff == .native, primaryGap == nil, !hasRequiredRead, readProblem == nil else { return nil }
        return library.value
    }

    func retry() {
        retryID += 1
        setPrimary(.connecting, watch: nil)
        if library.value == nil { library = .loading }
    }

    /// Pull to refresh. Without a live primary consumer a library read alone would show a library that
    /// nothing watches, so this restarts both feeds instead.
    func reload() async {
        if primaryFeed == .stopped {
            retry()
            return
        }
        await refreshLibrary()
    }

    func endScope() {
        ended = true
        primaryWatch = nil
        primaryGeneration += 1
        if history.retirementAdmission == ObjectIdentifier(mutations) { history.retirementAdmission = nil }
        mutations.endScope()
        predictionDelivery?.cancel()
        review.endScope()
        reader?.cancel()
        pending = nil
        for waiter in waiters { waiter.resume(returning: false) }
        waiters.removeAll()
    }

    func run() async {
        let id = retryID
        guard current(id) else { return }
        due = nil
        feedProblem = nil
        primaryGap = nil
        setPrimary(.connecting, watch: nil)
        // Subscribe before the snapshot and consume primary facts during it:
        // a GET superseded in flight must not establish an ordered head.
        async let tile = subscribe(.tile, id: id)
        async let primary = subscribe(.primary, id: id)
        let subscriptions = await (tile, primary)
        if let primary = subscriptions.1, current(id) { watchedPrimary(primary.id) }
        await withTaskGroup(of: Void.self) { group in
            if let primary = subscriptions.1 {
                group.addTask { await self.follow(.primary, subscription: primary, id: id) }
            }
            if current(id) { await refreshLibrary() }
            if current(id), library.value != nil {
                if let tile = subscriptions.0 {
                    group.addTask { await self.follow(.tile, subscription: tile, id: id) }
                }
            } else {
                group.cancelAll()
                // The primary consumer ends with this group, but its cleanup can wait on an unsubscribe. Say
                // so in this turn: until then a refresh must restart both feeds, not read a library nothing watches.
                primaryConsumerEnded(id)
                if let tile = subscriptions.0 { try? await client.access.unsubscribe(tile) }
            }
        }
    }

    private func current(_ id: Int) -> Bool {
        !ended && !Task.isCancelled && id == retryID && handoff != .opened
    }

    private func subscribe(_ feed: Feed, id: Int) async -> Subscription? {
        guard current(id) else { return nil }
        do {
            return try await client.access.subscribe(app: Term("seer"), path: ShipPath(feed.rawValue), ship: nil)
        } catch {
            if current(id) { await lost(feed, error: error) }
            return nil
        }
    }

    private func follow(_ feed: Feed, subscription: Subscription, id: Int) async {
        // However this consumer ends, including cancellation of the run that owns it, nothing watches the
        // feed afterwards. Only the current run's consumer may say so: an old one must not stop a replacement.
        defer { if feed == .primary { primaryConsumerEnded(id) } }
        guard await consume(feed, subscription: subscription, id: id, reconnectOnKick: true), current(id) else {
            try? await client.access.unsubscribe(subscription)
            return
        }
        // A kick ends this token. Keep the other feed connected while we
        // replace this one, then read across the gap after acknowledgment.
        try? await client.access.unsubscribe(subscription)
        let replacement = await subscribe(feed, id: id)
        if feed == .primary, let replacement, current(id) { watchedPrimary(replacement.id) }
        if feed == .primary, primaryGap == id {
            primaryGap = nil
            enqueue(.library)
        }
        guard let replacement else { return }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { _ = await self.consume(feed, subscription: replacement, id: id, reconnectOnKick: false) }
            let reconciled = feed == .primary ? await awaitCurrentSnapshot() : await refreshQueue()
            if !reconciled {
                group.cancelAll()
                if current(id) { await lost(feed) }
            }
        }
        try? await client.access.unsubscribe(replacement)
    }

    /// Returns true when the caller owns a reconnect. EOF, rejection, read
    /// errors and kicks on a replacement watch are terminal.
    private func consume(_ feed: Feed, subscription: Subscription, id: Int, reconnectOnKick: Bool) async -> Bool {
        guard current(id) else { return false }
        do {
            for try await event in subscription.events {
                guard current(id) else { return false }
                switch event {
                case .kick:
                    if feed == .primary {
                        setPrimary(.connecting, watch: nil)
                        review.primaryChanged(nil)
                        if reconnectOnKick { primaryGap = id }
                        enqueue(.library)
                    } else {
                        due = nil
                    }
                    if !reconnectOnKick { await lost(feed) }
                    return reconnectOnKick
                case .watchAck(_, .err):
                    await lost(feed)
                    return false
                case .interrupted:
                    // The session retired the channel carrying this watch: facts can be lost from now until
                    // the replacement is acknowledged, so answers pause and no earlier render proves a face.
                    if feed == .primary {
                        setPrimary(.connecting, watch: primaryWatch)
                        review.primaryChanged(nil)
                    }
                case .watchAck(_, .ok):
                    // The session rebound this watch on a new channel: facts sent before this
                    // acknowledgement can be lost. Read the whole library before any card grades again.
                    if feed == .primary {
                        watchedPrimary(subscription.id)
                        enqueue(.library)
                    }
                case let .fact(_, json, _):
                    switch feed {
                    case .tile:
                        due = try SeerTile(json).review
                        tileRevision += 1
                    case .primary:
                        let fact = try? await SeerPrimaryFact.isLong(json) ? client.primaryFact(json) : SeerPrimaryFact(json)
                        guard current(id) else { return false }
                        receivedPrimary(fact)
                    }
                case .pokeAck: break
                }
            }
            if current(id) { await lost(feed) }
        } catch {
            if current(id) { await lost(feed, error: error) }
        }
        return false
    }

    private func lost(_ feed: Feed, error: (any Error)? = nil) async {
        if feed == .tile { due = nil }
        feedProblem = "Live updates stopped. " + (error.map(Self.describe) ?? "Try again to reconnect.")
        if feed == .primary {
            setPrimary(.stopped, watch: nil)
            review.primaryStopped()
        }
        if let error, Self.incompatible(error) {
            await handleReadError(error)
        } else if feed == .tile, library.value != nil {
            enqueue(.queue)
        }
    }

    /// Facts sent before a new watch was established can be missing, so no earlier render proves a face.
    private func watchedPrimary(_ watch: Subscription.ID) {
        setPrimary(.watched, watch: watch)
        review.primaryChanged(nil)
    }

    private func setPrimary(_ feed: PrimaryFeed, watch: Subscription.ID?) {
        primaryFeed = feed
        primaryWatch = watch
        primaryGeneration += 1
    }

    private func primaryConsumerEnded(_ id: Int) {
        guard id == retryID, !ended, handoff != .opened, primaryFeed != .stopped else { return }
        setPrimary(.stopped, watch: nil)
        if feedProblem == nil { feedProblem = "Live updates stopped. Try again to reconnect." }
        review.primaryStopped()
    }

    /// Nil is a fact that could not be decoded: only a full read says what it changed.
    private func receivedPrimary(_ fact: SeerPrimaryFact?) {
        guard let fact, !needsFullRetry, var next = staged ?? library.value else {
            if let fact { lineage.hear(fact) }
            review.primaryChanged(nil)
            enqueue(.library)
            return
        }
        do {
            let members = try next.apply(fact)
            if activeRead == .library || pending == .library {
                lineage.hear(fact)
                review.primaryChanged(next, review: members)
                enqueue(.library)
                return
            }
            staged = next
            lineage.observe(next)
            review.primaryChanged(next, review: members)
            enqueue(.queue)
        } catch {
            lineage.hear(fact)
            review.primaryChanged(nil)
            enqueue(.library)
        }
    }

    @discardableResult func refreshLibrary() async -> Bool { await refresh(.library) }
    @discardableResult func refreshQueue() async -> Bool { await refresh(.queue) }

    /// Wait for a fact's ordered reconciliation without scheduling another GET.
    func awaitCurrentSnapshot() async -> Bool {
        guard !Task.isCancelled, !ended, handoff != .opened else { return false }
        if primaryGap == nil, !hasRequiredRead { return library.value != nil && readProblem == nil }
        return await withCheckedContinuation { waiters.append($0) }
    }

    private func refresh(_ read: Read) async -> Bool {
        guard !Task.isCancelled else { return false }
        return await withCheckedContinuation { enqueue(read, waiter: $0) }
    }

    private func enqueue(_ read: Read, waiter: CheckedContinuation<Bool, Never>? = nil) {
        guard !ended, handoff != .opened else {
            waiter?.resume(returning: false)
            return
        }
        if read == .predictions, hasRequiredRead || needsFullRetry || mutations.requiresReload {
            waiter?.resume(returning: false)
            return
        }
        if let waiter { waiters.append(waiter) }
        if pending != .library { pending = mutations.requiresReload ? .library : read }
        if reader == nil, primaryGap == nil { reader = Task { await drainReads() } }
    }

    private func drainReads() async {
        defer { reader = nil }
        while primaryGap == nil, let demand = pending {
            pending = nil
            let full = demand == .library || needsFullRetry || (staged == nil && library.value == nil)
            activeRead = full ? .library : demand
            let published = await readSnapshot(full: full)
            activeRead = nil
            needsFullRetry = full && !published
            if pending == nil {
                for waiter in waiters { waiter.resume(returning: published) }
                waiters.removeAll(keepingCapacity: true)
            }
        }
    }

    private func readSnapshot(full: Bool) async -> Bool {
        guard !ended, handoff != .opened else { return false }
        let generation = primaryGeneration
        let tileAtStart = tileRevision
        do {
            let loaded: SeerLibrary
            if !full {
                let ordered = try await client.queue()
                guard let base = staged ?? library.value else { return false }
                loaded = base.replacingQueue(ordered)
            } else {
                loaded = try await client.library()
            }
            guard !ended, handoff != .opened, !Task.isCancelled else { return false }
            lineage.observe(loaded)
            // If another fact arrived, only its subsequent ordered read can
            // publish. In particular, don't expose a transient head to Review.
            if pending == nil {
                staged = nil
                readProblem = nil
                library = .loaded(loaded)
                // The pages show this library now: their commands take its lifetimes, not those of facts heard later.
                lineage.publish()
                // A full read made wholly under the current watch has what facts that watch missed before it existed.
                if full, generation == primaryGeneration { reconciledGeneration = generation }
                if full { mutations.libraryReloaded() }
                if due != nil, tileRevision == tileAtStart { due = loaded.queue.count }
                review.libraryChanged(loaded)
            } else {
                // Not the current order, but evidence against a render proved before or during this read.
                review.orderedReplySuperseded(loaded)
                if full, pending != .library { staged = loaded }
            }
            return true
        } catch {
            guard !ended, handoff != .opened, !Task.isCancelled else { return false }
            // The queue read after an accepted batch is optional ordering, not a failed learner read, and no proof
            // waited on it: keep the proved face.
            if activeRead == .predictions { return false }
            // A newer read owns what is published, but this one was the reconciliation a proof waited on.
            if pending == nil { review.snapshotFailed(Self.describe(error)) } else { review.orderedReadFailed() }
            await handleReadError(error)
            return false
        }
    }

    func handleReadError(_ error: any Error) async {
        guard !ended, !Task.isCancelled, !(error is CancellationError), handoff != .opened else { return }
        let message = Self.describe(error)
        readProblem = message
        if Self.incompatible(error) {
            handoff = .deferred
            await finishDeferredHandoff()
        } else if library.value == nil {
            library = .failed(message)
        }
    }

    func finishDeferredHandoff() async {
        guard handoff == .deferred, !review.hasPendingIntent, !mutationPending,
              history.batch == nil, history.retirement == nil, !hasOutstandingAssistantOrInboxForm, !ended else { return }
        handoff = .opened
        await openWeb()
    }

    nonisolated private static func incompatible(_ error: any Error) -> Bool {
        SeerRequestProblem(error) == .format
    }

    nonisolated static func describe(_ error: any Error) -> String {
        if let form = error as? SeerFormError {
            switch form {
            case .unaddressableID: return "The ship’s form cannot address this ID."
            case .notOwner: return "This action is only available to the owner."
            }
        }
        return SeerRequestProblem(error).message
    }
}
