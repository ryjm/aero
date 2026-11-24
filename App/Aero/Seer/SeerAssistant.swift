import AeroKit
import SwiftUI

/// A new visit to the same card must not accept the previous sheet's completions.
struct SeerAssistantVisit: Identifiable {
    let id = UUID()
    let card: CardKey
    let item: SeerItem
}

struct SeerAssistantSheet: View {
    let store: SeerStore
    let selection: SeerAssistantVisit
    let origin: Origin
    let isPresented: () -> Bool
    let openSettings: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.seerOpenWeb) private var openWeb
    @State private var snapshot: Snapshot?
    @State private var problem: String?
    @State private var refresh = 0
    @State private var mode = Mode.ask
    @State private var message = ""
    @State private var modelID = ""
    @State private var excluded: Set<String> = []
    @State private var maxBytes = "32768"
    @State private var excerptBytes = "8192"
    @State private var exit: Exit?
    @State private var leaving = false

    enum Origin: String { case review, stack }

    private enum Mode: String {
        case ask, edit
        var title: String { self == .ask ? "Ask a question" : "Edit this card now" }
    }

    private enum Exit { case close, settings, web }

    private struct ReadKey: Equatable {
        let active: Bool
        let revision: Int
        let refresh: Int
    }

    private struct Snapshot {
        let key: ReadKey
        let questions: [SeerQuestion]
        let models: [SeerModel]
        let sources: [SeerSource]
        var waiting: Bool { questions.contains(where: \.active) || sources.contains(where: \.loading) }
    }

    private var card: CardKey { selection.card }
    private var currentVisit: Bool { !leaving && isPresented() }
    private var owned: Bool { card.owner == store.our }
    private var readKey: ReadKey { ReadKey(active: phase == .active, revision: store.contentRevision, refresh: refresh) }
    private var fresh: Bool { readKey.active && snapshot?.key == readKey && problem == nil }
    private var canWrite: Bool {
        fresh && card.isFormAddressable && store.readProblem == nil &&
            store.library.value?.item(card) != nil && !store.libraryActionsDisabled
    }
    private var scope: SeerSource.Scope { .stack(owner: card.owner.name, stack: card.stack.rawValue, card: card.item.rawValue) }
    private var model: SeerModel? { snapshot?.models.first { $0.id == modelID } }
    private var budget: (total: Int, excerpt: Int)? {
        guard let total = Int(maxBytes), (1024...131072).contains(total),
              let excerpt = Int(excerptBytes), (1...131072).contains(excerpt) else { return nil }
        return (total, excerpt)
    }
    private var stackOnWeb: (() -> Void)? {
        guard card.stack.isFormAddressable, openWeb != nil else { return nil }
        return { requestExit(.web) }
    }

    var body: some View {
        NavigationStack {
            if let exit {
                SeerConfirmation(title: "Discard message?", message: store.mutationPending
                                 ? "Closing won't cancel the request." : "Your draft will be lost.",
                                 action: "Discard", identifier: "seer-discard-assistant", cancelTitle: "Keep editing",
                                 cancel: { self.exit = nil }, confirm: { leave(exit) })
            } else {
                editor
            }
        }
        .seerSourceSheets(store: store)
        .tint(Color(uiColor: .label))
        .interactiveDismissDisabled(!message.isEmpty)
        .environment(\.seerOpenSettings, { requestExit(.settings) })
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("seer-assistant")
        .onChange(of: phase) { _, next in
            if next != .active { refresh += 1 }
        }
        .task(id: readKey) { [key = readKey] in await readWhileWaiting(key) }
    }

    private var editor: some View {
        Form {
            let item = store.library.value?.item(card) ?? selection.item
            Section { SeerNoteText(note: SeerNote(item.content.front), font: .body) } header: { heading(item.content.title) }
            if let problem {
                Text(problem).foregroundStyle(SeerTone.danger)
                Button("Reload assistant", action: reload)
            }
            if let snapshot {
                ForEach(snapshot.questions) { question in
                    SeerQuestionSection(client: store.client, question: question, openWeb: stackOnWeb,
                                        writesDisabled: !canWrite,
                                        retry: { act(on: question, .retryQuestion(question, origin: origin.rawValue)) },
                                        dismiss: { act(on: question, .deleteQuestion(question, origin: origin.rawValue)) },
                                        cancel: { act(on: question, .cancelWork(kind: "question", owner: store.our, id: question.id, origin: origin.rawValue)) })
                }
                askSection(snapshot)
            } else if problem == nil {
                ProgressView("Loading assistant")
            }
            SeerLearningSection(client: store.client, card: card)
            if let stackOnWeb {
                Button(action: stackOnWeb) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Open stack on web")
                        Text("Expand /\(card.item.rawValue) for dated recall, quotes and Clay file details.")
                            .font(.footnote)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityIdentifier("seer-assistant-web")
            }
            if let snapshot {
                SeerSourcesSection(store: store, scope: scope, sources: snapshot.sources.filter { $0.scope == scope },
                                   reload: { reload() }, writesEnabled: canWrite)
            }
            if let problem = store.readProblem { SeerLibraryReload(store: store, problem: problem) }
        }
        .lineLimit(nil)
        .scrollDismissesKeyboard(.immediately)
        .safeAreaInset(edge: .top, spacing: 0) { SeerMutationStatus(store: store) }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let snapshot, !snapshot.models.isEmpty, card.isFormAddressable {
                Button("Send request", action: ask)
                    .buttonStyle(SeerFormSubmitStyle())
                    .disabled(!canWrite || model == nil || budget == nil || message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityHint("Sends this card, your message and selected excerpts to the provider. Charges may apply.")
                    .accessibilityIdentifier("seer-assistant-send")
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                    .background(Color(uiColor: .systemGroupedBackground))
            }
        }
        .navigationTitle("Card assistant")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                SeerSheetClose(title: "Done") { requestExit(.close) }
                    .accessibilityIdentifier("seer-assistant-done")
            }
        }
    }

    @ViewBuilder private func askSection(_ data: Snapshot) -> some View {
        if !card.isFormAddressable {
            Text("This imported card ID is read-only.")
        } else if data.models.isEmpty {
            Button("Connect an assistant in Settings") { requestExit(.settings) }
                .accessibilityIdentifier("seer-assistant-connect")
        } else {
            Section {
                if owned {
                    choice(Mode.ask.title, selected: mode == .ask) { mode = .ask }
                        .accessibilityIdentifier("seer-assistant-mode-ask")
                    choice(Mode.edit.title, selected: mode == .edit) { mode = .edit }
                        .accessibilityIdentifier("seer-assistant-mode-edit")
                } else {
                    Text(Mode.ask.title)
                        .accessibilityIdentifier("seer-assistant-mode-ask")
                }
            } header: { heading("Action") } footer: {
                if !owned { Text("Only the owner can edit this card.") }
            }
            Section {
                ForEach(data.models) { option in
                    choice(option.optionLabel, selected: modelID == option.id) { modelID = option.id }
                        .accessibilityIdentifier("seer-assistant-model-\(option.id)")
                }
            } header: { heading("Assistant") }
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    let label = mode == .edit ? "Edit instruction" : "Question"
                    Text(label).font(.subheadline.weight(.semibold)).accessibilityHidden(true)
                    TextField("", text: $message, axis: .vertical)
                        .lineLimit(2...)
                        .accessibilityLabel(label)
                        .accessibilityIdentifier("seer-assistant-message")
                }
                if !data.sources.isEmpty {
                    ForEach(data.sources) { source in sourceChoice(source) }
                }
                DisclosureGroup("Request size limits") {
                    sizeField("Total bytes", value: $maxBytes, id: "seer-assistant-max-bytes")
                    sizeField("Bytes per source", value: $excerptBytes, id: "seer-assistant-excerpt-bytes")
                    if budget == nil { Text("Enter 1,024–131,072 total bytes and 1–131,072 bytes per source.") }
                }
                if let model {
                    Text("\(model.provider.title) receives the card, your message and selected excerpts. Charges may apply.")
                        .font(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } header: { heading("Request") }
        }
    }

    private func sourceChoice(_ source: SeerSource) -> some View {
        let allowed = model.map { source.providers.contains($0.provider) } ?? false
        let detail = [source.cardScoped ? "Card" : "Stack", source.statusName,
                      !allowed ? model.map { "Not shared with \($0.provider.title)" } : nil]
            .compactMap { $0 }.joined(separator: " · ")
        return Toggle(isOn: Binding(get: { allowed && !excluded.contains(source.id) }, set: { included in
            if included { excluded.remove(source.id) } else { excluded.insert(source.id) }
        })) {
            VStack(alignment: .leading, spacing: 3) {
                Text(source.label)
                Text(detail).font(.footnote)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .disabled(!allowed)
        .accessibilityLabel("Include \(source.label), \(detail)")
        .accessibilityIdentifier("seer-assistant-source-\(source.id)")
    }

    private func sizeField(_ label: String, value: Binding<String>, id: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.subheadline.weight(.semibold)).accessibilityHidden(true)
            TextField("", text: value)
                .keyboardType(.numberPad)
                .monospacedDigit()
                .accessibilityLabel(label)
                .accessibilityIdentifier(id)
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).foregroundStyle(Color(uiColor: .label)).textCase(nil).accessibilityAddTraits(.isHeader)
    }

    private func choice(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if selected {
                    Image(systemName: "checkmark").accessibilityHidden(true)
                }
            }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func requestExit(_ destination: Exit) {
        guard currentVisit else { return }
        if message.isEmpty { leave(destination) } else { exit = destination }
    }

    private func leave(_ destination: Exit) {
        guard currentVisit else { return }
        leaving = true
        switch destination {
        case .close: dismiss()
        case .settings: dismiss(); openSettings()
        case .web: dismiss(); openWeb?(.stack(card.stackKey))
        }
    }

    private func reload() {
        if currentVisit { refresh += 1 }
    }

    private func ask() {
        guard let data = snapshot, let model, let budget,
              mode == .ask || owned,
              !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let sent = message
        let sources = data.sources.compactMap { source in
            source.providers.contains(model.provider) && !excluded.contains(source.id) ? source.id : nil
        }
        submit(.askCard(card, mode: mode.rawValue, model: model, question: sent, sources: sources,
                        maxBytes: budget.total, excerptBytes: budget.excerpt, origin: origin.rawValue), sentMessage: sent)
    }

    private func act(on question: SeerQuestion, _ action: SeerAssistantAction) {
        guard snapshot?.questions.contains(question) == true else { return }
        submit(action)
    }

    private func submit(_ action: SeerAssistantAction, sentMessage: String? = nil) {
        guard currentVisit, canWrite, let task = store.submit(.assistant(action)) else { return }
        Task {
            let result = await task.value
            guard currentVisit else { return }
            switch result {
            case .confirmed:
                if let sentMessage, message == sentMessage { message = "" }
            case .refused:
                // A blocked packet can leave a failed question on the ship.
                reload()
            case .notSent, .unknown: break
            }
        }
    }


    private func readWhileWaiting(_ key: ReadKey) async {
        let client = store.client
        guard key.active else { return }
        while !Task.isCancelled, currentVisit, key == readKey {
            do {
                async let questions = client.questions(about: card)
                async let models = client.models()
                async let sources = client.sources(for: card)
                let loaded = try await Snapshot(key: key, questions: questions, models: models, sources: sources)
                guard !Task.isCancelled, currentVisit, key == readKey else { return }
                snapshot = loaded
                problem = nil
                if modelID.isEmpty { modelID = loaded.models.first?.id ?? "" }
                guard loaded.waiting else { return }
                try await Task.sleep(for: .seconds(2))
            } catch {
                guard !Task.isCancelled, currentVisit, key == readKey else { return }
                problem = SeerStore.describe(error)
                return
            }
        }
    }
}

