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

    /// One scrolling column laid out like the review's card page: the header and the library's commands, the Cards
    /// heading, then the cards on one sheet of paper. It stops short of the navigation bar and the home indicator.
    /// Neither resting screen cuts a row (`SeerCardPageLayout`), and a row scrolled wholly out of the page moves just
    /// past the window's edge instead of keeping a frame under the bar or over the home indicator
    /// (`SeerOffTheWindowWhenHidden`).
    private func content(_ stack: SeerStack, library: SeerLibrary) -> some View {
        GeometryReader { viewport in
            ScrollView {
                SeerCardPageLayout(viewport: viewport.size.height) {
                    Group { page(stack, library: library) }.modifier(SeerOffTheWindowWhenHidden())
                }
                .padding(.horizontal, 20)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicatorsFlash(onAppear: true)
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await store.reload() }
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder private func page(_ stack: SeerStack, library: SeerLibrary) -> some View {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let cards = stack.matchingCards(needle)
        if let problem = store.readProblem { SeerLibraryReload(store: store, problem: problem) }
        HStack(alignment: .top, spacing: 4) {
            VStack(alignment: .leading, spacing: 6) {
                // An en space before the owner: text recognition read `by ~zod` as one word at the largest size with a
                // plain space. The spoken label keeps the plain space.
                Text("\(SeerHome.cards(stack.cards.count)) · owned by\u{2002}\(stack.key.owner.name)")
                    .font(.subheadline)
                    .monospacedDigit()
                    .accessibilityLabel("\(SeerHome.cards(stack.cards.count)) · owned by \(stack.key.owner.name)")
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
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("seer-stack-header")
            if owned { ownerActions(stack) }
        }
        .padding(16)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        if owned, !key.name.isFormAddressable {
            Text("This imported stack ID is read-only.")
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("seer-imported-stack-read-only")
        }
        if !owned { followedActions(stack, library: library) }
        cardSearch
        Text(needle.isEmpty ? "Cards" : "\(cards.count) of \(stack.cards.count) cards")
            .font(.headline)
            .foregroundStyle(Color(uiColor: .label))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("seer-cards-heading")
        RoundedRectangle(cornerRadius: 14)
            .fill(Color(uiColor: .secondarySystemGroupedBackground))
            .accessibilityHidden(true)
            .layoutValue(key: SeerCardPageRole.self, value: .paper)
        if stack.cards.isEmpty {
            Text(owned && key.name.isFormAddressable ? "Add a card to start reviewing." : "This stack has no cards.")
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("seer-stack-empty")
                .layoutValue(key: SeerCardPageRole.self, value: .section)
        } else if cards.isEmpty {
            Text("No cards match “\(needle)”.")
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutValue(key: SeerCardPageRole.self, value: .section)
        } else {
            ForEach(cards, id: \.name) { item in
                row(item, library: library)
            }
        }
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

    /// A card's parts, each its own section on the paper so that neither resting screen cuts one: the row, any note
    /// on its ID and, while it is open, its front, back and schedule, then a writable card's commands.
    @ViewBuilder private func row(_ item: SeerItem, library: SeerLibrary) -> some View {
        let card = CardKey(owner: key.owner, stack: key.name, item: item.name)
        let writableID = owned && key.name.isFormAddressable && item.name.isFormAddressable
        let actionable = writableID && !store.libraryActionsDisabled
        let raise = { run(.raiseItem(stack: key.name, item: item.name)) }
        let remove = { confirmation = .deleteCard(item) }
        let disclosure = SeerCardRow(item: item, stackName: key.name.rawValue, queued: library.queue.contains(card), expanded: Binding(
            get: { expanded.contains(item.name) },
            set: { if $0 { expanded.insert(item.name) } else { expanded.remove(item.name) } }
        ), actions: actionable ? [("Review next", raise), ("Delete card", remove)] : [])
        commands(disclosure, raise: raise, remove: remove, available: actionable)
            .layoutValue(key: SeerCardPageRole.self, value: .section)
        if owned, key.name.isFormAddressable, !item.name.isFormAddressable {
            Text("This imported ID cannot be used to queue or delete this card.")
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
                .layoutValue(key: SeerCardPageRole.self, value: .section)
        }
        if expanded.contains(item.name) {
            SeerCardFaces(item: item)
        }
        // The row's gestures and accessibility ID belong to its toggle, not to the two independently tappable controls
        // below the open card. Each speaks what it shows; their group names the card they act on.
        if expanded.contains(item.name), writableID {
            let title = item.content.title.isEmpty ? item.name.rawValue : item.content.title
            VStack(alignment: .leading, spacing: 8) {
                Button("Review next", action: raise)
                    .accessibilityIdentifier("seer-raise-\(item.name.rawValue)")
                Button("Delete", action: remove)
                    .foregroundStyle(SeerTone.danger)
                    .accessibilityIdentifier("seer-delete-\(item.name.rawValue)")
            }
            .buttonStyle(SeerSecondaryButtonStyle())
            .disabled(store.libraryActionsDisabled)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(title)
            .accessibilityIdentifier("seer-card-commands-\(item.name.rawValue)")
            .layoutValue(key: SeerCardPageRole.self, value: .section)
        }
    }

    /// A writable card's long-press menu. A followed, imported or locked card has none.
    @ViewBuilder private func commands(_ row: SeerCardRow, raise: @escaping () -> Void, remove: @escaping () -> Void,
                                       available: Bool) -> some View {
        if available {
            row.contextMenu {
                Button("Review next", systemImage: "arrow.uturn.up", action: raise)
                Button("Delete card", systemImage: "trash", action: remove)
            }
        } else {
            row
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

/// A card on the stack page: its title over its id (with `· due` when queued), a button that shows or hides the card's
/// front, back and schedule (`SeerCardFaces`) below it. The button carries the row's identifier, speaks the two lines as
/// one label and spans only them; the chevron beside it is decoration, and a tap anywhere on the row toggles too. A
/// writable card's `actions` are offered on that button to assistive technologies.
struct SeerCardRow: View {
    let item: SeerItem
    let stackName: String
    let queued: Bool
    @Binding var expanded: Bool
    var actions: [(name: String, run: () -> Void)] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The web prefixes the id with a slash (`/name`, `W:5690`). Here it is the bare name: text recognition read the
    /// slash before `second` as an `i` in both a monospaced and a proportional face.
    private var path: String { queued ? "\(item.name.rawValue) · due" : item.name.rawValue }

    private func toggle() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { expanded.toggle() }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Button(action: toggle) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.content.title)
                        .font(.body.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(path)
                        .font(.footnote.monospaced())
                        .fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.leading)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(item.content.title), \(path)")
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .accessibilityIdentifier("seer-card-\(item.name.rawValue)")
            .accessibilityActions {
                ForEach(actions.indices, id: \.self) { index in
                    Button(actions[index].name, action: actions[index].run)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .rotationEffect(.degrees(expanded ? 90 : 0))
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: toggle)
    }
}

/// An open card's front, back and schedule, each a section of the stack page's paper.
struct SeerCardFaces: View {
    let item: SeerItem

    var body: some View {
        face("Front", SeerNote(item.content.front))
            .layoutValue(key: SeerCardPageRole.self, value: .section)
        face("Back", SeerNote(item.content.back))
            .layoutValue(key: SeerCardPageRole.self, value: .section)
        Text(learning)
            .font(.footnote)
            .monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
            .layoutValue(key: SeerCardPageRole.self, value: .section)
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
