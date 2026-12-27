import AeroKit
import Observation

enum SeerMutationOutcome: Equatable, Sendable {
    case confirmed(SeerReceipt, refreshed: Bool)
    case refused(String)
    case unknown
    case notSent(String)
}

/// Why grades of the presented card wait for a library change, or for Seer's own update of the review order.
enum SeerGradeHold: Equatable, Sendable {
    /// A change that can move the review head is being sent, or its result read.
    case sending
    /// Its outcome is unknown, so it can still reach the ship and apply. Check result reads its receipt.
    case unconfirmed
    /// A prediction batch the store sends is on its way, or its receipt is being read (`SeerStore.submitPredictions`).
    case predictionsSending
    /// That batch's outcome is unknown, so it can still reach the ship and reorder the queue. Check result reads its
    /// receipt.
    case predictionsUnconfirmed
    case retirementSending, retirementUnconfirmed
    case assistantSending, assistantEdit

    var reason: String {
        switch self {
        case .sending: "Grading waits for your library change to finish. It can change which card comes next."
        case .unconfirmed:
            "Grading waits for your last library change. Seer can’t tell whether it ran, and if it did, another card may come first. Check its result to go on."
        case .predictionsSending: "Grading waits while Seer updates your review order. It can change which card comes next."
        case .predictionsUnconfirmed:
            "Grading waits for Seer’s last update to your review order. Seer can’t tell whether it reached your ship, and if it did, another card may come first. Check its result to go on."
        case .retirementSending: "Grading waits while Seer clears activity history."
        case .retirementUnconfirmed: "Grading waits for the result of Clear activity history. If it arrives later, it can invalidate your answer."
        case .assistantSending: "Grading waits while Seer sends the edit for this card."
        case .assistantEdit: "The assistant may still change this card. Check the edit before grading."
        }
    }
}

/// One intent for this module open. Leaving a sheet or a stack does not release it.
@MainActor @Observable
final class SeerLibraryMutations {
    private typealias Submission = SeerSubmittedForm

    private enum Destination {
        case review, question(String)
        indirect case sharing(SeerSource, Set<SeerProvider>)
    }

    private enum State {
        case idle(String?, until: Destination? = nil), awaitingReload(String), receiptLimit(String)
        case working(SeerAction, String), checking(Submission), unknown(Submission, String), ended
    }

    private var state = State.idle(nil)
    /// Forms whose outcome was unknown when the learner stopped waiting for them, and which can still move the head.
    /// Stop waiting releases the library for another change, not grades: each stays here until a receipt settles it.
    private var abandoned: [Submission] = []
    var outcomePresented = false
    private(set) var contentRevision = 0
    @ObservationIgnored private var worker: Task<SeerMutationOutcome, Never>?

    var pending: Bool {
        switch state {
        case .working, .checking, .unknown: true
        case .idle, .awaitingReload, .receiptLimit, .ended: false
        }
    }

    var unknown: Bool { if case .unknown = state { true } else { false } }
    var unconfirmedActivity: (operation: SeerOperationID, epoch: SeerEpoch)? {
        if case let .unknown(form, _) = state { (form.operation, form.epoch) } else { nil }
    }
    var unknownAssistantOperation: SeerOperationID? {
        if case let .unknown(form, _) = state, form.isAssistant { form.operation } else { nil }
    }
    var unknownInboxOperation: SeerOperationID? {
        if case let .unknown(form, _) = state, form.isInbox { form.operation } else { nil }
    }
    var sendingInboxApproval: Bool {
        if case let .working(.inbox(form), _) = state { form.approvalDigest != nil } else { false }
    }
    var requiresReload: Bool { if case .awaitingReload = state { true } else { false } }
    var needsSettings: Bool { if case .receiptLimit = state { true } else { false } }

    var outcomeMessage: String? {
        switch state {
        case let .idle(text, _): text
        case let .unknown(_, text), let .awaitingReload(text), let .receiptLimit(text): text
        case .working, .checking, .ended: nil
        }
    }

