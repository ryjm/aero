import AeroKit
import Observation

/// A lookup and its readback target, not a form that can be sent. In particular a lookup
/// for an import or a sign-in carries neither the encoded body nor the learner's pasted text.
struct SeerSubmittedForm {
    enum Slot: Equatable {
        case provider(SeerProvider), maintenance(String)

        init?(_ action: SeerAction, provider: SeerProvider?) {
            guard case let .settings(settings) = action else { return nil }
            self = provider.map(Self.provider) ?? .maintenance(settings.route)
        }
    }

    enum Intent: Equatable {
        case form(SeerAction)
        // Recovery needs the receipt contract, never the message, excerpts, file, or question transcript.
        case assistant(route: String, acceptsNoChange: Bool, edit: CardKey?)
        case inboxRelated(route: String, acceptsNoChange: Bool)
    }

    let epoch: SeerEpoch
    let operation: SeerOperationID
    private let lookupRoute: ShipRoute
    let action: Intent
    let slot: Slot?
    var postCompleted = false
    var retired = false
    var isRetirement: Bool { action == .form(.settings(.retireOperationEpoch)) }
    var isAssistant: Bool { if case .assistant = action { true } else { false } }
    var isInbox: Bool {
        switch action { case .inboxRelated, .form(.inbox): true; default: false }
    }
    var editCard: CardKey? {
        if case let .assistant(_, _, card) = action { card } else { nil }
    }
    var holdsGrades: Bool {
        if case let .form(form) = action { form.movesReviewHead && !retired } else { false }
    }

    init(_ envelope: SeerEnvelope, slot: Slot?) {
        epoch = envelope.epoch
        operation = envelope.operation
        lookupRoute = envelope.lookupRoute
        self.slot = slot
        switch envelope.action {
        case let .inbox(form) where form.approvalDigest == nil:
            action = .inboxRelated(route: form.route, acceptsNoChange: form.acceptsSuccess(reason: "no-change", effect: "none"))
        case let .assistant(request) where envelope.action.isInboxCommand:
            action = .inboxRelated(route: request.route, acceptsNoChange: request.acceptsSuccess(reason: "no-change", effect: "none"))
        case let .assistant(request):
            action = .assistant(route: request.route, acceptsNoChange: request.acceptsSuccess(reason: "no-change", effect: "none"),
                                edit: envelope.action.assistantEditCard)
        case let .settings(.importAccount(provider, _)): action = .form(.settings(.importAccount(provider, credentials: "")))
        case let .settings(.submitLoginCode(id, _)): action = .form(.settings(.submitLoginCode(id: id, code: "")))
        case let .newItem(stack, id, _, _, _): action = .form(.newItem(stack: stack, id: id, title: "", front: "", back: ""))
        case let .newStack(id, _): action = .form(.newStack(id: id, title: ""))
        default: action = .form(envelope.action)
        }
    }

    func lookup(in client: SeerClient) async throws -> SeerWriteResult {
        let receipt = try await client.receipt(at: lookupRoute)
        switch action {
        case let .form(form): return receipt.result(for: form, epoch: epoch, operation: operation)
        case let .assistant(route, acceptsNoChange, _), let .inboxRelated(route, acceptsNoChange):
            return receipt.result(forAction: route, epoch: epoch, operation: operation) { reason, effect in
                effect == "none" && (reason == "ok" || (reason == "no-change" && acceptsNoChange))
            }
        }
    }
}

/// Native writes on this ship whose outcome is still needed. Closing a page cannot retract a dispatch.
@MainActor @Observable
final class SeerWriteHistory {
    private(set) var plainAnswers: [SeerEnvelope] = []
    private(set) var checkedAnswers: [SeerEnvelope] = []
    var batch: (envelope: SeerEnvelope, answered: Bool)?
    var dispatched: [SeerEpoch: Set<SeerOperationID>] = [:]
    var forms: [SeerSubmittedForm] = []
    /// A request receipt starts the provider's edit. Only a later question read can show the edit is over.
    var providerEdits: [CardKey: SeerOperationID] = [:]
    var retirementAdmission: ObjectIdentifier?
    var retirement: SeerSubmittedForm? { forms.first(where: \.isRetirement) }
    var retirementHold: SeerGradeHold? {
        if retirementAdmission != nil { return .retirementSending }
        return retirement == nil ? nil : .retirementUnconfirmed
    }

    func forget(_ form: SeerSubmittedForm) {
        forms.removeAll { $0.operation == form.operation && $0.epoch == form.epoch }
    }

    func recordAnswer(_ answer: SeerEnvelope) {
        if answer.action.headRevision == nil { plainAnswers.append(answer) } else { checkedAnswers.append(answer) }
    }

    func forgetPlainAnswer(_ answer: SeerEnvelope) {
        plainAnswers.removeAll { $0 == answer }
    }

    /// A miss cannot retract a forwarded answer. Only the first send can report definite non-dispatch;
    /// a replay refused by the transport returns the result of another lookup instead.
    func settleAnswer(_ answer: SeerEnvelope, with result: SeerWriteResult) {
        guard result == .notSent || SeerLibraryMutations.settles(result) else { return }
        if answer.action.headRevision == nil { forgetPlainAnswer(answer) } else { checkedAnswers.removeAll { $0 == answer } }
    }
}
