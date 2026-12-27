import AeroKit
import SwiftUI
import UniformTypeIdentifiers

private extension SeerSource.Scope {
    var stackKey: StackKey? {
        guard case let .stack(owner, name, _) = self, let ship = Ship(owner),
              let stack = try? StackName(stored: name) else { return nil }
        return StackKey(owner: ship, name: stack)
    }

    var webDestination: SeerWebDestination? {
        switch self {
        case .stack:
            guard let stackKey, stackKey.name.isFormAddressable else { return nil }
            return .stack(stackKey)
        case .capture, .change: return .inbox
        }
    }

    var heading: String {
        switch self {
        case .stack(_, _, nil): "Stack sources"
        case .stack: "Card sources"
        case .capture, .change: "Sources for this draft"
        }
    }
}

struct SeerStackSourcesSheet: View {
    let store: SeerStore
    let chosen: SeerChoice
    let isPresented: @MainActor () -> Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.seerOpenWeb) private var openWeb
    @State private var sources: [SeerSource]?
    @State private var problem: String?
    @State private var loadedRevision: Int?
    @State private var pin = SeerAssistantSubjectPin.unread
    @State private var generation = UUID()
    @State private var retry = 0

    @State private var leaving = false
    private var key: StackKey { chosen.stack }
    private var currentVisit: Bool { !leaving && isPresented() }
    private struct ReadKey: Equatable { let active: Bool; let revision: Int; let retry: Int }
    private var readKey: ReadKey { ReadKey(active: phase == .active, revision: store.contentRevision, retry: retry) }

    var body: some View {
        NavigationStack {
            Form {
                if let problem {
                    Text(problem).foregroundStyle(SeerTone.danger)
                    Button("Reload sources") { retry += 1 }
                    if key.name.isFormAddressable, let openWeb {
                        Button("Open stack sources on the web") { openWeb(.stack(key)) }
                    }
                }
                if !store.assistantChoiceIsCurrent(chosen) {
                    Text("This stack changed. Close sources and choose it again.")
                } else if phase == .active, let sources, let revision = loadedRevision, let subject = pin.subject {
                    SeerSourcesSection(store: store, chosen: chosen, revision: revision, subject: subject, sources: sources,
                                       isCurrent: { currentVisit && readKey.active && loadedRevision == store.contentRevision && problem == nil })
                } else if problem == nil {
                    ProgressView("Loading sources…")
                }
            }
            .navigationTitle(store.library.value?.stack(key)?.title ?? key.name.rawValue)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SeerSheetClose(title: "Done") { leaving = true; generation = UUID(); dismiss() }
                }
            }
            .seerSheetMutationStatus(store)
            .refreshable { retry += 1 }
        }
        .seerSourceSheets(store: store, isPresented: { currentVisit })
        .tint(Color(uiColor: .label))
        .task(id: readKey) { await load(readKey) }
        .onDisappear { generation = UUID() }
    }

    private func load(_ request: ReadKey) async {
        let ticket = UUID()
        generation = ticket
        guard request.active else { loadedRevision = nil; return }
        var patience = SeerPollPatience()
        repeat {
            do {
                let observed = try await store.client.assistantSubject(for: chosen)
                guard !Task.isCancelled, currentVisit, generation == ticket, readKey == request else { return }
                guard pin.accept(observed) else {
                    problem = "This stack changed. Close sources and choose it again."
                    loadedRevision = nil
                    return
                }
                let rows = try await store.client.sources(for: key)
                guard !Task.isCancelled, generation == ticket, readKey == request else { return }
                sources = rows
                problem = nil
                loadedRevision = request.revision
                patience = SeerPollPatience()
                guard rows.contains(where: \.loading) else { return }
                try await Task.sleep(for: .seconds(2))
            } catch {
                guard !Task.isCancelled, generation == ticket, readKey == request else { return }
                if loadedRevision == request.revision, patience.allowsAnotherRead(after: error) {
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                    continue
                }
                problem = SeerStore.describe(error)
                loadedRevision = nil
                return
            }
        } while !Task.isCancelled && generation == ticket && readKey == request
    }
}

private struct SeerSourcePage: Identifiable {
    enum Page { case add, detail(SeerSource), remove(SeerSource) }
    let id = UUID()
    let page: Page
    let choice: SeerPresentedSourceChoice
    let isCurrent: @MainActor () -> Bool
}

