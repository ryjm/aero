import AeroKit
import SwiftUI
import UrgitKit

struct ForgeModule: NativeScreen {
    let id: ModuleID
    let version: ModuleVersion
    let title: String? = "Forge"

    init() throws {
        id = try ModuleID("urgit")
        version = try ModuleVersion("1.0.0")
    }

    @MainActor func makeView(_ context: NativeContext) -> AnyView {
        AnyView(ForgeScreen(access: context.access, ship: context.ship, openWeb: context.openWeb).id(context.id))
    }
}

typealias ForgeDiffWork = @MainActor (_ files: [FileChangeRow], _ update: @MainActor (FilePath, DiffDisplay) -> Void) async -> Void

@MainActor enum ForgeDiffs {
    static let standard: ForgeDiffWork = { files, update in
        await ForgeLoader.diffs(files, limits: .standard, update: update)
    }
}

struct ForgeScreen: View {
    let ship: Ship
    let openWeb: @MainActor () async -> Void
    private let client: UrgitClient
    private let now: @MainActor () -> Date
    private let calendar: Calendar
    private let diffs: ForgeDiffWork
    @State private var state: ForgeScreenState
    @State private var direction = 1
    @State private var attempt = 0
    @State private var pages = ForgeCommitPages()
    @State private var activityAttempt = 0
    @Environment(AppChrome.self) private var chrome: AppChrome?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        access: any ShipAccess,
        ship: Ship,
        openWeb: @escaping @MainActor () async -> Void,
        initial: ForgeScreenState = ForgeScreenState(),
        now: @escaping @MainActor () -> Date = { Date() },
        calendar: Calendar = .autoupdatingCurrent,
        diffs: @escaping ForgeDiffWork = ForgeDiffs.standard
    ) {
        client = UrgitClient(access)
        self.ship = ship
        self.openWeb = openWeb
        self.now = now
        self.calendar = calendar
        self.diffs = diffs
        _state = State(initialValue: initial)
    }

    private var motion: Animation {
        reduceMotion ? OceanSpring.fade : ChromeMotion.morph
    }

    private var arrival: Animation {
        reduceMotion ? OceanSpring.fade : .spring(duration: 0.55, bounce: 0.2)
    }

    private var streamsActivity: Bool {
        switch state.stack.top {
        case nil, .activity?: true
        case .repo?, .file?, .commit?, .diff?, .branches?, .compare?: false
        }
    }

    private var title: String {
        switch state.stack.top {
        case nil: "Forge"
        case .activity: "Activity"
        case let .repo(repo): repo.repository.name.value
        case let .file(file): file.path.name
        case let .commit(commit): commit.id.label
        case let .diff(diff): diff.path.name
        case .branches: "Branches"
        case .compare: "Compare"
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
                ToolbarItem(placement: .navigation) {
                    Button(state.stack.backTitle, systemImage: "chevron.backward") { pop() }
                        .labelStyle(.titleAndIcon)
                        .accessibilityLabel("Back to \(state.stack.backTitle)")
                        .accessibilityIdentifier("forge-toolbar-back")
                }
            }
            if chrome == nil {
                ToolbarItem(placement: .primaryAction) {
                    OpenOnWebButton(openWeb: openWeb)
                        .accessibilityIdentifier("forge-toolbar-web")
                }
            }
        }
        .modifier(SideToolbars())
        .onChange(of: ForgeChromeKey(isEmpty: state.stack.isEmpty, backTitle: state.stack.backTitle), initial: true) {
            chrome?.inner = state.stack.isEmpty ? nil : InnerBack(title: state.stack.backTitle) { pop() }
        }
        .onDisappear { chrome?.inner = nil }
        .task(id: ForgeLoadKey(state.stack, attempt: attempt)) { await load() }
        .task(id: ActivityStreamKey(streams: streamsActivity, attempt: activityAttempt)) { await streamActivity() }
        .task(id: state.activity.ticker.due) { await flushTicker() }
        .task(id: ForgeDeskKey(state.stack)) { await loadDesk() }
    }

    @ViewBuilder private var level: some View {
        switch state.stack.top {
        case nil:
            ForgeReposView(
                repos: $state.repos, ticker: state.activity.ticker, client: client, ship: ship, now: now, open: open,
                openActivity: openActivity, openWeb: openWeb
            )
            .transition(slide)
        case .activity:
            ForgeActivityView(
                activity: state.activity.display, repos: $state.repos, client: client, now: now, calendar: calendar, open: open,
                retry: retryActivity, openWeb: openWeb
            )
            .transition(slide)
        case let .repo(repo):
            ForgeRepoView(
                repo: repo, attempt: attempt, now: now, selectTab: selectTab, enter: enter, openFile: openFile, openCommit: openCommit,
                loadHistory: loadHistory, loadMore: loadMore, retry: retry, retryReadme: retryReadme, chooseRef: chooseRef,
                setChoosingRef: setChoosingRef, openBranches: openBranches, openCompare: openRepoCompare, setShowingDesk: setShowingDesk,
                retrySync: retrySync, openWeb: openWeb, slide: slide
            )
            .transition(slide)
        case let .file(file):
            ForgeFileView(
                file: file, attempt: attempt, now: now, toggleBlame: toggleBlame, retryBlame: retryBlame, loadBlame: loadBlame,
                openCommit: openCommit, retry: retry, openWeb: openWeb
            )
            .transition(slide)
        case let .commit(commit):
            ForgeCommitView(commit: commit, now: now, openDiff: openDiff, retry: retry, openWeb: openWeb)
                .transition(slide)
        case let .diff(diff):
            ForgeDiffView(opened: diff.path, rows: changeRows(for: diff), openWeb: openWeb)
                .transition(slide)
        case let .branches(branches):
            ForgeBranchesView(
                branches: branches, now: now, openCompare: { openCompare(base: branches.repository.head, head: $0) },
                loadCounts: loadCounts, retry: retry, openWeb: openWeb
            )
            .transition(slide)
        case let .compare(compare):
            ForgeCompareView(
                compare: compare, now: now, pick: pickCompareRef, choose: chooseCompareRef, swap: swapCompare,
                openCommit: openCommit, retry: retry, openWeb: openWeb
            )
            .transition(slide)
        }
    }

    private func changeRows(for diff: DiffState) -> [FileChangeRow] {
        guard let commit = state.stack.commit, commit.id == diff.commit else { return [] }
        return commit.detail.value?.files ?? []
    }

    private func streamActivity() async {
        guard streamsActivity else { return }
        await ForgeActivityStream.run(client: client, calendar: calendar, sleep: { try await Task.sleep(for: $0) }) { update in
            var next = state.activity
            switch update {
            case let .snapshot(feed):
                let step = next.land(feed, at: ContinuousClock.now)
                applyActivity(next, step)
            case let .failed(problem):
                next.fail(problem)
                state.activity = next
            }
        }
    }

    private func flushTicker() async {
        while let due = state.activity.ticker.due {
            do {
                try await Task.sleep(until: due, clock: .continuous)
            } catch {
                return
            }
            var next = state.activity
            let step = next.flush(at: ContinuousClock.now)
            applyActivity(next, step)
        }
    }

    private func applyActivity(_ next: ActivityState, _ step: ActivityTicker.Step) {
        guard step == .arrive else {
            state.activity = next
            return
        }
        withAnimation(arrival) { state.activity = next }
        if let shown = next.ticker.shown {
            AccessibilityNotification.Announcement(shown.spoken(now: now())).post()
        }
    }

    private func retryActivity() {
        state.activity.retry()
        activityAttempt += 1
    }

    private func load() async {
        switch state.stack.top {
        case nil, .activity:
            return
        case let .commit(commit):
            let route = ForgeRoute.commit(commit.repository, commit.id)
            switch commit.detail {
            case .loading:
                await ForgeLoader.commit(client: client, repo: commit.repository, id: commit.id) { loaded in
                    state.stack.update(route: route) { level in
                        level.commit?.detail = loaded
                    }
                }
                guard !Task.isCancelled, case let .commit(landed)? = state.stack.top, landed.id == commit.id,
                      let display = landed.detail.value
                else {
                    return
                }
                await resumeDiffs(display, route: route, first: nil)
            case let .loaded(display), let .refreshing(display):
                await resumeDiffs(display, route: route, first: nil)
            case .failed:
                return
            }
        case let .diff(diff):
            guard let commit = state.stack.commit, commit.id == diff.commit, let display = commit.detail.value else { return }
            await resumeDiffs(display, route: .commit(diff.repository, diff.commit), first: diff.path)
        case let .repo(repo):
            let route = ForgeRoute.repo(repo.repository.name)
            if case .loading = repo.tree {
                await ForgeLoader.tree(client: client, repo: repo.repository.name, at: repo.revision) { loaded in
                    state.stack.update(route: route) { level in
                        guard level.repo?.revision == repo.revision else { return }
                        level.repo?.land(loaded)
                    }
                }
            } else if case let .loading(path) = repo.readme {
                await ForgeLoader.readme(client: client, repo: repo.repository.name, path: path, at: repo.revision) { loaded in
                    state.stack.update(route: route) { level in
                        guard level.repo?.revision == repo.revision, level.repo?.readme == .loading(path) else { return }
                        level.repo?.readme = loaded
                    }
                }
            }
        case let .file(file):
            let route = ForgeRoute.file(file.repository, file.path)
            if case .loading = file.body {
                await ForgeLoader.file(client: client, repo: file.repository, path: file.path, at: file.revision) { loaded in
                    state.stack.update(route: route) { level in
                        guard level.file?.revision == file.revision else { return }
                        level.file?.body = loaded
                    }
                }
            }
            guard !Task.isCancelled else { return }
            await loadHighlight(route: route)
        case let .branches(branches):
            guard case .loading = branches.rows else { return }
            let route = ForgeRoute.branches(branches.repository.name)
            let loaded = await ForgeLoader.branchTips(client: client, pages: pages, repository: branches.repository)
            guard !Task.isCancelled else { return }
            state.stack.update(route: route) { level in
                guard level.branches?.rows == .loading else { return }
                level.branches?.rows = loaded
            }
        case let .compare(compare):
            await loadCompare(compare)
        }
    }

    private func loadCompare(_ compare: CompareState) async {
        let route = ForgeRoute.compare(compare.repository.name)
        switch compare.load {
        case .loading:
            let loaded = await ForgeLoader.compare(
                client: client, pages: pages, repo: compare.repository.name, base: compare.base, head: compare.head
            )
            guard !Task.isCancelled else { return }
            state.stack.update(route: route) { level in
                level.compare?.land(loaded, base: compare.base, head: compare.head)
            }
            guard case let .compare(landed)? = state.stack.top, let display = landed.load.display,
                  display.base == compare.base, display.head == compare.head
            else {
                return
            }
            await resumeCompareDiffs(display, route: route)
        case let .loaded(display):
            await resumeCompareDiffs(display, route: route)
        case .same, .failed:
            return
        }
    }

    private func resumeCompareDiffs(_ display: CompareDisplay, route: ForgeRoute) async {
        guard display.files.contains(where: { $0.diff == .pending }) else { return }
        await diffs(display.files) { path, diff in
            state.stack.update(route: route) { level in
                guard var shown = level.compare?.load.display, shown.base == display.base, shown.head == display.head else { return }
                shown.set(diff, at: path)
                level.compare?.load = .loaded(shown)
            }
        }
    }

    private func loadCounts(_ name: RefName) async {
        guard case let .branches(branches)? = state.stack.top, branches.needsCounts(for: name) else { return }
        let route = ForgeRoute.branches(branches.repository.name)
        let counts = await ForgeLoader.counts(client: client, pages: pages, repository: branches.repository, for: name)
        guard !Task.isCancelled else { return }
        withAnimation(reduceMotion ? nil : OceanSpring.fade) {
            state.stack.update(route: route) { level in
                level.branches?.land(counts, for: name)
            }
            return
        }
    }

    private func loadHighlight(route: ForgeRoute) async {
        guard case let .file(file)? = state.stack.top, file.highlight == nil, case let .text(lines, _)? = file.body.value else { return }
        guard let highlight = await ForgeLoader.highlight(lines, language: Syntax.Language(file.path)), !Task.isCancelled else { return }
        state.stack.update(route: route) { level in
            guard level.file?.revision == file.revision, level.file?.body == file.body else { return }
            level.file?.highlight = highlight
        }
    }

    private func loadDesk() async {
        guard let repo = state.stack.repo, repo.sync == .loading else { return }
        let route = ForgeRoute.repo(repo.repository.name)
        await ForgeLoader.deskSync(client: client, repo: repo.repository.name, now: now) { loaded in
            state.stack.update(route: route) { level in
                guard level.repo?.sync == .loading else { return }
                level.repo?.sync = loaded
            }
        }
    }

    private func resumeDiffs(_ display: CommitDisplay, route: ForgeRoute, first: FilePath?) async {
        var files = display.files
        guard files.contains(where: { $0.diff == .pending }) else { return }
        if let first, let index = files.firstIndex(where: { $0.id == first }) {
            let open = files.remove(at: index)
            files.insert(open, at: 0)
        }
        await diffs(files) { path, diff in
            state.stack.update(route: route) { level in
                guard var detail = level.commit?.detail.value else { return }
                detail.set(diff, at: path)
                level.commit?.detail = .loaded(detail)
            }
        }
    }

    private func loadHistory() async {
        guard case let .repo(repo)? = state.stack.top, repo.tab == .history else { return }
        let route = ForgeRoute.repo(repo.repository.name)
        switch repo.history {
        case .loading:
            await ForgeLoader.history(client: client, repo: repo.repository.name, at: repo.revision) { loaded in
                state.stack.update(route: route) { level in
                    level.repo?.landHistory(loaded, for: repo.revision)
                }
            }
        case let .loaded(_, _, .loading(cursor), _):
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
        case nil, .activity, .diff:
            return
        case let .branches(branches):
            state.stack.update(route: .branches(branches.repository.name)) { level in
                level.branches?.rows = .loading
            }
        case let .compare(compare):
            state.stack.update(route: .compare(compare.repository.name)) { level in
                level.compare?.retry()
            }
        case let .commit(commit):
            state.stack.update(route: .commit(commit.repository, commit.id)) { level in
                level.commit?.detail = .loading
            }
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
                level.file?.reload()
            }
        }
        attempt += 1
    }

    private func loadBlame() async {
        guard case let .file(file)? = state.stack.top, case .loading = file.blame,
              case let .text(lines, omitted)? = file.body.value
        else {
            return
        }
        let route = ForgeRoute.file(file.repository, file.path)
        await ForgeLoader.blame(
            client: client, repo: file.repository, path: file.path, at: file.revision, shownLines: lines.count, omitted: omitted
        ) { loaded in
            state.stack.update(route: route) { level in
                guard level.file?.blame == .loading, level.file?.revision == file.revision else { return }
                level.file?.blame = loaded
            }
        }
    }

    private func toggleBlame() {
        guard case let .file(file)? = state.stack.top else { return }
        let route = ForgeRoute.file(file.repository, file.path)
        withAnimation(motion) {
            state.stack.update(route: route) { level in
                level.file?.toggleBlame()
            }
            return
        }
    }

    private func retryBlame() {
        guard case let .file(file)? = state.stack.top else { return }
        state.stack.update(route: .file(file.repository, file.path)) { level in
            level.file?.retryBlame()
        }
    }

    private func retryReadme() {
        guard let name = state.stack.repository else { return }
        state.stack.update(route: .repo(name)) { level in
            level.repo?.retryReadme()
        }
    }

    private func chooseRef(_ ref: RefName) {
        guard let name = state.stack.repository else { return }
        withAnimation(motion) {
            state.stack.update(route: .repo(name)) { level in
                level.repo?.switchRef(ref)
            }
        }
    }

    private func setChoosingRef(_ choosing: Bool) {
        guard let name = state.stack.repository else { return }
        state.stack.update(route: .repo(name)) { level in
            level.repo?.choosingRef = choosing
        }
    }

    private func pickCompareRef(_ side: CompareSide?) {
        guard let compare = state.stack.compare else { return }
        state.stack.update(route: .compare(compare.repository.name)) { level in
            level.compare?.picking = side
        }
    }

    private func chooseCompareRef(_ ref: RefName, _ side: CompareSide) {
        guard let compare = state.stack.compare else { return }
        withAnimation(motion) {
            state.stack.update(route: .compare(compare.repository.name)) { level in
                level.compare?.choose(ref, for: side)
            }
            return
        }
    }

    private func swapCompare() {
        guard let compare = state.stack.compare else { return }
        withAnimation(motion) {
            state.stack.update(route: .compare(compare.repository.name)) { level in
                level.compare?.swap()
            }
            return
        }
    }

    private func setShowingDesk(_ showing: Bool) {
        guard let name = state.stack.repository else { return }
        state.stack.update(route: .repo(name)) { level in
            level.repo?.showingDesk = showing
        }
    }

    private func retrySync() {
        guard let name = state.stack.repository else { return }
        state.stack.update(route: .repo(name)) { level in
            level.repo?.retrySync()
        }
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

    private func openActivity() {
        navigate(forward: true) { state in
            state.stack.openActivity()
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

    private func openBranches() {
        pages = ForgeCommitPages()
        navigate(forward: true) { state in
            state.stack.openBranches()
        }
    }

    private func openCompare(base: RefName, head: RefName) {
        navigate(forward: true) { state in
            state.stack.openCompare(base: base, head: head)
        }
    }

    private func openRepoCompare() {
        navigate(forward: true) { state in
            state.stack.openCompare()
        }
    }

    private func openDiff(_ path: FilePath) {
        navigate(forward: true) { state in
            state.stack.openDiff(path)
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
    let revision: GitRevision?
    let readme: FilePath?
    let compared: [RefName]?
    let attempt: Int

    init(_ stack: ForgeStack, attempt: Int) {
        route = stack.top?.route
        revision = stack.top?.repo?.revision
        readme = stack.top?.repo?.readme.loadingPath
        compared = stack.top?.compare.map { [$0.base, $0.head] }
        self.attempt = attempt
    }
}

private struct ActivityStreamKey: Equatable {
    let streams: Bool
    let attempt: Int
}

private struct ForgeDeskKey: Equatable {
    let repository: RepositoryName?
    let loading: Bool

    init(_ stack: ForgeStack) {
        repository = stack.repository
        loading = stack.repo?.sync == .loading
    }
}

private struct ForgeChromeKey: Equatable {
    let isEmpty: Bool
    let backTitle: String
}
