import AeroKit
import Observation
import SwiftUI

struct InnerBack {
    let title: String
    let action: @MainActor () -> Void
}

@Observable
@MainActor
final class AppChrome {
    var inner: InnerBack?
    var pageBackground: Color?
    @ObservationIgnored weak var web: ShipPage?

    var backLabel: String {
        guard let inner else { return "Apps" }
        return inner.title.isEmpty ? "Back" : "Back to \(inner.title)"
    }

    func goBack(toApps: () -> Void) {
        if let inner { inner.action() } else { toApps() }
    }

    func switched() {
        inner = nil
    }
}

enum IslandItem: Equatable, Hashable {
    case apps, openWeb, reload
}

enum OpenedKind {
    case native, web
}

struct IslandMenu {
    let others: [Charge]
    let items: [IslandItem]

    init(current: Term?, kind: OpenedKind, charges: [Charge]) {
        others = charges.filter { $0.desk != current }
        switch kind {
        case .native: items = [.apps, .openWeb]
        case .web: items = [.apps, .reload]
        }
    }
}

struct IslandActions {
    let charge: Charge?
    let ship: URL
    let charges: [Charge]
    let kind: OpenedKind
    let apps: () -> Void
    let openWeb: (() -> Void)?
    let reload: (() -> Void)?
    let switchTo: (Charge) -> Void

    var title: String { charge?.title ?? "App" }
    var menu: IslandMenu { IslandMenu(current: charge?.desk, kind: kind, charges: charges) }
}

enum ChromeMotion {
    static let morph = Animation.interpolatingSpring(mass: 0.8, stiffness: 380, damping: 34)
}

private extension View {
    func chromeBacking<S: Shape>(_ shape: S) -> some View {
        background {
            shape.fill(Color.shore)
                .overlay(shape.stroke(Color.primary.opacity(0.12), lineWidth: 1))
                .shadow(color: .black.opacity(0.25), radius: 14, y: 5)
        }
    }
}

private struct ChromeIdentity: View {
    let actions: IslandActions
    let size: CGFloat

    var body: some View {
        if let charge = actions.charge {
            DocketTile(charge: charge, ship: actions.ship, size: size)
        } else {
            Circle().fill(Color.tide).frame(width: size, height: size).accessibilityHidden(true)
        }
    }
}

struct IslandBar: View {
    let chrome: AppChrome
    let actions: IslandActions
    let toggle: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let large = typeSize.isAccessibilitySize
        HStack(spacing: 8) {
            Button { chrome.goBack(toApps: actions.apps) } label: {
                Image(systemName: "chevron.backward")
                    .font(.body.weight(.semibold))
                    .padding(12)
                    .frame(minWidth: 44, minHeight: 44)
                    .chromeBacking(Circle())
            }
            .accessibilityLabel(chrome.backLabel)
            .accessibilityIdentifier("chrome-back")
            Spacer(minLength: 0)
            Button(action: toggle) {
                HStack(spacing: 8) {
                    if !large { ChromeIdentity(actions: actions, size: 28) }
                    Text(actions.title)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(large ? nil : 1)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, large ? 8 : 0)
                .frame(minHeight: 44)
                .chromeBacking(Capsule())
            }
            .accessibilityLabel(actions.title)
            .accessibilityHint("Shows other apps and actions")
            .accessibilityIdentifier("chrome-island")
            Spacer(minLength: 0)
        }
        .foregroundStyle(.primary)
        .buttonStyle(TactilePress())
        .padding(.leading, 12)
        .padding(.trailing, large ? 12 : 64)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }
}

