import AeroKit
import SwiftUI

/// The stack page: who owns it, how many cards, and each card's front and back, sorted by card id as the web lists them.
struct SeerStackScreen: View {
    let store: SeerStore
    let key: StackKey
    let isPresented: SeerPresentationCheck
    let open: (SeerRoute) -> Void
    let close: () -> Void
    @Environment(\.scenePhase) private var phase
    @State private var query = ""
    @State private var swipedCard: SeerChoice.ID?
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var searchFocused: Bool
    @State private var adding: SeerChoice?
    @State private var assisting = SeerSheetSelection<SeerAssistantVisit>()
    @State private var sourceVisit = SeerSheetSelection<SeerStackSourceVisit>()
    @State private var confirmation: Confirmation?
    @State private var requestedDeletion = false
    @State private var removals = 0
    @State private var errors = 0

    /// Each decision holds the stack, or card, it was opened on (`SeerChoice`), as this page showed it.
    private enum Confirmation: Identifiable {
        case deleteStack(SeerChoice)
        case deleteCard(SeerChoice)
        case copy(SeerChoice)

        var id: String {
            switch self {
            case .deleteStack: "delete-stack"
            case let .deleteCard(chosen): "delete-card/\(chosen.row?.name.rawValue ?? "")"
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
        .task(id: phase == .active && isPresented()) {
            if !owned, phase == .active, isPresented() { await store.refreshLibrary() }
        }
        .onChange(of: isPresented()) { _, visible in
            if !visible {
                swipedCard = nil
                searchFocused = false
            }
        }
        .onChange(of: query) { swipedCard = nil }
        .onChange(of: expanded) { swipedCard = nil }
        .sheet(item: $adding) { chosen in SeerAddCardSheet(store: store, chosen: chosen) }
        .sheet(item: assisting.binding) { selection in
            SeerAssistantSheet(store: store, selection: selection,
                               isPresented: { [assisting] in isPresented() && assisting.shows(selection) },
                               openSettings: { open(.settings) })
        }
        .sheet(item: sourceVisit.binding) { visit in
            SeerStackSourcesSheet(store: store, chosen: visit.chosen,
                                  isPresented: { [sourceVisit] in isPresented() && sourceVisit.shows(visit) })
        }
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
        case let .copy(chosen):
            SeerConfirmation(title: "Copy stack",
                             message: "Copy \(key.address) to \(local.address)? If a stack is created there before the copy arrives, the copy replaces that stack and its cards.",
                             action: "Copy to \(local.address)", identifier: "seer-confirm-copy-stack",
                             disabledReason: copyConfirmationProblem(chosen), cancel: cancel) {
                cancel()
                run(.copyStack(key), chosen: chosen)
            }
        case let .deleteStack(chosen):
            SeerConfirmation(title: "Delete stack", message: "Delete \(key.address) and every card in it?",
                             action: "Delete stack", identifier: "seer-confirm-delete-stack",
                             disabledReason: deleteStackProblem(chosen), cancel: cancel) {
                cancel()
                run(.deleteStack(key.name), chosen: chosen)
            }
        case let .deleteCard(chosen):
            if let item = chosen.row {
                SeerConfirmation(title: "Delete card", message: "Delete \(item.content.title) at \(key.address)/\(item.name.rawValue)?",
                                 action: "Delete card", identifier: "seer-confirm-delete-card",
                                 disabledReason: deleteProblem(chosen, item: item), cancel: cancel) {
                    cancel()
                    run(.deleteItem(stack: key.name, item: item.name), chosen: chosen)
                }
            }
        }
    }

    private var stackEditProblem: String? {
        owned && key.name.isFormAddressable ? libraryLockReason : "This stack is read-only."
    }

    /// The confirmation stands for the stack it was opened on. Once the library no longer holds that stack, or holds one
    /// made again under its name, it deletes nothing.
    private func deleteStackProblem(_ chosen: SeerChoice) -> String? {
        if let problem = stackEditProblem { return problem }
        guard let library = store.library.value else { return "Reload the library before deleting." }
        return store.refusal(of: .deleteStack(key.name), chosen: chosen, in: library)
    }

