import AeroKit
import Foundation
import Observation

/// The profile, provider account and eligible source versions shown with a request. An unselected source is
/// still part of the decision: the desk enumerates all applicable sources when it builds the packet.
struct SeerQuestionInputs: Equatable, Sendable {
    let model: SeerModel
    let account: SeerAccountSlot?
    let eligible: [SeerSource]

    init(model: SeerModel, account: SeerAccountSlot?, sources: [SeerSource]) {
        self.model = model
        self.account = account
        eligible = sources.filter { $0.active && $0.providers.contains(model.provider) }
    }

    func hasVersions(ownedBy our: Ship) -> Bool {
        hasEntityRef(model.projection, kind: "model", id: model.id, owner: our) &&
            eligible.allSatisfy { $0.hasDetailVersion(ownedBy: our) } && Set(eligible.map(\.id)).count == eligible.count
    }

    @MainActor func matches(card: CardKey, in store: SeerStore) async throws -> Bool {
        guard hasVersions(ownedBy: store.our) else { return false }
        async let models = store.client.models()
        async let accounts = store.client.accountSlots()
        async let sources = store.client.sources(for: card)
        let (catalog, slots, current) = try await (models, accounts, sources)
        return catalog.filter { $0.id == model.id } == [model] && slots[model.provider] == account &&
            SeerQuestionInputs(model: model, account: account, sources: current).eligible == eligible
    }
}

/// Keep text on the target it was written for. Polling may discover another profile, credential or source
/// under the same ID. Even if the original comes back, the draft does not silently follow it there.
@MainActor @Observable final class SeerQuestionDraft {
    private(set) var text = ""
    private(set) var generation = 0
    private var inputs: SeerQuestionInputs?
    private(set) var changed = false
    private var submittedGeneration: Int?
    var submitted: Bool { submittedGeneration == generation }

    func write(_ value: String, for inputs: SeerQuestionInputs?) {
        guard value != text else { return }
        if value.isEmpty || text.isEmpty {
            self.inputs = value.isEmpty ? nil : inputs
            changed = false
        }
        text = value
        generation += 1
    }

    func observe(_ inputs: SeerQuestionInputs?) {
        if !text.isEmpty, self.inputs != inputs { changed = true }
    }

    /// A model button, unlike a poll, explicitly chooses a new recipient for the draft.
    func choose(_ inputs: SeerQuestionInputs?) {
        guard !text.isEmpty, !changed, self.inputs != inputs else { return }
        self.inputs = inputs
        generation += 1
    }

    func optionsChanged() { generation += 1 }

    func permits(_ inputs: SeerQuestionInputs) -> Bool { !changed && self.inputs == inputs }

    func submit(_ choice: SeerQuestionChoice, from generation: Int, in store: SeerStore,
                while shown: @escaping @MainActor () -> Bool) -> Task<SeerMutationOutcome, Never>? {
        guard !submitted, self.generation == generation, let inputs = choice.inputs, permits(inputs),
              case let .askCard(_, _, _, message, _, _, _) = choice.action, text == message,
              let task = store.submit(choice.action, for: .question(choice), while: shown) else { return nil }
        submittedGeneration = generation
        return task
    }

    func finished(_ result: SeerMutationOutcome, generation: Int) {
        guard submittedGeneration == generation, self.generation == generation else { return }
        switch result {
        case .confirmed: write("", for: nil)
        case .notSent: submittedGeneration = nil
        case .refused, .unknown: break // Recovery or refusal does not mint a second consent for a paid request.
        }
    }
}

/// A sheet's first subject read completes the library choice. It does not rebind on a later poll,
/// a receipt-driven reload, or a trip to the background.
enum SeerAssistantSubjectPin: Equatable {
    case unread, pinned(SeerAssistantSubject), replaced

    var subject: SeerAssistantSubject? {
        if case let .pinned(subject) = self { return subject }
        return nil
    }

    mutating func accept(_ observed: SeerAssistantSubject) -> Bool {
        switch self {
        case .unread: self = .pinned(observed); return true
        case let .pinned(first) where first == observed: return true
        case .pinned, .replaced: self = .replaced; return false
        }
    }
}

struct SeerQuestionChoice: Equatable, Sendable {
    let chosen: SeerChoice
    let revision: Int
    let subject: SeerAssistantSubject
    let action: SeerAssistantAction
    let inputs: SeerQuestionInputs?

    @MainActor func permitsCurrentSlot(_ action: SeerAssistantAction, in store: SeerStore) -> Bool {
        let editing: Bool = switch action {
        case let .askCard(_, mode, _, _, _, _, _): mode == "edit"
        case let .retryQuestion(q): q.mode == "edit"
        default: false
        }
        guard editing else { return true }
        // Applying the provider edit rewrites an occupied review slot on either desk.
        guard chosen.stack.owner == store.our, let row = chosen.row,
              let stack = store.settledLibrary?.stack(chosen.stack) else { return false }
        let card = CardKey(owner: store.our, stack: chosen.stack.name, item: row.name)
        return stack.slots[row.name].map { $0 == card } ?? true
    }

    @MainActor func matches(_ action: SeerAssistantAction, in store: SeerStore) async throws -> Bool {
        guard self.action == action, action.permits(store.our), action.isFormAddressable,
              permitsCurrentSlot(action, in: store), let row = chosen.row else { return false }
        let card = CardKey(owner: chosen.stack.owner, stack: chosen.stack.name, item: row.name)
        switch action {
        case let .askCard(target, _, model, prompt, selected, total, excerpt):
            guard target == card, let inputs, inputs.model == model,
                  !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  (1024...131072).contains(total), (1...131072).contains(excerpt),
                  Set(selected).count == selected.count, Set(selected).isSubset(of: Set(inputs.eligible.map(\.id))) else { return false }
            return try await inputs.matches(card: card, in: store)
        case let .retryQuestion(q), let .deleteQuestion(q), let .cancelQuestion(q, _):
            guard q.owner == card.owner.name, q.stack == card.stack.rawValue, q.card == card.item.rawValue,
                  hasEntityRef(q.projection, kind: "question", id: q.id, owner: store.our) else { return false }
            switch action {
            case .retryQuestion:
                guard q.status == "failed", let inputs, inputs.model.id == q.modelID,
                      try await inputs.matches(card: card, in: store) else { return false }
            case .deleteQuestion: guard q.status == "failed" else { return false }
            case .cancelQuestion: guard q.work?.cancellable == true else { return false }
            default: return false
            }
            let questions = try await store.client.questions(about: card)
            return questions.filter { $0.id == q.id } == [q]
        default: return false
        }
    }
}

func hasEntityRef(_ projection: JSONValue, kind: String, id: String, owner: Ship, scope: String = "root") -> Bool {
    guard let ref = try? SeerCursor(projection).field("ref"),
          (try? ref.field("incarnation").count()) != nil, (try? ref.field("content_revision").count()) != nil else { return false }
    return (try? ref.field("kind").string()) == kind && (try? ref.field("id").string()) == id &&
        (try? ref.field("owner").string()) == owner.name && (try? ref.field("scope").string()) == scope &&
        (try? ref.field("present").bool()) == true
}
