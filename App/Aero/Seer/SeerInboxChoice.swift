import AeroKit
import Foundation

/// The observation that supplied an Inbox control, not just the IDs its browser form accepts.
struct SeerInboxChoice {
    typealias Check = @MainActor (SeerAction, SeerStore) async throws -> Bool
    let epoch: SeerEpoch
    let revision: Int
    let plan: SeerPlanPreview?
    private let check: Check
    private var sourceCheck: (@MainActor (SeerInboxSourceSlot, SeerAction, SeerStore) async throws -> Bool)?

    init(epoch: SeerEpoch, revision: Int, plan: SeerPlanPreview? = nil, matches: @escaping Check) {
        self.epoch = epoch
        self.revision = revision
        self.plan = plan
        self.check = matches
    }

    @MainActor func matches(_ action: SeerAction, in store: SeerStore) async throws -> Bool {
        guard try await check(action, store) else { return false }
        // A restore during the detail reads must not lend the old epoch an equal replacement row.
        return try await store.client.currentEpoch() == epoch
    }

    func source(_ slot: SeerInboxSourceSlot) -> Self {
        Self(epoch: epoch, revision: revision) { action, store in
            guard let sourceCheck else { return false }
            return try await sourceCheck(slot, action, store)
        }
    }

    private static func sources(_ scope: SeerSource.Scope, rows: [SeerSource], epoch: SeerEpoch, revision: Int,
                                parent: @escaping @MainActor (SeerStore) async throws -> Bool) -> Self {
        var choice = Self(epoch: epoch, revision: revision) { _, _ in false }
        choice.sourceCheck = { slot, action, store in
            guard slot.scope == scope, slot.source.map({ row in rows.filter { $0.id == row.id } == [row] }) ?? true,
                  try await parent(store) else { return false }
            return try await slot.matches(action, in: store, scope: scope)
        }
        return choice
    }

    static func captureSources(_ capture: SeerCapture, sources: [SeerSource], epoch: SeerEpoch, revision: Int) -> Self {
        Self.sources(.capture(capture.id), rows: sources, epoch: epoch, revision: revision) { store in
            guard capture.open, capture.proposals == 0 else { return false }
            return try await capture.stillCurrent(in: store)
        }
    }

    static func changeSources(_ change: SeerChange, sources: [SeerSource], epoch: SeerEpoch, revision: Int) -> Self {
        Self.sources(.change(change.id), rows: sources, epoch: epoch, revision: revision) { store in
            guard change.status == "draft" || change.status == "failed" else { return false }
            return try await change.stillCurrent(in: store)
        }
    }

    static func captureHistory(_ capture: SeerCapture, epoch: SeerEpoch, revision: Int) -> Self {
        Self(epoch: epoch, revision: revision) { action, store in
            guard action == .inbox(.deleteCapture(capture.id)), !capture.open else { return false }
            return try await capture.stillCurrent(in: store)
        }
    }

    static func changeHistory(_ change: SeerChange, epoch: SeerEpoch, revision: Int) -> Self {
        Self(epoch: epoch, revision: revision) { action, store in
            guard action == .inbox(.deleteChange(change.id)), change.finished else { return false }
            return try await change.stillCurrent(in: store)
        }
    }

    static func discard(_ capture: SeerCapture, suggestions: [CaptureDetail.Suggestion], stamp: SeerInboxStamp) -> Self {
        Self(epoch: stamp.epoch, revision: stamp.revision) { action, store in
            guard action == .inbox(.discardCapture(capture.id)), capture.open,
                  try await capture.stillCurrent(in: store) else { return false }
            return try await CaptureDetail.suggestions(for: capture, in: store.client) == suggestions
        }
    }

    static func proposal(_ row: CaptureDetail.Suggestion, in capture: SeerCapture, approving: Bool, stamp: SeerInboxStamp) -> Self {
        Self(epoch: stamp.epoch, revision: stamp.revision, plan: approving ? row.preview.plan : nil) { action, store in
            guard capture.open, row.proposal.isBound(to: capture.id, owner: store.our) else { return false }
            let proposal = row.proposal.id
            switch action {
            case let .inbox(.approveProposal(parent, id, digest)):
                guard approving, parent == capture.id, id == proposal, let plan = row.preview.plan,
                      plan.digest == digest, plan.matches(row.proposal) else { return false }
            case let .inbox(.rejectProposal(parent, id, _)):
                guard !approving, parent == capture.id, id == proposal else { return false }
            default: return false
            }
            guard try await capture.stillCurrent(in: store) else { return false }
            let rows = try await store.client.proposals(capture: capture.id)
            guard rows.count == capture.proposals, rows.first(where: { $0.id == proposal }) == row.proposal else { return false }
            let preview = try await SeerInboxPreview.read { try await store.client.previewProposal(capture: capture.id, proposal: proposal) }
            return preview == row.preview
        }
    }

