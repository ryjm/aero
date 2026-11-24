import SwiftUI

struct SeerInboxScreen: View {
    let store: SeerStore
    let isPresented: () -> Bool
    let open: (SeerRoute) -> Void
    @Environment(\.scenePhase) private var phase
    @Environment(\.seerOpenWeb) private var openWeb
    @State private var snapshot: Snapshot?
    @State private var problem: String?
    @State private var retry = 0
    @State private var sheet: Sheet?

    private enum Page {
        case create(SeerInboxCreation)
        case deleteCapture(SeerCapture), deleteChange(SeerChange)
    }

    private struct Sheet: Identifiable {
        let id = UUID()
        let page: Page
    }

    private struct ReadKey: Equatable {
        let active: Bool
        let revision: Int
        let retry: Int
    }

    private struct Snapshot {
        let key: ReadKey
        let openDrafts: [SeerCapture]
        let finishedDrafts: [SeerCapture]
        var openChanges: [SeerChange] = []
        var finishedChanges: [SeerChange] = []
        var waiting = false

        init(key: ReadKey, captures: [SeerCapture], changes: [SeerChange]) {
            self.key = key
            var active: [SeerCapture] = [], recent: [SeerCapture] = []
            for capture in captures {
                if capture.open { active.append(capture); continue }
                let index = recent.firstIndex {
                    if capture.created == $0.created { return capture.id < $0.id }
                    return (capture.created ?? .distantPast) > ($0.created ?? .distantPast)
                } ?? recent.endIndex
                guard index < 20 else { continue }
                if recent.count == 20 { recent.removeLast() }
                recent.insert(capture, at: index)
            }
            openDrafts = active
            finishedDrafts = recent
            replaceChanges(changes)
        }

        mutating func replaceChanges(_ changes: [SeerChange]) {
            openChanges.removeAll(keepingCapacity: true)
            finishedChanges.removeAll(keepingCapacity: true)
            waiting = false
            for change in changes {
                if change.finished {
                    finishedChanges.append(change)
                } else {
                    openChanges.append(change)
                    waiting = waiting || change.thinking
                }
            }
        }
    }

    private var readKey: ReadKey { ReadKey(active: phase == .active, revision: store.contentRevision, retry: retry) }
    private var fresh: Bool { isPresented() && readKey.active && snapshot?.key == readKey && problem == nil }
    private var pollKey: ReadKey? {
        guard fresh, sheet == nil, snapshot?.waiting == true else { return nil }
        return readKey
    }

    var body: some View {
        List {
            if let problem {
                Section {
                    Text(problem).foregroundStyle(SeerTone.danger)
                    Button("Reload Inbox") { retry += 1 }
                    if let openWeb {
                        Button("Open Inbox on web") { if isPresented() { openWeb(.inbox) } }
                    }
                } header: { heading("Inbox unavailable") }
            }
            if phase == .active, let snapshot {
                rows(snapshot)
            } else if problem == nil {
                ProgressView("Loading Inbox")
            }
        }
        .listStyle(.insetGrouped)
        .task(id: readKey) { [key = readKey] in await load(key) }
        .task(id: pollKey) { [key = pollKey] in if let key { await pollChanges(key) } }
        .refreshable { retry += 1 }
        .sheet(item: $sheet) { visit in
            let current = { isPresented() && sheet?.id == visit.id }
            Group {
                switch visit.page {
                case let .create(kind):
                    let done: (SeerReceipt, Bool) -> Void = { receipt, _ in
                        // SeerFormSheet dismisses its own instance before calling done; the binding may already be nil.
                        guard isPresented(), phase == .active, store.libraryWritesInScope,
                              sheet == nil || sheet?.id == visit.id, let route = kind.route(for: receipt) else { return }
                        open(route)
                    }
                    switch kind {
                    case .capture: SeerDraftCardsSheet(store: store, isPresented: current, done: done)
                    case .change: SeerRequestChangeSheet(store: store, isPresented: current, done: done)
                    }
                case let .deleteCapture(capture):
                    removal(visit, title: "Delete draft history?", name: capture.title,
                            consequence: "Approved cards stay in your library.", action: .deleteCapture(capture.id))
                case let .deleteChange(change):
                    removal(visit, title: "Delete change history?", name: change.prompt,
                            consequence: "This removes the request, not any edits already applied.", action: .deleteChange(change.id))
                }
            }
            .id(visit.id)
            .tint(Color(uiColor: .label))
        }
    }