private struct SeerPresentSourceKey: EnvironmentKey {
    static let defaultValue: @MainActor (SeerSourcePage) -> Void = { _ in
        preconditionFailure("SeerSourcesSection requires a seerSourceSheets(store:) ancestor")
    }
}

private extension EnvironmentValues {
    var seerPresentSource: @MainActor (SeerSourcePage) -> Void {
        get { self[SeerPresentSourceKey.self] }
        set { self[SeerPresentSourceKey.self] = newValue }
    }
}

extension View {
    func seerSourceSheets(store: SeerStore, isPresented: @escaping @MainActor () -> Bool) -> some View {
        modifier(SeerSourceSheets(store: store, isPresented: isPresented))
    }
}

private struct SeerSourceSheets: ViewModifier {
    let store: SeerStore
    let isPresented: @MainActor () -> Bool
    @State private var sheet = SeerSheetSelection<SeerSourcePage>()

    func body(content: Content) -> some View {
        content
            .environment(\.seerPresentSource, { selection in
                guard isPresented(), sheet.item == nil, selection.isCurrent() else { return }
                sheet.item = selection
            })
            .sheet(item: sheet.binding) { selection in
                let presented: @MainActor () -> Bool = { [sheet] in isPresented() && sheet.shows(selection) }
                let current: @MainActor () -> Bool = { presented() && selection.isCurrent() }
                Group {
                    switch selection.page {
                    case .add:
                        SeerAddSourceSheet(store: store, choice: selection.choice, isPresented: current)
                    case let .detail(source):
                        SeerSourceDetail(store: store, choice: selection.choice, original: source,
                                         isPresented: presented, parentIsCurrent: selection.isCurrent)
                    case let .remove(source):
                        SeerRemoveSourceSheet(store: store, choice: selection.choice, source: source, isPresented: current)
                    }
                }
                .id(selection.id)
                .tint(Color(uiColor: .label))
            }
    }
}

struct SeerSourcesSection: View {
    let store: SeerStore
    let choice: SeerPresentedSourceChoice
    let sources: [SeerSource]
    let isCurrent: @MainActor () -> Bool
    @Environment(\.seerPresentSource) private var present

    init(store: SeerStore, chosen: SeerChoice, revision: Int, subject: SeerAssistantSubject,
         sources: [SeerSource], isCurrent: @escaping @MainActor () -> Bool) {
        self.store = store
        choice = .assistant(SeerSourceChoice(chosen: chosen, revision: revision, subject: subject, source: nil))
        self.sources = sources
        self.isCurrent = isCurrent
    }

    init(store: SeerStore, inbox: SeerInboxChoice, scope: SeerSource.Scope, sources: [SeerSource],
         isCurrent: @escaping @MainActor () -> Bool) {
        self.store = store
        choice = .inbox(inbox, SeerInboxSourceSlot(scope: scope, source: nil))
        self.sources = sources
        self.isCurrent = isCurrent
    }

    private var scope: SeerSource.Scope { choice.scope }

    private func open(_ page: SeerSourcePage.Page, source: SeerSource? = nil) {
        guard choice.revision == store.contentRevision, choice.parentIsCurrent(in: store), isCurrent() else { return }
        present(SeerSourcePage(page: page, choice: choice.selecting(source, revision: choice.revision),
                               isCurrent: isCurrent))
    }

    var body: some View {
        switch scope {
        case .stack(_, _, .some), .capture:
            Text(scope.heading).font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
            attachments
        case .stack(_, _, nil), .change:
            Section {
                attachments
            } header: {
                Text(scope.heading).foregroundStyle(Color(uiColor: .label))
            } footer: {
                if case .stack = scope {
                    Text("References for any card in this stack.").foregroundStyle(Color(uiColor: .label))
                }
            }
        }
    }

    @ViewBuilder private var attachments: some View {
        let rows = sources.filter { $0.active && $0.scope == scope }
        if rows.isEmpty { Text("No sources attached.") }
        ForEach(rows) { source in
            Button { open(.detail(source), source: source) } label: {
                SeerSourceRow(source: source)
            }
            .accessibilityIdentifier("seer-source-\(source.id)")
            .swipeActions(allowsFullSwipe: false) {
                Button("Remove", role: .destructive) { open(.remove(source), source: source) }
                    .disabled(!isCurrent() || !source.hasDetailVersion(ownedBy: store.our) || choice.actionsDisabled(in: store))
            }
        }
        Button("Add source", systemImage: "plus") { open(.add) }
            .disabled(!isCurrent() || choice.actionsDisabled(in: store))
            .accessibilityIdentifier("seer-add-source")
    }
}

