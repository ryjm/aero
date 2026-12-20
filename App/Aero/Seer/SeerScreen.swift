import AeroKit
import SwiftUI

final class SeerModule: NativeScreen {
    let id: ModuleID
    let version: ModuleVersion
    @MainActor private var histories: [Ship: SeerWriteHistory] = [:]

    init() throws {
        id = try ModuleID("seer")
        version = try ModuleVersion("2.0.0")
    }

    @MainActor private func history(for ship: Ship) -> SeerWriteHistory {
        if let history = histories[ship] { return history }
        let history = SeerWriteHistory()
        histories[ship] = history
        return history
    }

    @MainActor func makeStore(client: SeerClient, review: SeerReviewSession = SeerReviewSession(),
                              webPage: NativeWebPage? = nil, openWeb: @escaping @MainActor () async -> Void) -> SeerStore {
        SeerStore(client: client, review: review, history: history(for: client.our), webPage: webPage, openWeb: openWeb)
    }

    @MainActor func makeView(_ context: NativeContext) -> AnyView {
        let store = makeStore(client: SeerClient(access: context.access, our: context.ship), webPage: context.webPage, openWeb: context.openWeb)
        return AnyView(SeerScreen(context: context, store: store).id(context.id))
    }
}

/// A level inside Seer, pushed on its own stack so the app's back control walks it before leaving the app.
enum SeerRoute: Hashable {
    case review
    case stack(StackKey)
    case settings
    case activity
    case inbox
    case capture(String)
    case change(String)
}

/// The Settings page a receipt-limit page asked for. It belongs to that page in that visit: a later
/// action on the page, the page changing, the route changing or Seer disappearing withdraws it, and a
/// withdrawn request never replaces the screen the learner stayed on. The library's receipt-limit notice
/// is not a review page; its request is withdrawn the same ways and by any later request.
@MainActor
final class SeerSettingsRequest {
    /// The page the review shows now, and the visit of the review screen showing it (nil when none is).
    typealias Shown = (page: SeerReviewSession.Page, visit: UUID?)

    private static let section = try! ShipPath("/settings")
    private let context: NativeContext
    private let shown: @MainActor () -> Shown
    private var owner: (page: SeerReviewSession.Page, visit: UUID, token: UUID, task: Task<Void, Never>)?
    private var library: (token: UUID, task: Task<Void, Never>)?
    /// Visits shown when the route changed. Their screen is on its way out but can still deliver a press with its
    /// page and visit before it disappears; such a press has no authority. A new review screen has a new visit.
    private var retired: Set<UUID> = []

    init(context: NativeContext, shown: @escaping @MainActor () -> Shown) {
        self.context = context
        self.shown = shown
    }

    /// Asks for Settings on behalf of `presented` in `visit`, replacing any earlier request. A press from a page or
    /// visit no longer on screen has no authority: it opens nothing and leaves the shown page's request alone. The
    /// turn that would publish Settings checks again that the page and visit are shown and that this request is
    /// still the one asked for.
    @discardableResult func open(from presented: SeerReviewSession.Page, visit: UUID) -> Task<Void, Never>? {
        guard !retired.contains(visit), Self.shows(shown(), presented, visit) else { return nil }
        withdraw()
        let context = context
        let shown = shown
        let token = UUID()
        let task = Task { @MainActor [weak self] in
            await context.openWebPage(Self.section, while: {
                Self.shows(shown(), presented, visit) && self.map { !$0.retired.contains(visit) && $0.owner?.token == token } == true
            })
        }
        owner = (presented, visit, token, task)
        return task
    }

    /// Asks for Settings on behalf of the library's receipt-limit notice, replacing any earlier request. The turn
    /// that would publish Settings checks that this request is still the one asked for.
    @discardableResult func openForLibrary() -> Task<Void, Never> {
        withdraw()
        let context = context
        let token = UUID()
        let task = Task { @MainActor [weak self] in
            await context.openWebPage(Self.section, while: { self?.library?.token == token })
        }
        library = (token, task)
        return task
    }

    private static func shows(_ live: Shown, _ presented: SeerReviewSession.Page, _ visit: UUID) -> Bool {
        live.page == presented && live.visit == visit
    }

    /// A later action on the page that asked for Settings, such as Review current queue, supersedes it.
    /// A stale press from another page or visit leaves the current request alone.
    func withdraw(from presented: SeerReviewSession.Page, visit: UUID) {
        guard let owner, owner.page == presented, owner.visit == visit else { return }
        withdraw()
    }

