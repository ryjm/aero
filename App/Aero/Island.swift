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

enum ChromePlacement: String, Equatable {
    case top, leading, trailing

    static let wideWidth: CGFloat = 600
    static let sideStatusMargin: CGFloat = 12
    static let edgeTolerance: CGFloat = 1

    init(width: CGFloat, insets: EdgeInsets = EdgeInsets(), statusBar: CGRect = .zero, sceneWidth: CGFloat = 0, forced: ChromePlacement? = nil) {
        if let forced {
            self = forced
        } else if width >= Self.wideWidth {
            self = .leading
        } else if let side = Self.sideStatus(statusBar, sceneWidth: sceneWidth) {
            self = side
        } else if insets.trailing > insets.top + Self.sideStatusMargin {
            self = .trailing
        } else if insets.leading > insets.top + Self.sideStatusMargin {
            self = .leading
        } else {
            self = .top
        }
    }

    init?(argument: String?) {
        guard let argument, let placement = ChromePlacement(rawValue: argument) else { return nil }
        self = placement
    }

    static var forced: ChromePlacement? {
        #if DEBUG
        ChromePlacement(argument: UserDefaults.standard.string(forKey: "AeroNavPlacement"))
        #else
        nil
        #endif
    }

    private static func sideStatus(_ frame: CGRect, sceneWidth: CGFloat) -> ChromePlacement? {
        guard sceneWidth > 0, frame.width > 0, frame.height > frame.width else { return nil }
        if frame.maxX >= sceneWidth - edgeTolerance { return .trailing }
        if frame.minX <= edgeTolerance { return .leading }
        return nil
    }
}

struct ChromeLayout: Equatable {
    var width: CGFloat = 0
    var insets = EdgeInsets()
    var frame = CGRect.zero
    var status = StatusBarGeometry()

    var placement: ChromePlacement {
        ChromePlacement(width: width, insets: insets, statusBar: status.frame, sceneWidth: status.sceneWidth, forced: ChromePlacement.forced)
    }
}

struct StatusBarGeometry: Equatable {
    static let navigationGap: CGFloat = 8
    static let unmeasuredSideBottom: CGFloat = 158

    var frame = CGRect.zero
    var sceneWidth: CGFloat = 0

    var isSideColumn: Bool { frame.width > 0 && frame.height > frame.width }

    func navigationTop(containerTop: CGFloat = 0) -> CGFloat {
        let bottom = isSideColumn ? frame.maxY : max(frame.maxY, Self.unmeasuredSideBottom)
        return max(bottom, containerTop) + Self.navigationGap
    }
}

private struct StatusBarProbe: UIViewRepresentable {
    let report: @MainActor @Sendable (StatusBarGeometry) -> Void

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Probe, context: Context) {
        view.report = report
        view.measure()
    }

    final class Probe: UIView {
        var report: @MainActor @Sendable (StatusBarGeometry) -> Void = { _ in }
        private var last: StatusBarGeometry?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            measure()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            measure()
        }

        func measure() {
            guard let scene = window?.windowScene else { return }
            let geometry = StatusBarGeometry(
                frame: scene.statusBarManager?.statusBarFrame ?? .zero,
                sceneWidth: scene.coordinateSpace.bounds.width
            )
            guard geometry != last else { return }
            last = geometry
            let report = report
            Task { @MainActor in report(geometry) }
        }
    }
}

extension View {
    func measuresStatusBar(_ report: @escaping @MainActor @Sendable (StatusBarGeometry) -> Void) -> some View {
        background { StatusBarProbe(report: report).allowsHitTesting(false).accessibilityHidden(true) }
    }
}

struct SideToolbars: ViewModifier {
    var followsSideStatus = true
    @State private var layout = ChromeLayout()