struct SeerSourceRow: View {
    let source: SeerSource

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(source.label).font(.body.weight(.medium))
            Text("\(source.kindName) · \(source.statusName)")
                .font(.footnote)
                .foregroundStyle(source.acquisition == "failed" ? SeerTone.danger : Color(uiColor: .label))
            if !source.locator.isEmpty { Text(source.locator).font(.footnote.monospaced()) }
        }
        .foregroundStyle(Color(uiColor: .label))
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }
}

private struct SeerRemoveSourceSheet: View {
    let store: SeerStore
    let choice: SeerPresentedSourceChoice
    let source: SeerSource
    let isPresented: @MainActor () -> Bool

    var body: some View {
        SeerFormSheet(store: store, title: "Remove source?", confirm: "Remove source",
                      action: current ? .assistant(.removeSource(source)) : nil, dirty: false,
                      sourceForm: SeerSourceForm(choice: choice, shows: { $0 == .removeSource(source) && current })) {
            SeerReadingLabel(text: "Remove “\(source.label)” from future requests? Saved copies used in earlier requests remain on your ship.", alignment: .left)
        }
    }

    private var current: Bool {
        isPresented() && choice.parentIsCurrent(in: store) && store.contentRevision == choice.revision
    }
}

private struct SeerSourceDetail: View {
    let store: SeerStore
    let choice: SeerPresentedSourceChoice
    let original: SeerSource
    let isPresented: @MainActor () -> Bool
    let parentIsCurrent: @MainActor () -> Bool
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @Environment(\.seerOpenWeb) private var openWeb
    @State private var source: SeerSource?
    @State private var draft = SeerSourceDraft()
    @State private var loadedRevision: Int?
    @State private var problem: String?
    @State private var retry = 0
    @State private var removing = SeerSheetSelection<SeerSourcePage>()
    @State private var leaving = false
    @State private var generation = UUID()

    private struct ReadKey: Equatable { let active: Bool; let revision: Int; let retry: Int }
    private var readKey: ReadKey { ReadKey(active: phase == .active, revision: store.contentRevision, retry: retry) }
    private var current: Bool {
        !leaving && isPresented() && parentIsCurrent() && choice.parentIsCurrent(in: store) &&
            (!choice.isInbox || source == original) &&
            phase == .active && loadedRevision == store.contentRevision && problem == nil
    }

    var body: some View {
        NavigationStack {
            Form {
                if let problem {
                    Text(problem).foregroundStyle(SeerTone.danger)
                    Button("Reload source") { retry += 1 }
                }
                if phase == .active, let source, let revision = loadedRevision {
                    fields(source, revision: revision)
                } else if phase == .active, loadedRevision == store.contentRevision {
                    Text("This source is no longer attached.")
                } else if problem == nil { ProgressView("Loading source…") }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(source?.label ?? original.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    SeerSheetClose(title: "Done") { leaving = true; generation = UUID(); dismiss() }
                        .accessibilityIdentifier("seer-source-done")
                }
            }
            .seerSheetMutationStatus(store)
        }
        .sheet(item: removing.binding) { selected in
            if case let .remove(row) = selected.page {
                SeerRemoveSourceSheet(store: store, choice: selected.choice, source: row, isPresented: { [removing] in
                    removing.shows(selected) && selected.isCurrent()
                })
                .id(selected.id)
            }
        }
        .task(id: readKey) { await load(readKey) }
        .onDisappear { generation = UUID() }
    }