    /// The route changed: withdraws the request and retires the visit shown now, in the same turn as the change.
    func leaveRoute() {
        if let visit = shown().visit { retired.insert(visit) }
        withdraw()
    }

    /// Seer is going away.
    func withdraw() {
        owner?.task.cancel()
        owner = nil
        library?.task.cancel()
        library = nil
    }
}

private struct SeerSettingsKey: EnvironmentKey {
    static let defaultValue: (@MainActor () -> Void)? = nil
}

extension EnvironmentValues {
    var seerOpenSettings: (@MainActor () -> Void)? {
        get { self[SeerSettingsKey.self] }
        set { self[SeerSettingsKey.self] = newValue }
    }
}

struct SeerScreen: View {
    let context: NativeContext
    @State private var store: SeerStore
    @State private var path: [SeerRoute] = []
    @State private var settings: SeerSettingsRequest
    @State private var webPageRequest: Task<Void, Never>?
    @State private var presentation = UUID()
    @State private var drag: CGFloat?
    @State private var width: CGFloat = 0
    @Environment(\.layoutDirection) private var direction
    @Environment(AppChrome.self) private var chrome: AppChrome?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The window's bottom edge, past which a page moves a child scrolled wholly below it.
    @State private var windowBottom: CGFloat?
    @State private var papers = SeerPapers()

    init(context: NativeContext, store: SeerStore) {
        self.context = context
        _store = State(initialValue: store)
        _settings = State(initialValue: SeerSettingsRequest(context: context, shown: { [review = store.review] in (review.page, review.visit) }))
    }

    private var motion: Animation {
        reduceMotion ? .easeInOut(duration: 0.18) : .spring(response: 0.38, dampingFraction: 0.86)
    }

    private var title: String { name(path.last) }
    private var backTitle: String { name(path.dropLast().last) }

    private func name(_ route: SeerRoute?) -> String {
        switch route {
        case nil: "Seer"
        case .review: "Review"
        case let .stack(key): store.library.value?.stack(key)?.title ?? key.name.rawValue
        case .settings: "Settings"
        case .activity: "Find an action"
        case .inbox: "Inbox"
        case .capture: "Card draft"
        case .change: "Change request"
        }
    }

    var body: some View {
        let instance = presentation
        let back: @MainActor @Sendable () -> Void = {
            if presentation == instance, context.webPage.isCurrent() { pop() }
        }
        navigationPage(for: instance)
            .environment(\.seerPapers, papers)
            .onChange(of: store.library, initial: true) {
                guard let library = store.library.value else { return }
                papers = SeerPapers(keys: (library.ownStacks + library.followedStacks).map(\.key))
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(chrome != nil || !path.isEmpty)
            .toolbar {
                if chrome == nil, !path.isEmpty {
                    ToolbarItem(placement: .navigation) {
                        Button(backTitle, systemImage: "chevron.backward", action: back)
                            .labelStyle(.titleAndIcon)
                            .accessibilityLabel("Back to \(backTitle)")
                            .accessibilityIdentifier("seer-toolbar-back")
                    }
                }
                if chrome == nil {
                    ToolbarItem(placement: .primaryAction) {
                        OpenOnWebButton(openWeb: context.openWeb)
                            .accessibilityIdentifier("seer-toolbar-web")
                    }
                }
            }
            .onChange(of: presentation, initial: true) {
                guard context.webPage.isCurrent() else { return }
                chrome?.inner = path.isEmpty ? nil : InnerBack(title: backTitle, drag: { distance in
                    guard presentation == instance, context.webPage.isCurrent() else { return }
                    if let distance {
                        drag = distance
                    } else {
                        withAnimation(motion) { drag = nil }
                    }
                }, action: back)
            }
            .onDisappear {
                settings.withdraw()
                webPageRequest?.cancel()
                // Another sheet can cover the whole native surface without ending its module.
                guard !context.webPage.isCurrent() else { return }
                presentation = UUID()
                chrome?.inner = nil
                store.endScope()
            }
            .task(id: store.retryID) { await store.run() }
    }

    @ViewBuilder private func navigationPage(for instance: UUID) -> some View {
        #if compiler(>=6.4)
        if #available(iOS 27, *) {
            page(for: instance).toolbarMinimizationBehavior(.never, for: .navigationBar)
        } else {
            page(for: instance)
        }
        #else
        page(for: instance)
        #endif
    }

