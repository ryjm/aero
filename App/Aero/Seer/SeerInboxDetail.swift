import AeroKit
import SwiftUI

private struct CaptureDetail: SeerInboxDetailSnapshot {
    struct Suggestion: Identifiable, Sendable {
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
    let generation = UUID()
    var title: String { capture.title.isEmpty ? capture.id : capture.title }
    var waiting: Bool { sources.contains(where: \.loading) }

    static func read(_ client: SeerClient, id: String) async throws -> Self? {
        guard let capture = try await client.capture(id) else { return nil }
        guard capture.open else { return Self(capture: capture, suggestions: [], sources: [], models: []) }
        let proposals = try await client.proposals(capture: id)
        guard proposals.count == capture.proposals else {
            throw SeerDecodeError(path: "capture", reason: "suggestion count changed during read")
        }
        if proposals.isEmpty {
            async let sources = client.sources(in: .capture(id))
            async let models = client.models()
            return try await Self(capture: capture, suggestions: [], sources: sources, models: models)
        }
        var suggestions: [Suggestion] = []
        suggestions.reserveCapacity(proposals.count)
        for proposal in proposals {
            try Task.checkCancellation()
            let preview = try await SeerInboxPreview.read { try await client.previewProposal(capture: id, proposal: proposal.id) }
            suggestions.append(Suggestion(proposal: proposal, preview: preview))
        }
        return Self(capture: capture, suggestions: suggestions, sources: [], models: [])
    }
}

struct SeerCaptureScreen: View {
    let store: SeerStore
    let id: String
    let isPresented: () -> Bool
    let openSettings: () -> Void
    let close: () -> Void
    @Environment(\.scenePhase) private var phase
    @Environment(\.seerOpenWeb) private var openWeb
    @State private var read = SeerInboxDetailRead<CaptureDetail>()
    @State private var chosenModel: String?
    @State private var excluded: Set<String> = []
    @State private var total = "32768"
    @State private var excerpt = "8192"
    @State private var consent: SeerInboxDecision?

