import AeroKit
import SwiftUI

/// The stack page: who owns it, how many cards, and each card's front and back, sorted by card id as the web lists them.
struct SeerStackScreen: View {
    let store: SeerStore
    let key: StackKey
    let open: (SeerRoute) -> Void
    let close: () -> Void
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var query = ""
    @State private var adding = false
    @State private var confirmation: Confirmation?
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
                        if let problem = store.readProblem {
                            SeerStateHeading(title: "Stack not refreshed", id: "seer-stack-stale")
                            SeerLibraryReload(store: store, problem: problem)
                        } else {
                            SeerStateHeading(title: "Stack unavailable", id: "seer-stack-missing")
                            SeerStateDescription(text: "This stack is missing or the link is invalid.", id: "seer-stack-missing-description")
                            SeerLibraryReload(store: store)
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
        .sensoryFeedback(.warning, trigger: removals)
        .sensoryFeedback(.error, trigger: errors)
        .sheet(item: $confirmation) { choice in
            NavigationStack { decision(choice) }
                .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium, .large])
        }
        .accessibilityIdentifier("seer-stack-page")
    }

    @ViewBuilder private func decision(_ choice: Confirmation) -> some View {
        let cancel = { confirmation = nil }
        switch choice {
        case .copy:
            SeerConfirmation(title: "Copy stack",
                             message: "Copying \(key.address) will replace any stack at \(local.address) when it arrives, even if none exists now. Cards only in that local stack will be erased.",
                             action: "Copy to \(local.address)", identifier: "seer-confirm-copy-stack",
                             enabled: !store.libraryActionsDisabled && (store.library.value.map(canCopy) ?? false),
                             cancel: cancel) {
                cancel()
                run(.copyStack(allowReplacing: key))
            }
        case .deleteStack:
            SeerConfirmation(title: "Delete stack", message: "Delete \(key.address) and every card in it?",
                             action: "Delete stack", identifier: "seer-confirm-delete-stack",
                             enabled: !store.libraryActionsDisabled, cancel: cancel) {
                cancel()
                run(.deleteStack(key.name), then: close)
            }
        case let .deleteCard(item):
            SeerConfirmation(title: "Delete card", message: "Delete \(item.content.title) at \(key.address)/\(item.name.rawValue)?",
                             action: "Delete card", identifier: "seer-confirm-delete-card",
                             enabled: !store.libraryActionsDisabled, cancel: cancel) {
                cancel()
                run(.deleteItem(stack: key.name, item: item.name)) { removals += 1 }
            }
        }
    }

    private func canCopy(_ library: SeerLibrary) -> Bool {
        guard !owned, store.readProblem == nil, library.stack(local) == nil,
              let source = library.stack(key), source.queued.isEmpty,
              case let .built(info) = source.header else { return false }
        return info.owner == key.owner
    }

    @ViewBuilder private func content(_ stack: SeerStack, library: SeerLibrary) -> some View {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let cards = stack.matchingCards(needle)
        let list = List {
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
            }
            if !owned { followedActions(stack, library: library) }
            Section {
                if stack.cards.isEmpty {
                    Text(owned ? "Add a card to start reviewing." : "This stack has no cards.")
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
                    .accessibilityIdentifier("seer-cards-heading")
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search cards")
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await store.refreshLibrary() }
        if #available(iOS 26.0, *), typeSize.isAccessibilitySize {
            list.searchToolbarBehavior(.minimize)
        } else {
            list
        }
    }

    private func ownerActions(_ stack: SeerStack) -> some View {
        Menu {
            Button("Add a card") { adding = true }
                .accessibilityIdentifier("seer-add-card")
            if !stack.cards.isEmpty {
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
        .disabled(store.libraryActionsDisabled)
        .accessibilityIdentifier("seer-stack-actions")
    }

    @ViewBuilder private func followedActions(_ stack: SeerStack, library: SeerLibrary) -> some View {
        Section {
            if library.stack(local) != nil {
                Button("Open local stack", systemImage: "rectangle.stack") { open(.stack(local)) }
                    .accessibilityHint(local.address)
                    .accessibilityIdentifier("seer-open-local-stack")
            } else if !stack.queued.isEmpty {
                Text("Cannot copy a stack with queued cards. The copy could send reviews to the publisher instead of your stack.")
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("seer-copy-queued")
            } else {
                Button("Copy to my library", systemImage: "square.on.square") { confirmation = .copy }
                    .disabled(store.libraryActionsDisabled || !canCopy(library))
                    .accessibilityIdentifier("seer-copy-stack")
            }
        } footer: {
            if canCopy(library) {
                Text("Copy destination: \(local.address)")
                    .foregroundStyle(Color(uiColor: .label))
                    .accessibilityIdentifier("seer-copy-explanation")
            }
        }
    }

    @ViewBuilder private func row(_ item: SeerItem, library: SeerLibrary) -> some View {
        let card = CardKey(owner: key.owner, stack: key.name, item: item.name)
        let disclosure = SeerCardRow(item: item, queued: library.queue.contains(card), expanded: Binding(
            get: { expanded.contains(item.name) },
            set: { if $0 { expanded.insert(item.name) } else { expanded.remove(item.name) } }
        ))
        if owned, !item.name.isFormAddressable {
            VStack(alignment: .leading, spacing: 6) {
                disclosure
                Text("This imported ID cannot be used to queue or delete this card.")
                    .font(.footnote)
            }
        } else if owned, !store.libraryActionsDisabled {
            let raise = { run(.raiseItem(stack: key.name, item: item.name)) }
            let remove = { confirmation = .deleteCard(item) }
            disclosure
                .swipeActions(edge: .leading) {
                    Button("Review next", systemImage: "arrow.uturn.up", action: raise)
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    // This swipe selects a card. Only the confirmation may remove its row.
                    Button("Delete", systemImage: "trash", action: remove)
                        .tint(SeerTone.danger)
                }
                .contextMenu {
                    Button("Review next", systemImage: "arrow.uturn.up", action: raise)
                    Button("Delete card", systemImage: "trash", role: .destructive, action: remove)
                }
                .accessibilityActions {
                    Button("Review next", action: raise)
                    Button("Delete card", action: remove)
                }
        } else {
            disclosure
        }
    }

    private func run(_ action: SeerAction, then: @escaping () -> Void = {}) {
        guard let task = store.submit(action) else { return }
        Task {
            switch await task.value {
            case .confirmed(_, refreshed: true): then()
            case .confirmed: break
            case .unknown, .refused, .notSent: errors += 1
            }
        }
    }
}

struct SeerCardRow: View {
    let item: SeerItem
    let queued: Bool
    @Binding var expanded: Bool

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 14) {
                face("Front", SeerNote(item.content.front))
                face("Back", SeerNote(item.content.back))
                Text(learning)
                    .font(.footnote)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 6)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(item.content.title)
                    .font(.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(queued ? "/\(item.name.rawValue) · due" : "/\(item.name.rawValue)")
                    .font(.footnote.monospaced())
            }
            .accessibilityElement(children: .combine)
        }
        .accessibilityIdentifier("seer-card-\(item.name.rawValue)")
    }

    private func face(_ title: String, _ note: SeerNote) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.semibold))
                .textCase(.uppercase)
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