    func body(content: Content) -> some View {
        let measured = content
            .onGeometryChange(for: ChromeLayout.self) {
                ChromeLayout(width: $0.size.width + $0.safeAreaInsets.leading + $0.safeAreaInsets.trailing, insets: $0.safeAreaInsets)
            } action: { layout.width = $0.width; layout.insets = $0.insets }
            .measuresStatusBar { layout.status = $0 }
        let placement = followsSideStatus ? layout.placement : ChromePlacement(width: layout.width)
        if #available(iOS 27.1, *) {
            measured.toolbarVerticalBehavior(placement == .top ? .disabled : .automatic)
        } else {
            measured
        }
    }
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
    var placement: ChromePlacement = .top
    let toggle: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        switch placement {
        case .top: row
        case .leading: column
        case .trailing: stack
        }
    }

    private var stack: some View {
        VStack(spacing: 12) {
            back
            Button(action: toggle) {
                ChromeIdentity(actions: actions, size: 28)
                    .frame(width: 44, height: 44)
                    .chromeBacking(Circle())
            }
            .accessibilityLabel(actions.title)
            .accessibilityHint("Shows other apps and actions")
            .accessibilityIdentifier("chrome-island")
        }
        .foregroundStyle(.primary)
        .buttonStyle(TactilePress())
    }

    private var back: some View {
        Button { chrome.goBack(toApps: actions.apps) } label: {
            Image(systemName: "chevron.backward")
                .font(.body.weight(.semibold))
                .padding(12)
                .frame(minWidth: 44, minHeight: 44)
                .chromeBacking(Circle())
        }
        .accessibilityLabel(chrome.backLabel)
        .accessibilityIdentifier("chrome-back")
    }

    private var column: some View {
        VStack(spacing: 12) {
            back
            Button(action: toggle) {
                VStack(spacing: 4) {
                    ChromeIdentity(actions: actions, size: 28)
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .accessibilityHidden(true)
                }
                .padding(.vertical, 8)
                .frame(width: 52)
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
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private var row: some View {
        let large = typeSize.isAccessibilitySize
        return HStack(spacing: 8) {
            back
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
    @State private var barWidth: CGFloat = 72
    @State private var layout = ChromeLayout()
    @State private var pull: CGFloat?

    private var placement: ChromePlacement { layout.placement }

    func body(content: Content) -> some View {
        content
            .accessibilityHidden(expanded)
            .toolbar(.hidden, for: .navigationBar)
            .background {
                if actions.kind == .web, let page = chrome.pageBackground {
                    SideStatusBacking(color: page)
                }
            }
            .background { EdgeSwipeBack(chrome: chrome) { pull = $0 }.accessibilityHidden(true) }
            .safeAreaInset(edge: .top, spacing: 0) {
                Group {
                    if placement != .top {
                        Color.clear.frame(height: 0)
                    } else if expanded {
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
            .safeAreaInset(edge: .leading, spacing: 0) {
                if placement == .leading { sideColumn }
            }
            .safeAreaInset(edge: .trailing, spacing: 0) {
                if placement == .trailing {
                    Color.clear.frame(width: max(0, trailingColumnWidth - layout.insets.trailing))
                }
            }
            .overlay(alignment: .topTrailing) {
                if placement == .trailing, !expanded {
                    IslandBar(chrome: chrome, actions: actions, placement: .trailing) { setExpanded(true) }
                        .frame(width: trailingColumnWidth)
                        .padding(.top, layout.status.navigationTop(containerTop: layout.frame.minY))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .ignoresSafeArea(edges: [.top, .trailing])
                        .transition(.opacity)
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
            .overlay(alignment: .leading) {
                if let pull { EdgePull(distance: pull) }
            }
            .environment(chrome)
            .accessibilityAction(.escape) {
                if expanded { setExpanded(false) } else { chrome.goBack(toApps: actions.apps) }
            }
            .sensoryFeedback(.selection, trigger: expanded)
            .sensoryFeedback(.impact(weight: .light), trigger: (pull ?? 0) >= EdgeSwipeBack.reach) { _, reached in reached }
            .onGeometryChange(for: ChromeLayout.self) {
                ChromeLayout(width: $0.size.width, insets: $0.safeAreaInsets, frame: $0.frame(in: .global))
            } action: { layout.width = $0.width; layout.insets = $0.insets; layout.frame = $0.frame }
            .measuresStatusBar { layout.status = $0 }
    }

    private var trailingColumnWidth: CGFloat { statusColumnWidth >= 44 ? statusColumnWidth : 60 }

    private var statusColumnWidth: CGFloat {
        layout.status.isSideColumn ? layout.status.frame.width : layout.insets.trailing
    }

    private var sideColumn: some View {
        Group {
            if expanded {
                Spacer(minLength: 0).frame(width: barWidth)
            } else {
                IslandBar(chrome: chrome, actions: actions, placement: placement) { setExpanded(true) }
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barWidth = $0 }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var menuPanel: some View {
        IslandPanel(actions: actions) { setExpanded(false) }
            .padding(.horizontal, 12)
            .padding(.leading, placement == .leading ? barWidth : 0)
            .padding(.trailing, placement == .trailing ? max(0, trailingColumnWidth - layout.insets.trailing) : 0)
            .padding(.top, 4)
            .padding(.bottom, 20)
    }

    private func setExpanded(_ value: Bool) {
        withAnimation(reduceMotion ? OceanSpring.fade : ChromeMotion.morph) { expanded = value }
    }
}

private struct EdgePull: View {
    let distance: CGFloat

    var body: some View {
        let progress = min(distance / EdgeSwipeBack.reach, 1)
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
    static let reach: CGFloat = 96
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

        @objc private func edgePanned(_ recognizer: UIScreenEdgePanGestureRecognizer) {
            guard let host = recognizer.view else { return }
            let sign: CGFloat = recognizer.edges == .right ? -1 : 1
            let distance = max(recognizer.translation(in: host).x * sign, 0)
            switch recognizer.state {
            case .began, .changed:
                pull(distance)
            case .ended:
                let flung = recognizer.velocity(in: host).x * sign > 700 && distance > 24
                pull(nil)
                if distance >= EdgeSwipeBack.reach || flung { chrome?.inner?.action() }
            default:
                pull(nil)
            }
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

private struct SideStatusBacking: View {
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            HStack(spacing: 0) {
                color.frame(width: proxy.safeAreaInsets.leading)
                Spacer(minLength: 0)
                color.frame(width: proxy.safeAreaInsets.trailing)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
