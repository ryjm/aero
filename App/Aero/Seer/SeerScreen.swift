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
    @Environment(AppChrome.self) private var chrome: AppChrome?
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
            if chrome == nil, source != nil {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Seer", systemImage: "chevron.backward") {
                        withAnimation(motion) { source = nil }
                    }
                    .labelStyle(.titleAndIcon)
                    .accessibilityLabel("Seer")
                    .accessibilityIdentifier("seer-toolbar-back")
                }
            }
            if chrome == nil {
                ToolbarItem(placement: .topBarTrailing) {
                    SeerWebButton(openWeb: context.openWeb)
                        .accessibilityIdentifier("seer-toolbar-web")
                }
            }
        }
        .onChange(of: source, initial: true) {
            chrome?.inner = source == nil ? nil : InnerBack(title: "Seer") {
                withAnimation(motion) { source = nil }
            }
        }
        .onDisappear { chrome?.inner = nil }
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
                        let numeral = Text(state.due, format: .number)
                            .font(.system(size: numeralSize, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        Text("\(numeral) \(Text("due").font(.title2.weight(.semibold)))")
                            .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                            .minimumScaleFactor(0.5)
                            .contentTransition(.numericText(value: Double(state.due)))
                            .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: state.due)
                            .accessibilityIdentifier("seer-due")
                        Text("across \(state.groups.count) stacks")
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                    }
                    if state.groups.isEmpty {
                        ContentUnavailableView {
                            Label("All caught up", systemImage: "checkmark.circle")
                        } description: {
                            Text("There are no cards in your review queue. Open Seer on the web to manage your stacks.")
                                .foregroundStyle(.primary)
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

    private var browseAll: some View {
        Button {
            withAnimation(motion) { source = .all }
        } label: {
            Label("Browse all", systemImage: "rectangle.stack")
                .font(.headline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
        .tint(Color.primary)
        .foregroundStyle(Color(uiColor: .systemBackground))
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

    func backing(_ scheme: ColorScheme) -> Color {
        Color(hue: hue, saturation: scheme == .dark ? 0.48 : 0.25, brightness: scheme == .dark ? 0.22 : 0.76)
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
                    .offset(y: CGFloat(layer + 1) * 6)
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
            SeerPileEdges(count: group.cards.count, paper: palette.backing(scheme), ink: palette.ink(scheme))
        }
        .padding(.bottom, 18)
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
    @Environment(\.dynamicTypeSize) private var typeSize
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
        GeometryReader { geometry in
            VStack(spacing: 12) {
                if cards.indices.contains(deck.index) {
                    let dueText = "\(due) due"
                    Text(dueText)
                        .font(typeSize.isAccessibilitySize ? .body.weight(.semibold) : .subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(Color.primary)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(dueText)
                        .accessibilityIdentifier("seer-due")
                    cardTable
                        .frame(minHeight: typeSize.isAccessibilitySize ? geometry.size.height * 0.6 + 18 : 0,
                               maxHeight: .infinity)
                    bottomBar
                    if !typeSize.isAccessibilitySize {
                        SeerBrowsingFooter()
                    }
                } else {
                    ContentUnavailableView {
                        Label("All caught up", systemImage: "checkmark.circle")
                    } description: {
                        Text("Return to Seer to choose another stack.")
                            .foregroundStyle(.primary)
                    }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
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
            SeerPileEdges(count: cards.count - deck.index - 1, paper: palette.backing(scheme), ink: palette.ink(scheme))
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
        .padding(.bottom, 18)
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
        .accessibilityLabel(entry.face(isBack: deck.isBack).accessibilityLabel)
        .accessibilityValue(
            "\(deck.isBack ? "Answer" : "Question"), card \(deck.index + 1) of \(cards.count)"
        )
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
        let palette = SeerPalette(name: cards[deck.index].hueKey)
        return HStack(spacing: 12) {
            navigationButton(-1, title: "Previous", symbol: "chevron.backward")
            Button { flip() } label: {
                flipLabel
            }
            .layoutPriority(1)
            .accessibilityInputLabels(deck.isBack
                ? ["Show question", "Question", "Flip"]
                : ["Show answer", "Answer", "Flip"])
            .buttonStyle(.borderedProminent)
            .tint(palette.ink(scheme))
            .foregroundStyle(Color(uiColor: .systemBackground))
            navigationButton(1, title: "Next", symbol: "chevron.forward")
        }
        .tint(Color.primary)
    }

    @ViewBuilder private func navigationButton(_ offset: Int, title: String, symbol: String) -> some View {
        if typeSize.isAccessibilitySize {
            Button { move(offset) } label: {
                controlLabel(title, symbol: symbol)
            }
            .buttonStyle(.bordered)
            .accessibilityInputLabels([title, title == "Next" ? "Next card" : "Previous card"])
            .disabled(!cards.indices.contains(deck.index + offset))
        } else {
            Button { move(offset) } label: {
                Image(systemName: symbol)
                    .font(.body.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .accessibilityLabel(title)
            .accessibilityInputLabels([title, title == "Next" ? "Next card" : "Previous card"])
            .disabled(!cards.indices.contains(deck.index + offset))
        }
    }

    private var flipLabel: some View {
        let title = deck.isBack ? "Show question" : "Show answer"
        return Text(typeSize.isAccessibilitySize ? (deck.isBack ? "Question" : "Answer") : title)
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44)
            .accessibilityLabel(title)
    }

    private func controlLabel(_ title: String, symbol: String) -> some View {
        Group {
            if typeSize.isAccessibilitySize {
                Image(systemName: symbol)
                    .font(.title3)
                    .frame(minWidth: 44, minHeight: 44)
            } else {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44)
            }
        }
        .accessibilityLabel(title)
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
            .compositingGroup()
            .rotation3DEffect(.degrees(angle - (isBack ? 180 : 0)), axis: (x: 0, y: 1, z: 0), perspective: 0.35)
    }
}

private struct SeerCardFace: View {
    let entry: SeerDeckCard
    let isBack: Bool
    let showsStack: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var hasMore = false

    var body: some View {
        let palette = SeerPalette(name: entry.hueKey)
        Group {
            if typeSize.isAccessibilitySize {
                scrolling {
                    VStack(alignment: .leading, spacing: 18) {
                        header
                        noteBody
                        srsChip
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 18) {
                    header
                    ViewThatFits(in: .vertical) {
                        noteBody
                        scrolling { noteBody }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
        .id(isBack)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(20)
        .foregroundStyle(palette.ink(scheme))
        .tint(palette.ink(scheme))
        .background(palette.paper(scheme), in: RoundedRectangle(cornerRadius: 20))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 18) {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
            layout {
                Text(isBack ? "Answer" : "Question")
                    .font(.subheadline.weight(.semibold))
                if !typeSize.isAccessibilitySize {
                    Spacer(minLength: 0)
                    srsChip
                }
            }
            if showsStack {
                Text(entry.stackTitle)
                    .font(.caption.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .overlay {
                        RoundedRectangle(cornerRadius: 10).strokeBorder(lineWidth: 1)
                    }
            }
            Text(entry.review.item.content.title)
                .font(.title2.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var srsChip: some View {
        Text(entry.srsLabel)
            .font(.caption.weight(.medium))
            .fixedSize(horizontal: false, vertical: true)
            .lineLimit(nil)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .overlay {
                RoundedRectangle(cornerRadius: 10).strokeBorder(lineWidth: 1)
            }
    }

    private var noteBody: some View {
        Text(entry.face(isBack: isBack).markdown)
            .font(.title3)
            .lineSpacing(6)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func scrolling<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            content()
                .padding(.bottom, 64)
        }
        .defaultScrollAnchor(.top)
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.visible)
        .scrollIndicatorsFlash(onAppear: true)
        .modifier(SeerScrollRemaining(hasMore: $hasMore))
        .mask {
            VStack(spacing: 0) {
                Rectangle()
                LinearGradient(colors: [.black, hasMore ? .clear : .black], startPoint: .top, endPoint: .bottom)
                    .frame(height: 56)
            }
        }
        .overlay(alignment: .bottom) {
            if hasMore {
                Image(systemName: "chevron.compact.down")
                    .font(.title2.weight(.semibold))
                    .padding(.bottom, 2)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: hasMore)
    }
}

private struct SeerScrollRemaining: ViewModifier {
    @Binding var hasMore: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.containerSize.height < geometry.contentSize.height - 1
            } action: { _, more in
                hasMore = more
            }
        } else {
            content.onAppear { hasMore = true }
        }
    }
}

private struct SeerBrowsingFooter: View {
    var body: some View {
        Text("Browsing only. Your review schedule stays the same.")
            .font(.footnote)
            .foregroundStyle(.primary)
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
