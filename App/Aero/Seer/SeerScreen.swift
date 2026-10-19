import AeroKit
import SwiftUI

struct SeerModule: NativeScreen {
    let id: ModuleID
    let version: ModuleVersion

    init() throws {
        id = try ModuleID("seer")
        version = try ModuleVersion("1.0.0")
    }

    @MainActor func makeView(_ context: NativeContext) -> AnyView {
        AnyView(SeerScreen(context: context))
    }
}

struct SeerScreen: View {
    let context: NativeContext
    @State private var state = SeerScreenState()
    @State private var source: SeerDeckSource?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var numeralSize = 64.0
    @Namespace private var table

    private var motion: Animation {
        reduceMotion ? .easeInOut(duration: 0.18) : .spring(response: 0.38, dampingFraction: 0.86)
    }

    private var title: String {
        switch source {
        case .all: "All due"
        case let .stack(name): state.groups.first { $0.name == name }?.title ?? name.rawValue
        case nil: "Seer"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let source {
                SeerDeckView(cards: state.cards(for: source), source: source, due: state.due, namespace: table)
                    .id(source)
                    .transition(.opacity)
            } else {
                stackList
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("seer-screen")
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(source == nil ? .large : .inline)
        .navigationBarBackButtonHidden(source != nil)
        .toolbar {
            if source != nil {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Seer", systemImage: "chevron.backward") {
                        withAnimation(motion) { source = nil }
                    }
                    .labelStyle(.titleAndIcon)
                    .accessibilityLabel("Seer")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                SeerWebButton(openWeb: context.openWeb)
            }
        }
        .task {
            await SeerScreenLoader.run(access: context.access, update: { state = $0 }, openWeb: context.openWeb)
        }
    }

    private var stackList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if state.isLoading {
                    loadingPiles
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        let layout = typeSize.isAccessibilitySize
                            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
                        layout {
                            Text(state.due, format: .number)
                                .font(.system(size: numeralSize, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .lineLimit(1)
                                .minimumScaleFactor(0.5)
                                .contentTransition(.numericText(value: Double(state.due)))
                                .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: state.due)
                            Text("due").font(.title2)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(state.due) due")
                        .accessibilityIdentifier("seer-due")
                        Text("across \(state.groups.count) stacks")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    if state.groups.isEmpty {
                        ContentUnavailableView {
                            Label("All caught up", systemImage: "checkmark.circle")
                        } description: {
                            Text("There are no cards in your review queue. Open Seer on the web to manage your stacks.")
                        } actions: {
                            SeerWebButton(openWeb: context.openWeb)
                        }
                    } else {
                        browseAll
                        VStack(spacing: 28) {
                            ForEach(state.groups, id: \.name) { group in
                                Button {
                                    withAnimation(motion) { source = .stack(group.name) }
                                } label: {
                                    SeerStackPile(group: group)
                                        .modifier(SeerPileMatch(name: group.name.rawValue, namespace: table, enabled: !reduceMotion))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(group.title), \(group.cards.count) due")
                                .accessibilityHint("Opens the stack for browsing")
                                .accessibilityIdentifier("seer-stack-\(group.name.rawValue)")
                            }
                        }
                    }
                    SeerBrowsingFooter()
                }
            }
            .padding(20)
            .padding(.bottom, 16)
        }
    }

    @ViewBuilder private var browseAll: some View {
        if #available(iOS 26, *) {
            browseAllButton.buttonStyle(.glassProminent)
        } else {
            browseAllButton.buttonStyle(.borderedProminent)
        }
    }