    /// The confirmation stands for the card it names. Once the library holds another card under that ID, or none, or was
    /// seen without it since, or the delete would also take another card out of the review queue, it deletes nothing.
    private func deleteProblem(_ chosen: SeerChoice, item: SeerItem) -> String? {
        guard item.name.isFormAddressable else { return "This card is read-only." }
        if let problem = stackEditProblem { return problem }
        guard let library = store.library.value else { return "Reload the library before deleting." }
        return store.refusal(of: .deleteItem(stack: key.name, item: item.name), chosen: chosen, in: library)
    }

    private var libraryLockReason: String? {
        guard store.libraryActionsDisabled else { return nil }
        if store.review.hasPendingIntent { return "Check your last answer in Review before changing the library." }
        if store.mutationUnknown { return "Cancel to check the unconfirmed library request." }
        if store.mutationPending { return "Another library request is in progress." }
        if store.libraryWritesInScope { return "Reload the library before making another change." }
        return "Library changes are unavailable in this session."
    }

    /// The confirmation stands for the publication it was opened on. Once the library no longer holds it, or holds one
    /// published again under its name, it copies nothing.
    private func copyConfirmationProblem(_ chosen: SeerChoice) -> String? {
        if let problem = libraryLockReason { return problem }
        guard !owned, let library = store.library.value, let source = library.followed[key] else {
            return "This followed stack is unavailable."
        }
        if let problem = store.refusal(of: .copyStack(key), chosen: chosen, in: library) { return problem }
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
            if owned { ownerActions }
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
        if owned, key.name.isFormAddressable, stack.cards.contains(where: { $0.name.isFormAddressable }) {
            if let problem = SeerLibraryMutations.refusal(of: .reviewStack(key.name), shown: nil, in: library) {
                Text(problem)
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("seer-review-stack-unavailable")
            } else {
                reviewControl(stack, library: library)
            }
        }
        if !owned { followedActions(stack, library: library) }
        let shown = store.choice(of: key)
        Button {
            guard isPresented(), sourceVisit.item == nil, adding == nil, confirmation == nil, assisting.item == nil,
                  let visit = SeerStackSourceVisit(shown: shown, in: store) else { return }
            sourceVisit.item = visit
        } label: {
            Text("Stack sources")
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("seer-stack-sources")
        if !stack.cards.isEmpty {
            cardSearch
            if !cards.isEmpty {
                Text(needle.isEmpty ? "Cards" : "\(cards.count) of \(stack.cards.count) cards")
                    .font(.headline)
                    .foregroundStyle(Color(uiColor: .label))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("seer-cards-heading")
            }
        }
        RoundedRectangle(cornerRadius: 14)
            .fill(Color(uiColor: .secondarySystemGroupedBackground))
            .accessibilityHidden(true)
            .layoutValue(key: SeerCardPageRole.self, value: .paper)
        if stack.cards.isEmpty {
            if owned, key.name.isFormAddressable {
                Button("Add a card") { adding = shown }
                    .buttonStyle(SeerFormSubmitStyle())
                    .disabled(store.libraryActionsDisabled)
                    .accessibilityIdentifier("seer-stack-empty")
                    .layoutValue(key: SeerCardPageRole.self, value: .section)
            } else {
                Text("This stack has no cards.")
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("seer-stack-empty")
                    .layoutValue(key: SeerCardPageRole.self, value: .section)
            }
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
            TextField("Search cards", text: $query, prompt: Text("Search").foregroundStyle(Color(uiColor: .label)))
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

    /// The commands stand for the stack as this page shows it: the choice is taken when the page is given the stack, not
    /// when a command is tapped, so a stack the store has heard was deleted and made again, which the page doesn't show
    /// yet, can't take it (`SeerStore.choice`).
    private var ownerActions: some View {
        let chosen = store.choice(of: key)
        return Menu {
            Button("Add a card") { adding = chosen }
                .accessibilityIdentifier("seer-add-card")
            Button("Delete stack") { confirmation = .deleteStack(chosen) }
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

    private func reviewControl(_ stack: SeerStack, library: SeerLibrary) -> some View {
        let chosen = store.choice(of: key)
        let count = stack.cards.count
        let additions = library.reviewAdditions(in: stack)
        let title = switch additions {
        case 0: "Review queue"
        case let n? where n < count: "Add \(n) more to review"
        default: count == 1 ? "Add 1 card to review" : "Add all \(count) cards to review"
        }
        let scope = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Review includes cards from all stacks."
            : "Applies to the whole stack. Review includes all stacks."
        return VStack(alignment: .leading, spacing: 6) {
            Button(title) {
                searchFocused = false
                if additions == 0 {
                    open(.review)
                } else {
                    run(.reviewStack(key.name), chosen: chosen) { open(.review) }
                }
            }
            .buttonStyle(SeerSecondaryButtonStyle())
            .disabled(store.libraryActionsDisabled)
            .accessibilityHint(additions == 0 ? "Opens the review queue across all stacks." : scope)
            .accessibilityIdentifier("seer-review-stack")
            if additions != 0 {
                Text(scope)
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("seer-review-scope")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

    /// Copy stands for the publication this page shows, as the owner's commands stand for the stack.
    private func copyControl(explanation: String, available: Bool) -> some View {
        let chosen = store.choice(of: key)
        return VStack(alignment: .leading, spacing: 8) {
            Button("Copy to my library") { confirmation = .copy(chosen) }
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
        // A command that would queue, overwrite or remove another card is not offered; the note below the row says why.
        let raiseProblem = writableID ? SeerLibraryMutations.refusal(of: .raiseItem(stack: key.name, item: item.name), shown: nil, in: library) : nil
        let deleteProblem = writableID ? SeerLibraryMutations.refusal(of: .deleteItem(stack: key.name, item: item.name), shown: nil, in: library) : nil
        // The card as this page shows it (`ownerActions`).
        let chosen = store.choice(of: key, row: item)
        let assist = {
            guard isPresented(), assisting.item == nil else { return }
            assisting.item = SeerAssistantVisit(chosen: chosen)
        }
        let raise: (() -> Void)? = writableID && raiseProblem == nil
            ? { run(.raiseItem(stack: key.name, item: item.name), chosen: chosen) } : nil
        let remove: (() -> Void)? = writableID && deleteProblem == nil ? { confirmation = .deleteCard(chosen) } : nil
        let unlocked = !store.libraryActionsDisabled
        let actions: [(name: String, run: () -> Void)] = unlocked
            ? [raise.map { (name: "Review next", run: $0) }, remove.map { (name: "Delete card", run: $0) }].compactMap { $0 }
            : []
        let disclosure = SeerCardRow(item: item, stackName: key.name.rawValue, queued: library.queue.contains(card), expanded: Binding(
            get: { expanded.contains(item.name) },
            set: { if $0 { expanded.insert(item.name) } else { expanded.remove(item.name) } }
        ), actions: actions + [(name: "Card assistant", run: assist)])
        HStack(spacing: 8) {
            if unlocked, raise != nil || remove != nil {
                disclosure.contextMenu {
                    Button("Card assistant", systemImage: "text.bubble", action: assist)
                    if let raise { Button("Review next", systemImage: "arrow.uturn.up", action: raise) }
                    if let remove { Button("Delete card", systemImage: "trash", role: .destructive, action: remove) }
                }
            } else {
                disclosure
            }
            if expanded.contains(item.name) {
                Button(action: assist) {
                    Label("Card assistant", systemImage: "text.bubble")
                        .labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityShowsLargeContentViewer { Text("Card assistant") }
                .accessibilityIdentifier("seer-card-assistant-\(item.name.rawValue)")
            }
        }
        .modifier(SeerCardSwipe(choice: chosen.id, item: item, swipedCard: $swipedCard,
                                review: unlocked ? raise : nil, assist: assist))
        .id(chosen.id)
        .layoutValue(key: SeerCardPageRole.self, value: .section)
        if owned, key.name.isFormAddressable, !item.name.isFormAddressable {
            Text("This imported ID cannot be used to queue or delete this card.")
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
                .layoutValue(key: SeerCardPageRole.self, value: .section)
        }
        if let problem = raiseProblem ?? deleteProblem {
            Text(problem)
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("seer-card-unavailable-\(item.name.rawValue)")
                .layoutValue(key: SeerCardPageRole.self, value: .section)
        }
        if expanded.contains(item.name) {
            SeerCardFaces(item: item)
        }
        if expanded.contains(item.name), raise != nil || remove != nil {
            let title = item.content.title.isEmpty ? item.name.rawValue : item.content.title
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 8))
            layout {
                if let raise {
                    Button("Review next", action: raise)
                        .accessibilityIdentifier("seer-raise-\(item.name.rawValue)")
                }
                if let remove {
                    Menu("Card actions") {
                        Button("Card assistant", systemImage: "text.bubble", action: assist)
                        Button("Delete card", systemImage: "trash", role: .destructive, action: remove)
                            .accessibilityIdentifier("seer-delete-\(item.name.rawValue)")
                    }
                    .accessibilityIdentifier("seer-card-actions-\(item.name.rawValue)")
                }
            }
            .buttonStyle(SeerSecondaryButtonStyle())
            .disabled(store.libraryActionsDisabled)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(title)
            .accessibilityIdentifier("seer-card-commands-\(item.name.rawValue)")
            .layoutValue(key: SeerCardPageRole.self, value: .section)
        }
    }

    /// `chosen` is the stack, or card, the learner chose the command on.
    private func run(_ action: SeerAction, chosen: SeerChoice? = nil, then: @escaping () -> Void = {}) {
        guard isPresented(), let task = store.submit(action, chosen: chosen) else { return }
        if case .deleteStack = action { requestedDeletion = true }
        Task {
            let result = await task.value
            guard isPresented() else { return }
            switch result {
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

private struct SeerCardSwipe: ViewModifier {
    let choice: SeerChoice.ID
    let item: SeerItem
    @Binding var swipedCard: SeerChoice.ID?
    let review: (() -> Void)?
    let assist: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var side: Side? = .card

    private enum Side: Hashable { case card, commands }

    func body(content: Content) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                content
                    .containerRelativeFrame(.horizontal)
                    .id(Side.card)
                HStack(spacing: 8) {
                    Text(item.content.title.isEmpty ? item.name.rawValue : item.content.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityHidden(true)
                    if let review {
                        command("Review next", icon: "arrow.uturn.up", id: "raise", action: review)
                    }
                    command("Card assistant", compact: "Assistant", icon: "text.bubble", id: "assistant", action: assist)
                }
                .containerRelativeFrame(.horizontal)
                .accessibilityHidden(swipedCard != choice)
                .id(Side.commands)
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $side)
        .onChange(of: side) { _, side in
            if side == .commands {
                swipedCard = choice
            } else if swipedCard == choice {
                swipedCard = nil
            }
        }
        .onChange(of: swipedCard) { old, current in
            if old == choice, current != choice {
                withAnimation(reduceMotion ? nil : .snappy) { side = .card }
            }
        }
    }

    private func command(_ title: String, compact: String? = nil, icon: String, id: String, action: @escaping () -> Void) -> some View {
        Button {
            guard swipedCard == choice else { return }
            swipedCard = nil
            action()
        } label: {
            ViewThatFits {
                Text(title).font(.subheadline.weight(.medium)).fixedSize()
                if let compact { Text(compact).font(.subheadline.weight(.medium)).fixedSize() }
                Image(systemName: icon).font(.headline)
            }
            .padding(.horizontal, 6)
            .containerRelativeFrame(.horizontal) { width, _ in min(116, width * 0.34) }
            .frame(height: 44)
            .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityShowsLargeContentViewer { Text(title) }
        .accessibilityIdentifier("seer-swipe-\(id)-\(item.name.rawValue)")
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
