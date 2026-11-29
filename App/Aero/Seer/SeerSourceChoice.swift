import Foundation

/// A source form stands for the stack or card as it was shown. Existing-source routes name only an ID on the wire.
struct SeerSourceChoice: Equatable, Sendable {
    let chosen: SeerChoice
    let revision: Int
    let subject: SeerAssistantSubject
    let source: SeerSource?

    var scope: SeerSource.Scope {
        .stack(owner: chosen.stack.owner.name, stack: chosen.stack.name.rawValue, card: chosen.row?.name.rawValue)
    }

    @MainActor func matches(_ action: SeerAssistantAction, in store: SeerStore) async throws -> Bool {
        try await Self.matches(action, source: source, scope: scope, in: store)
    }

    @MainActor static func matches(_ action: SeerAssistantAction, source: SeerSource?, scope: SeerSource.Scope,
                                   in store: SeerStore) async throws -> Bool {
        if case let .addSource(target, _, _) = action { return source == nil && target == scope }
        guard let source, source.active, source.hasDetailVersion(ownedBy: store.our), source.scope == scope else { return false }
        switch action {
        case let .removeSource(row), let .renameSource(row, _), let .shareSource(row, _):
            guard row == source else { return false }
        case let .retrySource(row):
            guard row == source, source.acquisition == "failed" else { return false }
        case let .refreshSource(row):
            guard row == source, source.kind == "clay", !source.loading else { return false }
        default: return false
        }
        let current = try await store.client.read(SeerReadQuery(kind: .context, id: source.id, detail: true))
        return try current.count == 1 && SeerSource(current[0]) == source
    }
}

/// A second visit to the same stack does not restore its last child sheet or file import.
struct SeerStackSourceVisit: Identifiable {
    let id = UUID()
    let chosen: SeerChoice

    @MainActor init?(shown: SeerChoice, in store: SeerStore) {
        guard store.assistantChoiceIsCurrent(shown) else { return nil }
        chosen = shown
    }
}
