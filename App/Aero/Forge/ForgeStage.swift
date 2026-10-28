#if DEBUG
import AeroKit
import SwiftUI
import UrgitKit

@MainActor
struct ForgeStage: View {
    let scene: ForgeScene
    @State private var chrome = AppChrome()
    @State private var initial: ForgeScreenState?
    @State private var defaults: UserDefaults?

    static let now = Date(timeIntervalSince1970: 1_793_059_385)

    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        if let zone = TimeZone(identifier: "America/Los_Angeles") {
            calendar.timeZone = zone
        }
        return calendar
    }()

    static let heldDiffs: ForgeDiffWork = { _, _ in
        _ = try? await Task.sleep(for: .seconds(86_400))
    }

    static func delay(for scene: ForgeScene) -> Duration {
        switch scene {
        case .historyMoreFailed, .repoSyncFailed: .seconds(2)
        case .reposLiveSlow: .seconds(4)
        default: .milliseconds(150)
        }
    }

    var body: some View {
        NavigationStack {
            if let initial, let defaults, let ship = Ship("~zod"), let site = URL(string: "http://localhost") {
                ForgeScreen(
                    access: ForgeStageAccess(scene: scene, delay: Self.delay(for: scene)),
                    ship: ship,
                    openWeb: {},
                    initial: initial,
                    now: { Self.now },
                    calendar: Self.calendar,
                    diffs: scene == .commitPending ? Self.heldDiffs : ForgeDiffs.standard
                )
                .modifier(IslandChrome(chrome: chrome, actions: actions(site: site)))
                .defaultAppStorage(defaults)
                .environment(\.calendar, Self.calendar)
                .environment(\.timeZone, Self.calendar.timeZone)
            } else {
                Color.clear.task {
                    defaults = Self.freshDefaults(for: scene)
                    initial = await Self.initialState(scene)
                }
            }
        }
    }

    static func wrapsLines(_ scene: ForgeScene) -> Bool {
        scene == .fileWrap
    }

    static func collapsesBlame(_ scene: ForgeScene) -> Bool {
        scene == .blameCollapsed
    }

    private static func freshDefaults(for scene: ForgeScene) -> UserDefaults {
        let suite = "ryjm.aero.forge-stage-defaults"
        guard let defaults = UserDefaults(suiteName: suite) else { return .standard }
        defaults.removePersistentDomain(forName: suite)
        defaults.set(wrapsLines(scene), forKey: ForgeCodePreferences.wrapKey)
        defaults.set(collapsesBlame(scene), forKey: ForgeCodePreferences.blameCollapsedKey)
        return defaults
    }

    static func initialState(_ scene: ForgeScene) async -> ForgeScreenState {
        var state = ForgeScreenState()
        switch scene {
        case .activity, .activityEmpty, .activityFailed:
            state.repos = await ForgeLoader.repos(client: UrgitClient(ForgeStageAccess(scene: scene)))
            state.stack.openActivity()
            return state
        default:
            break
        }
        guard let repositoryName = repositoryName(for: scene) else { return state }
        let client = UrgitClient(ForgeStageAccess(scene: scene))
        guard let name = RepositoryName(repositoryName), let repository = try? await client.repository(name) else { return state }
        guard let routes = GitOID(ForgeFixtures.routesOID), let merge = GitOID(ForgeFixtures.mergeOID), let twelve = ClayRevision(12),
              let mainSwift = FilePath("Sources/App/Main.swift"), let routesPath = FilePath("Sources/Kit/Routes.swift"),
              let notesPath = FilePath("NOTES.md"), let bigPath = FilePath("data/big.csv"),
              let paging = GitOID(ForgeFixtures.pagingOID), let pagingPath = FilePath("Sources/Kit/Paging.swift")
        else {
            return state
        }
        let revision = GitRevision.ref(repository.head)
        state.stack.openRepo(repository, at: revision)
        switch scene {
        case .repos, .empty, .failed, .repo, .repoLong, .repoSyncAhead, .repoSyncBehind, .repoSyncDiverged, .repoSyncUnbound, .repoSyncFailed, .reposLive, .reposLiveSlow, .activity, .activityEmpty, .activityFailed:
            break
        case .deskSheet:
            state.stack.update(route: .repo(name)) { $0.repo?.showingDesk = true }
        case .branches:
            state.stack.update(route: .repo(name)) { $0.repo?.choosingRef = true }
        case .branchList:
            state.stack.openBranches()
        case .compare, .compareSame, .compareStale:
            state.stack.openBranches()
            let head: RefName?
            switch scene {
            case .compare: head = RefName(ForgeFixtures.wakeBranch)
            case .compareStale: head = RefName.branch("feat/x")
            default: head = repository.head
            }
            if let head { state.stack.openCompare(base: repository.head, head: head) }
        case .repoReadme:
            if let listing = try? await client.files(name, at: revision) {
                state.stack.update(route: .repo(name)) { $0.repo?.land(.loaded(FileTree(listing))) }
            }
        case .file:
            await loadTree(&state, client: client)
            openFile(&state, mainSwift, body: .loading)
        case .fileSwift, .fileWrap:
            await loadTree(&state, client: client)
            await openLoadedFile(&state, client: client, path: routesPath)
        case .fileHoon:
            await loadTree(&state, client: client)
            if let path = FilePath("app/seer.hoon") { await openLoadedFile(&state, client: client, path: path) }
        case .binary:
            if let path = FilePath("assets/café.png") { openFile(&state, path, body: .loading) }
        case .tooLarge:
            if let path = FilePath("assets/Icon.png") { openFile(&state, path, body: .loaded(.tooLarge(byteCount: 1_310_720))) }
        case .notLoaded:
            if let path = FilePath("docs/design/0001-shell.md") { openFile(&state, path, body: .loaded(.notLoaded)) }
        case .history, .historyClay, .historyEmpty, .historyFailed, .historyMoreFailed:
            state.stack.update(route: .repo(name)) { $0.repo?.select(.history) }
        case .historyCapped:
            let rows = HistoryState.layOut((try? await client.commits(name, at: revision))?.commits ?? [])
            state.stack.update(route: .repo(name)) { level in
                level.repo?.select(.history)
                level.repo?.history = .loaded(rows: rows, total: .atLeast(10_000), more: .capped(beyond: rows.count))
            }
        case .commit, .commitGone:
            state.stack.openCommit(.git(routes))
        case .commitMerge:
            state.stack.openCommit(.git(merge))
        case .commitClay:
            state.stack.openCommit(.clay(twelve))
        case .commitPending:
            await openCommit(&state, client: client, id: .git(routes), diffs: false)
        case .diff:
            await openCommit(&state, client: client, id: .git(routes), diffs: true)
            state.stack.openDiff(routesPath)
        case .diffAdded:
            await openCommit(&state, client: client, id: .git(routes), diffs: true)
            state.stack.openDiff(notesPath)
        case .diffEndings, .diffExceeded:
            await openCommit(&state, client: client, id: .git(routes), diffs: false)
            let display: DiffDisplay = scene == .diffEndings
                ? .endingsOnly(lineCount: 40)
                : .exceeded(.steps(20_000_000), oldLineCount: 40, newLineCount: 40)
            state.stack.update(route: .commit(name, .git(routes))) { level in
                guard var detail = level.commit?.detail.value else { return }
                detail.set(display, at: routesPath)
                level.commit?.detail = .loaded(detail)
            }
            state.stack.openDiff(routesPath)
        case .diffWithheld:
            await openCommit(&state, client: client, id: .git(routes), diffs: false)
            state.stack.openDiff(bigPath)
        case .diffMulti:
            await openCommit(&state, client: client, id: .git(paging), diffs: true)
            state.stack.openDiff(pagingPath)
        case .blame, .blameTruncated, .blameMismatched, .blameFailed, .blameCollapsed:
            let body: Loadable<FileDisplay>
            if let content = try? await client.file(name, mainSwift, at: .git(revision)) {
                body = .loaded(FileDisplay(content.blob))
            } else {
                body = .loading
            }
            openFile(&state, mainSwift, body: body)
            state.stack.update(route: .file(name, mainSwift)) { level in
                level.file?.blame = scene == .blameFailed ? .failed(.notUrgit(status: 500)) : .loading
            }
        }
        return state
    }

    private static func repositoryName(for scene: ForgeScene) -> String? {
        switch scene {
        case .repos, .empty, .failed, .reposLive, .reposLiveSlow, .activity, .activityEmpty, .activityFailed: nil
        case .historyClay, .commitClay, .fileHoon: "seer"
        case .historyEmpty: "scratch"
        default: "aero"
        }
    }

    private static func loadTree(_ state: inout ForgeScreenState, client: UrgitClient) async {
        guard let repo = state.stack.repo, let listing = try? await client.files(repo.repository.name, at: repo.revision) else { return }
        state.stack.update(route: .repo(repo.repository.name)) { $0.repo?.tree = .loaded(FileTree(listing)) }
    }

    private static func openLoadedFile(_ state: inout ForgeScreenState, client: UrgitClient, path: FilePath) async {
        guard let repo = state.stack.repo else { return }
        let body: Loadable<FileDisplay>
        if let content = try? await client.file(repo.repository.name, path, at: .git(repo.revision)) {
            body = .loaded(FileDisplay(content.blob))
        } else {
            body = .loading
        }
        openFile(&state, path, body: body)
    }

    private static func openFile(_ state: inout ForgeScreenState, _ path: FilePath, body: Loadable<FileDisplay>) {
        guard let name = state.stack.repository else { return }
        state.stack.enter(path.parent)
        state.stack.openFile(path)
        state.stack.update(route: .file(name, path)) { $0.file?.body = body }
    }

    private static func openCommit(_ state: inout ForgeScreenState, client: UrgitClient, id: CommitID, diffs: Bool) async {
        guard let name = state.stack.repository, let detail = try? await client.commit(name, id) else { return }
        var display = CommitDisplay(detail)
        if diffs {
            for row in display.files {
                guard case .pending = row.diff, let texts = row.texts else { continue }
                let outcome = LineDiff.compare(old: texts.old, new: texts.new)
                display.set(DiffDisplay(outcome, old: texts.old, new: texts.new), at: row.id)
            }
        }
        state.stack.openCommit(id)
        state.stack.update(route: .commit(name, id)) { $0.commit?.detail = .loaded(display) }
    }

    private var charge: Charge? {
        guard let desk = try? Term("urgit"), let registry = try? aeroRegistry(), let charge = Charge(desk: desk, json: .object([
            "title": .string("urgit"), "color": .string("0x1f.5a.64"),
            "href": .object(["site": .string("/apps/urgit")]), "chad": .object(["site": .null])
        ])) else { return nil }
        return registry.labeled([charge]).first
    }

    private func actions(site: URL) -> IslandActions {
        let charge = charge
        return IslandActions(charge: charge, ship: site, charges: charge.map { [$0] } ?? [], kind: .native,
                             apps: {}, openWeb: nil, reload: nil, switchTo: { _ in })
    }
}

#Preview("Repos") { ForgeStage(scene: .repos) }
#Preview("Live") { ForgeStage(scene: .reposLive) }
#Preview("Activity") { ForgeStage(scene: .activity) }
#Preview("Repo") { ForgeStage(scene: .repo) }
#Preview("Branches") { ForgeStage(scene: .branches) }
#Preview("Branch list") { ForgeStage(scene: .branchList) }
#Preview("Compare") { ForgeStage(scene: .compare) }
#Preview("README") { ForgeStage(scene: .repoReadme) }
#Preview("File") { ForgeStage(scene: .file) }
#Preview("Hoon") { ForgeStage(scene: .fileHoon) }
#Preview("History") { ForgeStage(scene: .history) }
#Preview("Commit") { ForgeStage(scene: .commit) }
#Preview("Diff") { ForgeStage(scene: .diff) }
#Preview("Diff, several files") { ForgeStage(scene: .diffMulti) }
#Preview("Blame") { ForgeStage(scene: .blame) }
#Preview("Failed") { ForgeStage(scene: .failed) }
#Preview("Desk behind") { ForgeStage(scene: .repoSyncBehind) }
#Preview("Desk sheet") { ForgeStage(scene: .deskSheet) }
#endif