struct IslandPanel: View {
    let actions: IslandActions
    let close: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ChromeIdentity(actions: actions, size: 36)
                Text(actions.title)
                    .font(.system(.title3, design: .serif))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .background(Color(.tertiarySystemFill), in: Circle())
                }
                .accessibilityLabel("Close menu")
                .accessibilityIdentifier("chrome-island-dismiss")
            }
            if !actions.menu.others.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 14) {
                        ForEach(Array(actions.menu.others.enumerated()), id: \.element.desk) { index, charge in
                            Button {
                                close()
                                actions.switchTo(charge)
                            } label: {
                                VStack(spacing: 6) {
                                    DocketTile(charge: charge, ship: actions.ship, size: 50)
                                    Text(charge.title)
                                        .font(.caption.weight(.medium))
                                        .fixedSize()
                                }
                                .frame(minWidth: 64, minHeight: 44)
                            }
                            .accessibilityLabel("Switch to \(charge.title)")
                            .modifier(IslandItemIn(index: index))
                        }
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.hidden)
            }
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 10))
                : AnyLayout(HStackLayout(spacing: 10))
            layout {
                ForEach(actions.menu.items, id: \.self) { item in
                    switch item {
                    case .apps:
                        actionButton("Apps", symbol: "chevron.backward", id: "chrome-apps", action: actions.apps)
                    case .openWeb:
                        if let action = actions.openWeb {
                            actionButton("Open on web", symbol: "safari", id: "chrome-web", action: action)
                        }
                    case .reload:
                        if let action = actions.reload {
                            actionButton("Reload", symbol: "arrow.clockwise", id: "chrome-reload", action: action)
                        }
                    }
                }
            }
        }
        .foregroundStyle(.primary)
        .buttonStyle(TactilePress())
        .padding(16)
        .chromeBacking(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, close)
    }

    private func actionButton(_ title: String, symbol: String, id: String, action: @escaping () -> Void) -> some View {
        Button {
            close()
            action()
        } label: {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
                .padding(.horizontal, 8)
                .background(Color(.tertiarySystemFill), in: Capsule())
        }
        .accessibilityLabel(title)
        .accessibilityIdentifier(id)
    }
}

private struct IslandItemIn: ViewModifier {
    let index: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 8)
            .blur(radius: shown || reduceMotion ? 0 : 4)
            .onAppear {
                withAnimation(reduceMotion ? OceanSpring.fade : ChromeMotion.morph.delay(0.06 + 0.02 * Double(index))) { shown = true }
            }
    }
}

struct IslandChrome: ViewModifier {
    let chrome: AppChrome
    let actions: IslandActions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = false
    @State private var barHeight: CGFloat = 56

    func body(content: Content) -> some View {
        content
            .accessibilityHidden(expanded)
            .toolbar(.hidden, for: .navigationBar)
            .background { EdgeSwipeBack().accessibilityHidden(true) }
            .safeAreaInset(edge: .top, spacing: 0) {
                Group {
                    if expanded {
                        Spacer(minLength: 0).frame(height: barHeight)
                    } else {
                        IslandBar(chrome: chrome, actions: actions) { setExpanded(true) }
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { barHeight = $0 }
                    }
                }
                .frame(maxWidth: .infinity)
                .background(alignment: .top) {
                    if actions.kind == .web, let page = chrome.pageBackground {
                        StatusBacking(color: page)
                    }
                }
            }
            .overlay(alignment: .top) {
                if expanded {
                    ZStack(alignment: .top) {
                        Color.black.opacity(0.25)
                            .ignoresSafeArea()
                            .contentShape(Rectangle())
                            .onTapGesture { setExpanded(false) }
                            .accessibilityHidden(true)
                        ViewThatFits(in: .vertical) {
                            menuPanel
                            ScrollView {
                                menuPanel
                            }
                            .scrollBounceBehavior(.basedOnSize)
                        }
                    }
                    .transition(.opacity)
                }
            }
            .environment(chrome)
            .accessibilityAction(.escape) {
                if expanded { setExpanded(false) } else { chrome.goBack(toApps: actions.apps) }
            }
            .sensoryFeedback(.selection, trigger: expanded)
    }

    private var menuPanel: some View {
        IslandPanel(actions: actions) { setExpanded(false) }
            .padding(.horizontal, 12)
            .padding(.top, 4)
            .padding(.bottom, 20)
    }

    private func setExpanded(_ value: Bool) {
        withAnimation(reduceMotion ? OceanSpring.fade : ChromeMotion.morph) { expanded = value }
    }
}

private struct EdgeSwipeBack: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Probe { Probe() }

    func updateUIViewController(_ controller: Probe, context: Context) {}

    final class Probe: UIViewController, UIGestureRecognizerDelegate {
        private weak var original: UIGestureRecognizerDelegate?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard let pop = navigationController?.interactivePopGestureRecognizer, pop.delegate !== self else { return }
            original = pop.delegate
            pop.delegate = self
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            guard let pop = navigationController?.interactivePopGestureRecognizer, pop.delegate === self else { return }
            pop.delegate = original
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            (navigationController?.viewControllers.count ?? 0) > 1
        }
    }
}

private struct StatusBacking: View {
    let color: Color

    var body: some View {
        GeometryReader { bar in
            GeometryReader { full in
                VStack(spacing: 0) {
                    color.frame(height: max(0, full.size.height - bar.size.height))
                    LinearGradient(colors: [color, color.opacity(0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 8)
                    Spacer(minLength: 0)
                }
            }
            .ignoresSafeArea(edges: .top)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
