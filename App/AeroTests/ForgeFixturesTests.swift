import Foundation
import Testing
@testable import Aero
@testable import AeroKit
@testable import UrgitKit

@Test(.timeLimit(.minutes(1)))
func forgeFixtureRepositoriesDecode() async throws {
    let client = UrgitClient(ForgeStageAccess(scene: .repos))
    let repositories = try await client.repositories()
    #expect(repositories.map { $0.name.value } == ["aero", "scratch", "seer"])
    let aero = try #require(repositories.first)
    #expect(aero.branches.count == 3)
    #expect(aero.tags.count == 2)
    #expect(aero.pulls.count == 1)
    #expect(aero.issues.count == 1)
    #expect(aero.releases.count == 1)
    #expect(aero.headCommit?.hex == String(repeating: "a1", count: 20))
    if case let .bound(desk, branch, lastClay, lastGit) = aero.binding {
        #expect(desk == (try Term("aero")))
        #expect(branch == aero.head)
        #expect(lastClay == ClayRevision(1234))
        #expect(lastGit == aero.headCommit)
    } else {
        Issue.record("aero must be bound to a desk")
    }
    let scratch = repositories[1]
    #expect(scratch.refs.isEmpty)
    #expect(scratch.headCommit == nil)
    #expect(scratch.visibility == .public)
    let seer = repositories[2]
    #expect(seer.visibility == .private)
    #expect(seer.binding == .unbound)
    #expect(seer.branches.count == 1)
    #expect(try await client.repository(aero.name) == aero)
    #expect(try await client.repository(seer.name) == seer)
    #expect(try await client.repository(scratch.name) == scratch)
}