    /// What holds a grade of `card`, if anything. A plain grade, to a ship that does not check answers, grades the card
    /// it names whatever the head is when it arrives, so it waits for every form that can move the head until that
    /// form's outcome is known: one being sent or checked, one unconfirmed, and one the learner stopped waiting for. A
    /// checked grade cites the head's revision, and the ship refuses it in the event that would record it if the head
    /// has moved; it waits only while a form that can move it is being sent.
    func gradeHold(of card: CardKey, checked: Bool) -> SeerGradeHold? {
        switch state {
        case .ended: return nil
        case let .working(action, _):
            if !checked, action.assistantEditCard == card { return .assistantSending }
            if checked ? Self.canMoveCheckedHead(action, of: card) : action.movesReviewHead { return .sending }
        case let .checking(submission):
            if !checked, submission.holdsGrades { return .sending }
        case let .unknown(submission, _):
            if !checked, submission.holdsGrades { return .unconfirmed }
        case .idle, .awaitingReload, .receiptLimit: break
        }
        guard !checked, abandoned.contains(where: \.holdsGrades) else { return nil }
        switch state {
        case .idle, .receiptLimit, .unknown: return .unconfirmed
        case .working, .checking, .awaitingReload, .ended: return .sending
        }
    }

    private static func canMoveCheckedHead(_ action: SeerAction, of card: CardKey) -> Bool {
        switch action {
        // A prediction batch is the store's, never a learner's change being sent: it holds no checked grade.
        case .assistant, .settings, .answer, .rwkvPredictions, .newStack, .follow: false
        case let .inbox(form): form.approvalDigest != nil
        // These forms can enqueue a new head, even from another stack.
        case .newItem, .raiseItem, .reviewStack: true
        case let .deleteItem(stack, item): card.stack == stack && card.item == item
        case let .deleteStack(stack): card.stack == stack
        case let .copyStack(source): card.stack == source.name
        }
    }

    var message: String? {
        switch state {
        case let .awaitingReload(text): text + " Reload the library before making another change."
        case let .working(_, text): text
        case .checking: "Checking the original result…"
        case .idle, .unknown, .receiptLimit, .ended: outcomeMessage
        }
    }

    /// `chosen` is the stack, or card, the learner chose the command on (`SeerStore.submit`).
    func submit(_ action: SeerAction, chosen: SeerChoice?, settingsChoice: SeerSettingsChoice? = nil,
                assistantChoice: SeerAssistantChoice? = nil, inboxChoice: SeerInboxChoice? = nil,
                stillShown: @escaping @MainActor () -> Bool = { true }, in store: SeerStore) -> Task<SeerMutationOutcome, Never>? {
        switch state {
        case .idle, .receiptLimit: break
        case .working, .checking, .unknown, .awaitingReload, .ended: return nil
        }
        // A grade is the review's, and a prediction batch the store's: neither is a learner's library change.
        switch action {
        case .answer, .rwkvPredictions: return nil
        case .inbox, .assistant, .settings, .newStack, .deleteStack, .newItem, .deleteItem, .raiseItem, .reviewStack, .follow, .copyStack: break
        }
        let history = store.history
        let retiring = action == .settings(.retireOperationEpoch)
        let slot = Submission.Slot(action, provider: settingsChoice?.provider)
        // Recovery consumes this tap. Even a matching receipt is not consent to a new command.
        if let prior = history.retirement ?? (retiring ? history.forms.first : slot.flatMap { target in
            history.forms.first { $0.slot == target }
        }) {
            abandoned.removeAll { $0.operation == prior.operation && $0.epoch == prior.epoch }
            return check(prior, in: store)
        }
        guard history.retirementAdmission == nil else { return nil }
        if retiring { history.retirementAdmission = ObjectIdentifier(self) }
        state = .working(action, "Sending to Seer…")
        worker = Task {
            defer {
                if retiring, history.retirementAdmission == ObjectIdentifier(self) { history.retirementAdmission = nil }
            }
            return await send(action, chosen: chosen, settingsChoice: settingsChoice, assistantChoice: assistantChoice,
                              inboxChoice: inboxChoice, stillShown: stillShown, in: store)
        }
        return worker
    }

