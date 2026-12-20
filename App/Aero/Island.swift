import AeroKit
import Observation
import SwiftUI

struct InnerBack {
    static let reach: CGFloat = 96
    let title: String
    let action: @MainActor () -> Void
    let drag: (@MainActor (CGFloat?) -> Void)?

    init(title: String, drag: (@MainActor (CGFloat?) -> Void)? = nil, action: @escaping @MainActor () -> Void) {
        self.title = title
        self.drag = drag
        self.action = action
    }

    func commits(distance: CGFloat, velocity: CGFloat, furthest: CGFloat) -> Bool {
        if velocity > 700 && distance > 24 { return true }
        guard distance >= Self.reach else { return false }
        return drag == nil || (velocity > -80 && furthest - distance < 32)
    }
}

@Observable
@MainActor
final class AppChrome {
    var inner: InnerBack?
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

struct AppToolbar: ViewModifier {
    let chrome: AppChrome
    let actions: IslandActions
    @State private var pull: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .navigationBarBackButtonHidden(true)
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Button { chrome.goBack(toApps: actions.apps) } label: {
                        Label(chrome.backLabel, systemImage: "chevron.backward")
                    }
                    .tint(.primary)
                    .accessibilityLabel(chrome.backLabel)
                    .accessibilityIdentifier("chrome-back")
                }
                ToolbarItem(placement: .primaryAction) {
                    AppSwitcher(actions: actions)
                }
                ToolbarItemGroup(placement: .secondaryAction) {
                    ForEach(actions.menu.items, id: \.self) { item in
                        switch item {
                        case .apps:
                            Button("Apps", systemImage: "square.grid.2x2", action: actions.apps)
                                .accessibilityIdentifier("chrome-apps")
                        case .openWeb:
                            if let action = actions.openWeb {
                                Button("Open on web", systemImage: "safari", action: action)
                                    .accessibilityIdentifier("chrome-web")
                            }
                        case .reload:
                            if let action = actions.reload {
                                Button("Reload", systemImage: "arrow.clockwise", action: action)
                                    .accessibilityIdentifier("chrome-reload")
                            }
                        }
                    }
                }
            }
            .background { EdgeSwipeBack(chrome: chrome) { pull = $0 }.accessibilityHidden(true) }
            .overlay(alignment: .leading) {
                if let pull, chrome.inner?.drag == nil || reduceMotion { EdgePull(distance: pull) }
            }
            .environment(chrome)
            .accessibilityAction(.escape) { chrome.goBack(toApps: actions.apps) }
            .sensoryFeedback(.impact(weight: .light), trigger: (pull ?? 0) >= InnerBack.reach) { _, reached in reached }
    }
}

private struct AppSwitcher: View {
    let actions: IslandActions

    var body: some View {
        Menu {
            ForEach(actions.menu.others, id: \.desk) { charge in
                Button(charge.title) { actions.switchTo(charge) }
            }
        } label: {
            Label(actions.title, systemImage: "square.on.square")
        }
        .tint(.primary)
        .disabled(actions.menu.others.isEmpty)
        .accessibilityLabel(actions.title)
        .accessibilityHint("Switches to another app")
        .accessibilityIdentifier("chrome-island")
    }
}

private struct EdgePull: View {
    let distance: CGFloat

    var body: some View {
        let progress = min(distance / InnerBack.reach, 1)
        Image(systemName: "chevron.backward")
            .font(.body.weight(.semibold))
            .frame(width: 44, height: 44)
            .chromeBacking(Circle())
            .scaleEffect(0.6 + 0.4 * progress)
            .opacity(progress)
            .offset(x: -44 + 60 * progress)
            .foregroundStyle(progress >= 1 ? Color.tide : Color.primary)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

private struct EdgeSwipeBack: UIViewControllerRepresentable {
    let chrome: AppChrome
    let pull: (CGFloat?) -> Void

    func makeUIViewController(context: Context) -> Probe { Probe() }

    func updateUIViewController(_ controller: Probe, context: Context) {
        controller.chrome = chrome
        controller.pull = pull
    }

    final class Probe: UIViewController, UIGestureRecognizerDelegate {
        weak var chrome: AppChrome?
        var pull: (CGFloat?) -> Void = { _ in }
        private var target: InnerBack?
        private var furthest: CGFloat = 0
        private weak var original: UIGestureRecognizerDelegate?
        private lazy var edge = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(edgePanned))

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard let navigation = navigationController, let pop = navigation.interactivePopGestureRecognizer else { return }
            if pop.delegate !== self {
                original = pop.delegate
                pop.delegate = self
            }
            guard edge.view == nil else { return }
            edge.edges = navigation.view.effectiveUserInterfaceLayoutDirection == .rightToLeft ? .right : .left
            edge.delegate = self
            navigation.view.addGestureRecognizer(edge)
        }

        override func viewDidDisappear(_ animated: Bool) {
            super.viewDidDisappear(animated)
            if target != nil { cancelPull() }
            edge.view?.removeGestureRecognizer(edge)
            guard let pop = navigationController?.interactivePopGestureRecognizer, pop.delegate === self else { return }
            pop.delegate = original
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer === edge { return chrome?.inner != nil }
            return chrome?.inner == nil && (navigationController?.viewControllers.count ?? 0) > 1
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            gestureRecognizer === edge && otherGestureRecognizer.view is UIScrollView
        }

        private func cancelPull() {
            target?.drag?(nil)
            target = nil
            pull(nil)
        }

        @objc private func edgePanned(_ recognizer: UIScreenEdgePanGestureRecognizer) {
            guard let host = recognizer.view else { return }
            let sign: CGFloat = recognizer.edges == .right ? -1 : 1
            let distance = max(recognizer.translation(in: host).x * sign, 0)
            switch recognizer.state {
            case .began:
                target = chrome?.inner
                furthest = 0
                fallthrough
            case .changed:
                furthest = max(furthest, distance)
                pull(distance)
                target?.drag?(distance)
            case .ended:
                let velocity = recognizer.velocity(in: host).x * sign
                guard let back = target, back.commits(distance: distance, velocity: velocity, furthest: furthest) else {
                    cancelPull()
                    return
                }
                pull(nil)
                target = nil
                if back.drag != nil { back.action() } else { chrome?.inner?.action() }
            default:
                cancelPull()
            }
        }
    }
}
