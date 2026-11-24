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

struct SeerScreen: View {
    private static let settings = try! Term("settings")
    let context: NativeContext
    @State private var store: SeerStore
    @State private var path: [SeerRoute] = []
    @State private var presentation = UUID()
    @Environment(AppChrome.self) private var chrome: AppChrome?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
        ZStack {
            level
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .tint(.primary)
        .background(Color(uiColor: .systemGroupedBackground))
        .safeAreaInset(edge: .top, spacing: 0) {
            SeerMutationStatus(store: store)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("seer-screen")
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(path.last == .review ? .inline : .large)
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
        }
        .onDisappear {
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
            },
                             openSettings: { Task { await context.openWebPage(Self.settings) } })
                .transition(.opacity)
        case let .stack(key):
            SeerStackScreen(store: store, key: key, open: open, close: {
                if presentation == instance { pop() }
            })
                .id(instance)
                .transition(.opacity)
        }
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
