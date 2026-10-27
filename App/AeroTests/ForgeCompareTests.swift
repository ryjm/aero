import Foundation
import Testing
@testable import Aero
@testable import AeroKit
@testable import UrgitKit

private func branched() async throws -> Repository {
    try await UrgitClient(ForgeStageAccess(scene: .branchList)).repository(try #require(RepositoryName("aero")))
}

private func branch(_ short: String) throws -> RefName {
    try #require(RefName.branch(short))
}

private func wake() throws -> RefName {
    try #require(RefName(ForgeFixtures.wakeBranch))
}

private func tip(_ repository: Repository, _ ref: RefName) throws -> GitOID {
    try #require(repository.refs.first { $0.name == ref }?.commit)
}

private func count(_ value: Int, capped: Bool = false) -> Divergence<CommitID>.Count {
    Divergence<CommitID>.Count(value: value, isCapped: capped)
}

private func divergence(ahead: Divergence<CommitID>.Count, behind: Divergence<CommitID>.Count) -> Divergence<CommitID> {
    Divergence<CommitID>(ahead: ahead, behind: behind, mergeBase: nil, aheadCommits: [])
}

@MainActor private final class CountingAccess: ShipAccess {
    private let inner: ForgeStageAccess
    private(set) var targets: [String] = []

    init(scene: ForgeScene) {
        inner = ForgeStageAccess(scene: scene)
    }

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse {
        targets.append(route.target)
        return try await inner.request(request, route: route)
    }

    func scry(app: Term, path: ShipPath) async throws -> JSONValue { throw AeroError.closed }
    func fetchJSON(path: ShipPath) async throws -> JSONValue { throw AeroError.closed }
    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription { throw AeroError.closed }
    func unsubscribe(_ subscription: Subscription) async throws { throw AeroError.closed }
}

@MainActor private final class PushingAccess: ShipAccess {
    private let inner = ForgeStageAccess(scene: .compare)
    var pushed = false

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse {
        guard !pushed else { return try await inner.request(request, route: route) }
        if route.target == "/apps/urgit/api/repository/aero" {
            let before = ForgeFixtures.aeroBranched.replacingOccurrences(of: ForgeFixtures.wakeTipOID, with: ForgeFixtures.wireClientOID)
            return ShipResponse(status: 200, contentType: "application/json", body: Data(before.utf8))
        }
        let stale = [ForgeFixtures.wakeBranch: "refs/heads/docs", ForgeFixtures.wakeTipOID: ForgeFixtures.wireClientOID]
        var rewritten = try ShipRoute(try ShipPath("/" + route.segments.joined(separator: "/")))
        for item in route.query {
            rewritten = try rewritten.adding(query: item.name, stale[item.value] ?? item.value)
        }
        return try await inner.request(request, route: rewritten)
    }

    func scry(app: Term, path: ShipPath) async throws -> JSONValue { throw AeroError.closed }
    func fetchJSON(path: ShipPath) async throws -> JSONValue { throw AeroError.closed }
    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription { throw AeroError.closed }
    func unsubscribe(_ subscription: Subscription) async throws { throw AeroError.closed }
}

@MainActor private final class HeldAccess: ShipAccess {
    private let inner = ForgeStageAccess(scene: .branchList)
    private(set) var started = 0
    private(set) var cancelled = 0
    private var held = true

    func release() {
        held = false
    }

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse {
        started += 1
        do {
            while held {
                try await Task.sleep(for: .milliseconds(5))
            }
        } catch {
            cancelled += 1
            throw error
        }
        return try await inner.request(request, route: route)
    }

    func scry(app: Term, path: ShipPath) async throws -> JSONValue { throw AeroError.closed }
    func fetchJSON(path: ShipPath) async throws -> JSONValue { throw AeroError.closed }
    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription { throw AeroError.closed }
    func unsubscribe(_ subscription: Subscription) async throws { throw AeroError.closed }
}

@MainActor private func settle(until done: () -> Bool) async throws {
    for _ in 0..<2_000 where !done() {
        try await Task.sleep(for: .milliseconds(5))
    }
}

@Test(.timeLimit(.minutes(1)))
func forgeBranchedFixtureServesEachBranchItsOwnHistory() async throws {
    let repository = try await branched()
    let client = UrgitClient(ForgeStageAccess(scene: .branchList))
    #expect(repository.branches.map(\.name.short) == ["docs", "feat/x", "fix/wake-on-ship-sleep", "main"])
    let main = try await client.commits(repository.name, at: .ref(try branch("main")))
    #expect(main.commits.first?.id == .git(try #require(GitOID(ForgeFixtures.addRouteOID))))
    #expect(main.total == .exact(ForgeFixtures.historyTotal))
    #expect(main.commits.count == 50)
    let docs = try await client.commits(repository.name, at: .ref(try branch("docs")))
    #expect(docs.commits.first?.id == .git(try #require(GitOID(ForgeFixtures.wireClientOID))))
    #expect(docs.total == .exact(ForgeFixtures.historyTotal - 1))
    let feature = try await client.commits(repository.name, at: .ref(try branch("feat/x")))
    #expect(feature.commits.first?.id == .git(try #require(GitOID(ForgeFixtures.featureOID))))
    #expect(feature.commits.count == 50)
    let wakePage = try await client.commits(repository.name, at: .ref(try wake()))
    #expect(wakePage.commits.prefix(4).map(\.subject) == [
        "Keep the last event id across sleeps", "Back off between channel retries", "Reconnect when the ship wakes", "Merge feat/x into main",
    ])
    #expect(repository.branches.first { $0.name == (try? wake()) }?.commit.hex == ForgeFixtures.wakeTipOID)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeDivergenceAgainstTheDefaultBranchMatchesTheFixture() async throws {
    let repository = try await branched()
    let client = UrgitClient(ForgeStageAccess(scene: .branchList))
    let pages = ForgeCommitPages()
    let main = try branch("main")
    func measure(_ head: RefName) async -> Divergence<CommitID>? {
        guard let head = try? tip(repository, head), let base = try? tip(repository, main) else { return nil }
        return try? await ForgeLoader.divergence(client: client, pages: pages, repo: repository.name, head: head, base: base).get().divergence
    }
    let docs = await measure(try branch("docs"))
    #expect(docs?.ahead == count(0))
    #expect(docs?.behind == count(1))
    let feature = await measure(try branch("feat/x"))
    #expect(feature?.ahead == count(0))
    #expect(feature?.behind == count(5))
    let woken = try await ForgeLoader.divergence(
        client: client, pages: pages, repo: repository.name, head: try tip(repository, try wake()), base: try tip(repository, main)
    ).get()
    #expect(woken.divergence.ahead == count(3))
    #expect(woken.divergence.behind == count(2))
    #expect(woken.commits.map(\.id.label) == ["4e4e4e4", "3f3f3f3", "3e3e3e3"])
    #expect(woken.divergence.mergeBase?.label == "0020020")
    let same = await measure(main)
    #expect(same?.ahead == count(0))
    #expect(same?.behind == count(0))
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeCommitPagesFetchTheSharedBasePageOnce() async throws {
    let repository = try await branched()
    let access = CountingAccess(scene: .branchList)
    let client = UrgitClient(access)
    let pages = ForgeCommitPages()
    let main = try tip(repository, try branch("main"))
    _ = await ForgeLoader.divergence(client: client, pages: pages, repo: repository.name, head: try tip(repository, try branch("docs")), base: main)
    _ = await ForgeLoader.divergence(client: client, pages: pages, repo: repository.name, head: try tip(repository, try wake()), base: main)
    let mainFirst = access.targets.filter { $0.contains("ref=\(ForgeFixtures.addRouteOID)&offset=0") }
    #expect(mainFirst.count == 1, "the default branch's first page was fetched \(mainFirst.count) times")
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeDivergenceReportsAProblemWhenAPageFails() async throws {
    let repository = try await branched()
    let client = UrgitClient(ForgeStageAccess(scene: .branchList))
    let result = await ForgeLoader.divergence(
        client: client, pages: ForgeCommitPages(), repo: repository.name, head: try #require(GitOID(String(repeating: "f", count: 40))),
        base: try tip(repository, try branch("main"))
    )
    #expect(result == .failure(.gone(message: "not found")))
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeCompareAfterAPushReadsCommitsAndFilesFromTheSameTips() async throws {
    let access = PushingAccess()
    let client = UrgitClient(access)
    let pages = ForgeCommitPages()
    let before = try await client.repository(try #require(RepositoryName("aero")))
    let main = try branch("main")
    _ = await ForgeLoader.branchTips(client: client, pages: pages, repository: before)
    let counts = await ForgeLoader.counts(client: client, pages: pages, repository: before, for: try wake())
    guard case let .loaded(measured) = counts else {
        Issue.record("the branch counts did not load: \(counts)")
        return
    }
    #expect(measured.ahead == count(0))
    #expect(measured.behind == count(1))
    access.pushed = true
    let loaded = await ForgeLoader.compare(client: client, pages: pages, repo: before.name, base: main, head: try wake())
    guard case let .loaded(display) = loaded else {
        Issue.record("compare did not load: \(loaded)")
        return
    }
    #expect(display.commits.map(\.label) == ["4e4e4e4", "3f3f3f3", "3e3e3e3"])
    #expect(display.files.count == 4)
    #expect(display.summary == "3 commits, 4 files changed")
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeCommitPagesReleaseACancelledWaiterAndStopTheUnwantedFetch() async throws {
    let access = HeldAccess()
    let client = UrgitClient(access)
    let pages = ForgeCommitPages()
    let aero = try #require(RepositoryName("aero"))
    let main = try #require(GitOID(ForgeFixtures.addRouteOID))
    let waiter = Task { try await pages.first(client, repo: aero, at: main) }
    try await settle { access.started == 1 }
    waiter.cancel()
    let outcome = await waiter.result
    #expect(throws: CancellationError.self) { try outcome.get() }
    try await settle { access.cancelled == 1 }
    #expect(access.cancelled == 1, "the fetch kept running after its only waiter left")
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeCommitPagesKeepTheFetchForWaitersThatStay() async throws {
    let access = HeldAccess()
    let client = UrgitClient(access)
    let pages = ForgeCommitPages()
    let aero = try #require(RepositoryName("aero"))
    let main = try #require(GitOID(ForgeFixtures.addRouteOID))
    let staying = Task { try await pages.first(client, repo: aero, at: main) }
    try await settle { access.started == 1 }
    let leaving = Task { try await pages.first(client, repo: aero, at: main) }
    try await Task.sleep(for: .milliseconds(50))
    leaving.cancel()
    let left = await leaving.result
    #expect(throws: CancellationError.self) { try left.get() }
    #expect(access.cancelled == 0)
    access.release()
    let page = try await staying.value
    #expect(page.commits.first?.id == .git(main))
    #expect(access.started == 1, "both waiters shared one request")
    let again = try await pages.first(client, repo: aero, at: main)
    #expect(again == page)
    #expect(access.started == 1, "a landed page is served from memory")
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeBranchesListTheDefaultFirstThenTheMostRecent() async throws {
    let repository = try await branched()
    let client = UrgitClient(ForgeStageAccess(scene: .branchList))
    let loaded = await ForgeLoader.branchTips(client: client, pages: ForgeCommitPages(), repository: repository)
    let rows = try #require(loaded.value)
    #expect(rows.map(\.name.short) == ["main", "fix/wake-on-ship-sleep", "docs", "feat/x"])
    #expect(rows.map(\.isDefault) == [true, false, false, false])
    #expect(rows.map(\.subject) == ["Add ShipRoute", "Keep the last event id across sleeps", "Wire up client", "Trim the launch animation"])
    #expect(rows.allSatisfy { $0.counts == .pending })
    #expect(rows.allSatisfy { $0.countsText == nil })
    #expect(rows[1].when.map { Age.describe($0, from: ForgeStage.now) } == "1 h")
}

@Test func forgeBranchOrderKeepsTimelessTipsLastAndTiesByName() throws {
    let main = try branch("main")
    let rows = [
        BranchRow(name: try branch("zeta"), isDefault: false, subject: nil, when: nil),
        BranchRow(name: try branch("beta"), isDefault: false, subject: "b", when: Date(timeIntervalSince1970: 10)),
        BranchRow(name: try branch("alpha"), isDefault: false, subject: "a", when: Date(timeIntervalSince1970: 10)),
        BranchRow(name: main, isDefault: true, subject: "m", when: Date(timeIntervalSince1970: 1)),
        BranchRow(name: try branch("newest"), isDefault: false, subject: "n", when: Date(timeIntervalSince1970: 20)),
        BranchRow(name: try branch("aardvark"), isDefault: false, subject: nil, when: nil),
    ]
    #expect(BranchesState.order(rows).map(\.name.short) == ["main", "newest", "alpha", "beta", "aardvark", "zeta"])
}

@Test func forgeDivergenceTextReadsAheadAndBehindInWords() {
    #expect(DivergenceText.describe(divergence(ahead: count(3), behind: count(1))) == "3 ahead, 1 behind")
    #expect(DivergenceText.describe(divergence(ahead: count(0), behind: count(5))) == "5 behind")
    #expect(DivergenceText.describe(divergence(ahead: count(2), behind: count(0))) == "2 ahead")
    #expect(DivergenceText.describe(divergence(ahead: count(0), behind: count(0))) == "Up to date")
    #expect(DivergenceText.describe(divergence(ahead: count(500, capped: true), behind: count(0))) == "500+ ahead")
    #expect(DivergenceText.describe(divergence(ahead: count(500, capped: true), behind: count(0, capped: true))) == "500+ ahead")
    #expect(DivergenceText.describe(divergence(ahead: count(4), behind: count(500, capped: true))) == "4 ahead, 500+ behind")
    #expect(DivergenceText.describe(divergence(ahead: count(0, capped: true), behind: count(0, capped: true))) == "Too far apart to count")
    #expect(DivergenceText.describe(divergence(ahead: count(1_200), behind: count(0))) == "1\u{202F}200 ahead")
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeBranchesLandCountsOnlyOnTheirOwnRow() async throws {
    let repository = try await branched()
    let client = UrgitClient(ForgeStageAccess(scene: .branchList))
    var state = BranchesState(repository: repository)
    #expect(state.rows == .loading)
    state.rows = await ForgeLoader.branchTips(client: client, pages: ForgeCommitPages(), repository: repository)
    let docs = try branch("docs")
    let measured = divergence(ahead: count(0), behind: count(1))
    state.land(.loaded(measured), for: docs)
    let rows = try #require(state.rows.value)
    #expect(rows.first { $0.name == docs }?.counts == .loaded(measured))
    #expect(rows.first { $0.name == docs }?.countsText == "1 behind")
    #expect(rows.filter { $0.name != docs }.allSatisfy { $0.counts == .pending })
    let before = state
    state.land(.loaded(measured), for: try branch("nope"))
    #expect(state == before)
    state.land(.loaded(measured), for: repository.head)
    #expect(state.rows.value?.first?.countsText == nil, "the default branch never reads a count against itself")
    state.land(.failed, for: try wake())
    #expect(state.rows.value?.first { $0.name == (try? wake()) }?.countsText == nil)
    #expect(state.needsCounts(for: docs) == false)
    #expect(state.needsCounts(for: try branch("feat/x")) == true)
    #expect(state.needsCounts(for: repository.head) == false)
}

@Test(.timeLimit(.minutes(1)))
func forgeBranchRowsReadNameSubjectAgeAndCounts() throws {
    var row = BranchRow(name: try wake(), isDefault: false, subject: "Keep the last event id across sleeps", when: nil)
    #expect(row.spoken(age: "1 h") == "fix/wake-on-ship-sleep, Keep the last event id across sleeps, 1 h")
    row.counts = .loaded(divergence(ahead: count(3), behind: count(2)))
    #expect(row.spoken(age: "1 h") == "fix/wake-on-ship-sleep, Keep the last event id across sleeps, 1 h, 3 ahead, 2 behind")
    let main = BranchRow(name: try branch("main"), isDefault: true, subject: "Add ShipRoute", when: nil)
    #expect(main.spoken(age: nil) == "main, default, Add ShipRoute")
}

@Test(.timeLimit(.minutes(1)))
func forgeStackOpensBranchesFromTheRepositoryAndCompareFromBranches() async throws {
    let repository = try await branched()
    let main = try branch("main")
    var stack = ForgeStack()
    let emptyListed = stack.openBranches()
    #expect(!emptyListed)
    stack.openRepo(repository, at: .ref(main))
    let earlyCompare = stack.openCompare(base: main, head: try wake())
    #expect(!earlyCompare)
    let listed = stack.openBranches()
    #expect(listed)
    #expect(stack.routes == [.repo(repository.name), .branches(repository.name)])
    #expect(stack.branches?.rows == .loading)
    #expect(stack.backTitle == "aero")
    #expect(stack.top?.title == "Branches")
    let listedTwice = stack.openBranches()
    #expect(!listedTwice)
    let filed = stack.openFile(try #require(FilePath("README.md")))
    #expect(!filed)
    let compared = stack.openCompare(base: main, head: try wake())
    #expect(compared)
    #expect(stack.routes == [.repo(repository.name), .branches(repository.name), .compare(repository.name)])
    #expect(stack.compare?.base == main)
    #expect(stack.compare?.head == (try wake()))
    #expect(stack.compare?.load == .loading)
    #expect(stack.backTitle == "Branches")
    #expect(stack.top?.title == "Compare")
    let comparedTwice = stack.openCompare(base: main, head: main)
    #expect(!comparedTwice)
    let tip = CommitID.git(try #require(GitOID(ForgeFixtures.wakeTipOID)))
    let committed = stack.openCommit(tip)
    #expect(committed)
    #expect(stack.backTitle == "Compare")
    #expect(stack.commit?.repository == repository.name)
    stack.pop()
    stack.pop()
    #expect(stack.top?.route == .branches(repository.name))
    stack.pop()
    #expect(stack.top?.route == .repo(repository.name))
    #expect(stack.branches == nil)
}

@Test(.timeLimit(.minutes(1)))
func forgeCompareStateSwapsAndChoosesRefs() async throws {
    let repository = try await branched()
    let main = try branch("main")
    let docs = try branch("docs")
    var compare = CompareState(repository: repository, base: main, head: try wake())
    #expect(compare.load == .loading)
    #expect(compare.picking == nil)
    compare.load = .failed(.transport)
    compare.swap()
    #expect(compare.base == (try wake()))
    #expect(compare.head == main)
    #expect(compare.load == .loading)
    compare.picking = .head
    #expect(compare.refs(for: .head).branches.first { $0.isCurrent }?.name == main)
    #expect(compare.refs(for: .base).branches.first { $0.isCurrent }?.name == (try wake()))
    compare.choose(docs, for: .head)
    #expect(compare.head == docs)
    #expect(compare.picking == nil)
    #expect(compare.load == .loading)
    compare.load = .failed(.transport)
    compare.picking = .head
    compare.choose(docs, for: .head)
    #expect(compare.picking == nil)
    #expect(compare.load == .failed(.transport), "choosing the ref already shown reloads nothing")
    compare.choose(docs, for: .base)
    #expect(compare.base == docs)
    #expect(compare.load == .same)
    #expect(compare.sameMessage == "docs and docs are the same")
    compare.swap()
    #expect(compare.load == .same)
    let same = CompareState(repository: repository, base: main, head: main)
    #expect(same.load == .same)
    #expect(same.sameMessage == "main and main are the same")
    #expect(CompareSide.base.title == "Base")
    #expect(CompareSide.head.title == "Head")
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeCompareLandsOnlyForTheRefsItWasAskedFor() async throws {
    let repository = try await branched()
    let main = try branch("main")
    var compare = CompareState(repository: repository, base: main, head: try wake())
    let client = UrgitClient(ForgeStageAccess(scene: .compare))
    let loaded = await ForgeLoader.compare(client: client, pages: ForgeCommitPages(), repo: repository.name, base: main, head: try wake())
    compare.swap()
    compare.land(loaded, base: main, head: try wake())
    #expect(compare.load == .loading, "a reply for the refs before the swap landed after it")
    compare.swap()
    compare.land(loaded, base: main, head: try wake())
    #expect(compare.load == loaded)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeCompareLoadsCommitsAndChangesBetweenTwoBranches() async throws {
    let repository = try await branched()
    let client = UrgitClient(ForgeStageAccess(scene: .compare))
    let main = try branch("main")
    let loaded = await ForgeLoader.compare(client: client, pages: ForgeCommitPages(), repo: repository.name, base: main, head: try wake())
    guard case var .loaded(display) = loaded else {
        Issue.record("compare did not load: \(loaded)")
        return
    }
    #expect(display.commits.map(\.label) == ["4e4e4e4", "3f3f3f3", "3e3e3e3"])
    #expect(display.commits.map(\.subject) == [
        "Keep the last event id across sleeps", "Back off between channel retries", "Reconnect when the ship wakes",
    ])
    #expect(display.commits.allSatisfy { $0.cell != nil })
    #expect(display.files.map(\.id.segments.last) == ["Client.swift", "Routes.swift", "reconnect.md", "wake.png"])
    #expect(display.missing == 0)
    #expect(!display.isEven)
    #expect(display.summary == "3 commits, 4 files changed")
    for row in display.files {
        guard case .pending = row.diff, let texts = row.texts else { continue }
        display.set(DiffDisplay(LineDiff.compare(old: texts.old, new: texts.new), old: texts.old, new: texts.new), at: row.id)
    }
    let added = display.files.compactMap(\.counts).reduce(0) { $0 + $1.added }
    let deleted = display.files.compactMap(\.counts).reduce(0) { $0 + $1.deleted }
    #expect(added > 0)
    #expect(deleted > 0)
    #expect(display.summary == "3 commits, 4 files changed, +\(added) −\(deleted)")
    #expect(display.files.last?.diff == .binary(oldBytes: nil, newBytes: ForgeFixtures.pngSignature.count))

    let swapped = await ForgeLoader.compare(client: client, pages: ForgeCommitPages(), repo: repository.name, base: try wake(), head: main)
    guard case let .loaded(back) = swapped else {
        Issue.record("the swapped compare did not load: \(swapped)")
        return
    }
    #expect(back.commits.map(\.label) == ["a1a1a1a", "d4d4d4d"])
    #expect(back.files.map(\.kind) == [.modified, .modified, .deleted, .deleted])
    #expect(back.summary == "2 commits, 4 files changed")
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeCompareSaysWhenCommitsWereTooFarApartToCount() async throws {
    let repository = try await branched()
    let client = UrgitClient(ForgeStageAccess(scene: .compare))
    let main = try branch("main")
    let tag = try #require(RefName("refs/tags/v1.0.0"))
    let identical = try await client.compare(repository.name, base: .ref(main), head: .ref(tag))
    let uncounted = DivergenceReport(divergence: divergence(ahead: count(0, capped: true), behind: count(0, capped: true)), commits: [])
    let display = CompareDisplay(base: main, head: tag, report: uncounted, comparison: identical)
    #expect(!display.isEven)
    #expect(display.commits.isEmpty)
    #expect(display.summary == "Commits too far apart to count, 0 files changed")
    let changed = try await client.compare(repository.name, base: .ref(main), head: .ref(try wake()))
    let wide = CompareDisplay(base: main, head: try wake(), report: uncounted, comparison: changed)
    #expect(wide.summary == "Commits too far apart to count, 4 files changed")
    let many = DivergenceReport(divergence: divergence(ahead: count(500, capped: true), behind: count(0, capped: true)), commits: [])
    #expect(CompareDisplay(base: main, head: try wake(), report: many, comparison: changed).summary == "500+ commits, 4 files changed")
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeCompareOfABranchBehindTheBaseSaysItHasNothingNew() async throws {
    let repository = try await branched()
    let client = UrgitClient(ForgeStageAccess(scene: .compare))
    let loaded = await ForgeLoader.compare(
        client: client, pages: ForgeCommitPages(), repo: repository.name, base: try branch("main"), head: try branch("docs")
    )
    guard case let .loaded(display) = loaded else {
        Issue.record("compare did not load: \(loaded)")
        return
    }
    #expect(display.commits.isEmpty)
    #expect(display.files.isEmpty)
    #expect(!display.isEven)
    #expect(display.summary == "docs has no commits beyond main")
    let tagged = await ForgeLoader.compare(
        client: client, pages: ForgeCommitPages(), repo: repository.name, base: try branch("main"), head: try #require(RefName("refs/tags/v1.0.0"))
    )
    guard case let .loaded(even) = tagged else {
        Issue.record("compare did not load: \(tagged)")
        return
    }
    #expect(even.isEven)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeCompareFailsWithAProblemThatSaysWhatToDo() async throws {
    let repository = try await branched()
    let client = UrgitClient(ForgeStageAccess(scene: .compare))
    let loaded = await ForgeLoader.compare(
        client: client, pages: ForgeCommitPages(), repo: repository.name, base: try branch("main"), head: try branch("nope")
    )
    #expect(loaded == .failed(.gone(message: "not found")))
    let offline = await ForgeLoader.compare(
        client: UrgitClient(ForgeTestAccess(error: AeroError.closed)), pages: ForgeCommitPages(), repo: repository.name,
        base: try branch("main"), head: try wake()
    )
    #expect(offline == .failed(.transport))
    #expect(ForgeProblem.transport.message == "Check your connection and try again.")
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeStageOpensTheBranchAndCompareScenes() async throws {
    let aero = try #require(RepositoryName("aero"))
    let main = try branch("main")
    let list = await ForgeStage.initialState(.branchList)
    #expect(list.stack.routes == [.repo(aero), .branches(aero)])
    #expect(list.stack.branches?.rows == .loading)
    #expect(list.stack.repo?.repository.branches.count == 4)
    let compare = await ForgeStage.initialState(.compare)
    #expect(compare.stack.routes == [.repo(aero), .branches(aero), .compare(aero)])
    #expect(compare.stack.compare?.base == main)
    #expect(compare.stack.compare?.head == (try wake()))
    #expect(compare.stack.compare?.load == .loading)
    let same = await ForgeStage.initialState(.compareSame)
    #expect(same.stack.routes == [.repo(aero), .branches(aero), .compare(aero)])
    #expect(same.stack.compare?.base == main)
    #expect(same.stack.compare?.head == main)
    #expect(same.stack.compare?.load == .same)
    #expect(ForgeScene(rawValue: "branch-list") == .branchList)
    #expect(ForgeScene(rawValue: "compare-same") == .compareSame)
    let plain = await ForgeStage.initialState(.repo)
    #expect(plain.stack.repo?.repository.branches.count == 3, "only the branch scenes carry the fourth branch")
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeRepositoryOpensCompareWheneverTwoRefsExist() async throws {
    let aero = try #require(RepositoryName("aero"))
    let oneBranch = ForgeFixtures.aero
        .components(separatedBy: "\n")
        .filter { !$0.contains(#"{"name": "refs/heads/docs""#) && !$0.contains(#"{"name": "refs/heads/feat/x""#) }
        .joined(separator: "\n")
        .replacingOccurrences(of: #""branchCount": 3"#, with: #""branchCount": 1"#)
    let repository = try await UrgitClient(ForgeTestAccess(responses: [ForgeTestAccess.json(oneBranch)])).repository(aero)
    #expect(repository.branches.count == 1)
    #expect(repository.tags.count == 2)
    let main = try branch("main")
    let newest = try #require(RefName("refs/tags/v1.0.0"))
    let oldest = try #require(RefName("refs/tags/v0.9.0"))
    var stack = ForgeStack()
    let early = stack.openCompare()
    #expect(!early)
    stack.openRepo(repository, at: .ref(main))
    #expect(stack.repo?.compared?.base == main)
    #expect(stack.repo?.compared?.head == newest)
    let opened = stack.openCompare()
    #expect(opened)
    #expect(stack.routes == [.repo(aero), .compare(aero)])
    #expect(stack.compare?.base == main)
    #expect(stack.compare?.head == newest)
    #expect(stack.compare?.load == .loading)
    #expect(stack.backTitle == "aero")
    let openedTwice = stack.openCompare()
    #expect(!openedTwice)
    stack.pop()
    #expect(stack.top?.route == .repo(aero))

    var onTag = ForgeStack()
    onTag.openRepo(repository, at: .ref(oldest))
    #expect(onTag.repo?.compared?.base == main)
    #expect(onTag.repo?.compared?.head == oldest, "the ref being read is the one compared")

    let seer = try await UrgitClient(ForgeTestAccess(responses: [ForgeTestAccess.json(ForgeFixtures.seer)]))
        .repository(try #require(RepositoryName("seer")))
    var lone = ForgeStack()
    lone.openRepo(seer, at: .ref(main))
    #expect(lone.repo?.compared == nil)
    let loneOpened = lone.openCompare()
    #expect(!loneOpened)
}