    /// Reads the original receipt of the unconfirmed form, or else of the first form the learner stopped waiting for
    /// that still holds grades. Nothing is sent.
    func check(in store: SeerStore) -> Task<SeerMutationOutcome, Never>? {
        let submission: Submission
        switch state {
        case let .unknown(pending, _): submission = pending
        case .idle, .receiptLimit:
            if let retirement = store.history.retirement {
                submission = retirement
            } else if let approval = store.history.forms.first(where: { $0.isInbox && $0.holdsGrades }) {
                abandoned.removeAll { $0.operation == approval.operation && $0.epoch == approval.epoch }
                submission = approval
            } else {
                guard !abandoned.isEmpty else { return nil }
                submission = abandoned.removeFirst()
            }
        case .awaitingReload:
            guard let retirement = store.history.retirement else { return nil }
            submission = retirement
        case .working, .checking, .ended: return nil
        }
        return check(submission, in: store)
    }

    /// Explicit recovery. A draft never receives this task as the result of pressing Send.
    func checkPrevious(_ form: SeerSubmittedForm, in store: SeerStore) -> Task<SeerMutationOutcome, Never>? {
        switch state {
        case .idle, .receiptLimit, .awaitingReload: break
        case let .unknown(current, _) where current.epoch == form.epoch && current.operation == form.operation: break
        case .unknown, .working, .checking, .ended: return nil
        }
        abandoned.removeAll { $0.operation == form.operation && $0.epoch == form.epoch }
        return check(form, in: store)
    }

    private func check(_ submission: Submission, in store: SeerStore) -> Task<SeerMutationOutcome, Never>? {
        // A previous open can finish its POST after this open first saw a miss. Only a GET
        // started after that 2xx can use the completed-response rule.
        let current = store.history.forms.first { $0.operation == submission.operation && $0.epoch == submission.epoch } ?? submission
        state = .checking(current)
        worker = Task { await lookup(current, in: store) }
        return worker
    }

    func stopWaiting() -> Bool {
        guard case let .unknown(submission, _) = state else { return false }
        if submission.holdsGrades { abandoned.append(submission) }
        let related = switch submission.action {
        case .assistant, .inboxRelated: true
        case let .form(form): form.readback == .related
        }
        if related { contentRevision += 1 }
        state = .awaitingReload(related
            ? "Seer cannot tell whether this action ran. Check its current state before submitting it again."
            : "Seer cannot tell whether this action ran. Check the related stack before submitting it again.")
        outcomePresented = false
        return true
    }

    func showReviewQueue() {
        if case .idle(_, .review) = state { state = .idle(nil) }
    }

    func showSharing(in sources: [SeerSource]) {
        guard case let .idle(_, .sharing(original, providers)) = state,
              sources.contains(where: { $0.sameAttachment(as: original) && $0.providers == providers }) else { return }
        state = .idle(nil)
    }

    func showQuestion(in questions: [SeerQuestion]) -> String? {
        guard case let .idle(_, .question(id)) = state, questions.contains(where: { $0.id == id }) else { return nil }
        state = .idle(nil)
        return id
    }

    func libraryReloaded() {
        if case let .awaitingReload(message) = state { state = .idle(message) }
    }

    func endScope() {
        state = .ended
        abandoned.removeAll()
        worker?.cancel()
        worker = nil
    }

    static func queuedCopyRisk(from source: StackKey, to destination: StackKey) -> String {
        "Cards queued in \(source.address) would stay due in \(destination.address) even after review."
    }