    private func page(for instance: UUID) -> some View {
        let levels: [SeerRoute?] = [nil] + path.map { $0 }
        let distance = reduceMotion ? 0 : min(drag ?? 0, width)
        let sign: CGFloat = direction == .rightToLeft ? -1 : 1
        let removal: AnyTransition = distance > 0 ? .offset(x: sign * (width - distance)) : .opacity
        return ZStack {
            ForEach(levels.indices, id: \.self) { index in
                let active = index == levels.count - 1
                level(levels[index], active: active, instance: instance)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(uiColor: .systemGroupedBackground))
                    .allowsHitTesting(active && drag == nil)
                    .accessibilityHidden(!active)
                    .opacity(index >= levels.count - 2 ? 1 : 0)
                    .offset(x: active ? sign * distance : 0)
                    .zIndex(Double(index))
                    .transition(.asymmetric(insertion: .opacity, removal: removal))
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        // A library request's notice takes its own room above the page; with none, the page has all of it.
        .safeAreaInset(edge: .top, spacing: 0) {
            SeerMutationStatus(store: store, openReview: path.last == .review ? nil : {
                guard presentation == instance else { return }
                push(.review)
            })
        }
        .environment(\.seerWindowBottom, windowBottom)
        .tint(.primary)
        .background(Color(uiColor: .systemGroupedBackground))
        .background {
            // The first value on appear, then each change, such as a rotation.
            GeometryReader { proxy in
                let bottom = proxy.frame(in: .global).maxY
                Color.clear
                    .onAppear { windowBottom = bottom }
                    .onChange(of: bottom) { _, bottom in windowBottom = bottom }
            }
            .ignoresSafeArea()
        }
        .environment(\.seerOpenSettings, { _ = settings.openForLibrary() })
        .environment(\.seerOpenWeb) { requestWeb($0, from: instance) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("seer-screen")
    }

    @ViewBuilder private func level(_ route: SeerRoute?, active: Bool, instance: UUID) -> some View {
        let isPresented: SeerPresentationCheck = { active && presentation == instance && context.webPage.isCurrent() }
        let close = { if isPresented() { pop() } }
        let open: (SeerRoute) -> Void = { route in
            if isPresented() { push(route) }
        }
        switch route {
        case nil:
            SeerHome(store: store, isPresented: isPresented, open: open)
        case .review:
            if active {
                SeerReviewScreen(store: store, isPresented: isPresented, openLibrary: {
                    if isPresented() { navigate { $0.removeAll() } }
                }, settings: settings, openAssistantSettings: { open(.settings) })
            } else {
                SeerStateScroll { ProgressView("Loading review") }
            }
        case let .stack(key):
            SeerStackScreen(store: store, key: key, isPresented: isPresented, open: open, close: close)
        case .settings:
            SeerSettingsScreen(store: store, isPresented: isPresented, open: open) {
                if isPresented() { requestWeb(.settings, from: instance) }
            }
        case .activity:
            SeerActivityLookup(store: store, isPresented: isPresented) {
                if isPresented() { requestWeb(.activity, from: instance) }
            }
        case .inbox:
            SeerInboxScreen(store: store, isPresented: isPresented, open: open)
        case let .capture(id):
            SeerCaptureScreen(store: store, id: id, isPresented: isPresented, openSettings: { open(.settings) }, close: close)
        case let .change(id):
            SeerChangeScreen(store: store, id: id, isPresented: isPresented, close: close)
        }
    }

    /// Every route change goes through here, so a Settings page asked for on the old route is withdrawn
    /// in the same turn as the change, before any late result can publish it, and a library result that
    /// arrives for the old presentation can no longer open or close a route.
    private func navigate(_ change: (inout [SeerRoute]) -> Void) {
        settings.leaveRoute()
        store.review.leaveRoute()
        webPageRequest?.cancel()
        webPageRequest = nil
        presentation = UUID()
        withAnimation(drag == nil ? .easeOut(duration: 0.16) : motion) {
            drag = nil
            change(&path)
        }
    }

    private func requestWeb(_ destination: SeerWebDestination, from instance: UUID) {
        guard presentation == instance, let path = destination.path else { return }
        webPageRequest?.cancel()
        webPageRequest = Task {
            await context.openWebPage(path, while: { presentation == instance && context.webPage.isCurrent() })
        }
    }

    private func push(_ route: SeerRoute) {
        if route == .review { store.enterReview() }
        navigate { $0.append(route) }
    }

    private func pop() {
        guard !path.isEmpty else { return }
        navigate { _ = $0.removeLast() }
    }
}
