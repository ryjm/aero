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
        switch state.stack.top {
        case nil: "Forge"
        case let .repo(repo): repo.repository.name.value
        case let .file(file): file.path.name
        case let .commit(commit): commit.id.label
        case let .diff(diff): diff.path.name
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
        .navigationBarTitleDisplayMode(state.stack.isEmpty ? .large : .inline)
        .navigationBarBackButtonHidden(!state.stack.isEmpty)
        .toolbar {
            if chrome == nil, !state.stack.isEmpty {
                ToolbarItem(placement: .topBarLeading) {
                    Button(state.stack.backTitle, systemImage: "chevron.backward") { pop() }
                        .labelStyle(.titleAndIcon)
                        .accessibilityLabel("Back to \(state.stack.backTitle)")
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
        .onChange(of: ForgeChromeKey(isEmpty: state.stack.isEmpty, backTitle: state.stack.backTitle), initial: true) {
            chrome?.inner = state.stack.isEmpty ? nil : InnerBack(title: state.stack.backTitle) { pop() }
        }
        .onDisappear { chrome?.inner = nil }
        .task(id: ForgeLoadKey(state.stack, attempt: attempt)) { await load() }
    }

    @ViewBuilder private var level: some View {
        switch state.stack.top {
        case nil:
            ForgeReposView(repos: $state.repos, client: client, ship: ship, now: now, open: open, openWeb: openWeb)
                .transition(slide)
        case let .repo(repo):
            ForgeRepoView(
                repo: repo, now: now, selectTab: selectTab, enter: enter, openFile: openFile, openCommit: openCommit,
                loadMore: loadMore, retry: retry, openWeb: openWeb, slide: slide
            )
            .transition(slide)
        case let .file(file):
            ForgeFileView(file: file, retry: retry, openWeb: openWeb)
                .transition(slide)
        case .commit, .diff:
            EmptyView()
        }
    }

    private func load() async {
        switch state.stack.top {
        case nil, .commit, .diff:
            return
        case let .repo(repo):
            let route = ForgeRoute.repo(repo.repository.name)
            if repo.tab == .history {
                await loadHistory(repo, route: route)
            }
            guard case .loading = repo.tree else { return }
            await ForgeLoader.tree(client: client, repo: repo.repository.name, at: repo.revision) { loaded in
                state.stack.update(route: route) { level in
                    guard level.repo?.revision == repo.revision else { return }
                    level.repo?.tree = loaded
                }
            }
        case let .file(file):
            guard case .loading = file.body else { return }
            let route = ForgeRoute.file(file.repository, file.path)
            await ForgeLoader.file(client: client, repo: file.repository, path: file.path, at: file.revision) { loaded in
                state.stack.update(route: route) { level in
                    guard level.file?.revision == file.revision else { return }
                    level.file?.body = loaded
                }
            }
        }
    }

    private func loadHistory(_ repo: RepoState, route: ForgeRoute) async {
        switch repo.history {
        case .loading:
            await ForgeLoader.history(client: client, repo: repo.repository.name, at: repo.revision) { loaded in
                state.stack.update(route: route) { level in
                    guard level.repo?.history == .loading, level.repo?.revision == repo.revision else { return }
                    level.repo?.history = loaded
                }
            }
        case let .loaded(_, _, .loading(cursor)):
            await ForgeLoader.more(client: client, cursor: cursor) { result in
                state.stack.update(route: route) { level in
                    level.repo?.history.apply(result, from: cursor)
                }
            }
        case .idle, .empty, .failed, .loaded:
            return
        }
    }

    private func retry() {
        switch state.stack.top {
        case nil, .commit, .diff:
            return
        case let .repo(repo):
            state.stack.update(route: .repo(repo.repository.name)) { level in
                if repo.tab == .history, case .failed = repo.history {
                    level.repo?.history = .loading
                } else {
                    level.repo?.tree = .loading
                }
            }
        case let .file(file):
            state.stack.update(route: .file(file.repository, file.path)) { level in
                level.file?.body = .loading
            }
        }
        attempt += 1
    }

    private func selectTab(_ tab: ForgeTab) {
        guard let name = state.stack.repository else { return }
        state.stack.update(route: .repo(name)) { level in
            level.repo?.select(tab)
        }
    }

    private func loadMore() {
        guard let name = state.stack.repository else { return }
        state.stack.update(route: .repo(name)) { level in
            level.repo?.history.startMore()
        }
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
            state.stack.openRepo(card.repository, at: .ref(card.head))
        }
    }

    private func enter(_ directory: DirectoryPath) {
        navigate(forward: true) { state in
            state.stack.enter(directory)
        }
    }

    private func openFile(_ path: FilePath) {
        navigate(forward: true) { state in
            state.stack.openFile(path)
        }
    }

    private func openCommit(_ id: CommitID) {
        navigate(forward: true) { state in
            state.stack.openCommit(id)
        }
    }

    private func pop() {
        navigate(forward: false) { state in
            state.stack.pop()
        }
    }
}

private struct ForgeLoadKey: Equatable {
    let route: ForgeRoute?
    let attempt: Int
    let tab: ForgeTab?
    let more: CommitCursor?

    init(_ stack: ForgeStack, attempt: Int) {
        route = stack.top?.route
        self.attempt = attempt
        tab = stack.top?.repo?.tab
        more = stack.top?.repo?.history.loadingCursor
    }
}

private struct ForgeChromeKey: Equatable {
    let isEmpty: Bool
    let backTitle: String
}