    static func prepare(_ capture: SeerCapture, inputs: SeerInboxInputs, selection: SeerInboxAction, stamp: SeerInboxStamp) -> Self {
        Self(epoch: stamp.epoch, revision: stamp.revision) { action, store in
            guard case let .prepareCapture(id, model, selected, total, excerpt) = selection,
                  action == .inbox(selection), capture.open, capture.proposals == 0, id == capture.id, model == inputs.model.id,
                  (1024...131072).contains(total), (1...131072).contains(excerpt), Set(selected).count == selected.count,
                  Set(selected).isSubset(of: Set(inputs.sources.filter { $0.providers.contains(inputs.model.provider) }.map(\.id))),
                  try await capture.stillCurrent(in: store) else { return false }
            return try await inputs.matches(scope: .capture(id), in: store)
        }
    }

    static func change(_ change: SeerChange, preview: SeerInboxPreview?, inputs: SeerInboxInputs?,
                       action chosen: SeerInboxAction, stamp: SeerInboxStamp) -> Self {
        let approval: SeerPlanPreview? = if case .applyChange = chosen { preview?.plan } else { nil }
        return Self(epoch: stamp.epoch, revision: stamp.revision, plan: approval) { action, store in
            guard action == .inbox(chosen), try await change.stillCurrent(in: store) else { return false }
            switch chosen {
            case let .startChange(id), let .retryChange(id):
                guard id == change.id, (chosen == .startChange(id) ? change.status == "draft" : change.status == "failed"),
                      change.work?.cancellable != true, let inputs, change.accepts(inputs.model) else { return false }
                return try await inputs.matches(scope: .change(id), in: store)
            case let .cancelChange(id, owner): return id == change.id && owner == store.our && change.work?.cancellable == true
            case let .applyChange(id, digest):
                guard id == change.id, let approval, approval.digest == digest, approval.matches(change) else { return false }
            case let .rejectChange(id):
                guard id == change.id, ["draft", "failed", "ready"].contains(change.status) else { return false }
            default: return false
            }
            if change.status == "ready", change.target == "library" {
                let current = try await SeerInboxPreview.read { try await store.client.previewChange(change.id) }
                return current == preview
            }
            return true
        }
    }
}

extension SeerCapture {
    @MainActor fileprivate func stillCurrent(in store: SeerStore) async throws -> Bool {
        guard hasEntityRef(projection, kind: "capture", id: id, owner: store.our) else { return false }
        return try await store.client.capture(id) == self
    }
}

extension SeerChange {
    @MainActor fileprivate func stillCurrent(in store: SeerStore) async throws -> Bool {
        guard hasEntityRef(projection, kind: "change", id: id, owner: store.our) else { return false }
        return try await store.client.change(id) == self
    }

    func accepts(_ model: SeerModel) -> Bool {
        let change = SeerCursor(projection), profile = SeerCursor(model.projection)
        for (stored, current) in [("model_id", "model_id"), ("provider", "provider"), ("model_label", "label"),
                                  ("model_role", "role"), ("model_selector", "selector"), ("model", "model")] {
            guard let expected = try? change.field(stored).string(), (try? profile.field(current).string()) == expected else { return false }
        }
        return true
    }
}

extension SeerProposal {
    func isBound(to capture: String, owner: Ship) -> Bool {
        hasEntityRef(projection, kind: "proposal", id: id, owner: owner, scope: capture)
    }
}

/// A change packet enumerates every active attachment in the scope, including sources with no grant.
struct SeerInboxInputs: Equatable, Sendable {
    let model: SeerModel
    let account: SeerAccountSlot?
    let sources: [SeerSource]

    @MainActor func matches(scope: SeerReadQuery.Scope, in store: SeerStore) async throws -> Bool {
        guard hasEntityRef(model.projection, kind: "model", id: model.id, owner: store.our),
              Set(sources.map(\.id)).count == sources.count, sources.allSatisfy({ $0.hasDetailVersion(ownedBy: store.our) }) else { return false }
        async let catalog = store.client.models()
        async let accounts = store.client.accountSlots()
        async let attachments = store.client.sources(in: scope)
        let (models, slots, current) = try await (catalog, accounts, attachments)
        return models.filter { $0.id == model.id } == [model] && slots[model.provider] == account && current == sources
    }
}