private struct SeerQuestionSection: View {
    let client: SeerClient
    let question: SeerQuestion
    let openWeb: (() -> Void)?
    let writesDisabled: Bool
    let retry: () -> Void
    let dismiss: () -> Void
    let cancel: () -> Void

    var body: some View {
        Section {
            Text(question.prompt).font(.body.weight(.medium)).textSelection(.enabled)
            if let work = question.work, work.shown {
                if let problem = work.problem { Text(problem).foregroundStyle(SeerTone.danger) }
                if work.resultMissing { Text("The result is missing. Check Activity before retrying; you may be charged twice.") }
                if work.cancellable {
                    Button("Cancel request", role: .destructive, action: cancel)
                        .disabled(writesDisabled)
                        .accessibilityIdentifier("seer-question-cancel-\(question.id)")
                }
            }
            if let waiting = question.waiting {
                ProgressView { Text(waiting) }
            } else if question.status == "answered" {
                Text(question.response)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("seer-question-answer")
                if question.mode == "edit" {
                    DisclosureGroup("Review the edit") {
                        version("Before", question.before)
                        version("After", question.after)
                    }
                }
            } else if question.status == "failed" {
                DisclosureGroup("Error details") { Text(question.response).textSelection(.enabled) }
                if question.work?.resultMissing != true {
                    Text("Check Activity first. Retrying may incur another charge.").font(.footnote)
                }
                if question.mode != "edit" || question.owner == client.our.name {
                    Button("Try again", action: retry)
                        .disabled(writesDisabled)
                        .accessibilityIdentifier("seer-question-retry-\(question.id)")
                }
                Button("Dismiss", role: .destructive, action: dismiss)
                    .disabled(writesDisabled)
                    .accessibilityIdentifier("seer-question-dismiss-\(question.id)")
            }
            SeerPacketSection(client: client, reference: question.packetRef, citations: question.citations, openWeb: openWeb)
        } header: {
            Text("\(question.meta) · \(question.pill)")
                .foregroundStyle(Color(uiColor: .label))
                .textCase(nil)
                .accessibilityAddTraits(.isHeader)
        }
    }

    private func version(_ title: String, _ text: (title: String, front: String, back: String)) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Text(text.title).font(.body.weight(.semibold))
            SeerNoteText(note: SeerNote(text.front), font: .body)
            SeerNoteText(note: SeerNote(text.back), font: .body)
        }
        .accessibilityElement(children: .combine)
    }
}
