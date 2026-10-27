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
    #expect(first.commits.count == 50)
    #expect(first.offset == 0)
    #expect(first.total == .exact(120))
    guard case let .cursor(second) = first.next else {
        Issue.record("Expected a cursor after the first page, got \(first.next)")
        return
    }
    let secondPage = try await client.commits(second)
    #expect(secondPage.commits.count == 50)
    #expect(secondPage.offset == 50)
    guard case let .cursor(third) = secondPage.next else {
        Issue.record("Expected a cursor after the second page, got \(secondPage.next)")
        return
    }
    let thirdPage = try await client.commits(third)
    #expect(thirdPage.commits.count == 20)
    #expect(thirdPage.offset == 100)
    #expect(thirdPage.next == .end)
    let all = first.commits + secondPage.commits + thirdPage.commits
    #expect(all.count == ForgeFixtures.historyTotal)
    #expect(Set(all.map(\.id)).count == 120)
    #expect(Set(all.map { $0.id.label }).count == 120)
    for (index, commit) in all.enumerated() {
        #expect(commit.id == .git(try #require(GitOID(ForgeFixtures.historyOID(index)))))
    }
    #expect(all[0].parents == [.git(try #require(GitOID(ForgeFixtures.wireClientOID)))])
    #expect(all[1].parents == [.git(try #require(GitOID(ForgeFixtures.historyOID(2))))])
    #expect(all[2].parents.count == 2)
    func oid(_ index: Int) throws -> CommitID {
        .git(try #require(GitOID(ForgeFixtures.historyOID(index))))
    }
    #expect(ForgeFixtures.historyOID(4) == ForgeFixtures.featureOID)
    #expect(all[2].parents == [try oid(3), try oid(4)])
    #expect(all[3].parents == [try oid(5)])
    #expect(all[4].parents == [try oid(6)])
    #expect(all[5].parents == [try oid(7)])
    #expect(all[6].parents == [try oid(7)])
    #expect(all[7].parents == [try oid(8)])
    #expect(all.filter { $0.parents.count > 1 }.count == 1)
    #expect(all[118].parents == [.git(try #require(GitOID(ForgeFixtures.initialOID)))])
    #expect(all[119].parents.isEmpty)
    #expect(all[119].author == nil)
    let whens = all.compactMap { $0.committer?.when?.instant }
    #expect(whens.count == 119)
    #expect(zip(whens, whens.dropFirst()).allSatisfy { $0 >= $1 })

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
    #expect(detail.changes.items.count == 5)
    #expect(detail.changes.total == 7)
    #expect(!detail.changes.isComplete)
    #expect(detail.changes.items.map { $0.path.segments.joined(separator: "/") } == [
        "Sources/Kit/Routes.swift", "NOTES.md", ".gitignore", "data/big.csv", "assets/café.png",
    ])
    #expect(detail.changes.items[0].kind == .modified(old: .inline(.text(ForgeFixtures.routesOldText)), new: .inline(.text(ForgeFixtures.routesNewText))))
    #expect(detail.changes.items[1].kind == .added(new: .inline(.text(ForgeFixtures.notesText))))
    #expect(detail.changes.items[2].kind == .deleted(old: .inline(.text(ForgeFixtures.gitignoreText))))
    #expect(detail.changes.items[3].kind == .modified(old: .inline(.text("hello\n")), new: .tooLarge(byteCount: 300_000)))
    #expect(detail.changes.items[4].kind == .added(new: .inline(.binary(ForgeFixtures.pngSignature))))
    #expect(detail.commit.subject == "Move the routes into one file")
    #expect(detail.message.hasPrefix("Move the routes into one file\n\n"))
    #expect(TextLines(ForgeFixtures.routesOldText).lines.count == 40)
    #expect(TextLines(ForgeFixtures.routesNewText).lines.count == 40)
    #expect(TextLines(ForgeFixtures.routesOldText).lines.last?.ending == .lf)
    #expect(TextLines(ForgeFixtures.routesNewText).lines.last?.ending == TextLines.Ending.none)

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
    let routesPath = try #require(FilePath("Sources/Kit/Routes.swift"))
    let notesPath = try #require(FilePath("NOTES.md"))
    let bigPath = try #require(FilePath("data/big.csv"))
    let routes = CommitID.git(try #require(GitOID(ForgeFixtures.routesOID)))
    let merge = CommitID.git(try #require(GitOID(ForgeFixtures.mergeOID)))
    let twelve = CommitID.clay(try #require(ClayRevision(12)))
    let app = try #require(DirectoryPath("Sources/App"))

    for scene in [ForgeScene.repos, .empty, .failed] {
        #expect(await ForgeStage.initialState(scene) == ForgeScreenState())
    }

    let repo = await ForgeStage.initialState(.repo)
    #expect(repo.stack.routes == [.repo(aero)])
    #expect(repo.stack.repo?.tree == .loading)
    #expect(repo.stack.repo?.tab == .code)
    #expect(repo.stack.repo?.history == .idle)
    #expect(repo.stack.repo?.directory == .root)
    #expect(repo.stack.repo?.readme == ReadmeState.none)
    #expect(repo.stack.repo?.choosingRef == false)

    let long = await ForgeStage.initialState(.repoLong)
    #expect(long.stack.routes == [.repo(aero)])
    #expect(long.stack.repo?.tree == .loading)
    #expect((long.stack.repo?.repository.description.count ?? 0) > 400)
    #expect(long.stack.repo?.repository.head == repo.stack.repo?.repository.head)

    let branches = await ForgeStage.initialState(.branches)
    #expect(branches.stack.routes == [.repo(aero)])
    #expect(branches.stack.repo?.choosingRef == true)
    #expect(branches.stack.repo?.tree == .loading)

    let readme = await ForgeStage.initialState(.repoReadme)
    #expect(readme.stack.routes == [.repo(aero)])
    #expect(readme.stack.repo?.tree.value?.fileCount == 16)
    #expect(readme.stack.repo?.readme == .loading(try #require(FilePath("README.md"))))
    #expect(readme.stack.repo?.choosingRef == false)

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

    for scene in [ForgeScene.history, .historyFailed, .historyMoreFailed] {
        let history = await ForgeStage.initialState(scene)
        #expect(history.stack.routes == [.repo(aero)])
        #expect(history.stack.repo?.tab == .history)
        #expect(history.stack.repo?.history == .loading)
        #expect(history.stack.repo?.tree == .loading)
    }
    let clay = await ForgeStage.initialState(.historyClay)
    #expect(clay.stack.routes == [.repo(seer)])
    #expect(clay.stack.repo?.tab == .history)
    #expect(clay.stack.repo?.history == .loading)
    let empty = await ForgeStage.initialState(.historyEmpty)
    #expect(empty.stack.routes == [.repo(scratch)])
    #expect(empty.stack.repo?.history == .loading)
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

    for scene in [ForgeScene.commit, .commitGone] {
        let commit = await ForgeStage.initialState(scene)
        #expect(commit.stack.routes == [.repo(aero), .commit(aero, routes)])
        #expect(commit.stack.commit?.detail == .loading)
    }
    let pending = await ForgeStage.initialState(.commitPending)
    #expect(pending.stack.routes == [.repo(aero), .commit(aero, routes)])
    #expect(pending.stack.commit?.detail.value?.files.map(\.diff) == [.pending, .pending, .pending, .tooLarge(byteCount: 300_000), .binary(oldBytes: nil, newBytes: 8)])
    let merged = await ForgeStage.initialState(.commitMerge)
    #expect(merged.stack.routes == [.repo(aero), .commit(aero, merge)])
    #expect(merged.stack.commit?.detail == .loading)
    let clayCommit = await ForgeStage.initialState(.commitClay)
    #expect(clayCommit.stack.routes == [.repo(seer), .commit(seer, twelve)])
    #expect(clayCommit.stack.commit?.detail == .loading)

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
    let endings = await ForgeStage.initialState(.diffEndings)
    #expect(endings.stack.top?.route == .diff(aero, routes, routesPath))
    #expect(endings.stack.commit?.detail.value?.files[0].diff == .endingsOnly(lineCount: 40))
    let exceeded = await ForgeStage.initialState(.diffExceeded)
    #expect(exceeded.stack.top?.route == .diff(aero, routes, routesPath))
    #expect(exceeded.stack.commit?.detail.value?.files[0].diff == .exceeded(.steps(20_000_000), oldLineCount: 40, newLineCount: 40))
    let withheld = await ForgeStage.initialState(.diffWithheld)
    #expect(withheld.stack.top?.route == .diff(aero, routes, bigPath))
    #expect(withheld.stack.commit?.detail.value?.files[3].diff == .tooLarge(byteCount: 300_000))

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
