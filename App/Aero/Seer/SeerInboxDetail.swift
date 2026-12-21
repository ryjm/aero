import AeroKit
import SwiftUI

struct CaptureDetail: SeerInboxDetailSnapshot {
    struct Suggestion: Equatable, Identifiable, Sendable {
        let proposal: SeerProposal
        let preview: SeerInboxPreview
        var id: String { proposal.id }
        var title: String { proposal.title.isEmpty ? proposal.id : proposal.title }
    }

    static let missing = "This draft is no longer available."
    let capture: SeerCapture
    let suggestions: [Suggestion]
    let sources: [SeerSource]
    let models: [SeerModel]
    let accounts: [SeerProvider: SeerAccountSlot]?
    let stamp: SeerInboxStamp
    var title: String { capture.title.isEmpty ? capture.id : capture.title }
    var waiting: Bool { sources.contains(where: \.loading) }

    func sameContent(as other: Self) -> Bool {
        capture == other.capture && suggestions == other.suggestions && sources == other.sources && models == other.models && accounts == other.accounts
    }

    static func read(_ client: SeerClient, id: String, stamp: SeerInboxStamp) async throws -> Self? {
        guard let capture = try await client.capture(id) else { return nil }
        guard hasEntityRef(capture.projection, kind: "capture", id: id, owner: client.our) else {
            throw SeerDecodeError(path: "capture", reason: "wrong or unversioned draft")
        }
        let suggestions = capture.open ? try await Self.suggestions(for: capture, in: client) : []
        if capture.open, suggestions.isEmpty {
            async let sources = client.sources(in: .capture(id))
            async let models = client.models()
            let accounts = try? await client.accountSlots()
            let options = try await SeerModel.ordered(models, codexSignedIn: accounts?[.codex] != nil)
            return try await Self(capture: capture, suggestions: [], sources: sources, models: options, accounts: accounts, stamp: stamp)
        }
        return Self(capture: capture, suggestions: suggestions, sources: [], models: [], accounts: nil, stamp: stamp)
    }

    static func suggestions(for capture: SeerCapture, in client: SeerClient) async throws -> [Suggestion] {
        let proposals = try await client.proposals(capture: capture.id)
        guard proposals.count == capture.proposals else {
            throw SeerDecodeError(path: "capture", reason: "suggestion count changed during read")
        }
        var suggestions: [Suggestion] = []
        suggestions.reserveCapacity(proposals.count)
        for proposal in proposals {
            try Task.checkCancellation()
            guard proposal.isBound(to: capture.id, owner: client.our) else {
                throw SeerDecodeError(path: "proposal", reason: "wrong or unversioned suggestion")
            }
            let preview = try await SeerInboxPreview.read { try await client.previewProposal(capture: capture.id, proposal: proposal.id) }
            suggestions.append(Suggestion(proposal: proposal, preview: preview))
        }
        return suggestions
    }
}

struct SeerCaptureScreen: View {
    let store: SeerStore
    let id: String
    let isPresented: SeerPresentationCheck
    let openSettings: () -> Void
    let close: () -> Void
    @Environment(\.scenePhase) private var phase
    @Environment(\.seerOpenWeb) private var openWeb
    @State private var read = SeerInboxDetailRead<CaptureDetail>()
    @State private var chosenModel: SeerModel?
    @State private var excluded: Set<String> = []
    @State private var total = "32768"
    @State private var excerpt = "8192"
    @State private var consent: SeerInboxDecision?

    private func current(_ data: CaptureDetail) -> Bool {
        phase == .active && isPresented() && data.capture.id == id && data.stamp.revision == store.contentRevision && read.shows(data.stamp)
    }
    private var web: (() -> Void)? {
        guard let openWeb else { return nil }
        return { if isPresented() { openWeb(.inbox) } }
    }

