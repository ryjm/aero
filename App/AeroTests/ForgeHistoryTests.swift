import Foundation
import Testing
@testable import Aero
@testable import AeroKit
@testable import UrgitKit

private let main = RefName.branch("main")

@MainActor private func loadHistory(_ scene: ForgeScene, repo: String = "aero") async throws -> HistoryState {
    let client = UrgitClient(ForgeStageAccess(scene: scene))
    let name = try #require(RepositoryName(repo))
    var state: HistoryState?
    await ForgeLoader.history(client: client, repo: name, at: .ref(try #require(main))) { state = $0 }
    return try #require(state)
}

@MainActor private func loadMore(_ scene: ForgeScene, into state: inout HistoryState) async throws -> Bool {
    let started = state.startMore()
    #expect(started)
    let cursor = try #require(state.loadingCursor)
    var result: Result<CommitPage, ForgeProblem>?
    await ForgeLoader.more(client: UrgitClient(ForgeStageAccess(scene: scene)), cursor: cursor) { result = $0 }
    return state.apply(try #require(result), from: cursor)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeHistoryLoadsTheFirstPage() async throws {
    let state = try await loadHistory(.history)
    guard case let .loaded(rows, total, more, _) = state else {
        Issue.record("Expected a loaded page, got \(state)")
        return
    }
    #expect(rows.count == 50)
    #expect(total == .exact(120))
    guard case .available = more else {
        Issue.record("Expected a cursor for the next page, got \(more)")
        return
    }
    let first = try #require(rows.first)
    #expect(first.label == "a1a1a1a")
    #expect(first.id == .git(try #require(GitOID(ForgeFixtures.addRouteOID))))
    #expect(first.subject == "Add ShipRoute")
    #expect(first.author == "Jake")
    #expect(first.when == Date(timeIntervalSince1970: 1_793_048_585))
    #expect(!first.isMerge)
    #expect(first.mapped == nil)
    #expect(rows[1].label == "d4d4d4d")
    #expect(rows[1].author == "Ada Lovelace")
    #expect(rows[2].isMerge)
    #expect(rows[2].label == "0020020")
    #expect(rows[2].subject == "Merge feat/x into main")
    #expect(rows.filter(\.isMerge).count == 1)
    #expect(Set(rows.map(\.label)).count == 50)
    #expect(state.rows?.count == 50)
    #expect(state.loadingCursor == nil)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeHistoryPagesToTheEndWithoutDuplicates() async throws {
    var state = try await loadHistory(.history)
    let pagedOnce = try await loadMore(.history, into: &state)
    #expect(pagedOnce)
    guard case let .loaded(second, _, .available, _) = state else {
        Issue.record("Expected two pages and a cursor, got \(state)")
        return
    }
    #expect(second.count == 100)
    let pagedTwice = try await loadMore(.history, into: &state)
    #expect(pagedTwice)
    guard case let .loaded(rows, total, more, _) = state else {
        Issue.record("Expected three pages, got \(state)")
        return
    }
    #expect(rows.count == 120)
    #expect(total == .exact(120))
    #expect(more == .end)
    #expect(Set(rows.map(\.id)).count == 120)
    #expect(Set(rows.map(\.label)).count == 120)
    #expect(rows[118].label == "9b9b9b9")
    #expect(rows[119].label == "e5e5e5e")
    #expect(rows[119].author == nil)
    #expect(rows[119].when == nil)
    let ended = state.startMore()
    #expect(!ended)
    #expect(state.loadingCursor == nil)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeHistoryDropsRepeatedRowsAndForeignCursors() async throws {
    let client = UrgitClient(ForgeStageAccess(scene: .history))
    let name = try #require(RepositoryName("aero"))
    let firstPage = try await client.commits(name, at: .ref(try #require(main)))
    guard case let .cursor(fifty) = firstPage.next else {
        Issue.record("Expected a cursor after the first page")
        return
    }
    guard case let .cursor(hundred) = try await client.commits(fifty).next else {
        Issue.record("Expected a cursor after the second page")
        return
    }
    var state = try await loadHistory(.history)
    let started = state.startMore()
    #expect(started)
    #expect(state.loadingCursor == fifty)
    let repeated = state.apply(.success(firstPage), from: fifty)
    #expect(repeated)
    #expect(state.rows?.count == 50)
    guard case .loaded(_, _, .available(fifty), _) = state else {
        Issue.record("Expected the repeated page to leave the cursor at fifty, got \(state)")
        return
    }
    let restarted = state.startMore()
    #expect(restarted)
    let loading = state
    let foreignPage = state.apply(.success(firstPage), from: hundred)
    let foreignFailure = state.apply(.failure(.transport), from: hundred)
    #expect(!foreignPage)
    #expect(!foreignFailure)
    #expect(state == loading)
    var idle = HistoryState.idle
    let idleStarted = idle.startMore()
    let idleApplied = idle.apply(.success(firstPage), from: fifty)
    #expect(!idleStarted)
    #expect(!idleApplied)
    #expect(idle == .idle)
    #expect(HistoryState.More(.cursor(fifty), rows: 50) == .available(fifty))
    #expect(HistoryState.More(.end, rows: 120) == .end)
    #expect(HistoryState.More(.capped, rows: 50) == .capped(beyond: 50))
    #expect(HistoryState(firstPage).rows?.count == 50)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeHistoryReadsClayRows() async throws {
    let state = try await loadHistory(.historyClay, repo: "seer")
    guard case let .loaded(rows, total, more, _) = state else {
        Issue.record("Expected clay rows, got \(state)")
        return
    }
    #expect(rows.count == 12)
    #expect(total == .exact(12))
    #expect(more == .end)
    let first = try #require(rows.first)
    #expect(first.label == "r12")
    #expect(first.id == .clay(try #require(ClayRevision(12))))
    #expect(first.author == "~zod")
    #expect(first.mapped?.commit.hex == ForgeFixtures.seerHeadOID)
    #expect(first.mapped?.direction == .clayToGit)
    #expect(!first.isMerge)
    #expect(rows[1].mapped == nil)
    #expect(rows[1].label == "r11")
    #expect(rows.last?.label == "r1")
    #expect(rows.last?.id == .clay(try #require(ClayRevision(1))))
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeHistoryReportsEmptyAndFailedScenes() async throws {
    #expect(try await loadHistory(.historyEmpty, repo: "scratch") == .empty)
    #expect(try await loadHistory(.historyFailed) == .failed(.notUrgit(status: 500)))
    #expect(HistoryState.empty.rows == nil)
    #expect(HistoryState.failed(.transport).rows == nil)
    #expect(HistoryState.idle.phase == .idle)
    #expect(HistoryState.loading.phase == .loading)
    #expect(HistoryState.empty.phase == .empty)
    #expect(HistoryState.failed(.transport).phase == .failed)
    #expect((try await loadHistory(.history)).phase == .loaded)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeHistoryKeepsItsRowsWhenAPageFails() async throws {
    var state = try await loadHistory(.historyMoreFailed)
    let paged = try await loadMore(.historyMoreFailed, into: &state)
    #expect(paged)
    guard case let .loaded(rows, total, .failed(cursor, problem), _) = state else {
        Issue.record("Expected the rows to stay with a failed page, got \(state)")
        return
    }
    #expect(rows.count == 50)
    #expect(total == .exact(120))
    #expect(problem == .notUrgit(status: 500))
    #expect(state.loadingCursor == nil)
    let retrying = state.startMore()
    #expect(retrying)
    #expect(state.loadingCursor == cursor)
    var retried: Result<CommitPage, ForgeProblem>?
    await ForgeLoader.more(client: UrgitClient(ForgeStageAccess(scene: .history)), cursor: cursor) { retried = $0 }
    let landed = state.apply(try #require(retried), from: cursor)
    #expect(landed)
    #expect(state.rows?.count == 100)
    var capped = HistoryState.loaded(rows: rows, total: .atLeast(10_000), more: .capped(beyond: 50))
    let cappedStarted = capped.startMore()
    #expect(!cappedStarted)
    #expect(capped.rows?.count == 50)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeHistoryStopsWhenCancelledBeforeTheReply() async throws {
    let name = try #require(RepositoryName("aero"))
    let revision = GitRevision.ref(try #require(main))
    let page = ForgeTestAccess.json(ForgeFixtures.aeroCommits(offset: 0))
    let control = ForgeTestAccess(responses: [page])
    var controlLoads: [HistoryState] = []
    await ForgeLoader.history(client: UrgitClient(control), repo: name, at: revision) { controlLoads.append($0) }
    #expect(controlLoads.count == 1)
    #expect(controlLoads.first?.rows?.count == 50)
    #expect(control.targets == ["/apps/urgit/api/repository/aero/commits?ref=refs%2Fheads%2Fmain&offset=0&limit=50"])

    let access = ForgeTestAccess(responses: [page], pauses: true)
    var loads = 0
    let task = Task {
        await ForgeLoader.history(client: UrgitClient(access), repo: name, at: revision) { _ in loads += 1 }
    }
    await access.entered.wait()
    task.cancel()
    access.release.open()
    await task.value
    #expect(loads == 0)

    guard case .loaded(_, _, .available(let cursor), _)? = controlLoads.first else {
        Issue.record("Expected a cursor to page with")
        return
    }
    let paused = ForgeTestAccess(responses: [ForgeTestAccess.json(ForgeFixtures.aeroCommits(offset: 50))], pauses: true)
    var pages = 0
    let more = Task {
        await ForgeLoader.more(client: UrgitClient(paused), cursor: cursor) { _ in pages += 1 }
    }
    await paused.entered.wait()
    more.cancel()
    paused.release.open()
    await more.value
    #expect(pages == 0)
    #expect(paused.targets == ["/apps/urgit/api/repository/aero/commits?ref=refs%2Fheads%2Fmain&offset=50&limit=50"])
}

private typealias Cell = CommitGraph<CommitID>.Row
private typealias Edge = CommitGraph<CommitID>.Edge

private func straight(_ lane: Int) -> Edge { Edge(from: lane, to: lane, kind: .straight) }
private func mergeIn(_ from: Int, _ to: Int) -> Edge { Edge(from: from, to: to, kind: .mergeIn) }
private func branchOut(_ from: Int, _ to: Int) -> Edge { Edge(from: from, to: to, kind: .branchOut) }

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeHistoryRowsCarryTheirGraphCells() async throws {
    let state = try await loadHistory(.history)
    let rows = try #require(state.rows)
    let cells = try rows.map { try #require($0.cell, "\($0.label) has no graph cell") }
    #expect(cells.map(\.id) == rows.map(\.id))
    #expect(cells[0].lane == 0)
    #expect(!cells[0].enters)
    #expect(cells[0].exits == [straight(0)])
    #expect(cells[0].laneCount == 1)
    #expect(rows[0].parents == [.git(try #require(GitOID(ForgeFixtures.wireClientOID)))])
    #expect(cells[1].enters)
    #expect(cells[2].isMerge)
    #expect(cells[2].exits == [straight(0), branchOut(0, 1)])
    #expect(cells[2].laneCount == 2)
    #expect(rows[2].parents.count == 2)
    #expect(cells[3].lane == 0)
    #expect(cells[3].passing == [straight(1)])
    #expect(rows[4].label == "b2b2b2b")
    #expect(cells[4].lane == 1)
    #expect(cells[4].enters)
    #expect(cells[4].exits == [straight(1)])
    #expect(cells[5].lane == 0)
    #expect(cells[5].passing == [straight(1)])
    #expect(cells[6].lane == 1)
    #expect(cells[6].exits == [mergeIn(1, 0)])
    #expect(cells[6].passing == [straight(0)])
    #expect(cells[7].lane == 0)
    #expect(cells[7].laneCount == 1)
    #expect(cells[49].exits == [straight(0)])
    #expect(cells.dropFirst(8).allSatisfy { $0.lane == 0 && $0.laneCount == 1 && $0.passing.isEmpty })
    #expect(cells.allSatisfy { $0.collapsed == 0 })
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeHistoryLanesSurviveAppendingPages() async throws {
    var state = try await loadHistory(.history)
    let firstPage = try #require(state.rows)
    let pagedOnce = try await loadMore(.history, into: &state)
    #expect(pagedOnce)
    let pagedTwice = try await loadMore(.history, into: &state)
    #expect(pagedTwice)
    let rows = try #require(state.rows)
    #expect(rows.count == 120)
    #expect(Array(rows.prefix(50)) == firstPage)
    #expect(rows[50].cell?.enters == true)
    #expect(rows[50].cell?.lane == 0)
    #expect(rows[118].cell?.exits == [straight(0)])
    #expect(rows[119].cell?.lane == 0)
    #expect(rows[119].cell?.exits.isEmpty == true)
    #expect(rows[119].parents.isEmpty)
    let client = UrgitClient(ForgeStageAccess(scene: .history))
    let name = try #require(RepositoryName("aero"))
    var pages: [CommitPage] = [try await client.commits(name, at: .ref(try #require(main)))]
    while case let .cursor(cursor) = try #require(pages.last).next {
        pages.append(try await client.commits(cursor))
    }
    let whole = HistoryState.layOut(pages.flatMap(\.commits))
    #expect(whole == rows)
    let fromSummary = CommitRow(try #require(pages.first?.commits.first))
    #expect(fromSummary.cell == nil)
    #expect(fromSummary.parents == rows[0].parents)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeHistoryRowsSpeakAShortHashButKeepTheWholeSubject() async throws {
    let subject = "import from ~dister-littel-wolfur %toil at 0v1a.94p0e.q8f2e.k3au5.uqipj.ounvh.dc5mt.gr0qu.2ukj0.cpuc8.h2jb8"
    let imported = ForgeFixtures.aeroCommits(offset: 0).replacingOccurrences(of: "Add ShipRoute", with: subject)
    let page = try await UrgitClient(ForgeTestAccess(responses: [ForgeTestAccess.json(imported)])).commits(try #require(RepositoryName("aero")))
    let row = CommitRow(try #require(page.commits.first))
    #expect(row.spoken(age: "3 h", refs: [.head]) == "import from ~dister-littel-wolfur %toil at 0v1a.94p0e…, Jake, 3 h, a1a1a1a, HEAD")
    #expect(row.subject == subject, "the commit itself keeps the whole subject")
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeHistoryRowsWearTheRefsThatPointAtThem() async throws {
    let client = UrgitClient(ForgeStageAccess(scene: .history))
    let name = try #require(RepositoryName("aero"))
    let repository = try await client.repository(name)
    var state = try await loadHistory(.history)
    _ = try await loadMore(.history, into: &state)
    _ = try await loadMore(.history, into: &state)
    let rows = try #require(state.rows)
    #expect(rows[0].refs(in: repository) == [.head, .branch("main"), .tag("v1.0.0")])
    #expect(rows[1].refs(in: repository) == [.branch("docs")])
    #expect(rows[2].refs(in: repository).isEmpty)
    #expect(rows[4].refs(in: repository) == [.branch("feat/x")])
    #expect(rows[119].refs(in: repository) == [.tag("v0.9.0")])
    #expect(rows[0].spoken(age: "3 h", refs: rows[0].refs(in: repository)) == "Add ShipRoute, Jake, 3 h, a1a1a1a, HEAD, branch main, tag v1.0.0")
    #expect(rows[119].spoken(age: nil, refs: rows[119].refs(in: repository)) == "Initial commit, e5e5e5e, tag v0.9.0")
    #expect(rows[2].spoken(age: "22 h", refs: []) == "Merge feat/x into main, Mary, 22 h, 0020020, merge")
    #expect(CommitRef.head.text == "HEAD")
    #expect(CommitRef.branch("main").text == "main")
    #expect(CommitRef.tag("v1.0.0").text == "v1.0.0")
    #expect(Set([CommitRef.head, .branch("x"), .tag("x")].map(\.id)).count == 3)
    let seer = try #require(RepositoryName("seer"))
    let seerRepository = try await UrgitClient(ForgeStageAccess(scene: .historyClay)).repository(seer)
    let clay = try #require(try await loadHistory(.historyClay, repo: "seer").rows)
    #expect(clay.allSatisfy { $0.refs(in: seerRepository).isEmpty })
    #expect(clay[0].cell?.lane == 0)
    #expect(clay[0].cell?.exits == [straight(0)])
    #expect(clay[11].cell?.exits.isEmpty == true)
    #expect(clay.allSatisfy { $0.cell?.laneCount == 1 })
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeHistoryGroupsRowsByDayFromTheInjectedClock() async throws {
    let calendar = ForgeStage.calendar
    let now = ForgeStage.now
    func title(_ seconds: TimeInterval) -> String {
        HistoryDay.title(for: now.addingTimeInterval(-seconds), now: now, calendar: calendar)
    }
    #expect(title(60) == "Today")
    #expect(title(3 * 3600) == "Today")
    #expect(title(18 * 3600) == "Yesterday")
    #expect(title(2 * 86_400) == "Saturday")
    #expect(title(5 * 86_400) == "Wednesday")
    #expect(title(6 * 86_400) == "Tuesday")
    #expect(title(7 * 86_400) == "Oct 19")
    #expect(title(40 * 86_400) == "Sep 16")
    #expect(title(400 * 86_400) == "Sep 21, 2025")
    #expect(title(-86_400) == "Oct 27")
    var state = try await loadHistory(.history)
    _ = try await loadMore(.history, into: &state)
    _ = try await loadMore(.history, into: &state)
    let rows = try #require(state.rows)
    func header(_ index: Int) -> String? {
        HistoryDay.header(for: rows[index], after: index > 0 ? rows[index - 1] : nil, now: now, calendar: calendar)
    }
    #expect(header(0) == "Today")
    #expect(header(1) == nil)
    #expect(header(2) == "Yesterday")
    #expect(header(3) == nil)
    #expect(header(5) == nil)
    #expect(header(6) == "Saturday")
    #expect(header(10) == "Friday")
    #expect(header(119) == nil)
    #expect(rows[119].when == nil)
    let headers = rows.indices.compactMap(header)
    #expect(headers.prefix(7) == ["Today", "Yesterday", "Saturday", "Friday", "Thursday", "Wednesday", "Tuesday"])
    #expect(headers.count == Set(headers).count)
    #expect(headers.dropFirst(7).allSatisfy { $0.hasPrefix("Oct ") || $0.hasPrefix("Sep ") })
    #expect(HistoryDay.header(for: rows[119], after: nil, now: now, calendar: calendar) == nil)
}

@Test func forgeAuthorGlyphIsStableAndDistinct() {
    let jake = AuthorGlyph.cells(for: "Jake")
    #expect(jake == AuthorGlyph.cells(for: "Jake"))
    #expect(jake.count == AuthorGlyph.side * AuthorGlyph.side)
    #expect(jake.contains(true))
    #expect(jake.contains(false))
    #expect(jake != AuthorGlyph.cells(for: "Mary"))
    #expect(AuthorGlyph.cells(for: "~zod") != AuthorGlyph.cells(for: "~nec"))
    #expect(AuthorGlyph.cells(for: "").contains(true))
    for row in 0..<AuthorGlyph.side {
        for column in 0..<AuthorGlyph.side {
            #expect(jake[row * AuthorGlyph.side + column] == jake[row * AuthorGlyph.side + (AuthorGlyph.side - 1 - column)])
        }
    }
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeHistoryRowsOfferTheirFullIdentifierToCopy() async throws {
    let rows = try #require(try await loadHistory(.history).rows)
    #expect(rows[0].copyTitle == "Copy SHA")
    #expect(rows[0].copyText == ForgeFixtures.addRouteOID)
    let clay = try #require(try await loadHistory(.historyClay, repo: "seer").rows)
    #expect(clay[0].copyTitle == "Copy revision")
    #expect(clay[0].copyText == "r12")
}

private func syntheticOID(_ number: Int) throws -> GitOID {
    try #require(GitOID(String(format: "%040x", number)))
}

private func syntheticPage(_ commits: [(Int, [Int])], offset: Int, next: CommitPage.Next) throws -> CommitPage {
    let summaries = try commits.map { number, parents in
        CommitSummary.git(GitCommit(oid: try syntheticOID(number), parents: try parents.map(syntheticOID), subject: "Commit \(number)", author: nil, committer: nil))
    }
    return CommitPage(commits: summaries, offset: offset, total: .atLeast(offset + summaries.count), next: next)
}

@Test @MainActor
func forgeHistoryGutterHoldsWhenALaterPageBringsWiderLanes() throws {
    let name = try #require(RepositoryName("aero"))
    let cursor = CommitCursor(repository: name, revision: nil, offset: 50)
    let linear = try syntheticPage((1...50).map { ($0, [$0 + 1]) }, offset: 0, next: .cursor(cursor))
    let octopus = (51, [52, 60, 70, 80, 90])
    let wide = try syntheticPage([octopus] + (52...59).map { ($0, [$0 + 1]) }, offset: 50, next: .end)
    var state = HistoryState(linear)
    let firstPage = try #require(state.rows)
    #expect(firstPage.allSatisfy { $0.cell?.laneCount == 1 })
    let started = state.startMore()
    #expect(started)
    let landed = state.apply(.success(wide), from: cursor)
    #expect(landed)
    let rows = try #require(state.rows)
    #expect(rows.count == 59)
    #expect(Array(rows.prefix(50)) == firstPage)
    let merge = try #require(rows[50].cell)
    #expect(merge.isMerge)
    #expect(merge.collapsed == 2)
    #expect(merge.laneCount == HistoryState.laneLimit + 1)
    #expect(rows[51].cell?.passing.map(\.from) == Array(1...HistoryState.laneLimit))
    for row in rows {
        let cell = try #require(row.cell)
        let widest = ([cell.lane] + cell.edges.flatMap { [$0.from, $0.to] }).max() ?? 0
        #expect(widest <= HistoryState.laneLimit, "\(row.label) draws lane \(widest)")
        #expect(HistoryLanes.x(widest) + HistoryLanes.margin <= HistoryLanes.width, "\(row.label) overflows the gutter")
    }
    #expect(rows == HistoryState.layOut(linear.commits + wide.commits))
}

@Test func forgeHistoryLaneTonesClearThreeToOneOnTheShore() {
    for (panel, dark) in [(DocketColor.shoreLight, false), (DocketColor.shoreDark, true)] {
        for increased in [false, true] {
            let tones = (0...HistoryState.laneLimit).map { HistoryInk.tone($0, dark: dark, increased: increased) }
            for (lane, tone) in tones.enumerated() {
                #expect(tone.contrast(with: panel) >= 3, "lane \(lane) on the shore, dark \(dark), increased contrast \(increased)")
            }
            #expect(Set(tones.prefix(3).map { "\($0.red) \($0.green) \($0.blue)" }).count == 3, "side lanes share the main lane's tone, dark \(dark)")
        }
    }
}