    /// Why `action` must not go to the ship as `library` has it, or nil. A delete or Review next names a card by the key
    /// its row is filed under, and the desk acts on whatever is filed there when the form arrives: a delete removes that
    /// row and the review slot under the key (`+delete-item`); Review next queues the row under the row's own name and
    /// author, replacing the slot under that name (`+add-review-item`); Start review makes the stack's review slots its
    /// rows, each under its own key, so it replaces every slot that has a row and drops every one that has none
    /// (`+review-stack`; desk `31c3f8f`, `app/seer.hoon:759–778,804–813`). An older desk's Add looks for its ID only among
    /// the rows, then files the new card in the slot under that ID as well (desk `47720e2`, `app/seer.hoon:2758–2777,
    /// 777–787,801–810`). A ship that grades plain writes a graded row back under the row's own name, not the key it is
    /// filed under (`47720e2`, `app/seer.hoon:789–798,812–843,2840–2892`). So a form goes only while its key still holds
    /// the card the learner chose (`shown`), the row stands for that card, no slot it would replace or remove holds
    /// another card, such as the publisher's card in a copy of a followed stack, or a card with no row, and, on a ship that
    /// grades plain, no other row's grade would be written over the card it adds.
    static func refusal(of action: SeerAction, shown: SeerItem?, in library: SeerLibrary) -> String? {
        switch action {
        case let .deleteItem(name, id), let .raiseItem(name, id):
            guard let stack = library.own[name], let row = stack.item(named: id) else { return "This card is no longer in your library." }
            if let shown, row != shown { return "This card changed since you chose it." }
            let card = CardKey(owner: library.our, stack: name, item: id)
            if let slot = stack.slots[id], slot != card {
                return "\(slot.address) is due under this card’s ID. Queueing or deleting this card would take it out of your review queue."
            }
            if case .raiseItem = action, stack.queueKey(of: row) != card {
                return "Review next would queue \(stack.queueKey(of: row).address), not this card."
            }
            return nil
        case let .reviewStack(name):
            guard let stack = library.own[name] else { return "This stack is no longer in your library." }
            for (id, slot) in stack.slots.sorted(by: { $0.key < $1.key }) {
                if slot != CardKey(owner: library.our, stack: name, item: id) {
                    return "\(slot.address) is due in this stack. Adding this stack would remove it from your review queue."
                }
                if stack.item(named: id) == nil {
                    return "\(slot.address) is due, but this stack has no card \(id.rawValue). Adding this stack would remove it from your review queue."
                }
            }
            for row in stack.cards where stack.queueKey(of: row) != CardKey(owner: library.our, stack: name, item: row.name) {
                return "Adding this stack would queue \(stack.queueKey(of: row).address) for card \(row.name.rawValue)."
            }
            return nil
        case let .newItem(name, id, _, _, _):
            guard let stack = library.own[name] else { return "This stack is no longer in your library." }
            if let slot = stack.slots[id], slot != CardKey(owner: library.our, stack: name, item: id) {
                return "\(slot.address) is due under this card’s ID. Adding this card would take it out of your review queue."
            }
            // A ship that checks answers refuses a grade of a row that holds another card's name (`31c3f8f`,
            // `lib/seer.hoon:442–466`); one that grades plain would write it over the card added here.
            if !library.headRevision.checksAnswers, let other = stack.cards.first(where: { $0.rowName == id && $0.name != id }) {
                return "Card \(other.name.rawValue)’s row holds the name \(id.rawValue). Grading card \(other.name.rawValue) on this ship would overwrite this card."
            }
            return nil
        case let .deleteStack(name):
            return library.own[name] == nil ? "This stack is no longer in your library." : nil
        case .inbox, .assistant, .settings, .answer, .rwkvPredictions, .newStack, .follow, .copyStack:
            return nil
        }
    }

    static let leftAnswerWait = "Not sent. Your last answer may still reach your ship. If this change arrives first, it could put another card ahead of the one you answered. Try again later."

    /// Whether a grade's lookup shows it can no longer apply: its receipt says what the ship did, or the ship cannot take
    /// it any more, its activity history being full or its epoch retired (desk `31c3f8f`, `app/seer.hoon:2586–2592`).
    static func settles(_ lookup: SeerWriteResult) -> Bool {
        switch lookup {
        case .confirmed, .refused, .cardChanged, .cardNotGradable, .receiptLimit: true
        case let .unknown(receipt): receipt?.isExpired == true
        case .notSent, .lookupUnavailable, .checkLost: false
        }
    }

