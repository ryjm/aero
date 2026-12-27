import AeroKit
import SwiftUI

struct SeerStackScreen: View {
    let store: SeerStore
    let key: StackKey
    let isPresented: SeerPresentationCheck
    let open: (SeerRoute) -> Void
    let close: () -> Void
    @Environment(\.scenePhase) private var phase
    @State private var query = ""
    @State private var swipedCard: SeerChoice.ID?
    @State private var readingPlaces = SeerReadingPlaces()
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var searchFocused: Bool
    @State private var adding: SeerChoice?
    @State private var assisting = SeerSheetSelection<SeerAssistantVisit>()
    @State private var sourceVisit = SeerSheetSelection<SeerStackSourceVisit>()
    @State private var sourceCount: Int?
    @State private var sourceRefresh = 0
    @State private var confirmation: Confirmation?
    @State private var requestedDeletion = false
    @State private var removals = 0
    @State private var errors = 0

    private struct SourceRequest: Equatable {
        let stack: SeerChoice.ID
        let revision: Int
        let refresh: Int
    }

    private var sourceRequest: SourceRequest? {
        guard phase == .active, isPresented(), sourceVisit.item == nil else { return nil }
        return SourceRequest(stack: store.choice(of: key).id, revision: store.contentRevision, refresh: sourceRefresh)
    }