    @ViewBuilder private func rows(_ data: Snapshot) -> some View {
        if data.openDrafts.isEmpty && data.openChanges.isEmpty {
            Text("Nothing waiting for review")
                .accessibilityIdentifier("seer-inbox-empty")
        }
        if !data.openDrafts.isEmpty {
            Section {
                ForEach(data.openDrafts) { capture in
                    captureLink(capture, detail: "\(Self.cards(capture.proposals)) to review")
                }
            } header: { heading("Card drafts") }
        }
        if !data.openChanges.isEmpty {
            Section {
                ForEach(data.openChanges) { change in changeLink(change) }
            } header: { heading("Proposed changes") }
        }
        Section {
            Button("Draft new cards") { present(.create(.capture)) }
                .accessibilityIdentifier("seer-draft-cards")
            Button("Request a change") { present(.create(.change)) }
                .accessibilityIdentifier("seer-request-change")
        }
        .disabled(!fresh || store.libraryActionsDisabled)
        if !data.finishedDrafts.isEmpty || !data.finishedChanges.isEmpty {
            Section {
                ForEach(data.finishedDrafts) { capture in
                    captureLink(capture, detail: Self.history(capture))
                        .swipeActions { deleteButton(.deleteCapture(capture)) }
                }
                ForEach(data.finishedChanges) { change in
                    changeLink(change).swipeActions { deleteButton(.deleteChange(change)) }
                }
            } header: { heading("Completed drafts and changes") } footer: {
                if data.finishedDrafts.count == 20 {
                    Text("Showing the latest 20 completed card drafts.").foregroundStyle(Color(uiColor: .label))
                }
            }
        }
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(AeroTypography.sectionTitle).foregroundStyle(Color(uiColor: .label)).textCase(nil)
    }

    private func captureLink(_ capture: SeerCapture, detail: String) -> some View {
        link(capture.title, detail: detail, identifier: "seer-capture-\(capture.id)", route: .capture(capture.id))
    }

    private func changeLink(_ change: SeerChange) -> some View {
        let target = change.target == "desk" ? "Seer proposal" : "Library"
        return link(change.prompt, detail: "\(target) · \(change.pill)", identifier: "seer-change-\(change.id)", route: .change(change.id))
    }

    private func link(_ title: String, detail: String, identifier: String, route: SeerRoute) -> some View {
        Button { if sheet == nil { open(route) } } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline)
                    Text(detail).font(.subheadline)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }

    private func deleteButton(_ page: Page) -> some View {
        Button("Delete", role: .destructive) { present(page) }
            .disabled(!fresh || store.libraryActionsDisabled)
    }

    private func present(_ page: Page) {
        guard fresh, !store.libraryActionsDisabled, sheet == nil else { return }
        sheet = Sheet(page: page)
    }

    private func canRemove(_ visit: Sheet) -> Bool {
        guard fresh, visit.id == sheet?.id, !store.libraryActionsDisabled, let snapshot else { return false }
        switch visit.page {
        case let .deleteCapture(capture): return snapshot.finishedDrafts.contains { $0.id == capture.id }
        case let .deleteChange(change): return snapshot.finishedChanges.contains { $0.id == change.id }
        default: return false
        }
    }

    private func removal(_ visit: Sheet, title: String, name: String, consequence: String, action: SeerInboxAction) -> some View {
        NavigationStack {
            SeerConfirmation(title: title, message: "Delete “\(name)” from history? \(consequence)", action: "Delete",
                             identifier: "seer-delete-inbox-item",
                             disabledReason: canRemove(visit) ? nil : "Check outstanding requests and refresh Inbox before deleting this history.",
                             cancel: { if sheet?.id == visit.id { sheet = nil } }, confirm: {
                guard canRemove(visit), store.submit(.inbox(action)) != nil else { return }
                sheet = nil
            })
            .seerSheetMutationStatus(store)
        }
    }

    static func cards(_ count: Int) -> String { SeerHome.cards(count) }

    static func history(_ capture: SeerCapture) -> String {
        let outcome = "\(capture.approved) approved · \(capture.rejected) rejected"
        guard let created = capture.created else { return outcome }
        return "\(created.formatted(date: .abbreviated, time: .shortened)) · \(outcome)"
    }

    private func load(_ key: ReadKey) async {
        guard !Task.isCancelled, isPresented(), key == readKey else { return }
        guard key.active else { snapshot = nil; problem = nil; return }
        do {
            let client = store.client
            async let captures = client.captures()
            async let changes = client.changes()
            let loaded = try await Snapshot(key: key, captures: captures, changes: changes)
            guard !Task.isCancelled, isPresented(), key == readKey else { return }
            snapshot = loaded
            problem = nil
        } catch {
            guard !Task.isCancelled, isPresented(), key == readKey else { return }
            problem = SeerStore.describe(error)
        }
    }

    private func pollChanges(_ key: ReadKey) async {
        while !Task.isCancelled && pollKey == key {
            do {
                try await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled, pollKey == key else { return }
                let changes = try await store.client.changes()
                guard !Task.isCancelled, pollKey == key else { return }
                snapshot?.replaceChanges(changes)
            } catch {
                guard !Task.isCancelled, pollKey == key else { return }
                problem = SeerStore.describe(error)
                return
            }
        }
    }
}
