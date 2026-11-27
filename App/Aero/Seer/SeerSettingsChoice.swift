import Foundation

/// What a provider row showed, not just the provider name the web form accepts.
struct SeerProviderChoice: Equatable, Sendable {
    let epoch: SeerEpoch
    let provider: SeerProvider
    let slot: SeerAccountSlot?
    let login: SeerLogin?
}

enum SeerSettingsChoice: Equatable, Sendable {
    case account(SeerProviderChoice)
    case unusedSources(SeerEpoch, [SeerSource])
    case collection(SeerEpoch)
    case history(SeerEpoch)

    var epoch: SeerEpoch {
        switch self {
        case let .account(row): row.epoch
        case let .unusedSources(epoch, _), let .collection(epoch), let .history(epoch): epoch
        }
    }

    var provider: SeerProvider? {
        if case let .account(row) = self { row.provider } else { nil }
    }

    func allows(_ action: SeerSettingsAction) -> Bool {
        switch (self, action) {
        case let (.account(row), .requestLogin(provider)), let (.account(row), .importAccount(provider, _)):
            row.provider == provider && row.login == nil
        case let (.account(row), .requestLogout(provider)), let (.account(row), .refreshCatalog(provider)):
            row.provider == provider && row.slot != nil && (row.login == nil || row.login?.status == .done)
        case let (.account(row), .retryLogin(id)):
            row.login?.id == id && row.login?.status == .failed
        case let (.account(row), .cancelLogin(id)):
            row.login?.id == id
        case let (.account(row), .submitLoginCode(id, _)):
            row.provider == .claude && row.login?.id == id && row.login?.status == .challenge
        case let (.unusedSources(_, rows), .archiveOrphanContexts): !rows.isEmpty
        case (.collection, .collectRetained), (.history, .retireOperationEpoch): true
        default: false
        }
    }

    /// After preparation, read the actual slots or archive set again. The envelope already fences the epoch at delivery.
    @MainActor func isCurrent(in store: SeerStore) async throws -> Bool {
        switch self {
        case let .account(row):
            async let slots = store.client.accountSlots()
            async let logins = store.client.logins()
            let current = try await (slots, logins)
            return current.0[row.provider] == row.slot && current.1.first { $0.id == row.provider.loginID } == row.login
        case let .unusedSources(_, rows):
            let sources = try await SeerSourceInventory.read(store.client)
            guard await store.refreshLibrary(), let library = store.settledLibrary else { return false }
            return sources.unused(in: library) == rows
        case .collection, .history: return true
        }
    }
}

struct SeerSourceInventory: Sendable {
    let contexts: [SeerSource]
    let captures: Set<String>
    let changes: Set<String>

    static func read(_ client: SeerClient) async throws -> Self {
        async let contexts = client.read(SeerReadQuery(kind: .context))
        async let captures = client.read(SeerReadQuery(kind: .capture))
        async let changes = client.read(SeerReadQuery(kind: .change))
        return try await Self(contexts: contexts.map(SeerSource.metadata),
                              captures: Set(captures.map { try $0.field("capture_id").string() }),
                              changes: Set(changes.map { try $0.field("change_id").string() }))
    }

    func unused(in library: SeerLibrary) -> [SeerSource] {
        contexts.filter {
            $0.active && !$0.scopeExists(in: library, captures: captures, changes: changes)
        }
    }
}