    private func send(_ action: SeerAction, chosen: SeerChoice?, settingsChoice: SeerSettingsChoice?,
                      assistantChoice: SeerAssistantChoice?, inboxChoice: SeerInboxChoice?,
                      stillShown: @MainActor () -> Bool, in store: SeerStore) async -> SeerMutationOutcome {
        let retiring = action == .settings(.retireOperationEpoch)
        if retiring {
            if store.predictionOutstanding {
                if store.predictions == .unconfirmed { await store.checkPredictions()?.value }
                return await finish(.notSent("History not cleared. Check the last review order update before clearing its result."), in: store)
            }
            if let answer = store.history.plainAnswers.first ?? store.history.checkedAnswers.first {
                let result = await store.client.lookup(answer)
                store.history.settleAnswer(answer, with: result)
                let message = Self.settles(result)
                    ? "History not cleared. The previous answer can no longer arrive. Check your review before clearing history."
                    : "History not cleared. Your previous answer may still arrive."
                return await finish(.notSent(message), in: store)
            }
        }
        // A head-moving form cannot race a plain answer left unconfirmed, including one forwarded by an earlier open.
        let editCard = action.assistantEditCard
        if action.movesReviewHead || editCard != nil {
            for answer in store.history.plainAnswers where action.movesReviewHead || answer.action.isPlainAnswer(to: editCard) {
                let result = await store.client.lookup(answer)
                if case .ended = state { return .notSent("Seer closed before sending.") }
                guard Self.settles(result) else {
                    let reason = editCard == nil ? Self.leftAnswerWait : "Edit not sent. Your previous answer may still reach this card."
                    return await finish(.notSent(reason), in: store)
                }
                store.history.forgetPlainAnswer(answer)
            }
        }
        if let plan = inboxChoice?.plan {
            // A request receipt is not the end of the provider's edit. Read its status before checking the plan.
            for card in store.history.providerEdits.keys where plan.changes(card) {
                await store.checkAssistantEdit(of: card)
            }
        }

        let envelope: SeerEnvelope
        do {
            envelope = try await store.client.prepare(action)
        } catch {
            if case .ended = state { return .notSent("Seer closed before sending.") }
            if error is SeerDecodeError { await store.handleReadError(error) }
            return await finish(.notSent("Not sent. " + SeerStore.describe(error)), in: store)
        }

        switch action {
        case let .copyStack(key):
            // A remote subscription can change without a local primary fact. Read both stacks again; the desk still
            // cannot fence a change at delivery. The copy stands for the publication the learner confirmed it on: one
            // seen gone since, or published again under its name, is another.
            guard await store.refreshLibrary(), let library = store.settledLibrary else {
                return await finish(.notSent("Copy not sent. Reload the library before copying."), in: store)
            }
            guard key.owner != library.our, let source = library.followed[key],
                  case let .built(info) = source.header, info.owner == key.owner else {
                return await finish(.notSent("Copy not sent. This followed stack is unavailable."), in: store)
            }
            if let refusal = store.refusal(of: action, chosen: chosen, in: library) {
                return await finish(.notSent("Copy not sent. " + refusal), in: store)
            }
            let destination = StackKey(owner: library.our, name: key.name)
            guard library.own[key.name] == nil else {
                return await finish(.notSent("Copy not sent. Open your existing stack at \(destination.address) instead."), in: store)
            }
            guard source.queued.isEmpty else {
                return await finish(.notSent("Copy not sent. " + Self.queuedCopyRisk(from: key, to: destination)), in: store)
            }
        case .deleteItem, .raiseItem, .reviewStack, .deleteStack, .newItem:
            // The stack can be deleted and made again under its name, the card replaced under its key, or a slot taken,
            // between the learner's choice and now. Read the library again after preparation; the desk still cannot
            // fence a change between this read and delivery.
            guard await store.refreshLibrary(), let library = store.settledLibrary else {
                return await finish(.notSent("Not sent. Reload the library and try again."), in: store)
            }
            if let refusal = store.refusal(of: action, chosen: chosen, in: library) {
                return await finish(.notSent("Not sent. " + refusal), in: store)
            }
        case .follow(let ship, _) where ship == store.our:
            return await finish(.notSent("You cannot follow your own ship."), in: store)
        case .settings:
            guard let settingsChoice, settingsChoice.epoch == envelope.epoch,
                  (try? await settingsChoice.isCurrent(in: store)) == true, stillShown() else {
                contentRevision += 1
                return await finish(.notSent("Not sent. Review the current settings before trying again."), in: store)
            }
        case let .assistant(request) where inboxChoice == nil:
            guard let assistantChoice, assistantChoice.subject.epoch == envelope.epoch,
                  (try? await assistantChoice.matches(request, in: store)) == true,
                  (try? await store.client.assistantSubject(for: assistantChoice.chosen)) == assistantChoice.subject,
                  await store.refreshLibrary(), assistantChoice.isCurrent(for: request, in: store), stillShown(),
                  canSendAssistantRequest(editing: editCard, in: store) else {
                contentRevision += 1
                return await finish(.notSent("Not sent. Check the card, sources and current request before trying again."), in: store)
            }
        case .inbox, .assistant:
            guard let inboxChoice, inboxChoice.epoch == envelope.epoch,
                  (try? await inboxChoice.matches(action, in: store)) == true else {
                contentRevision += 1
                return await finish(.notSent("Not sent. Review the current Inbox item before trying again."), in: store)
            }
            if case let .inbox(form) = action, let digest = form.approvalDigest {
                guard let plan = inboxChoice.plan, plan.approvable, plan.digest == digest,
                      await store.refreshLibrary(), let library = store.settledLibrary,
                      plan.canApply(in: library) else {
                    contentRevision += 1
                    return await finish(.notSent("Not sent. The library no longer matches the changes you reviewed."), in: store)
                }
                if store.predictionOutstanding {
                    if store.predictions == .unconfirmed { await store.checkPredictions()?.value }
                    return await finish(.notSent("Not applied. Review the last update to the review order first."), in: store)
                }
                if !store.history.plainAnswers.isEmpty || store.history.providerEdits.keys.contains(where: plan.changes) {
                    return await finish(.notSent("Not applied. Check the earlier answer or card edit first."), in: store)
                }
            }
            guard inboxChoice.revision == contentRevision, stillShown(), !store.review.hasPendingIntent, store.history.forms.isEmpty else {
                return await finish(.notSent("Not sent. The Inbox form is no longer current."), in: store)
            }
        case .answer, .rwkvPredictions, .newStack, .follow:
            break
        }
        guard !Task.isCancelled, store.libraryWritesInScope else {
            return await finish(.notSent("The request was stopped before sending."), in: store)
        }
        let history = store.history
        let slot = Submission.Slot(action, provider: settingsChoice?.provider)
        if retiring {
            guard !store.predictionOutstanding, !store.review.hasPendingIntent, history.forms.isEmpty,
                  history.plainAnswers.isEmpty, history.checkedAnswers.isEmpty else {
                return await finish(.notSent("History not cleared. Another request still needs its result."), in: store)
            }
        } else if history.retirementHold != nil || store.hasOutstandingAssistantOrInboxForm || slot.map({ target in history.forms.contains { $0.slot == target } }) == true {
            return await finish(.notSent("Not sent. Another request still needs its result."), in: store)
        }

        // Only a form refused before any request existed is unsent. After dispatch the original receipt decides,
        // whatever the response or error was: an expired sign-in reported in place of a resend does not show that
        // the form failed to apply. The form is never sent again.
        var submission = Submission(envelope, slot: slot)
        history.forms.append(submission)
        do {
            guard let status = try await store.client.post(envelope) else {
                history.forget(submission)
                return await finish(.notSent("The request was stopped before sending."), in: store)
            }
            if (200..<300).contains(status) {
                submission.postCompleted = true
                if let index = history.forms.firstIndex(where: { $0.operation == submission.operation && $0.epoch == submission.epoch }) {
                    history.forms[index].postCompleted = true
                }
            }
        } catch {
            // A lost response leaves the form outstanding, including after this open ends.
        }
        return await lookup(submission, in: store)
    }

