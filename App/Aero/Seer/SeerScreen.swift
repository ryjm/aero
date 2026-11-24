import AeroKit
import SwiftUI

struct SeerModule: NativeScreen {
    let id: ModuleID
    let version: ModuleVersion

    init() throws {
        id = try ModuleID("seer")
        version = try ModuleVersion("2.0.0")
    }

    @MainActor func makeView(_ context: NativeContext) -> AnyView {
        AnyView(SeerScreen(context: context).id(context.id))
    }
}

/// A level inside Seer, pushed on its own stack so the app's back control walks it before leaving the app.
enum SeerRoute: Hashable {
    case review
    case stack(StackKey)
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
    private static let settings = try! Term("settings")
    let context: NativeContext
    @State private var store: SeerStore
    @State private var path: [SeerRoute] = []
    /// A Settings page being prepared for the page that asked for it; any navigation withdraws it.
    @State private var settingsRequest: Task<Void, Never>?
    @State private var presentation = UUID()
    @Environment(AppChrome.self) private var chrome: AppChrome?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    init(context: NativeContext) {
        self.context = context
        _store = State(initialValue: SeerStore(client: SeerClient(access: context.access, our: context.ship), openWeb: context.openWeb))
    }

    private var motion: Animation {
        reduceMotion ? .easeInOut(duration: 0.18) : .spring(response: 0.38, dampingFraction: 0.86)
    }

    private var title: String {
        switch path.last {
        case nil: "Seer"
        case .review: "Review"
        case let .stack(key): store.library.value?.stack(key)?.title ?? key.name.rawValue
        }
    }

    private var backTitle: String {
        switch path.dropLast().last {
        case nil: "Seer"
        case .review: "Review"
        case let .stack(key): store.library.value?.stack(key)?.title ?? key.name.rawValue
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            let instance = presentation
            SeerMutationStatus(store: store, openReview: path.last == .review ? nil : {
                guard presentation == instance else { return }
                push(.review)
            })
            ZStack { level }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
        }
        .tint(.primary)
        .background(Color(uiColor: .systemGroupedBackground))
        .environment(\.seerOpenSettings, openSettings)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("seer-screen")
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(path.last == .review || (!path.isEmpty && typeSize.isAccessibilitySize) ? .inline : .large)
        .navigationBarBackButtonHidden(chrome != nil || !path.isEmpty)
        .toolbar {
            if chrome == nil, !path.isEmpty {
                ToolbarItem(placement: .navigation) {
                    Button(backTitle, systemImage: "chevron.backward") { pop() }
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
        .onChange(of: path, initial: true) {
            chrome?.inner = path.isEmpty ? nil : InnerBack(title: backTitle) { pop() }
            settingsRequest?.cancel()
            settingsRequest = nil
        }
        .onDisappear {
            settingsRequest?.cancel()
            presentation = UUID()
            chrome?.inner = nil
            store.endScope()
        }
        .task(id: store.retryID) { await store.run() }
    }

    @ViewBuilder private var level: some View {
        let instance = presentation
        let open: (SeerRoute) -> Void = { route in
            if presentation == instance { push(route) }
        }
        switch path.last {
        case nil:
            SeerHome(store: store, open: open)
                .transition(.opacity)
        case .review:
            SeerReviewScreen(store: store, openLibrary: {
                presentation = UUID()
                withAnimation(motion) { path.removeAll() }
            }, openSettings: openSettings)
                .transition(.opacity)
        case let .stack(key):
            SeerStackScreen(store: store, key: key, open: open, close: {
                if presentation == instance { pop() }
            })
                .id(instance)
                .transition(.opacity)
        }
    }

    private func openSettings() {
        settingsRequest?.cancel()
        settingsRequest = Task { await context.openWebPage(Self.settings) }
    }

    private func push(_ route: SeerRoute) {
        presentation = UUID()
        withAnimation(motion) { path.append(route) }
    }

    private func pop() {
        guard !path.isEmpty else { return }
        presentation = UUID()
        withAnimation(motion) { _ = path.removeLast() }
    }
}