    @ViewBuilder private func fields(_ source: SeerSource, revision: Int) -> some View {
        let choice = self.choice.selecting(source, revision: revision)
        let writable = current && source.hasDetailVersion(ownedBy: store.our) && removing.item == nil && !choice.actionsDisabled(in: store)
        Section {
            SeerSourceRow(source: source)
            if source.acquisition == "failed" {
                if !source.error.isEmpty {
                    DisclosureGroup("Loading error details") { Text(source.error).textSelection(.enabled) }
                }
                Button("Try loading again") { send(.retrySource(source), for: choice) }.disabled(!writable)
            }
            if source.kind == "clay", !source.loading {
                Button("Refresh from ship file") { send(.refreshSource(source), for: choice) }.disabled(!writable)
            }
            if source.kind == "clay", let destination = source.scope.webDestination, let openWeb {
                Button("Check for changed files on the web") { if isPresented() { openWeb(destination) } }
            }
        }
        Section {
            if let ref = source.snapshot {
                SeerSourcePreview(store: store, ref: ref, scope: source.scope, isPresented: isPresented)
                    .id(ref)
            } else { Text("No saved copy is available yet.") }
        } header: { heading("Saved text") }
        Section {
            ForEach(SeerProvider.allCases) { provider in
                Toggle(provider == .codex ? "Codex" : "Claude", isOn: Binding(
                    get: { draft.providers.contains(provider) },
                    set: { if $0 { draft.providers.insert(provider) } else { draft.providers.remove(provider) } }
                ))
                .disabled(!writable)
                .accessibilityIdentifier("seer-source-allow-\(provider.rawValue)")
            }
            let sharing = SeerAssistantAction.shareSource(source, providers: draft.providers)
            Button("Save sharing permissions") { send(sharing, for: choice) }
                .disabled(!writable || draft.providers == source.providers)
                .accessibilityIdentifier("seer-save-sharing")
        } header: { heading("Allow this source to be sent to") } footer: {
            Text("Text already sent cannot be recalled.")
                .foregroundStyle(Color(uiColor: .label))
        }
        Section {
            TextField("Source name", text: $draft.label, axis: .vertical)
                .disabled(!writable)
            let name = draft.label.trimmingCharacters(in: .whitespacesAndNewlines)
            Button("Rename source") { send(.renameSource(source, label: name), for: choice) }
                .disabled(!writable || name == source.label || name.isEmpty || name.utf8.count > 240)
        } header: { heading("Source name") }
        Section {
            Button("Remove source", role: .destructive) {
                guard shows(choice), removing.item == nil else { return }
                removing.item = SeerSourcePage(page: .remove(source), choice: choice, isCurrent: { shows(choice) })
            }
            .disabled(!writable)
        }
    }

    private func heading(_ text: String) -> some View { Text(text).foregroundStyle(Color(uiColor: .label)) }

    private func shows(_ choice: SeerPresentedSourceChoice) -> Bool {
        current && loadedRevision == choice.revision && source == choice.source
    }

    private func send(_ action: SeerAssistantAction, for choice: SeerPresentedSourceChoice) {
        choice.submit(action, in: store, while: {
            guard shows(choice), removing.item == nil else { return false }
            switch action {
            case let .renameSource(_, sent): return draft.label.trimmingCharacters(in: .whitespacesAndNewlines) == sent
            case let .shareSource(_, sent): return draft.providers == sent
            default: return true
            }
        })
    }

    private func load(_ request: ReadKey) async {
        let ticket = UUID()
        generation = ticket
        guard request.active else { loadedRevision = nil; return }
        var patience = SeerPollPatience()
        repeat {
            do {
                let rows = try await store.client.read(SeerReadQuery(kind: .context, id: original.id, detail: true))
                let row = try rows.count == 1 ? SeerSource(rows[0]) : nil
                let current = row.flatMap { $0.active && $0.sameAttachment(as: original) ? $0 : nil }
                guard !Task.isCancelled, isPresented(), generation == ticket, readKey == request else { return }
                draft.observe(current)
                source = current
                loadedRevision = request.revision
                problem = nil
                patience = SeerPollPatience()
                guard current?.loading == true else { return }
                try await Task.sleep(for: .seconds(2))
            } catch {
                guard !Task.isCancelled, isPresented(), generation == ticket, readKey == request else { return }
                if loadedRevision == request.revision, patience.allowsAnotherRead(after: error) {
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                    continue
                }
                problem = SeerStore.describe(error)
                loadedRevision = nil
                return
            }
        } while !Task.isCancelled && isPresented() && generation == ticket && readKey == request
    }
}

