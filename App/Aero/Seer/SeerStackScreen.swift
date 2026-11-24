import AeroKit
import SwiftUI

/// The stack page: who owns it, how many cards, and each card's front and back, sorted by card id as the web lists them.
struct SeerStackScreen: View {
    let store: SeerStore
    let key: StackKey
    let open: (SeerRoute) -> Void
    let close: () -> Void
    @Environment(\.scenePhase) private var phase
    @State private var query = ""
    @FocusState private var searchFocused: Bool
    @State private var adding = false
    @State private var confirmation: Confirmation?
    @State private var requestedDeletion = false
    @State private var removals = 0
    @State private var errors = 0

    private enum Confirmation: Identifiable {
        case deleteStack
        case deleteCard(SeerItem)
        case copy

        var id: String {
            switch self {
            case .deleteStack: "delete-stack"
            case let .deleteCard(item): "delete-card/\(item.name.rawValue)"
            case .copy: "copy"
            }
        }
    }

    private var owned: Bool { key.owner == store.our }
    private var local: StackKey { StackKey(owner: store.our, name: key.name) }
    @State private var expanded: Set<ItemName> = []

    var body: some View {
        Group {
            if let library = store.library.value {
                if let stack = library.stack(key) {
                    content(stack, library: library)
                } else {
                    SeerStateScroll {
                        if requestedDeletion {
                            SeerStateHeading(title: "Stack no longer listed", id: "seer-stack-unlisted")
                        } else if store.readProblem != nil {
                            SeerStateHeading(title: "Stack not refreshed", id: "seer-stack-stale")
                        } else {
                            SeerStateHeading(title: "Stack unavailable", id: "seer-stack-missing")
                            SeerStateDescription(text: "This stack is missing or the link is invalid.", id: "seer-stack-missing-description")
                        }
                        if let problem = store.readProblem {
                            SeerStateDescription(text: problem, id: "seer-stack-read-problem")
                        }
                        if !requestedDeletion || store.readProblem != nil {
                            SeerStateButton(title: "Reload") { Task { await store.refreshLibrary() } }
                                .accessibilityIdentifier("seer-reload-library")
                        }
                        SeerStateButton(title: "Back", action: close)
                    }
                }
            } else {
                SeerStateScroll { ProgressView() }
            }
        }
        .task(id: phase) {
            if !owned, phase == .active { await store.refreshLibrary() }
        }
        .sheet(isPresented: $adding) { SeerAddCardSheet(store: store, stack: key.name) }
        .sensoryFeedback(.success, trigger: removals)
        .sensoryFeedback(.error, trigger: errors)
        .sheet(item: $confirmation) { choice in
            NavigationStack { decision(choice) }
        }
        .accessibilityIdentifier("seer-stack-page")
    }

    @ViewBuilder private func decision(_ choice: Confirmation) -> some View {
        let cancel = { confirmation = nil }
        switch choice {
        case .copy:
            SeerConfirmation(title: "Copy stack",
                             message: "Copy \(key.address) to \(local.address)? If a stack is created there before the copy arrives, the copy replaces that stack and its cards.",
                             action: "Copy to \(local.address)", identifier: "seer-confirm-copy-stack",
                             disabledReason: copyConfirmationProblem, cancel: cancel) {
                cancel()
                run(.copyStack(key))
            }
        case .deleteStack:
            SeerConfirmation(title: "Delete stack", message: "Delete \(key.address) and every card in it?",
                             action: "Delete stack", identifier: "seer-confirm-delete-stack",
                             disabledReason: stackEditProblem, cancel: cancel) {
                cancel()
                run(.deleteStack(key.name))
            }
        case let .deleteCard(item):
            SeerConfirmation(title: "Delete card", message: "Delete \(item.content.title) at \(key.address)/\(item.name.rawValue)?",
                             action: "Delete card", identifier: "seer-confirm-delete-card",
                             disabledReason: item.name.isFormAddressable ? stackEditProblem : "This card is read-only.", cancel: cancel) {
                cancel()
                run(.deleteItem(stack: key.name, item: item.name))
            }
        }
    }

    private var stackEditProblem: String? {
        owned && key.name.isFormAddressable ? libraryLockReason : "This stack is read-only."
    }

    private var libraryLockReason: String? {
        guard store.libraryActionsDisabled else { return nil }
        if store.review.hasPendingIntent { return "Check your last answer in Review before changing the library." }
        if store.mutationUnknown { return "Cancel to check the unconfirmed library request." }
        if store.mutationPending { return "Another library request is in progress." }
        if store.libraryWritesInScope { return "Reload the library before making another change." }
        return "Library changes are unavailable in this session."
    }

    private var copyConfirmationProblem: String? {
        if let problem = libraryLockReason { return problem }
        guard !owned, let library = store.library.value, let source = library.followed[key] else {
            return "This followed stack is unavailable."
        }
        if library.own[key.name] != nil { return "A stack already exists at \(local.address)." }
        if let problem = copyProblem(source) { return problem }
        return source.queued.isEmpty ? nil : SeerLibraryMutations.queuedCopyRisk(from: key, to: local)
    }

