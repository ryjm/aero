import SwiftUI

struct SeerInboxScreen: View {
    let store: SeerStore
    let isPresented: SeerPresentationCheck
    let open: (SeerRoute) -> Void
    @Environment(\.scenePhase) private var phase
    @Environment(\.seerOpenWeb) private var openWeb
    @State private var snapshot: Snapshot?
    @State private var problem: String?
    @State private var retry = 0
    @State private var sheet: Sheet?
    @State private var foreground = false

    private enum Page {
        case create(SeerInboxCreation)
        case remove(SeerInboxHistoryRow)
    }

    private struct Sheet: Identifiable {
        let id = UUID()
        let page: Page
        let origin: SeerInboxOrigin
    }

    private struct ReadKey: Equatable {
        let active: Bool
        let revision: Int
        let retry: Int
    }

    private struct Snapshot {
        let key: ReadKey
        let origin: SeerInboxOrigin
        let openDrafts: [SeerCapture]
        let finishedDrafts: [SeerCapture]
        var openChanges: [SeerChange] = []
        var finishedChanges: [SeerChange] = []
        var waiting = false

        init(key: ReadKey, epoch: SeerEpoch, captures: [SeerCapture], changes: [SeerChange]) {
            origin = SeerInboxOrigin(epoch: epoch, revision: key.revision)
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

    private var readKey: ReadKey { ReadKey(active: phase == .active && isPresented(), revision: store.contentRevision, retry: retry) }
    private var fresh: Bool { foreground && isPresented() && readKey.active && snapshot?.key == readKey && problem == nil }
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
        .onChange(of: phase, initial: true) { _, next in foreground = next == .active }
        .task(id: readKey) { [key = readKey] in await load(key) }
        .task(id: pollKey) { [key = pollKey] in if let key { await pollChanges(key) } }
        .refreshable { retry += 1 }
        .sheet(item: $sheet) { visit in
            let current: SeerPresentationCheck = { foreground && isPresented() && sheet?.id == visit.id }
            let showsOrigin: SeerPresentationCheck = { current() && fresh && snapshot?.origin == visit.origin }
            Group {
                switch visit.page {
                case let .create(kind):
                    let done: (SeerReceipt, Bool) -> Void = { receipt, _ in
                        guard foreground, isPresented(), store.libraryWritesInScope,
                              let route = kind.route(for: receipt, from: visit.id, presented: sheet?.id) else { return }
                        open(route)
                    }
                    switch kind {
                    case .capture: SeerDraftCardsSheet(store: store, origin: visit.origin, isPresented: showsOrigin, done: done)
                    case .change: SeerRequestChangeSheet(store: store, origin: visit.origin, isPresented: showsOrigin, done: done)
                    }
                case let .remove(.capture(capture)):
                    removal(visit, row: .capture(capture), title: "Delete draft history?", name: capture.title,
                            consequence: "Approved cards stay in your library.", action: .deleteCapture(capture.id))
                case let .remove(.change(change)):
                    removal(visit, row: .change(change), title: "Delete change history?", name: change.prompt,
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
                    captureLink(capture, detail: capture.approvalSummary)
                }
            } header: { heading("Card drafts") }
        }
        if !data.openChanges.isEmpty {
            Section {
                ForEach(data.openChanges) { change in changeLink(change) }
            } header: { heading("Proposed changes") }
        }
        Section {
            disclosure("Draft new cards", identifier: "seer-draft-cards") { present(.create(.capture), from: data.origin) }
            disclosure("Request a change", identifier: "seer-request-change") { present(.create(.change), from: data.origin) }
        }
        .disabled(!fresh || store.inboxActionsDisabled)
        if store.inboxWaitsForPreviousForm && !store.hasOutstandingAssistantOrInboxForm {
            Button("Check previous request") { _ = store.checkPreviousInboxRequest() }
        }
        if !data.finishedDrafts.isEmpty || !data.finishedChanges.isEmpty {
            Section {
                ForEach(data.finishedDrafts) { capture in
                    captureLink(capture, detail: Self.history(capture))
                        .swipeActions { deleteButton(.capture(capture), from: data.origin) }
                }
                ForEach(data.finishedChanges) { change in
                    changeLink(change).swipeActions { deleteButton(.change(change), from: data.origin) }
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
        link(capture.title, detail: detail, identifier: "seer-capture-\(capture.id)", route: .capture(capture.id)) {
            (capture.open ? snapshot?.openDrafts : snapshot?.finishedDrafts)?.hasOnlyInboxVersion(capture) == true
        }
    }

    private func changeLink(_ change: SeerChange) -> some View {
        let target = change.target == "desk" ? "Seer proposal" : "Library"
        return link(change.prompt, detail: "\(target) · \(change.pill)", identifier: "seer-change-\(change.id)", route: .change(change.id)) {
            (change.finished ? snapshot?.finishedChanges : snapshot?.openChanges)?.hasOnlyInboxVersion(change) == true
        }
    }

    private func link(_ title: String, detail: String, identifier: String, route: SeerRoute, current: @escaping () -> Bool) -> some View {
        disclosure(title, detail: detail, identifier: identifier) {
            if fresh, sheet == nil, current() { open(route) }
        }
    }

    private func disclosure(_ title: String, detail: String? = nil, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(detail == nil ? .body : .headline)
                    if let detail { Text(detail).font(.subheadline) }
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

    private func deleteButton(_ row: SeerInboxHistoryRow, from origin: SeerInboxOrigin) -> some View {
        Button("Delete", role: .destructive) { present(.remove(row), from: origin) }
            .disabled(!fresh || store.inboxActionsDisabled)
    }

    private func present(_ page: Page, from origin: SeerInboxOrigin) {
        guard fresh, !store.inboxActionsDisabled, sheet == nil, let snapshot, origin == snapshot.origin else { return }
        if case let .remove(row) = page, !row.shown(in: snapshot.finishedDrafts, changes: snapshot.finishedChanges) { return }
        sheet = Sheet(page: page, origin: origin)
    }

    private func shows(_ row: SeerInboxHistoryRow, in visit: Sheet) -> Bool {
        guard fresh, visit.id == sheet?.id, let snapshot, snapshot.origin == visit.origin else { return false }
        return row.shown(in: snapshot.finishedDrafts, changes: snapshot.finishedChanges)
    }

    private func removal(_ visit: Sheet, row: SeerInboxHistoryRow, title: String, name: String, consequence: String, action: SeerInboxAction) -> some View {
        NavigationStack {
            SeerConfirmation(title: title, message: "Delete “\(name)” from history? \(consequence)", action: "Delete",
                             identifier: "seer-delete-inbox-item",
                             disabledReason: shows(row, in: visit) && !store.inboxActionsDisabled ? nil : "Check outstanding requests and refresh Inbox before deleting this history.",
                             cancel: { if sheet?.id == visit.id { sheet = nil } }, confirm: {
                guard let task = store.submitInbox(.inbox(action), for: row.choice(from: visit.origin),
                                                   while: { shows(row, in: visit) }) else { return }
                Task {
                    _ = await task.value
                    if sheet?.id == visit.id { sheet = nil }
                }
            })
            .seerSheetMutationStatus(store)
        }
    }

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
            let epoch = try await client.currentEpoch()
            async let captures = client.captures()
            async let changes = client.changes()
            let loaded = try await Snapshot(key: key, epoch: epoch, captures: captures, changes: changes)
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