private struct SeerSourcePreview: View {
    let store: SeerStore
    let ref: String
    let scope: SeerSource.Scope
    let isPresented: @MainActor () -> Bool
    @Environment(\.seerOpenWeb) private var openWeb
    @State private var saved: SeerSnapshot?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let saved {
                if let retrieved = saved.retrieved { Text("Saved \(SeerTime.display(retrieved))").font(.footnote) }
                if saved.partial { Text("Partial saved text (up to 32 KB).").font(.footnote) }
                if case .stack = scope, saved.text.hasPrefix("=== listing "),
                   let destination = scope.webDestination, let openWeb {
                    Button("Choose files from this listing on the web") { if isPresented() { openWeb(destination) } }
                }
                Text(saved.text).font(.footnote.monospaced()).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("seer-source-saved-text")
            } else if failed {
                Text("The saved copy is unavailable.").foregroundStyle(SeerTone.danger)
                Button("Reload saved text") { attempt += 1 }
            } else { ProgressView("Loading saved text…") }
        }
        .task(id: attempt) {
            guard isPresented() else { return }
            failed = false
            do {
                let copy = try await store.client.snapshot(ref)
                guard !Task.isCancelled, isPresented() else { return }
                saved = copy
            } catch {
                guard !Task.isCancelled, isPresented() else { return }
                failed = true
            }
        }
    }
}

private struct SeerAddSourceSheet: View {
    let store: SeerStore
    let choice: SeerPresentedSourceChoice
    let isPresented: @MainActor () -> Bool
    @Environment(\.seerOpenWeb) private var openWeb
    @State private var kind = Kind.note
    @State private var label = ""
    @State private var text = ""
    @State private var clay = ""
    @State private var web = ""
    @State private var file: SeerSourceFile?
    @State private var importing = false
    @State private var importID = UUID()
    @State private var pendingFile: URL?
    @State private var fileProblem: String?
    @State private var confirmWeb = false

    private enum Kind { case note, clay, file, web }
    private var scope: SeerSource.Scope { choice.scope }
    private var current: Bool {
        isPresented() && store.contentRevision == choice.revision && choice.parentIsCurrent(in: store)
    }
    private var dirty: Bool { !label.isEmpty || !text.isEmpty || !clay.isEmpty || !web.isEmpty || file != nil }
    private var action: SeerAction? {
        guard current, !importing, pendingFile == nil, !confirmWeb else { return nil }
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name.utf8.count <= 240 else { return nil }
        let source: SeerAssistantAction.NewSource
        switch kind {
        case .note:
            guard text.utf8.count <= SeerSourceFile.byteLimit, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            source = .note(text)
        case .clay:
            let path = clay.trimmingCharacters(in: .whitespacesAndNewlines)
            guard path.hasPrefix("/"), path.utf8.count <= 2048 else { return nil }
            source = .shipFile(path)
        case .file:
            guard let file else { return nil }
            source = .localFile(name: file.name, text: file.text)
        case .web:
            let address = web.trimmingCharacters(in: .whitespacesAndNewlines)
            guard address.utf8.count <= 2048, let url = URLComponents(string: address),
                  let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  let host = url.host, !host.isEmpty,
                  url.user == nil, url.password == nil else { return nil }
            source = .webPage(address)
        }
        return .assistant(.addSource(scope, source, label: name))
    }