    private var fresh: Bool { phase == .active && isPresented() && read.revision == store.contentRevision && read.problem == nil }
    private func current(_ data: CaptureDetail) -> Bool { fresh && read.value?.generation == data.generation }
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
                if capture.open { Text(capture.proposals == 1 ? "1 card to review" : "\(capture.proposals) cards to review") }
                if capture.approved > 0 || capture.rejected > 0 || !capture.open {
                    Text("\(capture.approved) approved · \(capture.rejected) rejected")
                }
                DisclosureGroup("Draft details") {
                    Text("Draft ID: \(capture.id)").textSelection(.enabled)
                    if !capture.source.isEmpty { Text("From: \(capture.source)") }
                    if !capture.createdBy.isEmpty { Text("Created by: \(capture.createdBy)") }
                    if let date = capture.created { Text("Created: \(SeerTime.display(date))") }
                }
            }
            if capture.open, data.suggestions.isEmpty {
                SeerSourcesSection(store: store, scope: .capture(id), sources: data.sources,
                                   reload: { if isPresented() { read.refresh() } }, writesEnabled: current(data))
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
            Section {
                let title = capture.open ? "Discard draft" : "Remove from history"
                Button(title, role: .destructive) { confirmRemoval(data) }
                    .disabled(!current(data) || store.libraryActionsDisabled)
                    .accessibilityIdentifier(capture.open ? "seer-discard-capture" : "seer-delete-capture")
            }
        }
        .navigationTitle("Card draft")
        .navigationBarTitleDisplayMode(.inline)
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
                    Button { chosenModel = option.id } label: {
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
                Text("Preparing sources does not contact your assistant.").font(.footnote)
                Button(data.capture.packet == nil ? "Prepare sources" : "Update prepared sources") {
                    guard let model, let budget else { return }
                    let selected = data.sources.compactMap { source in
                        source.providers.contains(model.provider) && !excluded.contains(source.id) ? source.id : nil
                    }
                    send(.prepareCapture(id, model: model.id, sources: selected, maxBytes: budget.total, excerptBytes: budget.excerpt), data)
                }
                .disabled(model == nil || budget == nil || !current(data) || store.libraryActionsDisabled)
                .accessibilityIdentifier("seer-prepare-sources")
            }
        }
    }

    private func selectedModel(in models: [SeerModel]) -> SeerModel? {
        guard let chosenModel else { return models.first }
        return models.first { $0.id == chosenModel }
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
        return Section {
            if !proposal.createdBy.isEmpty { Text("Suggested by \(proposal.createdBy)") }
            SeerInboxEffects(id: proposal.id, preview: row.preview, mismatch: row.preview.plan?.matches(proposal) == false ? .proposal : nil,
                             reload: read.refresh, openWeb: web)
            DisclosureGroup("Why this card?") {
                if !proposal.objective.isEmpty { Text("Objective: \(proposal.objective)") }
                if !proposal.rationale.isEmpty { Text(verbatim: proposal.rationale) }
                if !proposal.whyNew.isEmpty { Text("Why it’s new: \(proposal.whyNew)") }
                if !proposal.caveat.isEmpty { Text("Caveat: \(proposal.caveat)") }
                if !proposal.source.isEmpty { Text("Source note: \(proposal.source)") }
                if !proposal.claim.isEmpty { Text("Claim: \(proposal.claim)") }
            }
            SeerPacketSection(client: store.client, reference: proposal.packet, citations: proposal.citations, openWeb: web)
            if let plan = row.preview.plan, plan.matches(proposal) {
                Button("Add card to library") { send(.approveProposal(capture: id, proposal: proposal.id, digest: plan.digest), data) }
                    .disabled(!current(data) || store.libraryActionsDisabled)
                    .accessibilityIdentifier("seer-approve-\(proposal.id)")
            }
            Button("Reject suggestion", role: .destructive) {
                guard current(data), consent == nil, !store.libraryActionsDisabled else { return }
                consent = SeerInboxDecision(title: "Reject suggestion?", confirm: "Reject suggestion",
                    message: "“\(row.title)” will not be added to your library.", allowsReason: true,
                    action: { .inbox(.rejectProposal(capture: id, proposal: proposal.id, reason: $0)) },
                    current: { fresh && read.value?.suggestions.contains { $0.proposal == proposal } == true })
            }
            .disabled(!current(data) || store.libraryActionsDisabled)
            .accessibilityIdentifier("seer-reject-\(proposal.id)")
        } header: {
            Text(verbatim: row.title).textCase(nil).foregroundStyle(Color(uiColor: .label))
        }
    }

    private func confirmRemoval(_ data: CaptureDetail) {
        guard current(data), consent == nil, !store.libraryActionsDisabled else { return }
        let capture = data.capture
        consent = SeerInboxDecision(title: capture.open ? "Discard draft?" : "Remove draft?",
            confirm: capture.open ? "Discard draft" : "Remove from history",
            message: capture.open ? "Discard “\(data.title)” and all remaining suggestions? Approved cards stay in your library."
                                  : "Remove “\(data.title)” from history? Approved cards stay in your library.",
            action: { _ in .inbox(capture.open ? .discardCapture(id) : .deleteCapture(id)) },
            current: {
                fresh && read.value?.capture == capture &&
                    read.value?.suggestions.elementsEqual(data.suggestions, by: { $0.proposal == $1.proposal }) == true
            }, done: { if isPresented() { close() } })
    }

    private func send(_ action: SeerInboxAction, _ data: CaptureDetail) {
        guard current(data), consent == nil, !store.libraryActionsDisabled else { return }
        store.submit(.inbox(action))
    }
}