    private enum Confirmation: Identifiable {
        case deleteStack(SeerChoice, title: String, count: Int)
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
                .presentationDetents([.medium])
        }
        .accessibilityIdentifier("seer-stack-page")
    }

    @ViewBuilder private func decision(_ choice: Confirmation) -> some View {
        let cancel = { confirmation = nil }
        switch choice {
        case let .copy(chosen):
            SeerConfirmation(title: "Copy stack",
                             message: "Copy \(key.address) to \(local.address)? If a stack appears there first, the copy replaces it.",
                             action: "Copy to \(local.address)", identifier: "seer-confirm-copy-stack",
                             disabledReason: copyConfirmationProblem(chosen), cancel: cancel) {
                cancel()
                run(.copyStack(key), chosen: chosen)
            }
        case let .deleteStack(chosen, title, count):
            SeerConfirmation(title: "Delete stack", message: "Delete “\(title)” and its \(SeerHome.cards(count))?",
                             action: "Delete stack", identifier: "seer-confirm-delete-stack",
                             disabledReason: deleteStackProblem(chosen), cancel: cancel) {
                cancel()
                run(.deleteStack(key.name), chosen: chosen)
            }
        case let .deleteCard(chosen):
            if let item = chosen.row {
                SeerConfirmation(title: "Delete card", message: "Delete “\(item.content.cardTitle)”?",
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

    private func deleteStackProblem(_ chosen: SeerChoice) -> String? {
        if let problem = stackEditProblem { return problem }
        guard let library = store.library.value else { return "Reload the library before deleting." }
        return store.refusal(of: .deleteStack(key.name), chosen: chosen, in: library)
    }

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

    private func content(_ stack: SeerStack, library: SeerLibrary) -> some View {
        GeometryReader { viewport in
            ScrollViewReader { reader in
                ScrollView {
                    SeerCardPageLayout(viewport: viewport.size.height) {
                        Group { page(stack, library: library) }.modifier(SeerOffTheWindowWhenHidden())
                    }
                    .padding(.horizontal, 20)
                    .modifier(SeerKeepsReadingPlace(readingPlaces, page: key, reader: reader))
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicatorsFlash(onAppear: true)
            .scrollDismissesKeyboard(.interactively)
            .refreshable {
                sourceRefresh += 1
                await store.reload()
            }
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder private func page(_ stack: SeerStack, library: SeerLibrary) -> some View {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let cards = stack.matchingCards(needle)
        if let problem = store.readProblem { SeerLibraryReload(store: store, problem: problem) }
        HStack(alignment: .top, spacing: 4) {
            VStack(alignment: .leading, spacing: 6) {
                Text(stack.title)
                    .seerSectionHeading()
                    .accessibilityIdentifier("seer-stack-title")
                SeerHome.facts(stack.cards.count, from: owned ? nil : key.owner.name)
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(SeerInk.muted)
                    .accessibilityIdentifier("seer-stack-facts")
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
        .seerReadingSection("header")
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
                reviewControl(stack, library: library, filtered: !needle.isEmpty)
            }
        }
        if !owned { followedActions(stack, library: library) }
        let shown = store.choice(of: key)
        stackInfo(shown)
            .seerReadingSection("details", order: 1)
        if !stack.cards.isEmpty {
            cardSearch
                .seerReadingSection("search", order: 2)
            if !cards.isEmpty {
                Text(needle.isEmpty ? "Cards" : "\(cards.count) of \(SeerHome.cards(stack.cards.count))")
                    .seerSectionHeading()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("seer-cards-heading")
            }
        }
        Color.clear
            .seerPanel()
            .accessibilityHidden(true)
            .layoutValue(key: SeerCardPageRole.self, value: .paper)
        if stack.cards.isEmpty {
            if owned, key.name.isFormAddressable {
                Button("Add a card") { adding = shown }
                    .buttonStyle(SeerButtonStyle(.primary))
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

    private func stackInfo(_ shown: SeerChoice) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
            layout {
                Text("Address")
                    .accessibilityIdentifier("seer-stack-address-label")
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Text(key.address)
                    .font(.subheadline.monospaced())
                    .foregroundStyle(SeerInk.muted)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("seer-stack-address")
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 12)
            Rectangle().fill(SeerInk.line).frame(height: 1).accessibilityHidden(true)
            Button {
                guard isPresented(), sourceVisit.item == nil, adding == nil, confirmation == nil, assisting.item == nil,
                      let visit = SeerStackSourceVisit(shown: shown, in: store) else { return }
                sourceVisit.item = visit
            } label: {
                HStack(spacing: 8) {
                    SeerReadingLabel(text: "Stack sources", id: "seer-stack-sources-title",
                                     alignment: .natural, ink: UIColor(SeerInk.ink))
                        .fixedSize(horizontal: false, vertical: true)
                    if let sourceCount {
                        Text(sourceCount, format: .number)
                            .monospacedDigit()
                            .foregroundStyle(SeerInk.muted)
                            .accessibilityIdentifier("seer-stack-source-count")
                    }
                    Image(systemName: "chevron.forward")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(SeerInk.muted)
                        .accessibilityHidden(true)
                }
                .padding(.vertical, 10)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Stack sources")
            .accessibilityValue(sourceCount.map { $0.formatted() } ?? "")
            .accessibilityIdentifier("seer-stack-sources")
        }
        .foregroundStyle(SeerInk.ink)
        .padding(.horizontal, 16)
        .seerPanel()
        .task(id: sourceRequest) { [request = sourceRequest] in
            guard let request else { return }
            sourceCount = nil
            let count = try? await store.client.sources(for: key).count
            guard !Task.isCancelled, request == sourceRequest else { return }
            sourceCount = count
        }
    }

    private var cardSearch: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(SeerInk.muted).accessibilityHidden(true)
            TextField("Search cards", text: $query, prompt: Text("Search").foregroundStyle(SeerInk.muted))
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
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(SeerInk.recess, in: RoundedRectangle(cornerRadius: SeerRadius.control))
    }

    private func ownerActions(_ stack: SeerStack) -> some View {
        let chosen = store.choice(of: key)
        return Menu {
            Button("Add a card") { adding = chosen }
                .accessibilityIdentifier("seer-add-card")
            Button("Delete stack") { confirmation = .deleteStack(chosen, title: stack.title, count: stack.cards.count) }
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

    private func reviewControl(_ stack: SeerStack, library: SeerLibrary, filtered: Bool) -> some View {
        let chosen = store.choice(of: key)
        let count = stack.cards.count
        let additions = library.reviewAdditions(in: stack)
        let title = switch additions {
        case 0: "Review queue"
        case let n? where n < count: "Add \(n) more to review"
        default: count == 1 ? "Add 1 card to review" : "Add all \(count) cards to review"
        }
        let scope = filtered && additions != 0 ? "Adds cards from the whole stack." : ""
        return VStack(alignment: .leading, spacing: 6) {
            Button(title) {
                searchFocused = false
                if additions == 0 {
                    open(.review)
                } else {
                    run(.reviewStack(key.name), chosen: chosen) { open(.review) }
                }
            }
            .buttonStyle(SeerButtonStyle(.quiet))
            .disabled(store.libraryActionsDisabled)
            .accessibilityHint(scope)
            .accessibilityIdentifier("seer-review-stack")
            if !scope.isEmpty {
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
                .buttonStyle(SeerButtonStyle(.quiet))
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
        let chosen = store.choice(of: key)
        return VStack(alignment: .leading, spacing: 8) {
            Button("Copy to my library") { confirmation = .copy(chosen) }
                .buttonStyle(SeerButtonStyle(.quiet))
                .disabled(store.libraryActionsDisabled || !available)
                .accessibilityIdentifier("seer-copy-stack")
            SeerReadingLabel(text: explanation, id: "seer-copy-explanation", textStyle: .footnote, alignment: .left)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func row(_ item: SeerItem, library: SeerLibrary) -> some View {
        let card = CardKey(owner: key.owner, stack: key.name, item: item.name)
        let writableID = owned && key.name.isFormAddressable && item.name.isFormAddressable
        let raiseProblem = writableID ? SeerLibraryMutations.refusal(of: .raiseItem(stack: key.name, item: item.name), shown: nil, in: library) : nil
        let deleteProblem = writableID ? SeerLibraryMutations.refusal(of: .deleteItem(stack: key.name, item: item.name), shown: nil, in: library) : nil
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
        let disclosure = SeerCardRow(item: item, queued: library.queue.contains(card), expanded: Binding(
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
        .seerReadingSection("card-\(item.name.rawValue)", order: 3)
        .layoutValue(key: SeerCardPageRole.self, value: .section)
        if owned, key.name.isFormAddressable, !item.name.isFormAddressable {
            Text("Read-only card.")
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
                        Button("Delete card", systemImage: "trash", role: .destructive, action: remove)
                            .accessibilityIdentifier("seer-delete-\(item.name.rawValue)")
                    }
                    .accessibilityIdentifier("seer-card-actions-\(item.name.rawValue)")
                }
            }
            .buttonStyle(SeerButtonStyle(.quiet))
            .disabled(store.libraryActionsDisabled)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(item.content.cardTitle)
            .accessibilityIdentifier("seer-card-commands-\(item.name.rawValue)")
            .layoutValue(key: SeerCardPageRole.self, value: .section)
        }
    }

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
                    Text(item.content.cardTitle)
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
        }
        .buttonStyle(SeerButtonStyle(.quiet))
        .accessibilityLabel(title)
        .accessibilityShowsLargeContentViewer { Text(title) }
        .accessibilityIdentifier("seer-swipe-\(id)-\(item.name.rawValue)")
    }
}

private extension SeerContent {
    var firstLine: String {
        let text = SeerNote(body: frontText).plainText
        return text.split(maxSplits: 1, whereSeparator: \.isNewline).first.map(String.init) ?? ""
    }

    var cardTitle: String {
        if !title.isEmpty { return title }
        let prompt = firstLine
        return prompt.isEmpty ? "Untitled card" : prompt
    }
}

struct SeerCardRow: View {
    let item: SeerItem
    let queued: Bool
    @Binding var expanded: Bool
    var actions: [(name: String, run: () -> Void)] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    private func toggle() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { expanded.toggle() }
    }

    var body: some View {
        let title = item.content.cardTitle
        let preview = expanded || item.content.title.isEmpty ? "" : item.content.firstLine
        let state = expanded ? "Expanded" : "Collapsed"
        Button(action: toggle) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(SeerType.title)
                        .foregroundStyle(SeerInk.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("seer-card-title-\(item.name.rawValue)")
                    if !preview.isEmpty, preview != title {
                        Text(preview)
                            .font(.subheadline)
                            .foregroundStyle(SeerInk.muted)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                            .accessibilityIdentifier("seer-card-preview-\(item.name.rawValue)")
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                if queued {
                    Circle()
                        .fill(SeerInk.accent)
                        .frame(width: 8, height: 8)
                        .accessibilityHidden(true)
                }
                Image(systemName: expanded ? "chevron.down" : "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(SeerInk.muted)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(preview.isEmpty || preview == title ? title : "\(title), \(preview)")
        .accessibilityValue(queued ? "\(state), due" : state)
        .accessibilityIdentifier("seer-card-\(item.name.rawValue)")
        .accessibilityActions {
            ForEach(actions.indices, id: \.self) { index in
                Button(actions[index].name, action: actions[index].run)
            }
        }
    }
}

struct SeerCardFaces: View {
    let item: SeerItem

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            let question = SeerNote(body: item.content.frontText)
            SeerNoteText(note: question, font: SeerType.prompt)
                .accessibilityLabel("Question")
                .accessibilityValue(question.plainText)
                .accessibilityIdentifier("seer-card-prompt-\(item.name.rawValue)")
            Rectangle()
                .fill(SeerInk.line)
                .frame(height: 1)
                .accessibilityHidden(true)
            let answer = SeerNote(body: item.content.backText)
            SeerNoteText(note: answer, font: SeerType.answer)
                .accessibilityLabel("Answer")
                .accessibilityValue(answer.plainText)
                .accessibilityIdentifier("seer-card-answer-\(item.name.rawValue)")
            Text(learning)
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(SeerInk.muted)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("seer-card-schedule-\(item.name.rawValue)")
        }
        .foregroundStyle(SeerInk.ink)
        .layoutValue(key: SeerCardPageRole.self, value: .section)
    }

    private var learning: String {
        guard let next = item.nextReview else { return "New" }
        return "Next review \(next.formatted(date: .abbreviated, time: .shortened))"
    }
}