    var body: some View {
        SeerFormSheet(store: store, title: "Add source", confirm: kind == .note ? "Save note" : "Add source",
                      action: action, dirty: dirty, showsConfirmTitle: kind == .note,
                      sourceForm: SeerSourceForm(choice: choice, shows: { action == .assistant($0) })) {
            if store.contentRevision != choice.revision || (store.settledLibrary != nil && !choice.parentIsCurrent(in: store)) {
                if choice.isInbox {
                    Text("This source draft is no longer current. Close it and reopen the draft from Inbox.")
                } else {
                    Text("This source draft is no longer current. Close it and choose the stack or card again.")
                }
            }
            Section {
                Picker("Source type", selection: $kind) {
                    Text("Note").tag(Kind.note)
                    Text("Ship file").tag(Kind.clay)
                    if case .stack = scope { Text("Local file").tag(Kind.file) }
                    Text("Web page").tag(Kind.web)
                }
            }
            Section {
                TextField("", text: $label, axis: .vertical)
                    .accessibilityLabel("Name (optional)")
                    .accessibilityIdentifier("seer-source-label")
                if label.utf8.count > 240 { Text("Use a name of 240 bytes or less.").foregroundStyle(SeerTone.danger) }
            } header: { Text("Name (optional)").foregroundStyle(Color(uiColor: .label)) }
            switch kind {
            case .note:
                Section {
                    TextField("", text: $text, axis: .vertical)
                        .accessibilityLabel("Source text")
                        .lineLimit(3...12)
                        .accessibilityIdentifier("seer-source-note")
                    if text.utf8.count > SeerSourceFile.byteLimit { Text("Use 128 KB of text or less.").foregroundStyle(SeerTone.danger) }
                } header: { Text("Source text").foregroundStyle(Color(uiColor: .label)) }
            case .clay:
                Section {
                    TextField("", text: $clay, axis: .vertical)
                        .accessibilityLabel("Ship file path")
                        .font(.body.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled()
                    if let destination = scope.webDestination, let openWeb {
                        Button(scope.stackKey == nil ? "Open draft sources on the web" : "Browse ship files on the web") {
                            guard isPresented() else { return }
                            if dirty { confirmWeb = true } else { openWeb(destination) }
                        }
                        .confirmationDialog("Discard this draft and browse ship files?", isPresented: $confirmWeb, titleVisibility: .visible) {
                            Button("Discard and open on the web", role: .destructive) { if isPresented() { openWeb(destination) } }
                        }
                    }
                } header: { Text("Ship file path").foregroundStyle(Color(uiColor: .label)) } footer: {
                    Text("For example: /\(store.our.name)/base/gen/hood/hi/hoon").foregroundStyle(Color(uiColor: .label))
                }
            case .file:
                Section {
                    Button(file?.name ?? "Choose a text file") { if current { importing = true } }
                    if let fileProblem { Text(fileProblem).foregroundStyle(SeerTone.danger) }
                    if pendingFile != nil { ProgressView("Reading file…") }
                } footer: { Text("UTF-8 text, up to 128 KB.").foregroundStyle(Color(uiColor: .label)) }
            case .web:
                Section {
                    TextField("", text: $web, axis: .vertical)
                        .accessibilityLabel("Public URL")
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                } header: { Text("Public URL").foregroundStyle(Color(uiColor: .label)) } footer: {
                    Text("Your ship fetches the page and saves its text.").foregroundStyle(Color(uiColor: .label))
                }
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.item]) { result in
            guard current, kind == .file else { return }
            switch result {
            case let .success(url):
                file = nil
                fileProblem = nil
                pendingFile = url
                importID = UUID()
            case let .failure(error):
                if (error as NSError).code != NSUserCancelledError { fileProblem = "The file could not be opened."; file = nil }
            }
        }
        .onChange(of: kind) {
            if pendingFile != nil, kind != .file {
                pendingFile = nil
                importID = UUID()
            }
        }
        .task(id: importID) {
            guard let pendingFile else { return }
            let ticket = importID
            let result = await Task.detached(priority: .userInitiated) { Result { try SeerSourceFile(reading: pendingFile) } }.value
            guard !Task.isCancelled, ticket == importID else { return }
            self.pendingFile = nil
            guard current, kind == .file else { return }
            switch result {
            case let .success(value):
                file = value
                if label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { label = value.name }
            case let .failure(error): fileProblem = (error as? SeerSourceFile.Problem)?.errorDescription ?? "The file could not be read."
            }
        }
    }
}

struct SeerSourceFile: Sendable {
    static let byteLimit = 131_072
    let name: String
    let text: String

    enum Problem: LocalizedError, Equatable {
        case notFile, tooLarge, notText, empty, changed

        var errorDescription: String? {
            switch self {
            case .notFile: "Choose a text file, not a folder."
            case .tooLarge: "Choose a file of 128 KB or less."
            case .notText: "Choose a UTF-8 text file without NUL bytes."
            case .empty: "The file contains no text."
            case .changed: "The file changed while it was being read. Choose it again."
            }
        }
    }

    init(reading url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard url.isFileURL, try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else { throw Problem.notFile }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let size = try handle.seekToEnd()
        guard size <= Self.byteLimit else { throw Problem.tooLarge }
        guard size > 0 else { throw Problem.empty }
        try handle.seek(toOffset: 0)
        let bytes = try handle.read(upToCount: Int(size)) ?? Data()
        guard bytes.count == size, try handle.seekToEnd() == size else { throw Problem.changed }
        guard !bytes.contains(0), let content = String(data: bytes, encoding: .utf8) else { throw Problem.notText }
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Problem.empty }
        name = url.lastPathComponent
        text = content
    }
}