    private var browseAllButton: some View {
        Button {
            withAnimation(motion) { source = .all }
        } label: {
            Label("Browse all", systemImage: "rectangle.stack")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .accessibilityIdentifier("seer-browse-all")
    }

    private var loadingPiles: some View {
        VStack(alignment: .leading, spacing: 28) {
            Text("Loading Seer").font(.largeTitle.weight(.bold))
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

private struct SeerPalette {
    let hue: Double

    init(name: String) {
        let hash = name.utf8.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }
        hue = Double(hash % 360) / 360
    }

    func paper(_ scheme: ColorScheme) -> Color {
        Color(hue: hue, saturation: scheme == .dark ? 0.48 : 0.25, brightness: scheme == .dark ? 0.32 : 0.94)
    }

    func ink(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? .white : .black
    }
}

private struct SeerPileEdges: View {
    let count: Int
    let paper: Color
    let ink: Color

    var body: some View {
        ZStack {
            ForEach((0..<min(3, max(0, count))).reversed(), id: \.self) { layer in
                RoundedRectangle(cornerRadius: 20)
                    .fill(paper)
                    .overlay {
                        RoundedRectangle(cornerRadius: 20).strokeBorder(ink.opacity(0.18), lineWidth: 1)
                    }
                    .padding(.horizontal, CGFloat(layer + 1) * 4)
                    .offset(y: CGFloat(layer + 1) * 5)
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

private struct SeerStackPile: View {
    let group: SeerReviewGroup
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let palette = SeerPalette(name: group.name.rawValue)
        VStack(alignment: .leading, spacing: 14) {
            Text(group.title)
                .font(.title3.weight(.semibold))
                .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                .fixedSize(horizontal: false, vertical: true)
            Text("\(group.cards.count) due")
                .font(.subheadline.weight(.medium))
                .monospacedDigit()
        }
        .foregroundStyle(palette.ink(scheme))
        .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
        .padding(24)
        .background(palette.paper(scheme), in: RoundedRectangle(cornerRadius: 20))
        .background {
            SeerPileEdges(count: group.cards.count, paper: palette.paper(scheme), ink: palette.ink(scheme))
        }
        .padding(.bottom, 15)
        .contentShape(Rectangle())
    }
}

private struct SeerPileMatch: ViewModifier {
    let name: String
    let namespace: Namespace.ID
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.matchedGeometryEffect(id: name, in: namespace)
        } else {
            content
        }
    }
}

private struct SeerDeckView: View {
    let cards: [SeerDeckCard]
    let source: SeerDeckSource
    let due: Int
    let namespace: Namespace.ID
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var deck = SeerDeckState()
    @State private var flipTrigger = 0
    @State private var travel = -1.0
    @GestureState(resetTransaction: Transaction(animation: .spring(response: 0.35, dampingFraction: 0.86))) private var drag: CGFloat = 0

    private var motion: Animation {
        reduceMotion ? .easeInOut(duration: 0.18) : .spring(response: 0.4, dampingFraction: 0.82)
    }

    private var matchName: String {
        if case let .stack(name) = source { return name.rawValue }
        return ""
    }

    var body: some View {
        VStack(spacing: 12) {
            if cards.indices.contains(deck.index) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("\(deck.index + 1) of \(cards.count)")
                        .monospacedDigit()
                    Spacer(minLength: 0)
                    Text("\(due) due")
                        .monospacedDigit()
                        .accessibilityLabel("\(due) due")
                        .accessibilityIdentifier("seer-due")
                }
                .font(.subheadline)
                cardTable
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                bottomBar
                SeerBrowsingFooter()
            } else {
                ContentUnavailableView("All caught up", systemImage: "checkmark.circle",
                    description: Text("Return to Seer to choose another stack."))
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .sensoryFeedback(.impact(weight: .light), trigger: flipTrigger)
        .sensoryFeedback(.selection, trigger: deck.index)
    }

    private var cardTable: some View {
        let entry = cards[deck.index]
        let palette = SeerPalette(name: entry.hueKey)
        return ZStack {
            SeerPileEdges(count: cards.count - deck.index - 1, paper: palette.paper(scheme), ink: palette.ink(scheme))
            if deck.index + 1 < cards.count {
                let next = cards[deck.index + 1]
                SeerCardFace(entry: next, isBack: false, showsStack: source == .all)
                    .padding(.horizontal, 6)
                    .offset(y: reduceMotion ? 0 : 10)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
            activeCard(entry)
                .id(deck.index)
                .offset(x: reduceMotion ? 0 : drag)
                .rotationEffect(.degrees(reduceMotion ? 0 : Double(drag) / 35))
                .transition(reduceMotion ? .opacity : .asymmetric(
                    insertion: .offset(y: 28).combined(with: .opacity),
                    removal: .offset(x: travel * 650).combined(with: .opacity)
                ))
                .zIndex(1)
        }
        .modifier(SeerPileMatch(name: matchName, namespace: namespace, enabled: !reduceMotion && source != .all))
        .padding(.bottom, 15)
    }

    private func activeCard(_ entry: SeerDeckCard) -> some View {
        Group {
            if reduceMotion {
                SeerCardFace(entry: entry, isBack: deck.isBack, showsStack: source == .all)
                    .id(deck.isBack)
                    .transition(.opacity)
            } else {
                SeerCardFlip(entry: entry, showsStack: source == .all, angle: deck.isBack ? 180 : 0)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 20))
        .simultaneousGesture(cardGesture)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(deck.isBack ? entry.back.accessibilityLabel : entry.front.accessibilityLabel)
        .accessibilityValue(deck.isBack ? "Answer" : "Question")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("Double tap to flip. Swipe left or right to browse.")
        .accessibilityIdentifier(deck.isBack ? "seer-card-back" : "seer-card-front")
        .accessibilityAction { flip() }
        .accessibilityAction(named: "Next card") { move(1) }
        .accessibilityAction(named: "Previous card") { move(-1) }
    }

    private var cardGesture: some Gesture {
        DragGesture(minimumDistance: 24)
            .updating($drag) { value, offset, transaction in
                guard abs(value.translation.width) > abs(value.translation.height) * 1.5 else { return }
                transaction.animation = nil
                let next = deck.index + (value.translation.width < 0 ? 1 : -1)
                offset = value.translation.width * (cards.indices.contains(next) ? 1 : 0.15)
            }
            .exclusively(before: TapGesture())
            .onEnded { value in
                switch value {
                case let .first(drag):
                    guard abs(drag.translation.width) > abs(drag.translation.height) * 1.5,
                          abs(drag.translation.width) > 75 || abs(drag.predictedEndTranslation.width) > 180 else { return }
                    move(drag.translation.width < 0 ? 1 : -1)
                case .second:
                    flip()
                }
            }
    }

    private var bottomBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                previous.labelStyle(.titleAndIcon)
                reveal
                next.labelStyle(.titleAndIcon)
            }
            .fixedSize(horizontal: true, vertical: false)
            HStack(spacing: 8) {
                previous.labelStyle(.iconOnly)
                reveal
                next.labelStyle(.iconOnly)
            }
        }
        .buttonStyle(.bordered)
    }

    private var previous: some View {
        Button { move(-1) } label: {
            Label("Previous", systemImage: "chevron.backward")
                .frame(minWidth: 44, minHeight: 44)
        }
        .disabled(deck.index == 0)
    }

    private var reveal: some View {
        Button { flip() } label: {
            Text(deck.isBack ? "Show question" : "Show answer")
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
    }

    private var next: some View {
        Button { move(1) } label: {
            Label("Next", systemImage: "chevron.forward")
                .frame(minWidth: 44, minHeight: 44)
        }
        .disabled(deck.index + 1 >= cards.count)
    }

    private func flip() {
        withAnimation(motion) { deck.flip() }
        flipTrigger += 1
    }

    private func move(_ offset: Int) {
        guard cards.indices.contains(deck.index + offset) else { return }
        travel = offset > 0 ? -1 : 1
        withAnimation(motion) { deck.move(by: offset, count: cards.count) }
    }
}

private struct SeerCardFlip: View, Animatable {
    let entry: SeerDeckCard
    let showsStack: Bool
    var angle: Double

    nonisolated var animatableData: Double {
        get { angle }
        set { angle = newValue }
    }

    var body: some View {
        let isBack = angle >= 90
        SeerCardFace(entry: entry, isBack: isBack, showsStack: showsStack)
            .rotation3DEffect(.degrees(isBack ? 180 : 0), axis: (x: 0, y: 1, z: 0))
            .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.35)
    }
}

private struct SeerCardFace: View {
    let entry: SeerDeckCard
    let isBack: Bool
    let showsStack: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let palette = SeerPalette(name: entry.hueKey)
        ViewThatFits(in: .vertical) {
            content.fixedSize(horizontal: false, vertical: true)
            ScrollView {
                content
            }
            .defaultScrollAnchor(.top)
            .scrollBounceBehavior(.basedOnSize)
        }
        .id(isBack)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(20)
        .foregroundStyle(palette.ink(scheme))
        .tint(palette.ink(scheme))
        .background(palette.paper(scheme), in: RoundedRectangle(cornerRadius: 20))
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 18) {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
            layout {
                Text(isBack ? "Answer" : "Question")
                    .font(.subheadline.weight(.semibold))
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Text(entry.srsLabel)
                    .font(.caption.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }
            if showsStack {
                Text(entry.stackTitle)
                    .font(.caption.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }
            Text(entry.review.item.content.title)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            Text(isBack ? entry.back.markdown : entry.front.markdown)
                .font(.title3)
                .lineSpacing(6)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SeerBrowsingFooter: View {
    var body: some View {
        Text("Browsing only. Your review schedule stays the same.")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SeerWebButton: View {
    let openWeb: @MainActor () async -> Void
    @State private var requested = false

    var body: some View {
        Button("Open on web") { requested = true }
            .disabled(requested)
            .task(id: requested) {
                if requested { await openWeb() }
            }
    }
}
