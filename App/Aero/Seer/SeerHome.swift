import AeroKit
import SwiftUI

/// The first level: what is due, then the library and the stacks followed from other ships.
struct SeerHome: View {
    let store: SeerStore
    let isPresented: SeerPresentationCheck
    let open: (SeerRoute) -> Void
    @State private var sheet: Sheet?
    @Environment(\.scenePhase) private var phase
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
    @ScaledMetric(relativeTo: .largeTitle) private var numeralSize = 64.0
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
                    VStack(alignment: .leading, spacing: 28) {
                        hero(library)
                        if let problem = store.feedProblem {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(problem).font(.subheadline)
                                Button("Try again", action: store.retry)
                                    .buttonStyle(.bordered)
                                    .accessibilityIdentifier("seer-retry")
                            }
                        }
                        if let problem = store.readProblem {
                            SeerLibraryReload(store: store, problem: problem)
                        }
                        stacks(library)
                        inboxLink
                        Button("Settings", systemImage: "gearshape") { open(.settings) }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("seer-open-settings")
                    }
                    .padding(20)
                    .padding(.bottom, 16)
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
            HStack {
                Label("Inbox", systemImage: "tray")
                if let inboxCount, inboxCount > 0 {
                    Text(inboxCount, format: .number).monospacedDigit()
                }
            }
        }
        .buttonStyle(.bordered)
        .accessibilityLabel("Inbox")
        .accessibilityValue(inboxCount.map { "\($0) waiting" } ?? "")
        .accessibilityIdentifier("seer-open-inbox")
    }

    private func hero(_ library: SeerLibrary) -> some View {
        let due = store.due ?? library.queue.count
        let stacks = Set(library.queue.map(\.stackKey)).count
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                let numeral = Text(due, format: .number)
                    .font(.system(size: numeralSize, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text("\(numeral) \(Text("due").font(.title2.weight(.semibold)))")
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                    .minimumScaleFactor(0.5)
                    .contentTransition(.numericText(value: Double(due)))
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: due)
                    .accessibilityLabel("\(due) due")
                    .accessibilityIdentifier("seer-due")
                Text(due == 0
                     ? "Every card is scheduled. Cards you miss return here on their own."
                     : "across \(stacks) \(stacks == 1 ? "stack" : "stacks")")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            reviewButton(due: due)
        }
    }

    private func reviewButton(due: Int) -> some View {
        Button { open(.review) } label: {
            Label("Review", systemImage: "rectangle.stack")
        }
        .buttonStyle(SeerCapsuleStyle(prominent: due > 0))
        .accessibilityIdentifier("seer-start-review")
    }

    @ViewBuilder private func stacks(_ library: SeerLibrary) -> some View {
        section("Library", count: library.own.count, noun: "stack", button: "New stack", id: "seer-new-stack", destination: .newStack)
        let own = library.ownStacks
        if own.isEmpty {
            Text("No stacks")
        } else {
            VStack(spacing: 10) {
                ForEach(own, id: \.key) { stack in
                    pile(stack, facts: [stack.key.address, Self.cards(stack.cards.count), "\(library.due(in: stack.key)) due"], id: "seer-stack-\(stack.key.name.rawValue)")
                }
            }
        }
        let followed = library.followedStacks
        section("Shared", count: followed.count, noun: "subscription", button: "Follow", id: "seer-follow", destination: .follow)
        if followed.isEmpty {
            Text("No subscriptions")
        } else {
            VStack(spacing: 10) {
                ForEach(followed, id: \.key) { stack in
                    pile(stack, facts: [stack.key.address, Self.cards(stack.cards.count)], id: "seer-followed-\(stack.key.owner.bare)-\(stack.key.name.rawValue)")
                }
            }
        }
    }

    private func section(_ title: String, count: Int, noun: String, button: String, id: String, destination: Sheet) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
        return layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(.title2, design: .serif).weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("\(count) \(count == 1 ? noun : noun + "s")")
                    .font(.subheadline.monospacedDigit())
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            Button(button) { sheet = destination }
                .buttonStyle(.bordered)
                .disabled(store.libraryActionsDisabled)
                .accessibilityIdentifier(id)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 8)
    }

    private func pile(_ stack: SeerStack, facts: [String], id: String) -> some View {
        Button { open(.stack(stack.key)) } label: {
            SeerStackPile(name: stack.key.name.rawValue, title: stack.title, facts: facts, depth: stack.cards.count)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(stack.title), \(facts.joined(separator: ", "))")
        .accessibilityHint("Opens the stack")
        .accessibilityIdentifier(id)
    }

    static func cards(_ count: Int) -> String {
        "\(count) \(count == 1 ? "card" : "cards")"
    }

    private var placeholder: some View {
        VStack(alignment: .leading, spacing: 28) {
            Text("12 due").font(.largeTitle.weight(.bold))
            ForEach(0..<3) { _ in
                VStack(alignment: .leading, spacing: 12) {
                    Text("Your stack of questions").font(.title3.weight(.semibold))
                    Text("Cards due").font(.subheadline)
                }
                .frame(maxWidth: .infinity, minHeight: 100, alignment: .leading)
                .padding(24)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20))
            }
        }
        .redacted(reason: .placeholder)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading Seer")
    }
}