    private func copyProblem(_ stack: SeerStack) -> String? {
        guard key.name.isFormAddressable else { return "This imported stack ID cannot be copied." }
        guard store.readProblem == nil else { return "Reload the library before copying." }
        guard case let .built(info) = stack.header else { return "This stack failed to build and cannot be copied." }
        guard info.owner == key.owner else { return "The stack owner does not match the publisher." }
        return nil
    }

    @ViewBuilder private func content(_ stack: SeerStack, library: SeerLibrary) -> some View {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let cards = stack.matchingCards(needle)
        List {
            if let problem = store.readProblem { SeerLibraryReload(store: store, problem: problem) }
            Section {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(SeerHome.cards(stack.cards.count)) · owned by \(stack.key.owner.name)")
                            .font(.subheadline)
                            .monospacedDigit()
                        Text(key.address)
                            .font(.subheadline.monospaced())
                            .textSelection(.enabled)
                        if case let .failed(lines) = stack.header {
                            Text(lines.joined(separator: "\n"))
                                .font(.footnote.monospaced())
                                .foregroundStyle(SeerTone.danger)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("seer-stack-header")
                    if owned {
                        Spacer(minLength: 4)
                        ownerActions(stack)
                    }
                }
                .padding(.vertical, 4)
                if owned, !key.name.isFormAddressable {
                    Text("This imported stack ID is read-only.")
                        .font(.footnote)
                        .accessibilityIdentifier("seer-imported-stack-read-only")
                }
                if !owned { followedActions(stack, library: library) }
                cardSearch
                if stack.cards.isEmpty {
                    Text(owned && key.name.isFormAddressable ? "Add a card to start reviewing." : "This stack has no cards.")
                        .accessibilityIdentifier("seer-stack-empty")
                } else if cards.isEmpty {
                    Text("No cards match “\(needle)”.")
                } else {
                    ForEach(cards, id: \.name) { item in
                        row(item, library: library)
                    }
                }
            } header: {
                Text(needle.isEmpty ? "Cards" : "\(cards.count) of \(stack.cards.count) cards")
                    .foregroundStyle(Color(uiColor: .label))
                    .textCase(nil)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("seer-cards-heading")
            }
        }
        .listStyle(.insetGrouped)
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await store.refreshLibrary() }
    }

    private var cardSearch: some View {
        HStack {
            Image(systemName: "magnifyingglass").accessibilityHidden(true)
            TextField("Search cards", text: $query, prompt: Text("Search").foregroundColor(Color(uiColor: .label)))
                .focused($searchFocused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit { searchFocused = false }
                .accessibilityIdentifier("seer-search-cards")
            if !query.isEmpty {
                Button {
                    query = ""
                    searchFocused = true
                } label: {
                    Label("Clear search", systemImage: "xmark.circle.fill")
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("seer-clear-card-search")
            }
        }
    }

    private func ownerActions(_ stack: SeerStack) -> some View {
        Menu {
            Button("Add a card") { adding = true }
                .accessibilityIdentifier("seer-add-card")
            if stack.cards.contains(where: { $0.name.isFormAddressable }) {
                Button("Start review") { run(.reviewStack(key.name)) { open(.review) } }
                    .accessibilityHint("Adds every card in this stack to the review queue")
                    .accessibilityIdentifier("seer-review-stack")
            }
            Button("Delete stack") { confirmation = .deleteStack }
                .accessibilityIdentifier("seer-delete-stack")
        } label: {
            Label("Stack actions", systemImage: "ellipsis.circle")
                .labelStyle(.iconOnly)
                .font(.title3)
                .frame(minWidth: 44, minHeight: 44)
        }
        .disabled(store.libraryActionsDisabled || !key.name.isFormAddressable)
        .accessibilityIdentifier("seer-stack-actions")
    }

    @ViewBuilder private func followedActions(_ stack: SeerStack, library: SeerLibrary) -> some View {
        if library.stack(local) != nil {
            Button("Open local stack") { open(.stack(local)) }
                .buttonStyle(SeerSecondaryButtonStyle())
                .accessibilityHint(local.address)
                .accessibilityIdentifier("seer-open-local-stack")
        } else if let problem = copyProblem(stack) {
            copyControl(explanation: problem, available: false)
        } else if !stack.queued.isEmpty {
            Text("Copy unavailable. " + SeerLibraryMutations.queuedCopyRisk(from: key, to: local))
                .accessibilityIdentifier("seer-copy-queued")
        } else {
            copyControl(explanation: "Copy destination: \(local.address)", available: true)
        }
    }

    private func copyControl(explanation: String, available: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button("Copy to my library") { confirmation = .copy }
                .buttonStyle(SeerSecondaryButtonStyle())
                .disabled(store.libraryActionsDisabled || !available)
                .accessibilityIdentifier("seer-copy-stack")
            SeerReadingLabel(text: explanation, id: "seer-copy-explanation", textStyle: .footnote, alignment: .left)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func row(_ item: SeerItem, library: SeerLibrary) -> some View {
        let card = CardKey(owner: key.owner, stack: key.name, item: item.name)
        let writableID = owned && key.name.isFormAddressable && item.name.isFormAddressable
        let raise = { run(.raiseItem(stack: key.name, item: item.name)) }
        let remove = { confirmation = .deleteCard(item) }
        let disclosure = SeerCardRow(item: item, queued: library.queue.contains(card), expanded: Binding(
            get: { expanded.contains(item.name) },
            set: { if $0 { expanded.insert(item.name) } else { expanded.remove(item.name) } }
        ))
        if owned, key.name.isFormAddressable, !item.name.isFormAddressable {
            VStack(alignment: .leading, spacing: 6) {
                disclosure
                Text("This imported ID cannot be used to queue or delete this card.")
                    .font(.footnote)
            }
        } else if writableID, !store.libraryActionsDisabled {
            disclosure
                .swipeActions(edge: .leading) {
                    Button("Review next", systemImage: "arrow.uturn.up", action: raise)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    // This swipe selects a card. Only the confirmation may remove its row.
                    Button("Delete", systemImage: "trash", action: remove)
                        .tint(SeerTone.destructiveFill)
                }
                .contextMenu {
                    Button("Review next", systemImage: "arrow.uturn.up", action: raise)
                    Button("Delete card", systemImage: "trash", action: remove)
                }
                .accessibilityActions {
                    Button("Review next", action: raise)
                    Button("Delete card", action: remove)
                }
        } else {
            disclosure
        }
        if expanded.contains(item.name) {
            SeerCardFaces(item: item)
        }
        // Row gestures and the disclosure's accessibility ID belong to the toggle,
        // not to the two independently tappable controls below the expanded answer.
        if expanded.contains(item.name), writableID {
            let title = item.content.title.isEmpty ? item.name.rawValue : item.content.title
            VStack(alignment: .leading, spacing: 8) {
                Button("Review next", action: raise)
                    .accessibilityLabel("Review next: \(title)")
                    .accessibilityIdentifier("seer-raise-\(item.name.rawValue)")
                Button("Delete", action: remove)
                    .foregroundStyle(SeerTone.danger)
                    .accessibilityLabel("Delete \(title)")
                    .accessibilityIdentifier("seer-delete-\(item.name.rawValue)")
            }
            .buttonStyle(SeerSecondaryButtonStyle())
            .disabled(store.libraryActionsDisabled)
            .accessibilityElement(children: .contain)
        }
    }

    private func run(_ action: SeerAction, then: @escaping () -> Void = {}) {
        guard let task = store.submit(action) else { return }
        if case .deleteStack = action { requestedDeletion = true }
        Task {
            switch await task.value {
            case let .confirmed(receipt, refreshed):
                switch action {
                case .deleteStack: close()
                case .deleteItem:
                    if receipt.effect == "committed" { removals += 1 }
                default:
                    if refreshed { then() }
                }
            case .refused, .notSent:
                if case .deleteStack = action { requestedDeletion = false }
                errors += 1
            case .unknown: errors += 1
            }
        }
    }
}

private struct SeerCardRow: View {
    let item: SeerItem
    let queued: Bool
    @Binding var expanded: Bool

    var body: some View {
        let address = queued ? "/\(item.name.rawValue) · due" : "/\(item.name.rawValue)"
        Button { expanded.toggle() } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    SeerReadingLabel(text: item.content.title, textStyle: .headline, alignment: .left)
                    SeerReadingLabel(text: address, textStyle: .footnote, alignment: .left, monospaced: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: expanded ? "chevron.down" : "chevron.forward")
                    .font(.footnote.weight(.semibold))
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.content.title), \(address)")
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
        .accessibilityIdentifier("seer-card-\(item.name.rawValue)")
    }
}

private struct SeerCardFaces: View {
    let item: SeerItem

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            face("Front", SeerNote(item.content.front))
            face("Back", SeerNote(item.content.back))
            SeerReadingLabel(text: learning, textStyle: .footnote, alignment: .left)
        }
        .padding(.leading, 20)
        .padding(.vertical, 6)
    }

    private func face(_ title: String, _ note: SeerNote) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            SeerReadingLabel(text: title, textStyle: .caption1, alignment: .left)
            SeerNoteText(note: note, font: .body)
        }
        .accessibilityElement(children: .combine)
    }

    private var learning: String {
        var facts = ["Box \(item.learn.box)"]
        if let last = item.lastReview {
            facts.append("last reviewed \(last.formatted(date: .abbreviated, time: .omitted))")
        } else {
            facts.append("not reviewed yet")
        }
        return facts.joined(separator: " · ")
    }
}
