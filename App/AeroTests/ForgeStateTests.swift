import Foundation
import SwiftUI
import Testing
@testable import Aero
@testable import AeroKit
@testable import UrgitKit

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeReposLoadsThreeCardsInShipOrder() async throws {
    let state = await ForgeLoader.repos(client: UrgitClient(ForgeStageAccess(scene: .repos)))
    guard case let .loaded(cards) = state else {
        Issue.record("Expected loaded cards, got \(state)")
        return
    }
    #expect(cards.map { $0.name.value } == ["aero", "scratch", "seer"])
    let aero = try #require(cards.first)
    #expect(aero.desk == (try Term("aero")))
    #expect(aero.branchCount == 3)
    #expect(aero.visibility == .public)
    #expect(aero.head.short == "main")
    #expect(aero.description == "Native Urbit client for iPhone")
    #expect(cards[1].branchCount == 0)
    #expect(cards[2].visibility == .private)
    #expect(cards[2].desk == nil)
    #expect(cards.allSatisfy { $0.listing == .pending && $0.lastSubject == nil && $0.lastWhen == nil })
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeReposReportsEmptyAndFailedScenes() async {
    #expect(await ForgeLoader.repos(client: UrgitClient(ForgeStageAccess(scene: .empty))) == .empty)
    #expect(await ForgeLoader.repos(client: UrgitClient(ForgeStageAccess(scene: .failed))) == .failed(.notUrgit(status: 500)))
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeReposMapsRejectionsAndTransportFailures() async {
    let gone = ForgeTestAccess(responses: [ForgeTestAccess.json(#"{"error":"repository not found"}"#, status: 404)])
    #expect(await ForgeLoader.repos(client: UrgitClient(gone)) == .failed(.gone(message: "repository not found")))
    let refused = ForgeTestAccess(responses: [ForgeTestAccess.json(#"{"error":"no"}"#, status: 403)])
    #expect(await ForgeLoader.repos(client: UrgitClient(refused)) == .failed(.rejected(message: "no")))
    let signedOut = ForgeTestAccess(error: AeroError.unauthorized)
    #expect(await ForgeLoader.repos(client: UrgitClient(signedOut)) == .failed(.signedOut))
    let unreachable = ForgeTestAccess(error: AeroError.http(status: 0, body: ""))
    #expect(await ForgeLoader.repos(client: UrgitClient(unreachable)) == .failed(.transport))
    let garbled = ForgeTestAccess(responses: [ForgeTestAccess.json(#"{"repositories":[{"name":"aero"}]}"#)])
    #expect(await ForgeLoader.repos(client: UrgitClient(garbled)) == .failed(.malformed(path: "$.repositories[0].owner")))
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeUpgradeFillsSubjectsWhereListingsLandAndMarksTheRestUnavailable() async throws {
    let client = UrgitClient(ForgeStageAccess(scene: .repos))
    guard case let .loaded(cards) = await ForgeLoader.repos(client: client) else {
        Issue.record("Expected loaded cards")
        return
    }
    var updates: [[RepoCard]] = []
    await ForgeLoader.upgrade(cards, client: client) { updates.append($0) }
    #expect(updates.count == 3)
    let upgraded = try #require(updates.last)
    #expect(upgraded.map { $0.name.value } == ["aero", "scratch", "seer"])
    #expect(upgraded[0].listing == .landed)
    #expect(upgraded[0].lastSubject == "Add ShipRoute")
    #expect(upgraded[0].lastWhen == Date(timeIntervalSince1970: 1_793_048_585))
    #expect(upgraded[1].listing == .unavailable)
    #expect(upgraded[1].lastSubject == nil)
    #expect(upgraded[2].listing == .landed)
    #expect(upgraded[2].lastSubject == "Grade cards in place")
    #expect(upgraded[2].lastWhen == Date(timeIntervalSince1970: 1_792_900_000))
    #expect(upgraded.map(\.repository) == cards.map(\.repository))

    let settled = ForgeTestAccess(responses: [ForgeTestAccess.json(#"{"error":"not found"}"#, status: 404)])
    var later = 0
    await ForgeLoader.upgrade(upgraded, client: UrgitClient(settled)) { _ in later += 1 }
    #expect(later == 0)
    #expect(settled.targets.isEmpty)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeUpgradeFetchesOnlyPendingCards() async throws {
    let client = UrgitClient(ForgeStageAccess(scene: .repos))
    guard case let .loaded(cards) = await ForgeLoader.repos(client: client) else {
        Issue.record("Expected loaded cards")
        return
    }
    let aero = RepoCard(cards[0].repository, answer: .failure(UrgitError.rejected(status: 404, message: "not found")))
    let seer = RepoCard(cards[2].repository, answer: .success(try await client.files(cards[2].name, at: .ref(cards[2].head))))
    let mixed = [aero, cards[1], seer]
    let counting = ForgeTestAccess(responses: [ForgeTestAccess.json(#"{"error":"not found"}"#, status: 404)])
    var updates: [[RepoCard]] = []
    await ForgeLoader.upgrade(mixed, client: UrgitClient(counting)) { updates.append($0) }
    #expect(counting.targets == ["/apps/urgit/api/repository/scratch/files?ref=refs%2Fheads%2Fmain"])
    #expect(updates.count == 1)
    #expect(updates.last?.map(\.listing) == [.unavailable, .unavailable, .landed])
    #expect(updates.last?[2].lastSubject == "Grade cards in place")
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeUpgradeMarksOnlyANotFoundRejectionUnavailable() async throws {
    let stage = UrgitClient(ForgeStageAccess(scene: .repos))
    guard case let .loaded(cards) = await ForgeLoader.repos(client: stage) else {
        Issue.record("Expected loaded cards")
        return
    }
    let aero = try #require(cards.first)
    func listing(_ access: ForgeTestAccess) async -> RepoCard.Listing? {
        var last: [RepoCard]?
        await ForgeLoader.upgrade([aero], client: UrgitClient(access)) { last = $0 }
        return last?.first?.listing
    }
    #expect(await listing(ForgeTestAccess(responses: [ForgeTestAccess.json(#"{"error":"not found"}"#, status: 404)])) == .unavailable)
    #expect(await listing(ForgeTestAccess(responses: [ForgeTestAccess.json(#"{"error":"no"}"#, status: 403)])) == .pending)
    #expect(await listing(ForgeTestAccess(responses: [ForgeTestAccess.json("", status: 404)])) == .pending)
    let crash = ShipResponse(status: 500, contentType: "text/html", body: Data(ForgeFixtures.eyreCrash.utf8))
    #expect(await listing(ForgeTestAccess(responses: [crash])) == .pending)
    #expect(await listing(ForgeTestAccess(responses: [ForgeTestAccess.json(#"{"files":[]}"#)])) == .pending)
    #expect(await listing(ForgeTestAccess(error: AeroError.closed)) == .pending)
    #expect(await listing(ForgeTestAccess(error: AeroError.unauthorized)) == .pending)
    #expect(await listing(ForgeTestAccess(responses: [ForgeTestAccess.json(ForgeFixtures.aeroFiles)])) == .landed)

    let repository = aero.repository
    #expect(RepoCard(repository, answer: .failure(UrgitError.rejected(status: 404, message: "gone"))).listing == .unavailable)
    #expect(RepoCard(repository, answer: .failure(UrgitError.rejected(status: 422, message: "bad ref"))).listing == .pending)
    #expect(RepoCard(repository, answer: .failure(UrgitError.unexpectedStatus(404))).listing == .pending)
    #expect(RepoCard(repository, answer: .failure(UrgitError.malformed(status: 200, path: "$", reason: "body is not JSON"))).listing == .pending)
    #expect(RepoCard(repository, answer: .failure(CancellationError())).listing == .pending)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeUpgradeStopsWhenCancelledBeforeTheReply() async throws {
    let stage = UrgitClient(ForgeStageAccess(scene: .repos))
    guard case let .loaded(cards) = await ForgeLoader.repos(client: stage) else {
        Issue.record("Expected loaded cards")
        return
    }
    let listing = ForgeTestAccess.json(ForgeFixtures.aeroFiles)
    let control = ForgeTestAccess(responses: [listing, listing, listing])
    var controlUpdates = 0
    await ForgeLoader.upgrade(cards, client: UrgitClient(control)) { _ in controlUpdates += 1 }
    #expect(controlUpdates == 3)

    let access = ForgeTestAccess(responses: [listing, listing, listing], pauses: true)
    var updates = 0
    let task = Task {
        await ForgeLoader.upgrade(cards, client: UrgitClient(access)) { _ in updates += 1 }
    }
    await access.entered.wait()
    task.cancel()
    access.release.open()
    await task.value
    #expect(updates == 0)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeReposFlowRestoresTheListWhenARefreshIsCancelledAndUpgradesOnResume() async throws {
    let stage = UrgitClient(ForgeStageAccess(scene: .repos))
    guard case let .loaded(cards) = await ForgeLoader.repos(client: stage) else {
        Issue.record("Expected loaded cards")
        return
    }
    let listing = ForgeTestAccess.json(ForgeFixtures.aeroFiles)
    let access = ForgeTestAccess(responses: [ForgeTestAccess.json(ForgeFixtures.repositories), listing, listing, listing], pauses: true)
    let screen = ForgeFlowScreen(repos: .loaded(cards))
    let flow = screen.flow(client: UrgitClient(access))
    let refresh = Task { await flow.refresh() }
    await access.entered.wait()
    #expect(screen.repos == .refreshing(cards))
    refresh.cancel()
    access.release.open()
    await refresh.value
    #expect(screen.repos == .loaded(cards))
    #expect(screen.attempt == 0)
    #expect(access.targets == ["/apps/urgit/api/repositories"])

    await flow.resume()
    #expect(screen.repos.cards?.map(\.listing) == [.landed, .landed, .landed])
    #expect(screen.repos.cards?.map(\.lastSubject) == ["Add ShipRoute", "Add ShipRoute", "Add ShipRoute"])
    #expect(access.targets.count == 4)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeReposFlowLoadsAListACancelledLoadLeftBehindWithoutUpgradingIt() async throws {
    let list = ForgeTestAccess.json(ForgeFixtures.repositories)
    let access = ForgeTestAccess(responses: [list, list], pauses: true)
    let screen = ForgeFlowScreen(repos: .loading)
    let flow = screen.flow(client: UrgitClient(access))
    let cancelled = Task { await flow.resume() }
    await access.entered.wait()
    cancelled.cancel()
    access.release.open()
    await cancelled.value
    #expect(screen.repos == .loading)

    await flow.load()
    #expect(screen.repos.cards?.map { $0.name.value } == ["aero", "scratch", "seer"])
    #expect(screen.repos.cards?.map(\.listing) == [.pending, .pending, .pending])
    #expect(access.targets == ["/apps/urgit/api/repositories", "/apps/urgit/api/repositories"])
    await flow.load()
    #expect(access.targets.count == 2)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeReposFlowLandsARefreshAndBumpsTheAttempt() async throws {
    let stage = UrgitClient(ForgeStageAccess(scene: .repos))
    guard case let .loaded(cards) = await ForgeLoader.repos(client: stage) else {
        Issue.record("Expected loaded cards")
        return
    }
    let screen = ForgeFlowScreen(repos: .loaded(cards))
    await screen.flow(client: UrgitClient(ForgeTestAccess(responses: [ForgeTestAccess.json(ForgeFixtures.noRepositories)]))).refresh()
    #expect(screen.repos == .empty)
    #expect(screen.attempt == 1)

    let resumed = ForgeFlowScreen(repos: .refreshing(cards))
    await resumed.flow(client: stage).resume()
    #expect(resumed.repos.cards?.map(\.listing) == [.landed, .unavailable, .landed])
    #expect(resumed.attempt == 0)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeReposFlowDropsAnUpgradeStartedByAnEarlierAttempt() async throws {
    let stage = UrgitClient(ForgeStageAccess(scene: .repos))
    guard case let .loaded(cards) = await ForgeLoader.repos(client: stage) else {
        Issue.record("Expected loaded cards")
        return
    }
    let listing = ForgeTestAccess.json(ForgeFixtures.aeroFiles)
    let shorter = Array(cards.prefix(1))
    func settle(bumping: Bool) async -> ReposState {
        let access = ForgeTestAccess(responses: [listing, listing, listing], pauses: true)
        let screen = ForgeFlowScreen(repos: .loaded(cards))
        let flow = screen.flow(client: UrgitClient(access))
        let resume = Task { await flow.resume() }
        await access.entered.wait()
        screen.repos = .loaded(shorter)
        if bumping { screen.attempt += 1 }
        access.release.open()
        await resume.value
        return screen.repos
    }
    #expect(await settle(bumping: false).cards?.count == 3)
    #expect(await settle(bumping: true) == .loaded(shorter))
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeTreeLoadsTheRootInOrder() async throws {
    let client = UrgitClient(ForgeStageAccess(scene: .repo))
    let name = try #require(RepositoryName("aero"))
    let main = try #require(RefName.branch("main"))
    let loaded = await loadTree(client, name, at: .ref(main))
    guard case let .loaded(tree)? = loaded else {
        Issue.record("Expected a tree, got \(String(describing: loaded))")
        return
    }
    #expect(tree.children.map(\.name) == [".github", "assets", "docs", "Sources", "Tests", ".gitignore", "LICENSE", "Package.swift", "README.md"])
    #expect(tree.fileCount == 16)
    #expect(tree.lastCommit?.subject == "Add ShipRoute")
    let screens = try #require(DirectoryPath("Sources/App/Screens"))
    let app = try #require(DirectoryPath("Sources/App"))
    #expect(tree.directory(at: screens)?.lastCommit?.subject == "Draw the first screens over the ocean")
    #expect(tree.children(at: app)?.map(\.name) == ["Screens", "Main.swift"])
    let scratch = try #require(RepositoryName("scratch"))
    #expect(await loadTree(client, scratch, at: .ref(main)) == .failed(.gone(message: "not found")))
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeTreeStopsWhenCancelledBeforeTheReply() async throws {
    let name = try #require(RepositoryName("aero"))
    let main = try #require(RefName.branch("main"))
    let listing = ForgeTestAccess.json(ForgeFixtures.aeroFiles)
    let control = ForgeTestAccess(responses: [listing])
    var controlLoads: [Loadable<FileTree>] = []
    await ForgeLoader.tree(client: UrgitClient(control), repo: name, at: .ref(main)) { controlLoads.append($0) }
    #expect(controlLoads.count == 1)
    #expect(controlLoads.first?.value?.fileCount == 16)

    let access = ForgeTestAccess(responses: [listing], pauses: true)
    var loads = 0
    let task = Task {
        await ForgeLoader.tree(client: UrgitClient(access), repo: name, at: .ref(main)) { _ in loads += 1 }
    }
    await access.entered.wait()
    task.cancel()
    access.release.open()
    await task.value
    #expect(loads == 0)
    #expect(access.targets == ["/apps/urgit/api/repository/aero/files?ref=refs%2Fheads%2Fmain"])
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeFileSplitsTextAndClassifiesBinary() async throws {
    let client = UrgitClient(ForgeStageAccess(scene: .file))
    let name = try #require(RepositoryName("aero"))
    let main = try #require(RefName.branch("main"))
    let swift = try #require(FilePath("Sources/App/Main.swift"))
    let loaded = await loadFile(client, name, swift, at: .ref(main))
    guard case let .loaded(.text(lines, omitted))? = loaded else {
        Issue.record("Expected text, got \(String(describing: loaded))")
        return
    }
    #expect(lines.count == 60)
    #expect(omitted == 0)
    #expect(lines.first == "import AeroKit")
    #expect(lines.last == "}")
    let png = try #require(FilePath("assets/café.png"))
    #expect(await loadFile(client, name, png, at: .ref(main)) == .loaded(.binary(byteCount: 8)))
    let missing = try #require(FilePath("nope.txt"))
    #expect(await loadFile(client, name, missing, at: .ref(main)) == .failed(.gone(message: "not found")))
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeFileStopsWhenCancelledBeforeTheReply() async throws {
    let name = try #require(RepositoryName("aero"))
    let main = try #require(RefName.branch("main"))
    let swift = try #require(FilePath("Sources/App/Main.swift"))
    let body = ForgeTestAccess.json(ForgeFixtures.mainSwift)
    let control = ForgeTestAccess(responses: [body])
    var controlLoads: [Loadable<FileDisplay>] = []
    await ForgeLoader.file(client: UrgitClient(control), repo: name, path: swift, at: .ref(main)) { controlLoads.append($0) }
    #expect(controlLoads.count == 1)
    guard case let .loaded(.text(lines, _))? = controlLoads.first else {
        Issue.record("Expected text, got \(String(describing: controlLoads.first))")
        return
    }
    #expect(lines.count == 60)

    let access = ForgeTestAccess(responses: [body], pauses: true)
    var loads = 0
    let task = Task {
        await ForgeLoader.file(client: UrgitClient(access), repo: name, path: swift, at: .ref(main)) { _ in loads += 1 }
    }
    await access.entered.wait()
    task.cancel()
    access.release.open()
    await task.value
    #expect(loads == 0)
    #expect(access.targets == ["/apps/urgit/api/repository/aero/file/Sources/App/Main.swift?ref=refs%2Fheads%2Fmain"])
}

@MainActor private func loadTree(_ client: UrgitClient, _ repo: RepositoryName, at revision: GitRevision) async -> Loadable<FileTree>? {
    var loaded: Loadable<FileTree>?
    await ForgeLoader.tree(client: client, repo: repo, at: revision) { loaded = $0 }
    return loaded
}

@MainActor private func loadFile(_ client: UrgitClient, _ repo: RepositoryName, _ path: FilePath, at revision: GitRevision) async -> Loadable<FileDisplay>? {
    var loaded: Loadable<FileDisplay>?
    await ForgeLoader.file(client: client, repo: repo, path: path, at: revision) { loaded = $0 }
    return loaded
}

@Test(.timeLimit(.minutes(1)))
func fileDisplaySplitsOnLineFeedsAndDropsCarriageReturns() {
    #expect(FileDisplay(.text("a\r\nb\r\n")) == .text(lines: ["a", "b"], omitted: 0))
    #expect(FileDisplay(.text("a\nb")) == .text(lines: ["a", "b"], omitted: 0))
    #expect(FileDisplay(.text("")) == .text(lines: [], omitted: 0))
    #expect(FileDisplay(.text("\n")) == .text(lines: [""], omitted: 0))
    #expect(FileDisplay(.text("x\n\ny\n")) == .text(lines: ["x", "", "y"], omitted: 0))
    #expect(FileDisplay(.text("a\r")) == .text(lines: ["a\r"], omitted: 0))
    #expect(FileDisplay(.text("a\r\n")) == .text(lines: ["a"], omitted: 0))
    #expect(FileDisplay(TextLines("a\nb\n")) == FileDisplay(.text("a\nb\n")))
    #expect(FileDisplay(.binary(Data([0, 1, 2]))) == .binary(byteCount: 3))
}

@Test(.timeLimit(.minutes(1)))
func fileDisplayCapsLongFilesAndCountsTheRest() {
    let display = FileDisplay(.text(String(repeating: "l\n", count: FileDisplay.lineCap + 7)))
    guard case let .text(lines, omitted) = display else {
        Issue.record("Expected text")
        return
    }
    #expect(lines.count == FileDisplay.lineCap)
    #expect(omitted == 7)
}

@Test(.timeLimit(.minutes(1)))
func forgeProblemMapsUrgitAndAeroErrors() throws {
    let main = try #require(GitOID(String(repeating: "a", count: 40)))
    let other = try #require(GitOID(String(repeating: "b", count: 40)))
    #expect(ForgeProblem(UrgitError.rejected(status: 404, message: "repository not found")) == .gone(message: "repository not found"))
    #expect(ForgeProblem(UrgitError.rejected(status: 422, message: "offset too large")) == .rejected(message: "offset too large"))
    #expect(ForgeProblem(UrgitError.unexpectedStatus(500)) == .notUrgit(status: 500))
    #expect(ForgeProblem(UrgitError.malformed(status: 200, path: "$.files[2].size", reason: "expected non-negative integer")) == .malformed(path: "$.files[2].size"))
    #expect(ForgeProblem(UrgitError.wrongCommit(requested: .git(main), received: .git(other))) == .malformed(path: "$.commit"))
    #expect(ForgeProblem(AeroError.unauthorized) == .signedOut)
    #expect(ForgeProblem(AeroError.closed) == .transport)
    #expect(ForgeProblem(AeroError.http(status: 502, body: "")) == .transport)
    #expect(ForgeProblem(CancellationError()) == .transport)
    #expect(ForgeProblem.notUrgit(status: 500).offersWeb)
    #expect(ForgeProblem.malformed(path: "$").offersWeb)
    #expect(!ForgeProblem.gone(message: "").offersWeb)
    #expect(!ForgeProblem.transport.offersWeb)
    #expect(ForgeProblem.gone(message: "repository not found").message == "repository not found")
}

@Test(.timeLimit(.minutes(1)))
func forgeScreenStateStartsAtTheRepositoryList() {
    let state = ForgeScreenState()
    #expect(state.repos == .loading)
    #expect(state.stack.isEmpty)
    #expect(state.stack.top == nil)
    #expect(state.stack.repo == nil)
    #expect(state.stack.file == nil)
    #expect(state.stack.commit == nil)
    #expect(state.stack.repository == nil)
    #expect(state.stack.routes.isEmpty)
    #expect(state.stack.backTitle == "Forge")
    #expect(ReposState.loaded([]).cards == [])
    #expect(ReposState.loading.cards == nil)
    #expect(Loadable<Int>.refreshing(3).value == 3)
    #expect(Loadable<Int>.failed(.transport).value == nil)
}

@MainActor private final class ForgeFlowScreen {
    var repos: ReposState
    var attempt = 0

    init(repos: ReposState) {
        self.repos = repos
    }

    func flow(client: UrgitClient) -> ForgeReposFlow {
        ForgeReposFlow(
            client: client,
            repos: Binding(get: { self.repos }, set: { self.repos = $0 }),
            attempt: Binding(get: { self.attempt }, set: { self.attempt = $0 })
        )
    }
}

@MainActor final class ForgeTestGate {
    private var opened = false
    private var waiters: [UUID: CheckedContinuation<Void, Never>] = [:]

    func wait() async {
        if opened { return }
        let token = UUID()
        await withCheckedContinuation { waiters[token] = $0 }
    }

    func open() {
        opened = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending.values { waiter.resume() }
    }
}

@MainActor final class ForgeTestAccess: ShipAccess {
    let entered = ForgeTestGate()
    let release = ForgeTestGate()
    private(set) var targets: [String] = []
    private var responses: [ShipResponse]
    private let error: (any Error)?
    private let pauses: Bool

    init(responses: [ShipResponse] = [], error: (any Error)? = nil, pauses: Bool = false) {
        self.responses = responses
        self.error = error
        self.pauses = pauses
    }

    static func json(_ text: String, status: Int = 200) -> ShipResponse {
        ShipResponse(status: status, contentType: "application/json", body: Data(text.utf8))
    }

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse {
        targets.append(route.target)
        if pauses {
            entered.open()
            await release.wait()
        }
        if let error { throw error }
        guard !responses.isEmpty else { throw AeroError.closed }
        return responses.removeFirst()
    }

    func scry(app: Term, path: ShipPath) async throws -> JSONValue { throw AeroError.closed }
    func fetchJSON(path: ShipPath) async throws -> JSONValue { throw AeroError.closed }
    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription { throw AeroError.closed }
    func unsubscribe(_ subscription: Subscription) async throws { throw AeroError.closed }
}

@Test(.timeLimit(.minutes(1)))
func forgeRepoStateSwitchesRefAndReloadsWhatIsShowing() async throws {
    let repository = try await UrgitClient(ForgeStageAccess(scene: .repos)).repository(try #require(RepositoryName("aero")))
    let feature = try #require(RefName.branch("feat/x"))
    let tag = try #require(RefName("refs/tags/v0.9.0"))
    let tree = FileTree(try await UrgitClient(ForgeStageAccess(scene: .repo)).files(repository.name, at: .ref(repository.head)))
    var repo = RepoState(repository: repository, revision: .ref(repository.head))
    repo.land(.loaded(tree))
    repo.choosingRef = true
    repo.switchRef(feature)
    #expect(repo.revision == .ref(feature))
    #expect(repo.tree == .loading)
    #expect(repo.readme == .none)
    #expect(repo.history == .idle)
    #expect(!repo.choosingRef)
    #expect(repo.directory == .root)

    var browsing = RepoState(repository: repository, revision: .ref(repository.head))
    browsing.land(.loaded(tree))
    browsing.move(to: try #require(DirectoryPath("Sources/App")))
    browsing.select(.history)
    browsing.history = .empty
    browsing.switchRef(tag)
    #expect(browsing.revision == .ref(tag))
    #expect(browsing.tab == .history)
    #expect(browsing.history == .loading)
    #expect(browsing.tree == .loading)
    #expect(browsing.directory == (try #require(DirectoryPath("Sources/App"))))

    var same = RepoState(repository: repository, revision: .ref(repository.head))
    same.land(.loaded(tree))
    same.choosingRef = true
    same.switchRef(repository.head)
    #expect(same.tree == .loaded(tree))
    #expect(same.readme == .loading(try #require(FilePath("README.md"))))
    #expect(!same.choosingRef)
}

@Test(.timeLimit(.minutes(1)))
func forgeHistoryReloadsWhenABranchGivesWayToATagOfTheSameName() async throws {
    let repository = try await UrgitClient(ForgeStageAccess(scene: .repos)).repository(try #require(RepositoryName("aero")))
    let branch = try #require(RefName.branch("v0.9.0"))
    let tag = try #require(RefName("refs/tags/v0.9.0"))
    let route = ForgeRoute.repo(repository.name)
    let page = try await UrgitClient(ForgeStageAccess(scene: .history)).commits(repository.name, at: .ref(repository.head))
    let branchHistory = HistoryState(page)
    #expect(branchHistory != .empty)
    var repo = RepoState(repository: repository, revision: .ref(branch))
    repo.select(.history)
    let loadingBranch = HistoryLoadKey(route: route, revision: repo.revision, attempt: 0, history: repo.history)
    repo.switchRef(tag)
    #expect(repo.history == .loading)
    #expect(HistoryLoadKey(route: route, revision: repo.revision, attempt: 0, history: repo.history) != loadingBranch)
    repo.landHistory(branchHistory, for: .ref(branch))
    #expect(repo.history == .loading)
    repo.landHistory(.empty, for: .ref(tag))
    #expect(repo.history == .empty)
    repo.landHistory(branchHistory, for: .ref(tag))
    #expect(repo.history == .empty)
}

@Test(.timeLimit(.minutes(1)))
func forgeRepoStateLandsATreeAndFindsTheReadmeAtTheCurrentFolder() async throws {
    let repository = try await UrgitClient(ForgeStageAccess(scene: .repos)).repository(try #require(RepositoryName("aero")))
    let tree = FileTree(try await UrgitClient(ForgeStageAccess(scene: .repo)).files(repository.name, at: .ref(repository.head)))
    let readme = try #require(FilePath("README.md"))
    let docs = try #require(DirectoryPath("docs"))
    let app = try #require(DirectoryPath("Sources/App"))
    var repo = RepoState(repository: repository, revision: .ref(repository.head))
    #expect(repo.readme == .none)
    repo.land(.loaded(tree))
    #expect(repo.readme == .loading(readme))
    #expect(repo.readme.path == readme)
    let display = try #require(ReadmeDisplay(path: readme, blob: .text("# aero\n\nHello.\n")))
    repo.readme = .loaded(display)
    repo.move(to: docs)
    #expect(repo.directory == docs)
    #expect(repo.readme == .none)
    repo.move(to: .root)
    #expect(repo.readme == .loading(readme))
    repo.readme = .failed(readme, .transport)
    repo.retryReadme()
    #expect(repo.readme == .loading(readme))
    repo.move(to: app)
    #expect(repo.readme == .none)
    repo.retryReadme()
    #expect(repo.readme == .none)

    var missing = RepoState(repository: repository, revision: .ref(repository.head))
    missing.move(to: try #require(DirectoryPath("gone")))
    missing.land(.loaded(tree))
    #expect(missing.directory == .root)
    #expect(missing.readme == .loading(readme))
    var failed = RepoState(repository: repository, revision: .ref(repository.head))
    failed.move(to: docs)
    failed.land(.failed(.transport))
    #expect(failed.tree == .failed(.transport))
    #expect(failed.directory == docs)
    #expect(failed.readme == .none)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeRefListPutsTheDefaultFirstMarksTheCurrentRefAndSearchesPastEight() async throws {
    let client = UrgitClient(ForgeStageAccess(scene: .repos))
    let repository = try await client.repository(try #require(RepositoryName("aero")))
    let feature = try #require(RefName.branch("feat/x"))
    let list = RefList(repository, revision: .ref(feature))
    checkBranchChoices(list)
    let byTag = RefList(repository, revision: .ref(try #require(RefName("refs/tags/v0.9.0"))))
    #expect(byTag.tags.map(\.isCurrent) == [false, true])
    #expect(byTag.branches.allSatisfy { !$0.isCurrent })
    let byCommit = RefList(repository, revision: .commit(try #require(GitOID(ForgeFixtures.routesOID))))
    #expect(byCommit.branches.allSatisfy { !$0.isCurrent })
    checkRefSearch(list)

    let scratch = try await client.repository(try #require(RepositoryName("scratch")))
    let none = RefList(scratch, revision: .ref(scratch.head))
    #expect(none.isEmpty)
    #expect(none.branches.isEmpty)

    try await checkCrowdedRefList(repository.name)
}

private func checkBranchChoices(_ list: RefList) {
    let names: [([String], [String])] = [
        (list.branches.map(\.name.short), ["main", "docs", "feat/x"]),
        (list.tags.map(\.name.short), ["v1.0.0", "v0.9.0"]),
    ]
    for (actual, expected) in names {
        #expect(actual == expected)
    }
    let flags: [([Bool], [Bool])] = [
        (list.branches.map(\.isDefault), [true, false, false]),
        (list.branches.map(\.isCurrent), [false, false, true]),
    ]
    for (actual, expected) in flags {
        #expect(actual == expected)
    }
    #expect(list.tags.allSatisfy { !$0.isDefault && !$0.isCurrent })
    #expect(list.count == 5)
    #expect(!list.needsSearch)
    #expect(!list.isEmpty)
}

private func checkRefSearch(_ list: RefList) {
    let versions = list.filtered("V0")
    let tags = versions.tags.map(\.name.short)
    #expect(tags == ["v0.9.0"])
    #expect(versions.branches.isEmpty)
    #expect(list.filtered("  ") == list)
    let matches = list.filtered("x").branches.map(\.name.short)
    #expect(matches == ["feat/x"])
    #expect(list.filtered("zzz").isEmpty)
}

@MainActor private func checkCrowdedRefList(_ name: RepositoryName) async throws {
    let extra = (1...6).map { index in
        "{\"name\": \"refs/heads/topic-\(index)\", \"oid\": \"\(ForgeFixtures.featureOID)\", \"targetOid\": \"\(ForgeFixtures.featureOID)\", \"clayRevision\": 0},"
    }.joined()
    let wide = ForgeFixtures.aero
        .replacingOccurrences(of: "\"refs\": [", with: "\"refs\": [\(extra)")
        .replacingOccurrences(of: "\"branchCount\": 3", with: "\"branchCount\": 9")
    let many = try await UrgitClient(ForgeTestAccess(responses: [ForgeTestAccess.json(wide)])).repository(name)
    let crowded = RefList(many, revision: .ref(many.head))
    #expect(crowded.count == 11)
    #expect(crowded.needsSearch)
    #expect(crowded.branches.first?.name == many.head)
    #expect(crowded.filtered("topic").count == 6)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeReadmeLoaderRendersMarkdownAndLeavesBinaryOut() async throws {
    let client = UrgitClient(ForgeStageAccess(scene: .repo))
    let name = try #require(RepositoryName("aero"))
    let main = try #require(RefName.branch("main"))
    let readme = try #require(FilePath("README.md"))
    var loaded: ReadmeState?
    await ForgeLoader.readme(client: client, repo: name, path: readme, at: .ref(main)) { loaded = $0 }
    guard case let .loaded(display)? = loaded else {
        Issue.record("Expected a rendered README, got \(String(describing: loaded))")
        return
    }
    #expect(display.path == readme)
    #expect(display.blocks.first == .heading(level: 1, text: "aero"))
    #expect(display.blocks.count == MarkdownBlocks.Limits.readme.blocks)
    #expect(display.truncated)

    let png = try #require(FilePath("assets/café.png"))
    var binary: ReadmeState?
    await ForgeLoader.readme(client: client, repo: name, path: png, at: .ref(main)) { binary = $0 }
    #expect(binary == ReadmeState.none)

    let missing = try #require(FilePath("nope.md"))
    var gone: ReadmeState?
    await ForgeLoader.readme(client: client, repo: name, path: missing, at: .ref(main)) { gone = $0 }
    #expect(gone == .failed(missing, .gone(message: "not found")))

    let access = ForgeTestAccess(responses: [ForgeTestAccess.json(ForgeFixtures.readmeFile)], pauses: true)
    var loads = 0
    let task = Task {
        await ForgeLoader.readme(client: UrgitClient(access), repo: name, path: readme, at: .ref(main)) { _ in loads += 1 }
    }
    await access.entered.wait()
    task.cancel()
    access.release.open()
    await task.value
    #expect(loads == 0)
    #expect(access.targets == ["/apps/urgit/api/repository/aero/file/README.md?ref=refs%2Fheads%2Fmain"])
}

@Test(.timeLimit(.minutes(1)))
func readmeDisplayBoundsTheMarkdownAndSkipsWhatIsNotText() throws {
    let path = try #require(FilePath("README.md"))
    let short = try #require(ReadmeDisplay(path: path, blob: .text("# Title\n\nOne line.\n")))
    #expect(short.blocks == [.heading(level: 1, text: "Title"), .paragraph("One line.")])
    #expect(!short.truncated)
    let long = try #require(ReadmeDisplay(path: path, blob: .text((1...60).map { "Line \($0)" }.joined(separator: "\n\n"))))
    #expect(long.blocks.count == 40)
    #expect(long.truncated)
    #expect(ReadmeDisplay(path: path, blob: .binary(ForgeFixtures.pngSignature)) == nil)
    #expect(ReadmeDisplay(path: path, blob: .text("")) == nil)
    #expect(ReadmeDisplay(path: path, blob: .text("\n\n")) == nil)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeRepoCardMetaNamesVisibilityDefaultBranchAndOtherOwners() async throws {
    let state = await ForgeLoader.repos(client: UrgitClient(ForgeStageAccess(scene: .repos)))
    let cards = try #require(state.cards)
    let zod = try #require(Ship("~zod"))
    let nec = try #require(Ship("~nec"))
    #expect(cards[0].meta(ship: zod) == ["Public", "main"])
    #expect(cards[0].meta(ship: nec) == ["Public", "main", "~zod"])
    #expect(cards[2].meta(ship: zod) == ["Private", "main"])
    #expect(cards[0].owner == zod)
    #expect(cards[0].spoken(ship: nec, now: ForgeStage.now) == "aero, Native Urbit client for iPhone, Public, main, ~zod")
    let landed = RepoCard(cards[2].repository, answer: .success(try await UrgitClient(ForgeStageAccess(scene: .repos)).files(cards[2].name, at: .ref(cards[2].head))))
    #expect(landed.spoken(ship: zod, now: ForgeStage.now) == "seer, Spaced repetition on your ship, Private, main, Grade cards in place, 1 d")
    #expect(cards[1].spoken(ship: zod, now: ForgeStage.now) == "scratch, Public, main")
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeRepoCardShortensTheHashInItsLastSubject() async throws {
    let state = await ForgeLoader.repos(client: UrgitClient(ForgeStageAccess(scene: .repos)))
    let seer = try #require(state.cards?[2])
    let synced = ForgeFixtures.seerFiles.replacingOccurrences(
        of: "Grade cards in place", with: "sync from dister %lift 0vb.8ivkc.j8dj1.aoka3.7mcsr.tq18d.prnh1.4lh7h.dadnr.f2oj9.lided"
    )
    let listing = try await UrgitClient(ForgeTestAccess(responses: [ForgeTestAccess.json(synced)])).files(seer.name, at: .ref(seer.head))
    let card = RepoCard(seer.repository, answer: .success(listing))
    #expect(card.lastSubject == "sync from dister %lift 0vb.8ivkc…")
    let zod = try #require(Ship("~zod"))
    #expect(card.spoken(ship: zod, now: ForgeStage.now) == "seer, Spaced repetition on your ship, Private, main, sync from dister %lift 0vb.8ivkc…, 1 d")
}
