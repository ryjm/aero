import AeroKit
import SwiftUI
import UrgitKit

struct ForgeModule: NativeScreen {
    let id: ModuleID
    let version: ModuleVersion

    init() throws {
        id = try ModuleID("urgit")
        version = try ModuleVersion("1.0.0")
    }

    @MainActor func makeView(_ context: NativeContext) -> AnyView {
        AnyView(ForgeScreen(access: context.access, ship: context.ship, openWeb: context.openWeb).id(context.id))
    }
}

struct ForgeScreen: View {
    let ship: Ship
    let openWeb: @MainActor () async -> Void
    private let client: UrgitClient
    private let now: @MainActor () -> Date
    @State private var state: ForgeScreenState
    @State private var direction = 1
    @State private var attempt = 0
    @Environment(AppChrome.self) private var chrome: AppChrome?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        access: any ShipAccess,
        ship: Ship,
        openWeb: @escaping @MainActor () async -> Void,
        initial: ForgeScreenState = ForgeScreenState(),
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        client = UrgitClient(access)
        self.ship = ship
        self.openWeb = openWeb
        self.now = now
        _state = State(initialValue: initial)
    }

    private var motion: Animation {
        reduceMotion ? OceanSpring.fade : ChromeMotion.morph
    }

    private var title: String {
        switch state.path.top {
        case nil: "Forge"
        case let .repo(name): name.value
        case let .file(_, path): path.name
        }
    }

    var body: some View {
        ZStack {
            level
        }
        .clipped()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            ZStack(alignment: .top) {
                OceanBackground()
                OceanTopScrim()
            }
            .accessibilityHidden(true)
        }
        .tint(.tide)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("forge-screen")
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(state.path.isEmpty ? .large : .inline)
        .navigationBarBackButtonHidden(!state.path.isEmpty)
        .toolbar {
            if chrome == nil, !state.path.isEmpty {
                ToolbarItem(placement: .topBarLeading) {
                    Button(state.path.backTitle, systemImage: "chevron.backward") { pop() }
                        .labelStyle(.titleAndIcon)
                        .accessibilityLabel("Back to \(state.path.backTitle)")
                        .accessibilityIdentifier("forge-toolbar-back")
                }
            }
            if chrome == nil {
                ToolbarItem(placement: .topBarTrailing) {
                    OpenOnWebButton(openWeb: openWeb)
                        .accessibilityIdentifier("forge-toolbar-web")
                }
            }
        }
        .onChange(of: state.path, initial: true) {
            chrome?.inner = state.path.isEmpty ? nil : InnerBack(title: state.path.backTitle) { pop() }
        }
        .onDisappear { chrome?.inner = nil }
        .task(id: ForgeLoadKey(route: state.path.top, attempt: attempt)) { await load() }
    }

    @ViewBuilder private var level: some View {
        switch state.path.top {
        case nil:
            ForgeReposView(repos: $state.repos, client: client, ship: ship, now: now, open: open, openWeb: openWeb)
                .transition(slide)
        case .repo:
            if let repo = state.repo {
                ForgeRepoView(repo: repo, directory: state.path.directory, now: now, selectTab: selectTab,
                              enter: enter, openFile: openFile, retry: retry, openWeb: openWeb, slide: slide)
                    .transition(slide)
            }
        case .file:
            if let file = state.file {
                ForgeFileView(file: file, retry: retry, openWeb: openWeb)
                    .transition(slide)
            }
        }
    }

    private func load() async {
        switch state.path.top {
        case nil:
            return
        case let .repo(name):
            guard let repo = state.repo, case .loading = repo.tree else { return }
            await ForgeLoader.tree(client: client, repo: name, at: repo.revision) { loaded in
                guard state.path.top == .repo(name), state.repo?.revision == repo.revision else { return }
                state.repo?.tree = loaded
            }
        case let .file(name, path):
            guard let file = state.file, case .loading = file.body else { return }
            await ForgeLoader.file(client: client, repo: name, path: path, at: file.revision) { loaded in
                guard state.path.top == .file(name, path), state.file?.revision == file.revision else { return }
                state.file?.body = loaded
            }
        }
    }

    private func retry() {
        switch state.path.top {
        case nil:
            return
        case .repo:
            state.repo?.tree = .loading
        case .file:
            state.file?.body = .loading
        }
        attempt += 1
    }

    private func selectTab(_ tab: ForgeTab) {
        state.repo?.tab = tab
    }

    private var slide: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .offset(x: CGFloat(direction) * 70).combined(with: .opacity),
            removal: .offset(x: CGFloat(direction) * -70).combined(with: .opacity)
        )
    }

    private func navigate(forward: Bool, _ change: (inout ForgeScreenState) -> Void) {
        var reset = Transaction(animation: nil)
        reset.disablesAnimations = true
        withTransaction(reset) { direction = forward ? 1 : -1 }
        withAnimation(motion) { change(&state) }
    }

    private func open(_ card: RepoCard) {
        navigate(forward: true) { state in
            state.repo = RepoState(repository: card.repository, revision: .ref(card.head))
            state.path.push(.repo(card.name))
        }
    }

    private func enter(_ segment: String) {
        navigate(forward: true) { state in
            state.path.enter(segment)
        }
    }

    private func openFile(_ path: FilePath) {
        guard let repo = state.repo else { return }
        navigate(forward: true) { state in
            state.file = FileState(path: path, revision: repo.revision)
            state.path.push(.file(repo.repository.name, path))
        }
    }

    private func pop() {
        navigate(forward: false) { state in
            state.path.pop()
            if case .file? = state.path.top {} else { state.file = nil }
            if state.path.isEmpty { state.repo = nil }
        }
    }
}

private struct ForgeLoadKey: Equatable {
    let route: ForgeRoute?
    let attempt: Int
}
