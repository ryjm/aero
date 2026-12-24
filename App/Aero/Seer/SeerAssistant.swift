import AeroKit
import SwiftUI

struct SeerAssistantVisit: Identifiable {
    let id = UUID()
    let chosen: SeerChoice
    let card: CardKey
    let item: SeerItem
    private var reviewOrigin: (page: SeerReviewSession.Page, visit: UUID)?

    init?(chosen: SeerChoice) {
        guard let row = chosen.row else { return nil }
        self.chosen = chosen
        item = row
        card = CardKey(owner: chosen.stack.owner, stack: chosen.stack.name, item: row.name)
    }

    init?(chosen: SeerChoice, review page: SeerReviewSession.Page, visit: UUID) {
        self.init(chosen: chosen)
        guard case let .card(face, _, _) = page, face.key == card, face.item == item else { return nil }
        reviewOrigin = (page, visit)
    }

    @MainActor func isCurrent(in store: SeerStore) -> Bool {
        guard store.assistantChoiceIsCurrent(chosen) else { return false }
        guard let reviewOrigin else { return true }
        return store.review.showsAssistantCard(from: reviewOrigin.page, visit: reviewOrigin.visit)
    }
}

struct SeerAssistantSheet: View {
    let store: SeerStore
    let selection: SeerAssistantVisit
    let isPresented: SeerPresentationCheck
    let openSettings: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.seerOpenWeb) private var openWeb
    @State private var snapshot: Snapshot?
    @State private var subjectPin = SeerAssistantSubjectPin.unread
    @State private var problem: String?
    @State private var refresh = 0
    @State private var mode = Mode.ask
    @State private var draft = SeerQuestionDraft()
    @State private var modelID = ""
    @State private var excluded: Set<String> = []
    @State private var maxBytes = "32768"
    @State private var excerptBytes = "8192"
    @State private var exit: Exit?
    @State private var leaving = false
    @FocusState private var focused: Field?
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var composerHeight: CGFloat?

    private enum Field: Hashable { case message, total, excerpt }

    private enum Mode: String { case ask, edit }

    private enum Exit { case close, settings, web }

    private struct ReadKey: Equatable {
        let active: Bool
        let revision: Int
        let refresh: Int
    }

    private struct Snapshot {
        let key: ReadKey
        let subject: SeerAssistantSubject
        let questions: [SeerQuestion]
        let models: [SeerModel]
        let sources: [SeerSource]
        let accounts: [SeerProvider: SeerAccountSlot]
        var waiting: Bool { questions.contains(where: \.active) || sources.contains(where: \.loading) }

        func inputs(for modelID: String) -> SeerQuestionInputs? {
            guard let model = models.first(where: { $0.id == modelID }) else { return nil }
            return SeerQuestionInputs(model: model, account: accounts[model.provider], sources: sources)
        }
    }

    private var card: CardKey { selection.card }
    private var currentVisit: Bool { !leaving && isPresented() }
    private var owned: Bool { card.owner == store.our }
    private var readKey: ReadKey { ReadKey(active: phase == .active, revision: store.contentRevision, refresh: refresh) }
    private var fresh: Bool { readKey.active && snapshot?.key == readKey && problem == nil }
    private var currentTarget: Bool {
        currentVisit && fresh && exit == nil && subjectPin != .replaced && selection.isCurrent(in: store)
    }
    private var canWrite: Bool { currentTarget && card.isFormAddressable && !store.assistantActionsDisabled }
    private var message: String { draft.text }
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
                ScrollViewReader { proxy in
                    editor.onChange(of: fresh ? snapshot?.questions : nil, initial: true) { _, questions in
                        guard let questions, currentVisit, let id = store.showAcceptedQuestion(in: questions) else { return }
                        if focused == nil { proxy.scrollTo(id, anchor: .top) }
                    }
                }
            }
        }
        .seerSourceSheets(store: store, isPresented: { currentVisit && exit == nil })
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
        GeometryReader { geometry in
            conversation
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if let snapshot, !snapshot.models.isEmpty, card.isFormAddressable {
                        let reading = typeSize.isAccessibilitySize && focused == nil
                        let limit = geometry.size.height * (reading ? 0.4 : 0.6)
                        ScrollView {
                            composer(snapshot)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 8)
                                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { composerHeight = $0 }
                        }
                        .frame(height: min(composerHeight ?? limit, limit))
                        .scrollBounceBehavior(.basedOnSize)
                        .scrollDismissesKeyboard(.interactively)
                        .background(SeerInk.card)
                    }
                }
        }
        .presentationDetents([.large])
        .seerSheetMutationStatus(store)
        .navigationTitle("Card assistant")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                SeerSheetClose(title: "Done") { requestExit(.close) }
                    .accessibilityIdentifier("seer-assistant-done")
            }
        }
    }

    private var conversation: some View {
        Form {
            if subjectPin == .replaced || !selection.isCurrent(in: store) {
                Text("This card changed. Close and reopen it.")
            }
            if let problem {
                Text(problem).foregroundStyle(SeerTone.danger)
                Button("Reload assistant", action: reload)
            }
            if let snapshot {
                ForEach(snapshot.questions.reversed()) { question in
                    let retry = historyChoice(.retryQuestion(question), in: snapshot)
                    let remove = historyChoice(.deleteQuestion(question), in: snapshot)
                    let cancel = historyChoice(.cancelQuestion(question, operator: store.our), in: snapshot)
                    SeerQuestionSection(client: store.client, question: question, openWeb: stackOnWeb,
                                        writesDisabled: !canWrite, retryDisabled: retry.inputs?.hasVersions(ownedBy: store.our) != true ||
                                            !retry.permitsCurrentSlot(retry.action, in: store),
                                        retry: { submit(retry, from: snapshot.key) },
                                        dismiss: { submit(remove, from: snapshot.key) },
                                        cancel: { submit(cancel, from: snapshot.key) })
                }
            } else if problem == nil {
                ProgressView("Loading assistant")
            }
            let item = selection.item
            Section { SeerNoteText(note: SeerNote(item.content.front), font: .body) } header: { heading(item.content.title) }
            if let snapshot { options(snapshot) }
            SeerLearningSection(client: store.client, card: card)
            if let stackOnWeb {
                Button("Open stack on web", action: stackOnWeb)
                    .accessibilityIdentifier("seer-assistant-web")
            }
            if let problem = store.readProblem { SeerLibraryReload(store: store, problem: problem) }
        }
        .lineLimit(nil)
        .scrollDismissesKeyboard(.immediately)
    }

    @ViewBuilder private func options(_ data: Snapshot) -> some View {
        if !card.isFormAddressable {
            Text("This imported card ID is read-only.")
        } else if data.models.isEmpty {
            Button("Connect an assistant in Settings") { requestExit(.settings) }
                .accessibilityIdentifier("seer-assistant-connect")
        } else {
            if !owned {
                Text("Only the owner can edit this card.").accessibilityIdentifier("seer-assistant-mode-ask")
            }
            if data.models.count > 1 {
                Section {
                    ForEach(data.models) { option in
                        choice(option.optionLabel, selected: modelID == option.id) {
                            guard currentVisit, snapshot?.models.contains(option) == true else { return }
                            modelID = option.id
                            draft.choose(data.inputs(for: option.id))
                        }
                        .accessibilityIdentifier("seer-assistant-model-\(option.id)")
                    }
                } header: { heading("Assistant") }
            } else if let option = data.models.first {
                LabeledContent("Assistant", value: option.label)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Assistant")
                    .accessibilityValue(option.label)
                    .accessibilityIdentifier("seer-assistant-only-model")
            }
        }
        Section {
            DisclosureGroup {
                if !data.models.isEmpty, card.isFormAddressable {
                    ForEach(data.sources) { source in sourceChoice(source) }
                    sizeField("Total bytes", value: $maxBytes, field: .total, id: "seer-assistant-max-bytes")
                    sizeField("Bytes per source", value: $excerptBytes, field: .excerpt, id: "seer-assistant-excerpt-bytes")
                    if budget == nil { Text("Enter 1,024–131,072 total bytes and 1–131,072 bytes per source.") }
                }
                SeerSourcesSection(store: store, chosen: selection.chosen, revision: data.key.revision, subject: data.subject,
                                   sources: data.sources, isCurrent: { currentTarget })
            } label: {
                Text("Sources (\(data.sources.count))").accessibilityIdentifier("seer-assistant-sources")
            }
        }
    }

    private func selectedSources(_ inputs: SeerQuestionInputs) -> [String] {
        inputs.eligible.compactMap { excluded.contains($0.id) ? nil : $0.id }
    }

    private func composer(_ data: Snapshot) -> some View {
        let request = request(in: data)
        let generation = draft.generation
        let consent = data.inputs(for: modelID).map { inputs in
            let count = selectedSources(inputs).count
            let provider = inputs.model.provider.title
            if count == 0 { return "Sends this card and your message to \(provider). Charges may apply." }
            return "Sends this card, your message and \(count) source \(count == 1 ? "excerpt" : "excerpts") to \(provider). Charges may apply."
        }
        return VStack(alignment: .leading, spacing: 8) {
            if owned {
                Picker("Mode", selection: Binding(get: { mode }, set: { chooseMode($0) })) {
                    Text("Ask").tag(Mode.ask).accessibilityIdentifier("seer-assistant-mode-ask")
                    Text("Edit").tag(Mode.edit).accessibilityIdentifier("seer-assistant-mode-edit")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            let label = mode == .edit ? "Edit instruction" : "Question"
            TextField(label, text: Binding(get: { message }, set: { draft.write($0, for: data.inputs(for: modelID)) }), axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...(typeSize.isAccessibilitySize ? 2 : 4))
                .focused($focused, equals: .message)
                .accessibilityLabel(label)
                .accessibilityIdentifier("seer-assistant-message")
            if draft.changed {
                Text("The assistant or sources changed. Clear the message before writing a new request.")
            } else if draft.submitted && !store.mutationPending && store.mutationMessage == nil {
                Text("Check the previous request before sending another.")
            }
            if let consent {
                Text(consent)
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("seer-assistant-consent")
            }
            Button(mode == .edit ? "Send edit instruction" : "Send question") {
                guard let request else { return }
                submit(request, from: data.key, generation: generation)
            }
            .buttonStyle(SeerButtonStyle(.primary))
            .disabled(!canWrite || request == nil || draft.submitted)
            .accessibilityHint(consent ?? "")
            .accessibilityIdentifier("seer-assistant-send")
        }
    }

    private func chooseMode(_ next: Mode) {
        guard mode != next else { return }
        mode = next
        draft.optionsChanged()
    }

    private func sourceChoice(_ source: SeerSource) -> some View {
        let recipient = model
        let allowed = source.hasDetailVersion(ownedBy: store.our) && (recipient.map { source.providers.contains($0.provider) } ?? false)
        let detail = [source.cardScoped ? "Card" : "Stack", source.statusName,
                      !allowed ? model.map { "Not shared with \($0.provider.title)" } : nil]
            .compactMap { $0 }.joined(separator: " · ")
        return Toggle(isOn: Binding(get: { allowed && !excluded.contains(source.id) }, set: { included in
            guard allowed, currentVisit, recipient == model, snapshot?.sources.contains(source) == true,
                  included == excluded.contains(source.id) else { return }
            draft.optionsChanged()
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

    private func sizeField(_ label: String, value: Binding<String>, field: Field, id: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.subheadline.weight(.semibold)).accessibilityHidden(true)
            TextField("", text: Binding(get: { value.wrappedValue }, set: { next in
                guard value.wrappedValue != next else { return }
                value.wrappedValue = next
                draft.optionsChanged()
            }))
                .focused($focused, equals: field)
                .keyboardType(.numberPad)
                .monospacedDigit()
                .accessibilityLabel(label)
                .accessibilityIdentifier(id)
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).seerSectionHeading()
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

    private func request(in data: Snapshot) -> SeerQuestionChoice? {
        guard let inputs = data.inputs(for: modelID), inputs.hasVersions(ownedBy: store.our),
              draft.permits(inputs), let budget, mode == .ask || owned,
              !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let sources = selectedSources(inputs)
        let action = SeerAssistantAction.askCard(card, mode: mode.rawValue, model: inputs.model, question: message, sources: sources,
                                                 maxBytes: budget.total, excerptBytes: budget.excerpt)
        let choice = SeerQuestionChoice(chosen: selection.chosen, revision: data.key.revision, subject: data.subject, action: action, inputs: inputs)
        return choice.permitsCurrentSlot(action, in: store) ? choice : nil
    }

    private func historyChoice(_ action: SeerAssistantAction, in data: Snapshot) -> SeerQuestionChoice {
        let inputs: SeerQuestionInputs? = if case let .retryQuestion(q) = action { data.inputs(for: q.modelID) } else { nil }
        return SeerQuestionChoice(chosen: selection.chosen, revision: data.key.revision, subject: data.subject, action: action, inputs: inputs)
    }

    private func submit(_ choice: SeerQuestionChoice, from key: ReadKey, generation: Int? = nil) {
        let stillShown: @MainActor () -> Bool = {
            guard currentTarget, let data = snapshot, data.key == key else { return false }
            if let generation { return draft.generation == generation && request(in: data) == choice }
            switch choice.action {
            case let .retryQuestion(q), let .deleteQuestion(q), let .cancelQuestion(q, _):
                return data.questions.contains(q) && historyChoice(choice.action, in: data) == choice
            default: return false
            }
        }
        guard canWrite, stillShown() else { return }
        let submission = if let generation {
            draft.submit(choice, from: generation, in: store, while: stillShown)
        } else {
            store.submit(choice.action, for: .question(choice), while: stillShown)
        }
        guard let task = submission else { return }
        focused = nil
        Task {
            let result = await task.value
            guard currentVisit else { return }
            if let generation { draft.finished(result, generation: generation) }
            switch result {
            case .refused, .notSent: reload()
            case .confirmed, .unknown: break
            }
        }
    }


    private func readWhileWaiting(_ key: ReadKey) async {
        let client = store.client
        guard key.active, subjectPin != .replaced else { return }
        while !Task.isCancelled, currentVisit, key == readKey {
            do {
                async let questions = client.questions(about: card)
                async let models = client.models()
                async let sources = client.sources(for: card)
                async let accounts = client.accountSlots()
                let subject = try await client.assistantSubject(for: selection.chosen)
                guard !Task.isCancelled, currentVisit, key == readKey, subjectPin.accept(subject) else { return }
                let slots = try await accounts
                let options = try await SeerModel.ordered(models, codexSignedIn: slots[.codex] != nil)
                let loaded = try await Snapshot(key: key, subject: subject, questions: questions, models: options, sources: sources, accounts: slots)
                guard !Task.isCancelled, currentVisit, key == readKey else { return }
                snapshot = loaded
                problem = nil
                if modelID.isEmpty || loaded.models.count == 1 {
                    modelID = loaded.models.first?.id ?? ""
                }
                store.showSharing(in: loaded.sources)
                draft.observe(loaded.inputs(for: modelID))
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
    let retryDisabled: Bool
    let retry: () -> Void
    let dismiss: () -> Void
    let cancel: () -> Void

    var body: some View {
        Section {
            Text(question.prompt).font(.body.weight(.medium)).textSelection(.enabled).id(question.id)
            if let work = question.work, work.shown {
                if let problem = work.problem {
                    Text(problem).foregroundStyle(SeerTone.danger)
                        .accessibilityIdentifier("seer-question-problem-\(question.id)")
                }
                if work.resultMissing { Text("The result is missing. Check Activity before retrying; you may be charged twice.") }
            }
            if let waiting = question.waiting {
                HStack {
                    ProgressView().accessibilityHidden(true)
                    Text(waiting).accessibilityIdentifier("seer-question-waiting-\(question.id)")
                }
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
                        .disabled(writesDisabled || retryDisabled)
                        .accessibilityIdentifier("seer-question-retry-\(question.id)")
                }
                Button("Dismiss", role: .destructive, action: dismiss)
                    .disabled(writesDisabled)
                    .accessibilityIdentifier("seer-question-dismiss-\(question.id)")
            }
            if question.work?.cancellable == true {
                Button("Cancel request", role: .destructive, action: cancel)
                    .disabled(writesDisabled)
                    .accessibilityIdentifier("seer-question-cancel-\(question.id)")
            }
            SeerPacketSection(client: client, reference: question.packetRef, citations: question.citations, openWeb: openWeb)
        } header: {
            if !question.modelLabel.isEmpty {
                Text(verbatim: question.modelLabel)
                    .foregroundStyle(Color(uiColor: .label))
                    .textCase(nil)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("seer-question-model-\(question.id)")
            }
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
