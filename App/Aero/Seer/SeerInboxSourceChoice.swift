import Foundation

/// Existing-source routes select by context ID alone. Check its full detailed row in the operator namespace.
struct SeerInboxSourceSlot: Equatable, Sendable {
    let scope: SeerSource.Scope
    let source: SeerSource?

    @MainActor func matches(_ action: SeerAction, in store: SeerStore, scope parent: SeerSource.Scope) async throws -> Bool {
        guard scope == parent, case let .assistant(command) = action else { return false }
        if case .stack = scope { return false }
        if case .addSource(_, .localFile, _) = command { return false }
        return try await SeerSourceChoice.matches(command, source: source, scope: scope, in: store)
    }
}

/// The parent that presented a source control also owns its submission and receipt.
enum SeerPresentedSourceChoice {
    case assistant(SeerSourceChoice)
    case inbox(SeerInboxChoice, SeerInboxSourceSlot)

    var scope: SeerSource.Scope {
        switch self {
        case let .assistant(choice): choice.scope
        case let .inbox(_, slot): slot.scope
        }
    }

    var source: SeerSource? {
        switch self {
        case let .assistant(choice): choice.source
        case let .inbox(_, slot): slot.source
        }
    }

    var revision: Int {
        switch self {
        case let .assistant(choice): choice.revision
        case let .inbox(parent, _): parent.revision
        }
    }

    var isInbox: Bool {
        if case .inbox = self { return true }
        return false
    }

    func selecting(_ source: SeerSource?, revision: Int) -> Self {
        switch self {
        case let .assistant(choice):
            return .assistant(SeerSourceChoice(chosen: choice.chosen, revision: revision, subject: choice.subject, source: source))
        case let .inbox(parent, slot):
            return .inbox(parent, SeerInboxSourceSlot(scope: slot.scope, source: source))
        }
    }

    @MainActor func parentIsCurrent(in store: SeerStore) -> Bool {
        switch self {
        case let .assistant(choice): store.assistantChoiceIsCurrent(choice.chosen)
        case let .inbox(parent, _): store.contentRevision == parent.revision
        }
    }

    @MainActor func actionsDisabled(in store: SeerStore) -> Bool {
        isInbox ? store.inboxActionsDisabled : store.assistantActionsDisabled
    }

    @discardableResult @MainActor func submit(_ action: SeerAssistantAction, in store: SeerStore,
                                              while shown: @escaping @MainActor () -> Bool) -> Task<SeerMutationOutcome, Never>? {
        switch self {
        case let .assistant(choice): store.submit(action, for: .source(choice), while: shown)
        case let .inbox(parent, slot): store.submitInbox(.assistant(action), for: parent.source(slot), while: shown)
        }
    }
}
