import AeroKit
import SwiftUI

/// The first level: what is due, then the library and the stacks followed from other ships.
struct SeerHome: View {
    let store: SeerStore
    let open: (SeerRoute) -> Void
    @ScaledMetric(relativeTo: .largeTitle) private var numeralSize = 64.0
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                switch store.library {
                case .loading:
                    placeholder
                case let .failed(message):
                    VStack(spacing: 16) {
                        SeerStateHeading(title: "Seer unavailable", symbol: "wifi.exclamationmark", id: "seer-home-failure")
                        SeerStateDescription(text: message)
                            .accessibilityIdentifier("seer-home-failure-description")
                        SeerStateButton(title: "Try again", action: store.retry)
                            .accessibilityIdentifier("seer-retry")
                    }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                case let .loaded(library):
                    hero(library)
                    if let problem = store.feedProblem ?? store.readProblem {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(problem).font(.subheadline)
                            Button("Try again", action: store.retry)
                                .buttonStyle(.bordered)
                                .accessibilityIdentifier("seer-retry")
                        }
                    }
                    stacks(library)
                }
            }
            .padding(20)
            .padding(.bottom, 16)
        }
        .refreshable { await store.refreshLibrary() }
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
        section("Library", count: library.own.count, noun: "stack")
        let own = library.ownStacks
        if own.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("No stacks").font(.headline)
                Text("Create a stack on the web, then add cards to start reviewing.")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        } else {
            VStack(spacing: 10) {
                ForEach(own, id: \.key) { stack in
                    pile(stack, facts: [Self.cards(stack.items.count), "\(library.due(in: stack.key)) due"], id: "seer-stack-\(stack.key.name.rawValue)")
                }
            }
        }
        let followed = library.followedStacks
        if !followed.isEmpty {
            section("Shared", count: followed.count, noun: "subscription")
            VStack(spacing: 10) {
                ForEach(followed, id: \.key) { stack in
                    pile(stack, facts: [stack.key.owner.name, Self.cards(stack.items.count)], id: "seer-followed-\(stack.key.owner.bare)-\(stack.key.name.rawValue)")
                }
            }
        }
    }

    private func section(_ title: String, count: Int, noun: String) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
        return layout {
            Text(title)
                .font(.system(.title2, design: .serif).weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            Text("\(count) \(count == 1 ? noun : noun + "s")")
                .font(.subheadline)
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 8)
    }

    private func pile(_ stack: SeerStack, facts: [String], id: String) -> some View {
        Button { open(.stack(stack.key)) } label: {
            SeerStackPile(name: stack.key.name.rawValue, title: stack.title, facts: facts, depth: stack.items.count)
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