    private func canSendAssistantRequest(editing card: CardKey?, in store: SeerStore) -> Bool {
        guard !store.review.hasPendingIntent, store.history.forms.isEmpty else { return false }
        return !store.history.plainAnswers.contains { $0.action.isPlainAnswer(to: card) }
    }

    private func lookup(_ submission: Submission, in store: SeerStore) async -> SeerMutationOutcome {
        if case .ended = state { return .unknown }
        let result: SeerWriteResult
        do {
            result = try await submission.lookup(in: store.client)
        } catch {
            return retain(submission, message: "Seer cannot tell whether this action ran. " + SeerRequestProblem(error).message)
        }
        if case .ended = state { return .unknown }
        // The receipt budget stops ordinary forms, not retirement (desk `app/seer.hoon:2595–2598`).
        if case .receiptLimit = result, submission.isRetirement {
            if submission.postCompleted {
                store.history.forget(submission)
                return await finish(.refused("Not applied. The ship completed the request without recording this action."), in: store)
            }
            return retain(submission, message: "Activity history is full. Seer cannot tell whether your request to clear it arrived.")
        }
        if Self.settles(result) {
            store.history.forget(submission)
            if let card = submission.editCard {
                switch result {
                case .confirmed, .unknown:
                    // Expiry proves an old form cannot arrive now, not that it never started work.
                    store.history.providerEdits[card] = submission.operation
                default: break
                }
            }
        }
        // The epoch is part of a checked face's revision. A confirmed clear, including one elsewhere,
        // withdraws the revealed face; a miss does not say the epoch changed.
        if submission.isRetirement, !submission.retired, store.review.visit != nil, store.library.value?.headRevision.checksAnswers == true {
            switch result {
            case .confirmed: store.review.refresh()
            case let .unknown(receipt) where receipt?.isExpired == true: store.review.refresh()
            default: break
            }
        }
        switch result {
        case let .confirmed(receipt):
            if case let .form(form) = submission.action, form.readback == .library {
                if case .inbox = form {
                    store.review.primaryChanged(nil)
                    contentRevision += 1
                }
                state = .working(form, "Confirmed. Reloading the library…")
                let refreshed = await store.refreshLibrary()
                return await finish(.confirmed(receipt, refreshed: refreshed), confirmedForm: form, in: store)
            } else {
                contentRevision += 1
                if let id = receipt.acceptedQuestionID {
                    state = .idle("Request accepted. Check the card for progress.", until: .question(id))
                } else if case let .working(.assistant(.shareSource(source, providers)), _) = state {
                    state = .idle(receipt.outcome, until: .sharing(source, providers))
                } else {
                    state = .idle(receipt.outcome)
                }
                outcomePresented = false
                worker = nil
                await store.finishDeferredHandoff()
                return .confirmed(receipt, refreshed: false)
            }
        case let .refused(receipt):
            if case .form(.settings) = submission.action { contentRevision += 1 }
            if submission.isInbox || submission.isAssistant { contentRevision += 1 }
            return await finish(.refused(receipt.outcome), in: store)
        case let .receiptLimit(receipt):
            if submission.isInbox || submission.isAssistant { contentRevision += 1 }
            return await finish(.refused("Not applied. " + receipt.outcome), in: store, needsSettings: true)
        case let .unknown(receipt):
            // The desk commits receipt and effect in one event. A miss is conclusive only
            // after the bound POST completed, never after lost delivery or epoch retirement.
            if receipt?.isLookupMiss == true {
                if submission.postCompleted {
                    store.history.forget(submission)
                    if submission.isInbox || submission.isAssistant { contentRevision += 1 }
                    if case .form(.settings(.importAccount)) = submission.action {
                        return await finish(.refused("Not applied. Seer could not read those credentials. Check the complete value before trying again."), in: store)
                    }
                    if case .assistant("ask-card", _, _) = submission.action {
                        return await finish(.refused("Request not applied. Refresh the available models before trying again."), in: store)
                    }
                    if case .inboxRelated("request-change", _) = submission.action {
                        return await finish(.refused("Draft not created. Check the available models before trying again."), in: store)
                    }
                    return await finish(.refused("Not applied. The ship completed the request without recording this action."), in: store)
                }
                return retain(submission, message: "No result was found. Seer cannot tell whether this action ran.")
            }
            if receipt?.isExpired == true {
                var retired = submission
                retired.retired = true
                return retain(retired, message: "This activity history was cleared. Seer cannot tell whether this action ran.")
            }
            return retain(submission, message: receipt?.outcome ?? "The result does not match this request. Seer cannot tell whether this action ran.")
        case .notSent, .cardChanged, .cardNotGradable, .lookupUnavailable, .checkLost:
            // Grade results: a library form's receipt never reads as one, and nothing here settles the form.
            return retain(submission, message: "The result does not match this request. Seer cannot tell whether this action ran.")
        }
    }

