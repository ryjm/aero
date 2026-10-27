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
    guard case let .loaded(rows, total, more) = state else {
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
    guard case let .loaded(second, _, .available) = state else {
        Issue.record("Expected two pages and a cursor, got \(state)")
        return
    }
    #expect(second.count == 100)
    let pagedTwice = try await loadMore(.history, into: &state)
    #expect(pagedTwice)
    guard case let .loaded(rows, total, more) = state else {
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
    guard case .loaded(_, _, .available(fifty)) = state else {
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
    guard case let .loaded(rows, total, more) = state else {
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
    guard case let .loaded(rows, total, .failed(cursor, problem)) = state else {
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

    guard case .loaded(_, _, .available(let cursor))? = controlLoads.first else {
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
