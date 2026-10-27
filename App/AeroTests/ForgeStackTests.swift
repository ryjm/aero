import Foundation
import Testing
@testable import Aero
@testable import AeroKit
@testable import UrgitKit

enum ForgeStackShape: CaseIterable, Sendable {
    case empty
    case repo
    case file
    case commit
    case commitDiff
    case fileCommit
    case fileCommitDiff
    case branches
    case compare
}

private func aero() async throws -> Repository {
    try await UrgitClient(ForgeStageAccess(scene: .repos)).repository(try #require(RepositoryName("aero")))
}

private func routesID() throws -> CommitID {
    .git(try #require(GitOID(ForgeFixtures.routesOID)))
}

private func mergeID() throws -> CommitID {
    .git(try #require(GitOID(ForgeFixtures.mergeOID)))
}

private func mainSwift() throws -> FilePath {
    try #require(FilePath("Sources/App/Main.swift"))
}

private func routesPath() throws -> FilePath {
    try #require(FilePath("Sources/Kit/Routes.swift"))
}

private func routesDisplay() async throws -> CommitDisplay {
    let name = try #require(RepositoryName("aero"))
    return CommitDisplay(try await UrgitClient(ForgeStageAccess(scene: .commit)).commit(name, try routesID()))
}

private func stack(_ shape: ForgeStackShape) async throws -> ForgeStack {
    var stack = ForgeStack()
    guard shape != .empty else { return stack }
    let repository = try await aero()
    stack.openRepo(repository, at: .ref(repository.head))
    switch shape {
    case .file, .fileCommit, .fileCommitDiff:
        stack.openFile(try mainSwift())
    case .branches, .compare:
        stack.openBranches()
    case .empty, .repo, .commit, .commitDiff:
        break
    }
    if shape == .compare {
        stack.openCompare(base: repository.head, head: try #require(RefName.branch("docs")))
    }
    switch shape {
    case .commit, .commitDiff, .fileCommit, .fileCommitDiff:
        stack.openCommit(try routesID())
        let display = try await routesDisplay()
        stack.update(route: .commit(repository.name, try routesID())) { $0.commit?.detail = .loaded(display) }
    case .empty, .repo, .file, .branches, .compare:
        break
    }
    switch shape {
    case .commitDiff, .fileCommitDiff:
        stack.openDiff(try routesPath())
    case .empty, .repo, .file, .commit, .fileCommit, .branches, .compare:
        break
    }
    return stack
}

@Test(.timeLimit(.minutes(1)), arguments: ForgeStackShape.allCases)
func forgeStackAcceptsEachTransitionOnlyFromItsPredecessor(shape: ForgeStackShape) async throws {
    let repository = try await aero()
    let before = try await stack(shape)
    var opened = before
    #expect(opened.openRepo(repository, at: .ref(repository.head)) == (shape == .empty))
    var filed = before
    #expect(filed.openFile(try mainSwift()) == (shape == .repo))
    var committed = before
    #expect(committed.openCommit(try routesID()) == (shape == .repo || shape == .file || shape == .compare))
    var diffed = before
    #expect(diffed.openDiff(try routesPath()) == (shape == .commit || shape == .fileCommit))
    var entered = before
    #expect(entered.enter(try #require(DirectoryPath("Sources"))) == (shape == .repo))
    var listed = before
    #expect(listed.openBranches() == (shape == .repo))
    var compared = before
    #expect(compared.openCompare(base: repository.head, head: try #require(RefName.branch("feat/x"))) == (shape == .branches))
    for (candidate, accepted) in [
        (opened, shape == .empty), (filed, shape == .repo), (committed, shape == .repo || shape == .file || shape == .compare),
        (diffed, shape == .commit || shape == .fileCommit), (entered, shape == .repo), (listed, shape == .repo), (compared, shape == .branches),
    ] {
        if accepted {
            #expect(candidate != before)
        } else {
            #expect(candidate == before)
        }
    }
    #expect(before.routes == before.levels.map(\.route))
    #expect(before.top?.route == before.routes.last)
    #expect(before.isEmpty == (shape == .empty))
    #expect(before.repository == (shape == .empty ? nil : repository.name))
}

@Test(.timeLimit(.minutes(1)))
func forgeStackRefusesADiffTheCommitDoesNotHold() async throws {
    let repository = try await aero()
    var stack = ForgeStack()
    stack.openRepo(repository, at: .ref(repository.head))
    stack.openCommit(try routesID())
    let unloaded = stack.openDiff(try routesPath())
    #expect(!unloaded)
    #expect(stack.routes.count == 2)
    let display = try await routesDisplay()
    stack.update(route: .commit(repository.name, try routesID())) { $0.commit?.detail = .loaded(display) }
    let unlisted = stack.openDiff(try mainSwift())
    #expect(!unlisted)
    #expect(stack.routes.count == 2)
    let opened = stack.openDiff(try routesPath())
    #expect(opened)
    #expect(stack.top?.route == .diff(repository.name, try routesID(), try routesPath()))
}

@Test(.timeLimit(.minutes(1)))
func forgeStackWalksFromTheRepositoryToADiffAndBack() async throws {
    let repository = try await aero()
    let routes = try routesID()
    var stack = ForgeStack()
    #expect(stack.backTitle == "Forge")
    stack.pop()
    #expect(stack == ForgeStack())
    stack.openRepo(repository, at: .ref(repository.head))
    #expect(stack.backTitle == "Forge")
    #expect(stack.repo?.directory == .root)
    #expect(stack.repo?.tab == .code)
    #expect(stack.repo?.tree == .loading)
    #expect(stack.repo?.history == .idle)
    stack.openCommit(routes)
    #expect(stack.backTitle == "aero")
    #expect(stack.commit?.id == routes)
    #expect(stack.commit?.detail == .loading)
    let display = try await routesDisplay()
    stack.update(route: .commit(repository.name, routes)) { $0.commit?.detail = .loaded(display) }
    stack.openDiff(try routesPath())
    #expect(stack.backTitle == "0707070")
    #expect(stack.routes == [.repo(repository.name), .commit(repository.name, routes), .diff(repository.name, routes, try routesPath())])
    stack.pop()
    #expect(stack.top?.route == .commit(repository.name, routes))
    #expect(stack.commit?.detail == .loaded(display))
    stack.pop()
    #expect(stack.top?.route == .repo(repository.name))
    #expect(stack.commit == nil)
    stack.pop()
    #expect(stack.isEmpty)
    #expect(stack.repo == nil)
}

@Test(.timeLimit(.minutes(1)))
func forgeStackWalksThroughAFolderAndAFileToADiffAndBack() async throws {
    let repository = try await aero()
    let routes = try routesID()
    let sources = try #require(DirectoryPath("Sources"))
    let app = try #require(DirectoryPath("Sources/App"))
    var stack = ForgeStack()
    stack.openRepo(repository, at: .ref(repository.head))
    stack.enter(sources)
    #expect(stack.backTitle == "aero")
    #expect(stack.repo?.directory == sources)
    stack.enter(app)
    #expect(stack.backTitle == "Sources")
    stack.openFile(try mainSwift())
    #expect(stack.backTitle == "App")
    #expect(stack.file?.path == (try mainSwift()))
    #expect(stack.file?.revision == .ref(repository.head))
    #expect(stack.file?.body == .loading)
    #expect(stack.file?.blame == .off)
    #expect(stack.repo?.directory == app)
    stack.openCommit(routes)
    #expect(stack.backTitle == "Main.swift")
    let display = try await routesDisplay()
    stack.update(route: .commit(repository.name, routes)) { $0.commit?.detail = .loaded(display) }
    stack.openDiff(try routesPath())
    #expect(stack.backTitle == "0707070")
    #expect(stack.routes == [
        .repo(repository.name), .file(repository.name, try mainSwift()), .commit(repository.name, routes),
        .diff(repository.name, routes, try routesPath()),
    ])
    stack.pop()
    #expect(stack.backTitle == "Main.swift")
    stack.pop()
    #expect(stack.backTitle == "App")
    #expect(stack.top?.route == .file(repository.name, try mainSwift()))
    stack.pop()
    #expect(stack.top?.route == .repo(repository.name))
    #expect(stack.repo?.directory == app)
    #expect(stack.backTitle == "Sources")
    stack.pop()
    #expect(stack.repo?.directory == sources)
    #expect(stack.backTitle == "aero")
    stack.pop()
    #expect(stack.repo?.directory == .root)
    #expect(stack.backTitle == "Forge")
    #expect(stack.top?.route == .repo(repository.name))
    stack.pop()
    #expect(stack.isEmpty)
    stack.pop()
    #expect(stack.isEmpty)
}

@Test(.timeLimit(.minutes(1)))
func forgeStackFileWithoutAFolderBacksToTheRepository() async throws {
    let repository = try await aero()
    let readme = try #require(FilePath("README.md"))
    var stack = ForgeStack()
    stack.openRepo(repository, at: .ref(repository.head))
    stack.openFile(readme)
    #expect(stack.backTitle == "aero")
    stack.pop()
    #expect(stack.top?.route == .repo(repository.name))
    stack.update(route: .repo(repository.name)) { $0.repo?.select(.history) }
    stack.enter(try #require(DirectoryPath("Sources")))
    stack.openCommit(try routesID())
    #expect(stack.backTitle == "aero")
}

@Test(.timeLimit(.minutes(1)))
func forgeStackBacksOutOfHistoryInOneStep() async throws {
    let repository = try await aero()
    let sources = try #require(DirectoryPath("Sources"))
    let app = try #require(DirectoryPath("Sources/App"))
    var stack = ForgeStack()
    stack.openRepo(repository, at: .ref(repository.head))
    stack.enter(app)
    #expect(stack.backTitle == "Sources")
    stack.update(route: .repo(repository.name)) { $0.repo?.select(.history) }
    #expect(stack.backTitle == "Forge")
    stack.openCommit(try routesID())
    #expect(stack.backTitle == "aero")
    stack.pop()
    #expect(stack.top?.route == .repo(repository.name))
    #expect(stack.repo?.tab == .history)
    #expect(stack.repo?.directory == app)
    #expect(stack.backTitle == "Forge")
    stack.pop()
    #expect(stack.isEmpty)

    var code = ForgeStack()
    code.openRepo(repository, at: .ref(repository.head))
    code.enter(app)
    code.update(route: .repo(repository.name)) { $0.repo?.select(.history) }
    code.update(route: .repo(repository.name)) { $0.repo?.select(.code) }
    #expect(code.backTitle == "Sources")
    code.pop()
    #expect(code.repo?.directory == sources)
    #expect(code.routes == [.repo(repository.name)])
}

@Test(.timeLimit(.minutes(1)))
func forgeStackUpdatesOnlyTheLevelWithThatRoute() async throws {
    let repository = try await aero()
    let tree = FileTree(try await UrgitClient(ForgeStageAccess(scene: .repo)).files(repository.name, at: .ref(repository.head)))
    var stack = ForgeStack()
    stack.openRepo(repository, at: .ref(repository.head))
    stack.openFile(try mainSwift())
    let treeWritten = stack.update(route: .repo(repository.name)) { $0.repo?.tree = .loaded(tree) }
    #expect(treeWritten)
    #expect(stack.repo?.tree == .loaded(tree))
    #expect(stack.file?.body == .loading)
    let bodyWritten = stack.update(route: .file(repository.name, try mainSwift())) { $0.file?.body = .loaded(.notLoaded) }
    #expect(bodyWritten)
    #expect(stack.file?.body == .loaded(.notLoaded))
    let before = stack
    var touched = false
    let otherFile = stack.update(route: .file(repository.name, try routesPath())) { _ in touched = true }
    let otherRepo = stack.update(route: .repo(try #require(RepositoryName("seer")))) { _ in touched = true }
    let absentCommit = stack.update(route: .commit(repository.name, try routesID())) { _ in touched = true }
    #expect(!otherFile)
    #expect(!otherRepo)
    #expect(!absentCommit)
    #expect(!touched)
    #expect(stack == before)
    stack.update(route: .file(repository.name, try mainSwift())) { $0.repo?.tree = .loading }
    #expect(stack.repo?.tree == .loaded(tree))
}

@Test(.timeLimit(.minutes(1)))
func forgeStackIgnoresALateUpdateForAPoppedCommit() async throws {
    let repository = try await aero()
    var stack = ForgeStack()
    stack.openRepo(repository, at: .ref(repository.head))
    stack.openCommit(try routesID())
    stack.pop()
    stack.openCommit(try mergeID())
    let display = try await routesDisplay()
    let late = stack.update(route: .commit(repository.name, try routesID())) { $0.commit?.detail = .loaded(display) }
    #expect(!late)
    #expect(stack.commit?.id == (try mergeID()))
    #expect(stack.commit?.detail == .loading)
    #expect(stack.routes == [.repo(repository.name), .commit(repository.name, try mergeID())])
}

@Test(.timeLimit(.minutes(1)))
func forgeRepoStateOpensHistoryOnceFromIdle() async throws {
    let repository = try await aero()
    var repo = RepoState(repository: repository, revision: .ref(repository.head))
    repo.select(.code)
    #expect(repo.history == .idle)
    repo.select(.history)
    #expect(repo.tab == .history)
    #expect(repo.history == .loading)
    repo.history = .empty
    repo.select(.code)
    repo.select(.history)
    #expect(repo.history == .empty)
    #expect(ForgeTab.allCases == [.code, .history])
    #expect(ForgeTab.history.title == "History")
}

@Test(.timeLimit(.minutes(1)))
func forgeLevelTitlesNameTheCommitAndTheDiffFile() async throws {
    let repository = try await aero()
    #expect(try routesID().label == "0707070")
    #expect(CommitID.clay(try #require(ClayRevision(12))).label == "r12")
    let commit = ForgeLevel.commit(CommitState(repository: repository.name, id: try routesID()))
    #expect(commit.title == "0707070")
    #expect(commit.repo == nil)
    #expect(commit.file == nil)
    #expect(commit.commit?.id == (try routesID()))
    let diff = ForgeLevel.diff(DiffState(repository: repository.name, commit: try routesID(), path: try routesPath()))
    #expect(diff.title == "Routes.swift")
    #expect(diff.route == .diff(repository.name, try routesID(), try routesPath()))
    #expect(diff.diff?.path == (try routesPath()))
    var level = ForgeLevel.file(FileState(repository: repository.name, path: try mainSwift(), revision: .ref(repository.head)))
    level.repo?.tab = .history
    #expect(level.repo == nil)
    level.file?.blame = .loading
    #expect(level.file?.blame == .loading)
    #expect(level.title == "Main.swift")
}

@Test(.timeLimit(.minutes(1)))
func forgeStackFollowsTheReadmeThroughFoldersAndRefs() async throws {
    let repository = try await aero()
    let tree = FileTree(try await UrgitClient(ForgeStageAccess(scene: .repo)).files(repository.name, at: .ref(repository.head)))
    let readme = try #require(FilePath("README.md"))
    let sources = try #require(DirectoryPath("Sources"))
    let feature = try #require(RefName.branch("feat/x"))
    var stack = ForgeStack()
    stack.openRepo(repository, at: .ref(repository.head))
    #expect(stack.repo?.readme == ReadmeState.none)
    #expect(stack.repo?.choosingRef == false)
    stack.update(route: .repo(repository.name)) { $0.repo?.land(.loaded(tree)) }
    #expect(stack.repo?.readme == .loading(readme))
    stack.enter(sources)
    #expect(stack.repo?.readme == ReadmeState.none)
    stack.pop()
    #expect(stack.repo?.directory == .root)
    #expect(stack.repo?.readme == .loading(readme))
    stack.update(route: .repo(repository.name)) { $0.repo?.switchRef(feature) }
    #expect(stack.repo?.revision == .ref(feature))
    #expect(stack.repo?.tree == .loading)
    #expect(stack.repo?.readme == ReadmeState.none)
    #expect(stack.routes == [.repo(repository.name)])
    #expect(stack.backTitle == "Forge")
    stack.openFile(readme)
    #expect(stack.file?.revision == .ref(feature))
}