private struct ChangeDetail: SeerInboxDetailSnapshot {
    static let missing = "This change request is no longer available."
    let change: SeerChange
    let sources: [SeerSource]
    let preview: SeerInboxPreview?
    let generation = UUID()
    var title: String { change.prompt.isEmpty ? change.id : change.prompt }
    var waiting: Bool { change.thinking || change.work?.cancellable == true || sources.contains(where: \.loading) }

    static func read(_ client: SeerClient, id: String) async throws -> Self? {
        guard let change = try await client.change(id) else { return nil }
        let sources = change.status == "draft" || change.status == "failed" ? try await client.sources(in: .change(id)) : []
        let preview: SeerInboxPreview? = if change.status == "ready", change.target == "library" {
            try await SeerInboxPreview.read { try await client.previewChange(id) }
        } else { nil }
        return Self(change: change, sources: sources, preview: preview)
    }
}

struct SeerChangeScreen: View {
    let store: SeerStore
    let id: String
    let isPresented: () -> Bool
    let close: () -> Void
    @Environment(\.scenePhase) private var phase
    @Environment(\.seerOpenWeb) private var openWeb
    @State private var read = SeerInboxDetailRead<ChangeDetail>()
    @State private var consent: SeerInboxDecision?

    private var fresh: Bool { phase == .active && isPresented() && read.revision == store.contentRevision && read.problem == nil }
    private func current(_ data: ChangeDetail) -> Bool { fresh && read.value?.generation == data.generation }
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
                if let model = change.modelLabel { Text("Assistant: \(model)") }
                DisclosureGroup("Change details") {
                    Text("Change ID: \(change.id)").textSelection(.enabled)
                }
                if change.operations > 0 { Text(change.operations == 1 ? "1 proposed change" : "\(change.operations) proposed changes") }
            }
            if let work = change.work, work.shown { workSection(work, data: data) }
            if change.status == "draft" || change.status == "failed" {
                SeerSourcesSection(store: store, scope: .change(id), sources: data.sources,
                                   reload: { if isPresented() { read.refresh() } }, writesEnabled: current(data))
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
                    Button(draft ? "Prepare changes" : "Try again") { send(draft ? .startChange(id) : .retryChange(id), data) }
                        .disabled(!current(data) || store.libraryActionsDisabled || change.work?.cancellable == true)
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
                               action: .inbox(.deleteChange(id)), closeAfter: true)
                    }
                    .disabled(!current(data) || store.libraryActionsDisabled)
                    .accessibilityIdentifier("seer-delete-change")
                }
            default: EmptyView()
            }
            if change.status != "draft" || change.packet != nil || change.citations?.isEmpty == false {
                Section { SeerPacketSection(client: store.client, reference: change.packet, citations: change.citations, openWeb: web) }
            }
        }
        .navigationTitle("Change request")
        .navigationBarTitleDisplayMode(.inline)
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
                           action: .assistant(.cancelWork(kind: "change", owner: store.our, id: id, origin: "inbox")))
                }
                .disabled(!current(data) || store.libraryActionsDisabled)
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
                                   action: .inbox(action))
                        } else { send(action, data) }
                    }
                    .disabled(!current(data) || store.libraryActionsDisabled)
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
                   message: "Close “\(data.title)” without applying any changes?", action: .inbox(.rejectChange(id)))
        }
        .disabled(!current(data) || store.libraryActionsDisabled)
        .accessibilityIdentifier("seer-reject-change")
    }

    private func decide(_ data: ChangeDetail, title: String, confirm: String, message: String, action: SeerAction, closeAfter: Bool = false) {
        guard current(data), consent == nil, !store.libraryActionsDisabled else { return }
        consent = SeerInboxDecision(title: title, confirm: confirm, message: message, action: { _ in action }, current: {
            fresh && read.value?.change == data.change && read.value?.preview?.plan == data.preview?.plan
        }, done: { if closeAfter, isPresented() { close() } })
    }

    private func send(_ action: SeerInboxAction, _ data: ChangeDetail) {
        guard current(data), consent == nil, !store.libraryActionsDisabled else { return }
        store.submit(.inbox(action))
    }
}
