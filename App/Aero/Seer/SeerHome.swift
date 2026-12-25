import AeroKit
import SwiftUI

struct SeerHome: View {
    let store: SeerStore
    let isPresented: SeerPresentationCheck
    let open: (SeerRoute) -> Void
    @State private var sheet: Sheet?
    @Environment(\.scenePhase) private var phase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var inboxCount: Int?
    @State private var inboxRefresh = 0

    private struct CountRequest: Equatable {
        let active: Bool
        let revision: Int
        let refresh: Int
    }

    private var countRequest: CountRequest {
        CountRequest(active: phase == .active && isPresented() && sheet == nil && store.library.value != nil,
                     revision: store.contentRevision, refresh: inboxRefresh)
    }

    private enum Sheet: String, Identifiable {
        case newStack, follow
        var id: Self { self }
    }

    var body: some View {
        Group {
            switch store.library {
            case .loading:
                ScrollView { placeholder.padding(20) }
            case let .failed(message):
                SeerStateScroll {
                    SeerStateHeading(title: "Seer unavailable", id: "seer-home-failure")
                    SeerStateDescription(text: message, id: "seer-home-failure-description")
                    SeerStateButton(title: "Try again", action: store.retry)
                        .accessibilityIdentifier("seer-retry")
                }
            case let .loaded(library):
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        review(due: store.due ?? library.queue.count)
                        if let problem = store.feedProblem {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(problem).font(.subheadline)
                                Button("Try again", action: store.retry)
                                    .buttonStyle(SeerButtonStyle(.quiet))
                                    .accessibilityIdentifier("seer-retry")
                            }
                        }
                        if let problem = store.readProblem {
                            SeerLibraryReload(store: store, problem: problem)
                        }
                        stacks(library)
                    }
                    .padding(20)
                    .padding(.bottom, 16)
                }
            }
        }
        .toolbar {
            if isPresented(), store.library.value != nil {
                ToolbarItem(placement: .topBarLeading) { inboxLink }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape") { open(.settings) }
                        .labelStyle(.iconOnly)
                        .accessibilityIdentifier("seer-open-settings")
                }
            }
        }
        .refreshable {
            inboxRefresh += 1
            await store.reload()
        }
        .task(id: countRequest) { [request = countRequest] in
            guard !Task.isCancelled, isPresented(), request == countRequest else { return }
            inboxCount = nil
            guard request.active else { return }
            let count = try? await store.client.inboxCount()
            guard !Task.isCancelled, isPresented(), request == countRequest else { return }
            inboxCount = count
        }
        .onChange(of: phase) { _, phase in
            if phase == .active, isPresented() { Task { await store.refreshLibrary() } }
        }
        .sheet(item: $sheet) { selected in
            switch selected {
            case .newStack: SeerNewStackSheet(store: store) { open(.stack($0)) }
            case .follow: SeerFollowSheet(store: store)
            }
        }
    }

    private var inboxLink: some View {
        Button { open(.inbox) } label: {
            HStack(spacing: 4) {
                Label("Inbox", systemImage: "tray")
                    .labelStyle(.iconOnly)
                if let inboxCount, inboxCount > 0 {
                    Text(inboxCount, format: .number).monospacedDigit()
                }
            }
        }
        .accessibilityLabel("Inbox")
        .accessibilityValue(inboxCount.map { "\($0) waiting" } ?? "")
        .accessibilityIdentifier("seer-open-inbox")
    }

    @ViewBuilder private func review(due: Int) -> some View {
        if due > 0 {
            VStack {
                Button("Review \(Self.cards(due))") { open(.review) }
                    .monospacedDigit()
                    .buttonStyle(SeerButtonStyle(.primary))
                    .accessibilityIdentifier("seer-start-review")
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(due) due")
            .accessibilityIdentifier("seer-due")
        } else {
            Text("All caught up")
                .font(.headline)
                .foregroundStyle(SeerInk.ink)
                .frame(maxWidth: .infinity, minHeight: 56)
                .accessibilityIdentifier("seer-due")
                .onChange(of: isPresented(), initial: true) { _, visible in
                    if visible { store.showReviewQueue() }
                }
        }
    }

    @ViewBuilder private func stacks(_ library: SeerLibrary) -> some View {
        let due = Dictionary(grouping: library.queue, by: \.stackKey).mapValues(\.count)
        VStack(alignment: .leading, spacing: 12) {
            section("Library", button: "New stack", id: "seer-new-stack", destination: .newStack)
            ForEach(library.ownStacks, id: \.key) { stack in
                pile(stack, due: due[stack.key, default: 0], id: "seer-stack-\(stack.key.name.rawValue)")
            }
        }
        VStack(alignment: .leading, spacing: 12) {
            section("Shared", button: "Follow", id: "seer-follow", destination: .follow)
            ForEach(library.followedStacks, id: \.key) { stack in
                pile(stack, due: due[stack.key, default: 0], from: stack.key.owner.name,
                     id: "seer-followed-\(stack.key.owner.bare)-\(stack.key.name.rawValue)")
            }
        }
    }

    private func section(_ title: String, button: String, id: String, destination: Sheet) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
        return layout {
            Text(title).seerSectionHeading()
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            Button(button) { sheet = destination }
                .buttonStyle(SeerButtonStyle(.quiet))
                .disabled(store.libraryActionsDisabled)
                .accessibilityIdentifier(id)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 8)
    }

    private func pile(_ stack: SeerStack, due: Int, from publisher: String? = nil, id: String) -> some View {
        let facts = Self.facts(stack.cards.count, due: due, from: publisher)
        return Button { open(.stack(stack.key)) } label: {
            SeerStackPile(key: stack.key, title: stack.title, facts: facts, depth: stack.cards.count)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(stack.title), \(facts)"))
        .accessibilityHint("Opens the stack")
        .accessibilityIdentifier(id)
    }

    static func cards(_ count: Int) -> String {
        "\(count) \(count == 1 ? "card" : "cards")"
    }

    static func facts(_ count: Int, due: Int = 0, from publisher: String? = nil) -> Text {
        var facts = Text(cards(count))
        if due > 0 {
            let remaining = Text("\(due) due").foregroundStyle(SeerInk.accent)
            facts = Text("\(facts) · \(remaining)")
        }
        if let publisher {
            let ship = Text(publisher).monospaced()
            facts = Text("\(facts) · from \(ship)")
        }
        return facts
    }

    private var placeholder: some View {
        VStack(alignment: .leading, spacing: 22) {
            review(due: 8)
            VStack(alignment: .leading, spacing: 12) {
                section("Library", button: "New stack", id: "seer-new-stack", destination: .newStack)
                ForEach(0..<3) { _ in
                    SeerStackPile(key: nil, title: "Stack title", facts: Self.facts(6, due: 3), depth: 3)
                }
            }
        }
        .redacted(reason: .placeholder)
        .disabled(true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading Seer")
    }
}