    var body: some View {
        SeerInboxDetailForm(store: store, id: id, isPresented: isPresented, read: read) { data in
            let capture = data.capture
            Section {
                Text(verbatim: data.title).font(.headline)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("seer-capture-detail")
                if !capture.goal.isEmpty { Text(verbatim: capture.goal) }
                if capture.open && capture.proposals > 0 { Text(capture.approvalSummary) }
                if capture.approved > 0 || capture.rejected > 0 || !capture.open {
                    Text("\(capture.approved) approved · \(capture.rejected) rejected")
                }
                DisclosureGroup {
                    Text("Draft ID: \(capture.id)").textSelection(.enabled)
                    if !capture.source.isEmpty { Text("From: \(capture.source)") }
                    if !capture.createdBy.isEmpty { Text("Created by: \(capture.createdBy)") }
                    if let date = capture.created { Text("Created: \(SeerTime.display(date))") }
                    if capture.open {
                        Button("Discard entire draft", role: .destructive) { confirmRemoval(data) }
                            .disabled(!current(data) || store.inboxActionsDisabled)
                            .accessibilityIdentifier("seer-discard-capture")
                    }
                } label: {
                    Text("Draft details").accessibilityIdentifier("seer-draft-details")
                }
            }
            if capture.open, data.suggestions.isEmpty {
                SeerSourcesSection(store: store, inbox: .captureSources(capture, sources: data.sources, epoch: data.stamp.epoch, revision: data.stamp.revision),
                                   scope: .capture(id), sources: data.sources, isCurrent: { current(data) && consent == nil })
                prepare(data)
            }
            if let reference = capture.packet {
                Section {
                    SeerPacketSection(client: store.client, reference: reference, citations: nil, openWeb: web)
                    if capture.open, data.suggestions.isEmpty {
                        Text("Check the prepared sources, then ask your assistant to suggest cards for this draft.")
                            .textSelection(.enabled)
                    }
                }
            }
            ForEach(data.suggestions) { suggestion in suggestionSection(suggestion, data: data) }
            if !capture.open {
                Section {
                    Button("Remove from history", role: .destructive) { confirmRemoval(data) }
                        .disabled(!current(data) || store.inboxActionsDisabled)
                        .accessibilityIdentifier("seer-delete-capture")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .sheet(item: $consent) { decision in
            SeerInboxDecisionSheet(store: store, decision: decision, isPresented: { consent?.id == decision.id && isPresented() })
                .id(decision.id).tint(Color(uiColor: .label))
        }
    }

    @ViewBuilder private func prepare(_ data: CaptureDetail) -> some View {
        if data.models.isEmpty {
            Section {
                Button("Connect an assistant in Settings", action: openSettings)
                    .accessibilityIdentifier("seer-capture-open-settings")
            }
        } else {
            let model = selectedModel(in: data.models)
            Section("Assistant") {
                ForEach(data.models) { option in
                    Button { chosenModel = option } label: {
                        HStack {
                            Text(option.optionLabel).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            if model?.id == option.id { Image(systemName: "checkmark").accessibilityHidden(true) }
                        }
                    }
                    .accessibilityAddTraits(model?.id == option.id ? .isSelected : [])
                    .accessibilityIdentifier("seer-capture-model-\(option.id)")
                }
            }
            Section {
                ForEach(data.sources) { source in
                    let allowed = model.map { source.providers.contains($0.provider) } ?? false
                    Toggle(isOn: Binding(get: { allowed && !excluded.contains(source.id) }, set: { on in
                        if on { excluded.remove(source.id) } else { excluded.insert(source.id) }
                    })) {
                        VStack(alignment: .leading) {
                            Text(verbatim: source.label)
                            Text(allowed ? source.statusName : "Not shared with this provider").font(.footnote)
                        }
                    }
                    .disabled(!allowed)
                    .accessibilityIdentifier("seer-capture-source-\(source.id)")
                }
                DisclosureGroup("Request size limits") {
                    budgetField("Total bytes", text: $total, id: "seer-capture-max-bytes")
                    budgetField("Bytes per source", text: $excerpt, id: "seer-capture-excerpt-bytes")
                    if budget == nil { Text("Use 1,024–131,072 total bytes and 1–131,072 bytes per source.") }
                }
                if data.accounts == nil { Text("Refresh the draft to check the provider account.") }
                else { Text("Preparing sources does not contact your assistant.").font(.footnote) }
                let action = preparation(data)
                Button(data.capture.packet == nil ? "Prepare sources" : "Update prepared sources") {
                    guard let action, let model, let accounts = data.accounts,
                          current(data), consent == nil, preparation(data) == action else { return }
                    let inputs = SeerInboxInputs(model: model, account: accounts[model.provider], sources: data.sources)
                    let choice = SeerInboxChoice.prepare(data.capture, inputs: inputs, selection: action, stamp: data.stamp)
                    store.submitInbox(.inbox(action), for: choice, while: { current(data) && consent == nil && preparation(data) == action })
                }
                .disabled(action == nil || data.accounts == nil || !current(data) || store.inboxActionsDisabled)
                .accessibilityIdentifier("seer-prepare-sources")
            }
        }
    }

    private func selectedModel(in models: [SeerModel]) -> SeerModel? {
        guard let chosenModel else { return models.first }
        return models.first { $0 == chosenModel }
    }

    private func preparation(_ data: CaptureDetail) -> SeerInboxAction? {
        guard let model = selectedModel(in: data.models), let budget else { return nil }
        let selected = data.sources.compactMap { source in
            source.providers.contains(model.provider) && !excluded.contains(source.id) ? source.id : nil
        }
        return .prepareCapture(id, model: model.id, sources: selected, maxBytes: budget.total, excerptBytes: budget.excerpt)
    }

    private var budget: (total: Int, excerpt: Int)? {
        guard let a = Int(total), (1024...131072).contains(a), let b = Int(excerpt), (1...131072).contains(b) else { return nil }
        return (a, b)
    }

    private func budgetField(_ label: String, text: Binding<String>, id: String) -> some View {
        VStack(alignment: .leading) {
            Text(label).accessibilityHidden(true)
            TextField("", text: text).keyboardType(.numberPad).monospacedDigit().accessibilityLabel(label).accessibilityIdentifier(id)
        }
    }

    private func suggestionSection(_ row: CaptureDetail.Suggestion, data: CaptureDetail) -> some View {
        let proposal = row.proposal
        let matches = row.preview.plan?.matches(proposal) == true
        return Section {
            if !matches { Text(verbatim: row.title).font(.headline).accessibilityAddTraits(.isHeader) }
            if !proposal.createdBy.isEmpty { Text("Suggested by \(proposal.createdBy)") }
            SeerInboxEffects(id: proposal.id, preview: row.preview, mismatch: matches ? nil : .proposal,
                             reload: read.refresh, openWeb: web)
            if let plan = row.preview.plan, matches {
                let name = try? StackName(proposal.stack)
                let destination = name.flatMap { store.library.value?.own[$0]?.title } ?? proposal.stack
                Button("Add to \(destination)") {
                    guard current(data), consent == nil else { return }
                    let choice = SeerInboxChoice.proposal(row, in: data.capture, approving: true, stamp: data.stamp)
                    store.submitInbox(.inbox(.approveProposal(capture: id, proposal: proposal.id, digest: plan.digest)), for: choice,
                                      while: { current(data) && consent == nil })
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(.primary)
                .foregroundStyle(Color(uiColor: .systemBackground))
                .disabled(!current(data) || store.inboxActionsDisabled)
                .accessibilityIdentifier("seer-approve-\(proposal.id)")
            }
            Button("Reject this card", role: .destructive) {
                guard current(data), consent == nil, !store.inboxActionsDisabled else { return }
                consent = SeerInboxDecision(title: "Reject this card?", confirm: "Reject this card",
                    message: "“\(row.title)” will not be added to your library.", allowsReason: true,
                    choice: .proposal(row, in: data.capture, approving: false, stamp: data.stamp),
                    action: { .inbox(.rejectProposal(capture: id, proposal: proposal.id, reason: $0)) },
                    current: { current(data) })
            }
            .disabled(!current(data) || store.inboxActionsDisabled)
            .accessibilityIdentifier("seer-reject-\(proposal.id)")
            DisclosureGroup("Why this card?") {
                if !proposal.objective.isEmpty { Text("Objective: \(proposal.objective)") }
                if !proposal.rationale.isEmpty { Text(verbatim: proposal.rationale) }
                if !proposal.whyNew.isEmpty { Text("Why it’s new: \(proposal.whyNew)") }
                if !proposal.caveat.isEmpty { Text("Caveat: \(proposal.caveat)") }
                if !proposal.source.isEmpty { Text("Source note: \(proposal.source)") }
                if !proposal.claim.isEmpty { Text("Claim: \(proposal.claim)") }
            }
            SeerPacketSection(client: store.client, reference: proposal.packet, citations: proposal.citations, openWeb: web)
            if let plan = row.preview.plan { SeerPlanDetails(id: proposal.id, plan: plan) }
        }
    }

    private func confirmRemoval(_ data: CaptureDetail) {
        guard current(data), consent == nil, !store.inboxActionsDisabled else { return }
        let capture = data.capture
        consent = SeerInboxDecision(title: capture.open ? "Discard draft?" : "Remove draft?",
            confirm: capture.open ? "Discard entire draft" : "Remove from history",
            message: capture.open ? "Discard “\(data.title)” and all remaining suggestions? Approved cards stay in your library."
                                  : "Remove “\(data.title)” from history? Approved cards stay in your library.",
            choice: capture.open ? .discard(capture, suggestions: data.suggestions, stamp: data.stamp)
                                 : .captureHistory(capture, epoch: data.stamp.epoch, revision: data.stamp.revision),
            action: { _ in .inbox(capture.open ? .discardCapture(id) : .deleteCapture(id)) },
            current: { current(data) }, done: { if isPresented() { close() } })
    }
}

struct ChangeDetail: SeerInboxDetailSnapshot {
    static let missing = "This change request is no longer available."
    let change: SeerChange
    let sources: [SeerSource]
    let preview: SeerInboxPreview?
    let inputs: SeerInboxInputs?
    let stamp: SeerInboxStamp
    var title: String { change.prompt.isEmpty ? change.id : change.prompt }
    var waiting: Bool { change.thinking || change.work?.cancellable == true || sources.contains(where: \.loading) }

    func sameContent(as other: Self) -> Bool {
        change == other.change && sources == other.sources && preview == other.preview && inputs == other.inputs
    }

    func choice(for action: SeerInboxAction) -> SeerInboxChoice {
        if case .deleteChange = action { return .changeHistory(change, epoch: stamp.epoch, revision: stamp.revision) }
        return .change(change, preview: preview, inputs: inputs, action: action, stamp: stamp)
    }

    static func read(_ client: SeerClient, id: String, stamp: SeerInboxStamp) async throws -> Self? {
        guard let change = try await client.change(id) else { return nil }
        guard hasEntityRef(change.projection, kind: "change", id: id, owner: client.our) else {
            throw SeerDecodeError(path: "change", reason: "wrong or unversioned request")
        }
        if change.status == "draft" || change.status == "failed" {
            async let sources = client.sources(in: .change(id))
            async let models = try? client.models()
            async let accounts = try? client.accountSlots()
            let (rows, catalog, slots) = try await (sources, models, accounts)
            let options = catalog?.filter(change.accepts) ?? []
            let inputs: SeerInboxInputs? = if options.count == 1, let model = options.first, let slots {
                SeerInboxInputs(model: model, account: slots[model.provider], sources: rows)
            } else { nil }
            return Self(change: change, sources: rows, preview: nil, inputs: inputs, stamp: stamp)
        }
        let preview: SeerInboxPreview? = if change.status == "ready", change.target == "library" {
            try await SeerInboxPreview.read { try await client.previewChange(id) }
        } else { nil }
        return Self(change: change, sources: [], preview: preview, inputs: nil, stamp: stamp)
    }
}

/// A refusal or a recovered receipt is not fresh consent for another paid attempt.
@MainActor @Observable final class SeerInboxPaidRequest {
    private(set) var sent: SeerChange?

    @discardableResult
    func send(_ data: ChangeDetail, in store: SeerStore,
              while shown: @escaping @MainActor () -> Bool) -> Task<SeerMutationOutcome, Never>? {
        let change = data.change
        guard shown(), change != sent, data.inputs != nil, change.work?.cancellable != true else { return nil }
        let action: SeerInboxAction
        switch change.status {
        case "draft": action = .startChange(change.id)
        case "failed": action = .retryChange(change.id)
        default: return nil
        }
        guard let task = store.submitInbox(.inbox(action), for: data.choice(for: action), while: shown) else { return nil }
        sent = change
        return Task {
            let result = await task.value
            if case .notSent = result, sent == change { sent = nil }
            return result
        }
    }
}

struct SeerChangeScreen: View {
    let store: SeerStore
    let id: String
    let isPresented: SeerPresentationCheck
    let close: () -> Void
    @Environment(\.scenePhase) private var phase
    @Environment(\.seerOpenWeb) private var openWeb
    @State private var read = SeerInboxDetailRead<ChangeDetail>()
    @State private var consent: SeerInboxDecision?
    @State private var paid = SeerInboxPaidRequest()

    private func current(_ data: ChangeDetail) -> Bool {
        phase == .active && isPresented() && data.change.id == id && data.stamp.revision == store.contentRevision && read.shows(data.stamp)
    }
    private var web: (() -> Void)? {
        guard let openWeb else { return nil }
        return { if isPresented() { openWeb(.inbox) } }
    }

    var body: some View {
        SeerInboxDetailForm(store: store, id: id, isPresented: isPresented, read: read) { data in
            let change = data.change
            Section {
                Text(verbatim: data.title).font(.headline)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("seer-change-detail")
                Text(change.pill)
                if let model = data.inputs?.model.optionLabel ?? change.modelLabel { Text("Assistant: \(model)") }
                if let account = data.inputs?.account?.summary.account, !account.isEmpty { Text("Account: \(account)") }
                DisclosureGroup("Change details") {
                    Text("Change ID: \(change.id)").textSelection(.enabled)
                }
                if change.operations > 0 { Text(change.operations == 1 ? "1 proposed change" : "\(change.operations) proposed changes") }
            }
            if let work = change.work, work.shown { workSection(work, data: data) }
            if change.status == "draft" || change.status == "failed" {
                SeerSourcesSection(store: store, inbox: .changeSources(change, sources: data.sources, epoch: data.stamp.epoch, revision: data.stamp.revision),
                                   scope: .change(id), sources: data.sources, isCurrent: { current(data) && consent == nil })
            }
            switch change.status {
            case "draft", "failed":
                Section {
                    if change.status == "failed", !change.response.isEmpty {
                        DisclosureGroup("Error details") { Text(verbatim: change.response).textSelection(.enabled) }
                    }
                    Text(change.status == "draft" ? "Your provider may charge for preparing this proposal. You review it before it can change your library."
                         : "Check Activity first. Retrying may incur another charge.").fixedSize(horizontal: false, vertical: true)
                    let draft = change.status == "draft"
                    if data.inputs == nil { Text("Refresh the request to verify its assistant, or check Settings.") }
                    else if paid.sent == change, !store.inboxActionsDisabled {
                        Text("Reopen the request before starting another attempt.")
                    }
                    Button(draft ? "Prepare changes" : "Try again") {
                        paid.send(data, in: store, while: { current(data) && consent == nil })
                    }
                        .disabled(!current(data) || store.inboxActionsDisabled || data.inputs == nil || change.work?.cancellable == true || paid.sent == change)
                        .accessibilityIdentifier(draft ? "seer-start-change" : "seer-retry-change")
                    rejectButton(data)
                }
            case "ready": ready(data)
            case "pending", "working":
                Text(change.status == "pending" ? "Waiting for the assistant to start." : "The assistant is preparing your changes.")
            case "applied", "rejected":
                Section {
                    Text(change.status == "applied" ? "Changes applied." : "No proposed changes were applied.")
                    if !change.summary.isEmpty { Text(verbatim: change.summary) }
                    Button("Remove from history", role: .destructive) {
                        decide(data, title: "Remove change?", confirm: "Remove from history",
                               message: "Remove “\(data.title)” from history? This does not undo library changes.",
                               action: .deleteChange(id), closeAfter: true)
                    }
                    .disabled(!current(data) || store.inboxActionsDisabled)
                    .accessibilityIdentifier("seer-delete-change")
                }
            default: EmptyView()
            }
            if change.status != "draft" || change.packet != nil || change.citations?.isEmpty == false {
                Section { SeerPacketSection(client: store.client, reference: change.packet, citations: change.citations, openWeb: web) }
            }
        }
        .accessibilityElement(children: .contain)
        .sheet(item: $consent) { decision in
            SeerInboxDecisionSheet(store: store, decision: decision, isPresented: { consent?.id == decision.id && isPresented() })
                .id(decision.id).tint(Color(uiColor: .label))
        }
    }

    private func workSection(_ work: SeerWork, data: ChangeDetail) -> some View {
        Section("Request activity") {
            Text("Attempt \(work.attempt) · \(work.execution)")
            if let problem = work.problem { Text(problem).foregroundStyle(SeerTone.danger) }
            if work.resultMissing { Text("The assistant may have run, but its result is missing. Check Activity before retrying.") }
            if work.cancellable {
                Button("Cancel request", role: .destructive) {
                    decide(data, title: "Cancel request?", confirm: "Cancel request",
                           message: "Stop preparing “\(data.title)”? A request already sent to your provider may still incur a charge.",
                           action: .cancelChange(id, operator: store.our))
                }
                .disabled(!current(data) || store.inboxActionsDisabled)
                .accessibilityIdentifier("seer-cancel-change")
            }
        }
    }

    @ViewBuilder private func ready(_ data: ChangeDetail) -> some View {
        let change = data.change
        Section("Review the proposal") {
            if !change.summary.isEmpty { Text(verbatim: change.summary) }
            if change.target == "desk" {
                Text("Written proposal for a developer. No library changes can be applied.")
                if !change.artifact.isEmpty { Text(verbatim: change.artifact).textSelection(.enabled) }
                else {
                    Text("The proposal text was not returned.")
                    if let web { Button("Read the proposal on the web", action: web) }
                }
            } else if let preview = data.preview {
                let matches = preview.plan?.matches(change) == true
                SeerInboxEffects(id: id, preview: preview, mismatch: matches ? nil : .change, reload: read.refresh, openWeb: web)
                if let plan = preview.plan { SeerPlanDetails(id: id, plan: plan) }
                if let plan = preview.plan, matches {
                    Button("Apply these changes") {
                        let action = SeerInboxAction.applyChange(id, digest: plan.digest)
                        let removals = plan.diffs.compactMap { diff -> String? in
                            let title = diff.before?.title ?? ""
                            return switch diff.operation {
                            case "delete-card": "Card: \(title.isEmpty ? "\(diff.stack)/\(diff.card)" : title)"
                            case "delete-stack": "Stack: \(title.isEmpty ? diff.stack : title)"
                            default: nil
                            }
                        }
                        if !removals.isEmpty {
                            decide(data, title: "Apply deletions?", confirm: "Apply and delete",
                                   message: "Applying “\(data.title)” permanently removes these items and their review progress:\n\n" + removals.joined(separator: "\n"),
                                   action: action)
                        } else { send(action, data) }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .tint(.primary)
                    .foregroundStyle(Color(uiColor: .systemBackground))
                    .disabled(!current(data) || store.inboxActionsDisabled)
                    .accessibilityIdentifier("seer-apply-change")
                }
            }
            rejectButton(data)
        }
    }

    private func rejectButton(_ data: ChangeDetail) -> some View {
        let draft = data.change.status == "draft"
        return Button(draft ? "Discard draft" : "Reject change", role: .destructive) {
            decide(data, title: draft ? "Discard draft?" : "Reject change?", confirm: draft ? "Discard draft" : "Reject change",
                   message: "Close “\(data.title)” without applying any changes?", action: .rejectChange(id))
        }
        .disabled(!current(data) || store.inboxActionsDisabled)
        .accessibilityIdentifier("seer-reject-change")
    }

    private func decide(_ data: ChangeDetail, title: String, confirm: String, message: String, action: SeerInboxAction, closeAfter: Bool = false) {
        guard current(data), consent == nil, !store.inboxActionsDisabled else { return }
        consent = SeerInboxDecision(title: title, confirm: confirm, message: message, choice: data.choice(for: action),
                                    action: { _ in .inbox(action) }, current: { current(data) },
                                    done: { if closeAfter, isPresented() { close() } })
    }

    private func send(_ action: SeerInboxAction, _ data: ChangeDetail) {
        guard current(data), consent == nil else { return }
        store.submitInbox(.inbox(action), for: data.choice(for: action), while: { current(data) && consent == nil })
    }
}