    private func retain(_ submission: Submission, message: String) -> SeerMutationOutcome {
        if case .ended = state { return .unknown }
        state = .unknown(submission, message)
        outcomePresented = false
        worker = nil
        return .unknown
    }

    private func finish(_ outcome: SeerMutationOutcome, confirmedForm: SeerAction? = nil, in store: SeerStore,
                        needsSettings: Bool = false) async -> SeerMutationOutcome {
        if case .ended = state { return outcome }
        switch outcome {
        case let .confirmed(receipt, refreshed):
            let library = refreshed ? store.library.value : nil
            let message = confirmedForm.map { Self.outcome(of: receipt, for: $0, readBack: library) } ?? receipt.outcome
            let destination: Destination? = switch confirmedForm {
            case .newItem where receipt.effect == "committed": .review
            case let .deleteItem(stack, item) where receipt.effect == "committed" && library?.own[stack]?.item(named: item) == nil: .review
            case let .reviewStack(name) where library?.own[name].flatMap({ library?.reviewAdditions(in: $0) }) == 0: .review
            default: nil
            }
            state = refreshed ? .idle(message, until: destination) : .awaitingReload(message)
        case let .refused(message), let .notSent(message): state = needsSettings ? .receiptLimit(message) : .idle(message)
        case .unknown: preconditionFailure("An unconfirmed write must retain its envelope")
        }
        outcomePresented = false
        worker = nil
        await store.finishDeferredHandoff()
        return outcome
    }