@Test(.timeLimit(.minutes(1)))
func forgeFixtureListingsDecode() async throws {
    let client = UrgitClient(ForgeStageAccess(scene: .repo))
    let aero = try #require(RepositoryName("aero"))
    let seer = try #require(RepositoryName("seer"))
    let main = try #require(RefName.branch("main"))
    let aeroListing = try await client.files(aero, at: .ref(main))
    #expect(aeroListing.files.count == 16)
    #expect(aeroListing.commit.hex == String(repeating: "a1", count: 20))
    #expect(aeroListing.files.contains { $0.path.segments == ["docs", "Read Me.md"] })
    #expect(aeroListing.files.contains { $0.path.segments == ["assets", "café.png"] })
    #expect(aeroListing.files.filter { $0.lastCommit == nil }.count == 2)
    let seerListing = try await client.files(seer, at: .ref(main))
    #expect(seerListing.files.count == 6)
    #expect(seerListing.files.allSatisfy { $0.lastCommit?.subject == "Grade cards in place" })
    let feature = try #require(RefName.branch("feat/x"))
    let featureListing = try await client.files(aero, at: .ref(feature))
    #expect(featureListing.commit.hex == ForgeFixtures.featureOID)
    #expect(featureListing.files.contains { $0.path.segments == ["NOTES.md"] })
    #expect(!aeroListing.files.contains { $0.path.segments == ["NOTES.md"] })
    let docs = try #require(RefName.branch("docs"))
    #expect(try await client.files(aero, at: .ref(docs)) == aeroListing)
    let release = try #require(RefName("refs/tags/v1.0.0"))
    #expect(try await client.files(aero, at: .ref(release)) == aeroListing)
    let first = try #require(RefName("refs/tags/v0.9.0"))
    let firstListing = try await client.files(aero, at: .ref(first))
    #expect(firstListing.commit.hex == ForgeFixtures.initialOID)
    #expect(firstListing.files.map { $0.path.segments.joined(separator: "/") } == ["README.md", "LICENSE"])
    await #expect(throws: UrgitError.rejected(status: 404, message: "not found")) {
        try await client.files(aero, at: .ref(try #require(RefName.branch("nope"))))
    }
}

@Test(.timeLimit(.minutes(1)))
func forgeFixtureReadmeDecodesAtEveryAeroRef() async throws {
    let client = UrgitClient(ForgeStageAccess(scene: .repo))
    let aero = try #require(RepositoryName("aero"))
    let readme = try #require(FilePath("README.md"))
    for ref in ["refs/heads/main", "refs/heads/feat/x", "refs/heads/docs", "refs/tags/v1.0.0", "refs/tags/v0.9.0"] {
        let content = try await client.file(aero, readme, at: .git(.ref(try #require(RefName(ref)))))
        #expect(content.blob == .text(ForgeFixtures.readme), "README at \(ref)")
    }
    let blocks = MarkdownBlocks(ForgeFixtures.readme, limits: MarkdownBlocks.Limits(blocks: 1_000, characters: 1_000_000))
    #expect(blocks.blocks.first == .heading(level: 1, text: "aero"))
    #expect(blocks.blocks.count > MarkdownBlocks.Limits.readme.blocks)
    let seer = try #require(RepositoryName("seer"))
    let main = try #require(RefName.branch("main"))
    await #expect(throws: UrgitError.rejected(status: 404, message: "not found")) {
        try await client.file(seer, readme, at: .git(.ref(main)))
    }
    let feature = try #require(RefName.branch("feat/x"))
    let page = try await UrgitClient(ForgeStageAccess(scene: .history)).commits(aero, at: .ref(feature))
    #expect(page.commits.count == 50)
}

@Test(.timeLimit(.minutes(1)))
func forgeFixtureFilesDecode() async throws {
    let client = UrgitClient(ForgeStageAccess(scene: .file))
    let aero = try #require(RepositoryName("aero"))
    let main = try #require(RefName.branch("main"))
    let swift = try await client.file(aero, try #require(FilePath("Sources/App/Main.swift")), at: .git(.ref(main)))
    #expect(swift.blob == .text(ForgeFixtures.mainSwiftText))
    #expect(ForgeFixtures.mainSwiftText.split(separator: "\n", omittingEmptySubsequences: false).dropLast().count == 60)
    let png = try await client.file(aero, try #require(FilePath("assets/café.png")), at: .git(.ref(main)))
    #expect(png.blob == .binary(Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])))
}

@Test(.timeLimit(.minutes(1)))
func forgeFixtureScenesAnswerEmptyFailedAndUnknownRoutes() async throws {
    #expect(try await UrgitClient(ForgeStageAccess(scene: .empty)).repositories().isEmpty)
    await #expect(throws: UrgitError.unexpectedStatus(500)) {
        try await UrgitClient(ForgeStageAccess(scene: .failed)).repositories()
    }
    let aero = try #require(RepositoryName("aero"))
    let main = try #require(RefName.branch("main"))
    let gone = try #require(RefName.branch("gone"))
    await #expect(throws: UrgitError.rejected(status: 404, message: "not found")) {
        try await UrgitClient(ForgeStageAccess(scene: .repos)).compare(aero, base: .ref(main), head: .ref(gone))
    }
    await #expect(throws: UrgitError.unexpectedStatus(500)) {
        try await UrgitClient(ForgeStageAccess(scene: .repoSyncFailed)).deskSync(aero)
    }
    let delayed = ForgeStageAccess(scene: .repos, delay: .milliseconds(20))
    let started = ContinuousClock().now
    _ = try await UrgitClient(delayed).repositories()
    #expect(ContinuousClock().now - started >= .milliseconds(20))
}

@Test(.timeLimit(.minutes(1)))
func forgeFixtureHistoryPagesDecode() async throws {
    let client = UrgitClient(ForgeStageAccess(scene: .history))
    let aero = try #require(RepositoryName("aero"))
    let main = try #require(RefName.branch("main"))
    let first = try await client.commits(aero, at: .ref(main))
    checkPage(first, count: 50, offset: 0)
    #expect(first.total == .exact(120))
    guard case let .cursor(second) = first.next else {
        Issue.record("Expected a cursor after the first page, got \(first.next)")
        return
    }
    let secondPage = try await client.commits(second)
    checkPage(secondPage, count: 50, offset: 50)
    guard case let .cursor(third) = secondPage.next else {
        Issue.record("Expected a cursor after the second page, got \(secondPage.next)")
        return
    }
    let thirdPage = try await client.commits(third)
    checkPage(thirdPage, count: 20, offset: 100)
    #expect(thirdPage.next == .end)
    let all: [CommitSummary] = first.commits + secondPage.commits + thirdPage.commits
    try checkHistoryCommits(all)

    let seer = try #require(RepositoryName("seer"))
    let clay = try await UrgitClient(ForgeStageAccess(scene: .historyClay)).commits(seer, at: .ref(main))
    #expect(clay.commits.count == 12)
    #expect(clay.total == .exact(12))
    #expect(clay.next == .end)
    guard case let .clay(newest)? = clay.commits.first else {
        Issue.record("Expected clay summaries")
        return
    }
    #expect(newest.revision == ClayRevision(12))
    #expect(newest.mapped?.commit.hex == ForgeFixtures.seerHeadOID)
    #expect(clay.commits.last?.parents.isEmpty == true)

    try await checkEmptyAndFailedHistory(aero: aero, main: main, second: second)
}

private func checkPage(_ page: CommitPage, count: Int, offset: Int) {
    #expect(page.commits.count == count)
    #expect(page.offset == offset)
}

private func historyID(_ index: Int) throws -> CommitID {
    .git(try #require(GitOID(ForgeFixtures.historyOID(index))))
}

private func checkHistoryCommits(_ all: [CommitSummary]) throws {
    #expect(all.count == ForgeFixtures.historyTotal)
    let ids = all.map(\.id)
    let labels = ids.map(\.label)
    #expect(Set(ids).count == 120)
    #expect(Set(labels).count == 120)
    for (index, commit) in all.enumerated() {
        let expected = try historyID(index)
        #expect(commit.id == expected)
    }
    try checkHistoryParents(all)
    #expect(all[119].author == nil)
    let whens = all.compactMap { $0.committer?.when?.instant }
    #expect(whens.count == 119)
    #expect(zip(whens, whens.dropFirst()).allSatisfy { $0 >= $1 })
}

private func checkHistoryParents(_ all: [CommitSummary]) throws {
    let firstParent = CommitID.git(try #require(GitOID(ForgeFixtures.wireClientOID)))
    #expect(all[0].parents == [firstParent])
    #expect(all[1].parents == [try historyID(2)])
    #expect(all[2].parents.count == 2)
    #expect(ForgeFixtures.historyOID(4) == ForgeFixtures.featureOID)
    let parents: [[Int]] = [[3, 4], [5], [6], [7], [7], [8]]
    for (index, parentIndices) in parents.enumerated() {
        let expected = try parentIndices.map(historyID)
        #expect(all[index + 2].parents == expected)
    }
    #expect(all.filter { $0.parents.count > 1 }.count == 1)
    let initial = CommitID.git(try #require(GitOID(ForgeFixtures.initialOID)))
    #expect(all[118].parents == [initial])
    #expect(all[119].parents.isEmpty)
}

private func checkEmptyAndFailedHistory(aero: RepositoryName, main: RefName, second: CommitCursor) async throws {
    let scratch = try #require(RepositoryName("scratch"))
    let none = try await UrgitClient(ForgeStageAccess(scene: .historyEmpty)).commits(scratch, at: .ref(main))
    #expect(none.commits.isEmpty)
    #expect(none.next == .end)
    #expect(none.total == .exact(0))

    await #expect(throws: UrgitError.unexpectedStatus(500)) {
        try await UrgitClient(ForgeStageAccess(scene: .historyFailed)).commits(aero, at: .ref(main))
    }
    let moreFailed = UrgitClient(ForgeStageAccess(scene: .historyMoreFailed))
    #expect(try await moreFailed.commits(aero, at: .ref(main)).commits.count == 50)
    await #expect(throws: UrgitError.unexpectedStatus(500)) {
        try await moreFailed.commits(second)
    }
}

@Test(.timeLimit(.minutes(1)))
func forgeFixtureCommitDetailsDecode() async throws {
    let client = UrgitClient(ForgeStageAccess(scene: .commit))
    let aero = try #require(RepositoryName("aero"))
    let routes = CommitID.git(try #require(GitOID(ForgeFixtures.routesOID)))
    let detail = try await client.commit(aero, routes)
    checkRoutesDetail(detail)

    let merge = try await client.commit(aero, .git(try #require(GitOID(ForgeFixtures.mergeOID))))
    #expect(merge.commit.parents.count == 2)
    #expect(merge.changes.items.count == 1)
    let added = try await client.commit(aero, .git(try #require(GitOID(ForgeFixtures.addRouteOID))))
    #expect(added.changes.items.count == 2)
    #expect(added.commit.subject == "Add ShipRoute")

    let seer = try #require(RepositoryName("seer"))
    let twelve = CommitID.clay(try #require(ClayRevision(12)))
    let clay = try await UrgitClient(ForgeStageAccess(scene: .commitClay)).commit(seer, twelve)
    #expect(clay.changes.items.count == 3)
    #expect(clay.changes.isComplete)
    guard case let .clay(summary) = clay.commit else {
        Issue.record("Expected a clay commit")
        return
    }
    #expect(summary.mapped?.direction == .clayToGit)

    await #expect(throws: UrgitError.rejected(status: 404, message: "no such commit")) {
        try await UrgitClient(ForgeStageAccess(scene: .commitGone)).commit(aero, routes)
    }
}

private func checkRoutesDetail(_ detail: CommitDetail) {
    #expect(detail.changes.items.count == 5)
    #expect(detail.changes.total == 7)
    #expect(!detail.changes.isComplete)
    let paths = detail.changes.items.map { $0.path.segments.joined(separator: "/") }
    #expect(paths == [
        "Sources/Kit/Routes.swift", "NOTES.md", ".gitignore", "data/big.csv", "assets/café.png",
    ])
    let expected: [FileChange.Kind] = [
        .modified(old: .inline(.text(ForgeFixtures.routesOldText)), new: .inline(.text(ForgeFixtures.routesNewText))),
        .added(new: .inline(.text(ForgeFixtures.notesText))),
        .deleted(old: .inline(.text(ForgeFixtures.gitignoreText))),
        .modified(old: .inline(.text("hello\n")), new: .tooLarge(byteCount: 300_000)),
        .added(new: .inline(.binary(ForgeFixtures.pngSignature))),
    ]
    for (index, kind) in expected.enumerated() {
        #expect(detail.changes.items[index].kind == kind)
    }
    #expect(detail.commit.subject == "Move the routes into one file")
    #expect(detail.message.hasPrefix("Move the routes into one file\n\n"))
    let oldLines = TextLines(ForgeFixtures.routesOldText).lines
    let newLines = TextLines(ForgeFixtures.routesNewText).lines
    #expect(oldLines.count == 40)
    #expect(newLines.count == 40)
    #expect(oldLines.last?.ending == .lf)
    #expect(newLines.last?.ending == TextLines.Ending.none)
}

@Test(.timeLimit(.minutes(1)))
func forgeFixtureBlamesDecode() async throws {
    let aero = try #require(RepositoryName("aero"))
    let main = try #require(RefName.branch("main"))
    let path = try #require(FilePath("Sources/App/Main.swift"))
    let blame = try await UrgitClient(ForgeStageAccess(scene: .blame)).blame(aero, path, at: .git(.ref(main)))
    #expect(blame.sources.count == 4)
    #expect(blame.runs.count == 9)
    #expect(blame.lineCount == 60)
    #expect(blame.isComplete)
    #expect(blame.runs.first?.lines == 1...3)
    #expect(blame.runs.first?.source == 0)
    #expect(blame.source(ofLine: 1)?.subject == "Add ShipRoute")
    #expect(blame.runs.last?.lines == 51...60)
    let truncated = try await UrgitClient(ForgeStageAccess(scene: .blameTruncated)).blame(aero, path, at: .git(.ref(main)))
    #expect(!truncated.isComplete)
    #expect(truncated.runs == blame.runs)
    let mismatched = try await UrgitClient(ForgeStageAccess(scene: .blameMismatched)).blame(aero, path, at: .git(.ref(main)))
    #expect(mismatched.lineCount == 70)
    #expect(mismatched.runs.count == 9)
    #expect(mismatched.runs.last?.lines == 51...70)
    await #expect(throws: UrgitError.unexpectedStatus(500)) {
        try await UrgitClient(ForgeStageAccess(scene: .blameFailed)).blame(aero, path, at: .git(.ref(main)))
    }
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeStagePresetsEachScene() async throws {
    let aero = try #require(RepositoryName("aero"))
    let seer = try #require(RepositoryName("seer"))
    let scratch = try #require(RepositoryName("scratch"))
    let mainSwift = try #require(FilePath("Sources/App/Main.swift"))
    let routes = CommitID.git(try #require(GitOID(ForgeFixtures.routesOID)))
    let app = try #require(DirectoryPath("Sources/App"))

    try await checkRepositoryPresets(aero)
    try await checkFilePresets(aero, mainSwift: mainSwift, app: app)

    await checkHistoryPresets(aero: aero, seer: seer, scratch: scratch)
    let capped = await ForgeStage.initialState(.historyCapped)
    #expect(capped.stack.repo?.tab == .history)
    guard case let .loaded(rows, total, more, _)? = capped.stack.repo?.history else {
        Issue.record("Expected a capped history, got \(String(describing: capped.stack.repo?.history))")
        return
    }
    #expect(rows.count == 50)
    #expect(rows.first?.label == "a1a1a1a")
    #expect(rows.allSatisfy { $0.cell != nil })
    #expect(rows[2].cell?.laneCount == 2)
    #expect(total == .atLeast(10_000))
    #expect(more == .capped(beyond: 50))

    try await checkCommitPresets(aero, routes: routes, seer: seer)
    try await checkDiffPresets(aero, routes: routes)
    await checkBlamePresets(aero, mainSwift: mainSwift, app: app)
}

@MainActor private func repositoryPreset(_ scene: ForgeScene, at name: RepositoryName) async -> RepoState? {
    let state = await ForgeStage.initialState(scene)
    let routes: [ForgeRoute] = [.repo(name)]
    #expect(state.stack.routes == routes)
    return state.stack.repo
}

@MainActor private func checkHistoryPresets(aero: RepositoryName, seer: RepositoryName, scratch: RepositoryName) async {
    for scene in [ForgeScene.history, .historyFailed, .historyMoreFailed] {
        let history = await repositoryPreset(scene, at: aero)
        #expect(history?.tab == .history)
        #expect(history?.history == .loading)
        #expect(history?.tree == .loading)
    }
    let clay = await repositoryPreset(.historyClay, at: seer)
    #expect(clay?.tab == .history)
    #expect(clay?.history == .loading)
    let empty = await repositoryPreset(.historyEmpty, at: scratch)
    #expect(empty?.history == .loading)
}

@MainActor private func checkRepositoryPresets(_ aero: RepositoryName) async throws {
    for scene in [ForgeScene.repos, .empty, .failed] {
        let initial = await ForgeStage.initialState(scene)
        #expect(initial == ForgeScreenState())
    }

    let repo = await repositoryPreset(.repo, at: aero)
    #expect(repo?.tree == .loading)
    #expect(repo?.tab == .code)
    #expect(repo?.history == .idle)
    #expect(repo?.directory == .root)
    #expect(repo?.readme == ReadmeState.none)
    #expect(repo?.choosingRef == false)

    let long = await repositoryPreset(.repoLong, at: aero)
    #expect(long?.tree == .loading)
    #expect((long?.repository.description.count ?? 0) > 400)
    #expect(long?.repository.head == repo?.repository.head)

    let branches = await repositoryPreset(.branches, at: aero)
    #expect(branches?.choosingRef == true)
    #expect(branches?.tree == .loading)

    let readme = await repositoryPreset(.repoReadme, at: aero)
    #expect(readme?.tree.value?.fileCount == 16)
    let readmePath = try #require(FilePath("README.md"))
    #expect(readme?.readme == .loading(readmePath))
    #expect(readme?.choosingRef == false)
}

@MainActor private func checkFilePresets(_ aero: RepositoryName, mainSwift: FilePath, app: DirectoryPath) async throws {
    let file = await ForgeStage.initialState(.file)
    #expect(file.stack.routes == [.repo(aero), .file(aero, mainSwift)])
    #expect(file.stack.repo?.directory == app)
    #expect(file.stack.file?.body == .loading)
    #expect(file.stack.file?.blame == .off)

    let binary = await ForgeStage.initialState(.binary)
    #expect(binary.stack.top?.route == .file(aero, try #require(FilePath("assets/café.png"))))
    #expect(binary.stack.repo?.directory == DirectoryPath("assets"))

    let large = await ForgeStage.initialState(.tooLarge)
    #expect(large.stack.file?.body == .loaded(.tooLarge(byteCount: 1_310_720)))
    let unsent = await ForgeStage.initialState(.notLoaded)
    #expect(unsent.stack.file?.body == .loaded(.notLoaded))
    #expect(unsent.stack.repo?.directory == DirectoryPath("docs/design"))
}

@MainActor private func checkCommitPresets(_ aero: RepositoryName, routes: CommitID, seer: RepositoryName) async throws {
    let merge = CommitID.git(try #require(GitOID(ForgeFixtures.mergeOID)))
    let twelve = CommitID.clay(try #require(ClayRevision(12)))

    for scene in [ForgeScene.commit, .commitGone] {
        let commit = await ForgeStage.initialState(scene)
        #expect(commit.stack.routes == [.repo(aero), .commit(aero, routes)])
        #expect(commit.stack.commit?.detail == .loading)
    }
    let pending = await ForgeStage.initialState(.commitPending)
    #expect(pending.stack.routes == [.repo(aero), .commit(aero, routes)])
    let diffs: [DiffDisplay] = [.pending, .pending, .pending, .tooLarge(byteCount: 300_000), .binary(oldBytes: nil, newBytes: 8)]
    #expect(pending.stack.commit?.detail.value?.files.map(\.diff) == diffs)
    let merged = await ForgeStage.initialState(.commitMerge)
    #expect(merged.stack.routes == [.repo(aero), .commit(aero, merge)])
    #expect(merged.stack.commit?.detail == .loading)
    let clayCommit = await ForgeStage.initialState(.commitClay)
    #expect(clayCommit.stack.routes == [.repo(seer), .commit(seer, twelve)])
    #expect(clayCommit.stack.commit?.detail == .loading)
}

@MainActor private func checkDiffPresets(_ aero: RepositoryName, routes: CommitID) async throws {
    let routesPath = try #require(FilePath("Sources/Kit/Routes.swift"))
    let notesPath = try #require(FilePath("NOTES.md"))
    let bigPath = try #require(FilePath("data/big.csv"))

    let diff = await ForgeStage.initialState(.diff)
    #expect(diff.stack.routes == [.repo(aero), .commit(aero, routes), .diff(aero, routes, routesPath)])
    let diffed = try #require(diff.stack.commit?.detail.value)
    let counts = try #require(diffed.files[0].counts)
    #expect(counts.added == 6)
    #expect(counts.deleted == 6)
    #expect(diffed.files[1].counts != nil)
    #expect(diffed.files[2].counts != nil)
    let added = await ForgeStage.initialState(.diffAdded)
    #expect(added.stack.top?.route == .diff(aero, routes, notesPath))
    #expect(added.stack.commit?.detail.value?.files[1].counts != nil)
    let cases: [(ForgeScene, FilePath, Int, DiffDisplay)] = [
        (.diffEndings, routesPath, 0, .endingsOnly(lineCount: 40)),
        (.diffExceeded, routesPath, 0, .exceeded(.steps(20_000_000), oldLineCount: 40, newLineCount: 40)),
        (.diffWithheld, bigPath, 3, .tooLarge(byteCount: 300_000)),
    ]
    for (scene, path, index, expected) in cases {
        let state = await ForgeStage.initialState(scene)
        let route = ForgeRoute.diff(aero, routes, path)
        let fileDiff = state.stack.commit?.detail.value?.files[index].diff
        #expect(state.stack.top?.route == route)
        #expect(fileDiff == expected)
    }
}

@MainActor private func checkBlamePresets(_ aero: RepositoryName, mainSwift: FilePath, app: DirectoryPath) async {
    for scene in [ForgeScene.blame, .blameTruncated, .blameMismatched, .blameFailed] {
        let blame = await ForgeStage.initialState(scene)
        #expect(blame.stack.routes == [.repo(aero), .file(aero, mainSwift)])
        #expect(blame.stack.repo?.directory == app)
        guard case let .loaded(.text(lines, omitted))? = blame.stack.file?.body else {
            Issue.record("Expected a loaded body for \(scene), got \(String(describing: blame.stack.file?.body))")
            continue
        }
        #expect(lines.count == 60)
        #expect(omitted == 0)
        #expect(blame.stack.file?.blame == (scene == .blameFailed ? .failed(.notUrgit(status: 500)) : .loading))
    }
}

@Test(.timeLimit(.minutes(1)))
func forgeFixtureDeskSyncDecodesForEveryRepository() async throws {
    let client = UrgitClient(ForgeStageAccess(scene: .repo))
    let aero = try #require(RepositoryName("aero"))
    guard case let .bound(status) = try await client.deskSync(aero) else {
        Issue.record("the aero desk is not bound in the repo scene")
        return
    }
    #expect(status.desk == (try Term("aero")))
    #expect(status.relation == .inSync)
    #expect(status.branchCommit == GitOID(ForgeFixtures.addRouteOID))
    for name in ["seer", "scratch"] {
        #expect(try await client.deskSync(try #require(RepositoryName(name))) == .unbound)
    }
    let unbound = UrgitClient(ForgeStageAccess(scene: .repoSyncUnbound))
    #expect(try await unbound.deskSync(aero) == .unbound)
    #expect(try await unbound.repository(aero).binding == .unbound, "the unbound scene still names a desk in the header")
    let relations: [(ForgeScene, SyncRelation)] = [
        (.repoSyncAhead, .clayAhead), (.repoSyncBehind, .gitAhead), (.repoSyncDiverged, .diverged), (.deskSheet, .diverged),
    ]
    for (scene, relation) in relations {
        guard case let .bound(status) = try await UrgitClient(ForgeStageAccess(scene: scene)).deskSync(aero) else {
            Issue.record("\(scene) is not bound")
            continue
        }
        #expect(status.relation == relation, "\(scene) reports \(status.relation)")
    }
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeStageDeskScenesOpenTheRepoAndOnlyTheSheetSceneShowsTheDesk() async throws {
    let aero = try #require(RepositoryName("aero"))
    for scene in [ForgeScene.repoSyncAhead, .repoSyncBehind, .repoSyncDiverged, .repoSyncUnbound, .repoSyncFailed, .deskSheet] {
        let state = await ForgeStage.initialState(scene)
        #expect(state.stack.routes == [.repo(aero)], "\(scene) opens \(state.stack.routes)")
        #expect(state.stack.repo?.sync == .loading, "\(scene) does not load the desk through the client")
        #expect(state.stack.repo?.tree == .loading)
        #expect(state.stack.repo?.showingDesk == (scene == .deskSheet), "\(scene) shows the desk sheet: \(String(describing: state.stack.repo?.showingDesk))")
    }
    let unbound = await ForgeStage.initialState(.repoSyncUnbound)
    #expect(unbound.stack.repo?.repository.binding == .unbound)
}

@Test(.timeLimit(.minutes(1)))
func forgeFixtureCodeFilesDecodeAndHighlight() async throws {
    let main = try #require(RefName.branch("main"))
    let aero = try #require(RepositoryName("aero"))
    let seer = try #require(RepositoryName("seer"))
    let routes = try await UrgitClient(ForgeStageAccess(scene: .fileSwift)).file(aero, try #require(FilePath("Sources/Kit/Routes.swift")), at: .git(.ref(main)))
    #expect(routes.blob == .text(ForgeFixtures.routesNewText))
    let hoon = try await UrgitClient(ForgeStageAccess(scene: .fileHoon)).file(seer, try #require(FilePath("app/seer.hoon")), at: .git(.ref(main)))
    #expect(hoon.blob == .text(ForgeFixtures.seerHoonText))
    let lines = TextLines(ForgeFixtures.seerHoonText).texts
    #expect(lines.count >= 100, "the Hoon fixture needs three gutter digits")
    #expect(lines.prefix(8).contains(""), "the Hoon fixture shows a blank line on its first screen")
    #expect(lines[3] == "", "the Hoon UI test reads forge-line-4 as the blank line")
    #expect(lines[4] == "|%", "the Hoon UI test reads forge-line-5 as the core it opens")
    #expect(lines[6] == "  $%  state-0", "the Hoon UI test reads forge-line-7 as an indented rune line")
    let path = try #require(FilePath("app/seer.hoon"))
    let highlight = try #require(ForgeHighlight.make(lines: lines, language: Syntax.Language(path)))
    #expect(highlight.language == .hoon)
    let kinds = Set((1...lines.count).flatMap { highlight.tokens(line: $0).map(\.kind) })
    #expect(kinds.isSuperset(of: [.rune, .comment, .attribute, .type, .string, .number]))
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeStagePresetsTheCodeScenes() async throws {
    let aero = try #require(RepositoryName("aero"))
    let seer = try #require(RepositoryName("seer"))
    let routesPath = try #require(FilePath("Sources/Kit/Routes.swift"))
    let hoonPath = try #require(FilePath("app/seer.hoon"))

    for scene in [ForgeScene.fileSwift, .fileWrap] {
        let state = await ForgeStage.initialState(scene)
        #expect(state.stack.routes == [.repo(aero), .file(aero, routesPath)])
        #expect(state.stack.repo?.directory == DirectoryPath("Sources/Kit"))
        #expect(state.stack.repo?.tree.value != nil, "the stage loads the tree so back lands on a listing")
        #expect(state.stack.file?.body == .loaded(FileDisplay(.text(ForgeFixtures.routesNewText))))
        #expect(state.stack.file?.lastCommit?.subject == "Add ShipRoute")
        #expect(state.stack.file?.blame == .off)
    }
    let hoon = await ForgeStage.initialState(.fileHoon)
    #expect(hoon.stack.routes == [.repo(seer), .file(seer, hoonPath)])
    #expect(hoon.stack.repo?.directory == DirectoryPath("app"))
    #expect(hoon.stack.file?.body == .loaded(FileDisplay(.text(ForgeFixtures.seerHoonText))))
    #expect(hoon.stack.file?.lastCommit?.subject == "Grade cards in place")

    let file = await ForgeStage.initialState(.file)
    #expect(file.stack.file?.body == .loading)
    #expect(file.stack.file?.lastCommit?.subject == "Wire up client")

    #expect(ForgeStage.wrapsLines(.fileWrap))
    #expect(!ForgeStage.wrapsLines(.fileSwift))
    #expect(!ForgeStage.wrapsLines(.file))
}
