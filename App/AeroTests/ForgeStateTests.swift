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
func forgePathPushesEntersAndPopsInOrder() throws {
    let aero = try #require(RepositoryName("aero"))
    let file = try #require(FilePath("Sources/App/Main.swift"))
    var path = ForgePath()
    #expect(path.top == nil)
    #expect(path.isEmpty)
    #expect(path.backTitle == "Forge")
    path.pop()
    #expect(path == ForgePath())
    path.enter("Sources")
    #expect(path.directory.isEmpty)

    path.push(.repo(aero))
    #expect(path.top == .repo(aero))
    #expect(path.backTitle == "Forge")
    path.enter("Sources")
    #expect(path.directory == ["Sources"])
    #expect(path.backTitle == "aero")
    path.enter("App")
    #expect(path.backTitle == "Sources")

    path.push(.file(aero, file))
    #expect(path.top == .file(aero, file))
    #expect(path.directory == ["Sources", "App"])
    #expect(path.backTitle == "App")
    path.enter("Screens")
    #expect(path.directory == ["Sources", "App"])

    path.pop()
    #expect(path.top == .repo(aero))
    #expect(path.directory == ["Sources", "App"])
    path.pop()
    #expect(path.directory == ["Sources"])
    path.pop()
    #expect(path.directory.isEmpty)
    #expect(path.top == .repo(aero))
    #expect(path.backTitle == "Forge")
    path.pop()
    #expect(path.isEmpty)
    #expect(path.directory.isEmpty)
}

@Test(.timeLimit(.minutes(1)))
func forgePathFileWithoutFolderBacksToTheRepository() throws {
    let aero = try #require(RepositoryName("aero"))
    let readme = try #require(FilePath("README.md"))
    var path = ForgePath()
    path.push(.repo(aero))
    path.push(.file(aero, readme))
    #expect(path.backTitle == "aero")
    path.pop()
    #expect(path.top == .repo(aero))
    path.push(.file(aero, readme))
    path.push(.repo(aero))
    #expect(path.directory.isEmpty)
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
    #expect(state.repo == nil)
    #expect(state.file == nil)
    #expect(state.path.isEmpty)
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