    /// What a confirmed form did. The receipt says whether a card or stack changed: a form can succeed with moves alone
    /// (`effect` none), as deleting a card that is already gone does, and is still confirmed. The receipt tracks each row
    /// and whether it has a slot, not the slots themselves (desk `31c3f8f`, `lib/seer.hoon:655–674`), so it does not say
    /// whether the queue changed. Queue membership comes only from the library read back after it (`library`), in the
    /// order the ship serves, which fresh predictions can keep a queued card out of (`app/seer.hoon:142–159`).
    static func outcome(of receipt: SeerReceipt, for action: SeerAction, readBack library: SeerLibrary?) -> String {
        let changed = receipt.effect == "committed"
        switch action {
        case .follow:
            return "Follow requested. Check Shared for the stack."
        case let .deleteItem(name, id):
            guard changed else { return "Nothing changed. That card was already gone." }
            if library?.own[name]?.item(named: id) != nil { return "The card was deleted, but your library has a card with this ID again." }
            return receipt.outcome
        case let .raiseItem(name, id):
            guard let library else { return "Seer ran the request." }
            guard library.queue.contains(CardKey(owner: library.our, stack: name, item: id)) else {
                return "Seer ran the request, but the card isn’t in your review queue now."
            }
            return "The card is in your review queue."
        case let .reviewStack(name):
            guard let library, let stack = library.own[name] else { return "Seer ran the request." }
            let queued = stack.cards.filter { library.queue.contains(CardKey(owner: library.our, stack: name, item: $0.name)) }.count
            return "\(queued) of \(SeerHome.cards(stack.cards.count)) in this stack \(queued == 1 ? "is" : "are") in your review queue."
        case .copyStack:
            return changed ? receipt.outcome : "Nothing changed. Your library already had this copy."
        case .inbox, .assistant, .settings, .answer, .rwkvPredictions, .newStack, .newItem, .deleteStack:
            return receipt.outcome
        }
    }
}
