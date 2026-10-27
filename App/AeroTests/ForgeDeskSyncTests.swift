import Foundation
import Testing
@testable import Aero
@testable import AeroKit
@testable import UrgitKit

private let checkedAt = Date(timeIntervalSince1970: 1_793_059_385)

private func oid(_ digit: Character) throws -> GitOID {
    try #require(GitOID(String(repeating: digit, count: 40)))
}

private func gitCommit(_ digit: Character, parents: [Character], subject: String) throws -> CommitSummary {
    .git(GitCommit(oid: try oid(digit), parents: try parents.map(oid), subject: subject, author: nil, committer: nil))
}

private func status(
    _ relation: SyncRelation,
    clay: Int? = 12,
    mappedRevision: Int? = 12,
    branchCommit: Character? = "a",
    mappedCommit: Character? = "a",
    contentsMatch: Bool? = nil,
    canApply: Bool = false,
    canPublish: Bool = false
) throws -> DeskSyncStatus {
    DeskSyncStatus(
        desk: try Term("aero"),
        branch: try #require(RefName.branch("main")),
        relation: relation,
        contentsMatch: contentsMatch ?? (relation == .inSync),
        clayRevision: clay.flatMap(ClayRevision.init),
        branchCommit: try branchCommit.map(oid),
        mappedRevision: mappedRevision.flatMap(ClayRevision.init),
        mappedCommit: try mappedCommit.map(oid),
        canApply: canApply,
        canPublish: canPublish
    )
}

private func pending(_ subjects: [String], complete: Bool = true) throws -> PendingCommits {
    let digits: [Character] = ["b", "c", "d", "e"]
    var commits: [CommitSummary] = []
    for (index, subject) in subjects.enumerated() {
        let last: [Character] = complete ? ["a"] : ["a", "f"]
        commits.append(try gitCommit(digits[index], parents: index + 1 < subjects.count ? [digits[index + 1]] : last, subject: subject))
    }
    commits.append(try gitCommit("a", parents: [], subject: "Synced"))
    return PendingCommits(commits, head: try oid("b"), base: try oid("a"))
}

private func badge(_ sync: Loadable<DeskReading>) throws -> DeskBadge {
    DeskBadge(sync, repository: try #require(RepositoryName("aero")))
}

private func reading(_ status: DeskSyncStatus, pending: PendingCommits? = nil) -> Loadable<DeskReading> {
    .loaded(DeskReading(sync: .bound(status), pending: pending, checked: checkedAt))
}

@Test func deskBadgeReadsInSync() throws {
    let shown = try badge(reading(try status(.inSync)))
    #expect(shown.word == "In sync")
    #expect(shown.symbol == "checkmark.circle")
    #expect(shown.spoken == "Desk aero is in sync with main")
    #expect(shown.action == .details)
}

@Test func deskBadgeSaysWhenFilesDifferDespiteTheSync() throws {
    let shown = try badge(reading(try status(.inSync, contentsMatch: false)))
    #expect(shown.word == "Files differ")
    #expect(shown.symbol == "exclamationmark.circle")
    #expect(shown.spoken == "Desk aero is in sync with main but its files differ")
    #expect(shown.action == .details)
    #expect(shown.hint == "Shows the desk status")
}

@Test func deskBadgeCountsClayRevisionsWhenTheDeskIsAhead() throws {
    let two = try badge(reading(try status(.clayAhead, clay: 14)))
    #expect(two.word == "Ahead 2")
    #expect(two.symbol == "arrow.up.circle")
    #expect(two.spoken == "Desk aero is 2 revisions ahead of main")
    #expect(two.action == .details)
    #expect(try badge(reading(try status(.clayAhead, clay: 13))).spoken == "Desk aero is 1 revision ahead of main")
    let unmapped = try badge(reading(try status(.clayAhead, clay: 12, mappedRevision: 14)))
    #expect(unmapped.word == "Ahead")
    #expect(unmapped.spoken == "Desk aero is ahead of main")
}

@Test func deskBadgeCountsPendingCommitsWhenTheDeskIsBehind() throws {
    let two = try badge(reading(try status(.gitAhead, branchCommit: "b"), pending: try pending(["Add ShipRoute", "Wire up client"])))
    #expect(two.word == "Behind 2")
    #expect(two.symbol == "arrow.down.circle")
    #expect(two.spoken == "Desk aero is 2 commits behind main")
    let one = try badge(reading(try status(.gitAhead, branchCommit: "b"), pending: try pending(["Add ShipRoute"])))
    #expect(one.word == "Behind 1")
    #expect(one.spoken == "Desk aero is 1 commit behind main")
    let partial = try badge(reading(try status(.gitAhead, branchCommit: "b"), pending: try pending(["Add ShipRoute", "Wire up client"], complete: false)))
    #expect(partial.word == "Behind 2+")
    #expect(partial.spoken == "Desk aero is at least 2 commits behind main")
    let unknown = try badge(reading(try status(.gitAhead, branchCommit: "b")))
    #expect(unknown.word == "Behind")
    #expect(unknown.spoken == "Desk aero is behind main")
}

@Test func deskBadgeNamesBothSidesWhenDiverged() throws {
    let both = try badge(reading(try status(.diverged, clay: 15, branchCommit: "b"), pending: try pending(["Add ShipRoute", "Wire up client"])))
    #expect(both.word == "Diverged 3/2")
    #expect(both.symbol == "arrow.up.arrow.down.circle")
    #expect(both.spoken == "Desk aero has diverged from main: 3 revisions ahead and 2 commits behind")
    let deskOnly = try badge(reading(try status(.diverged, clay: 15, branchCommit: "b")))
    #expect(deskOnly.word == "Diverged")
    #expect(deskOnly.spoken == "Desk aero has diverged from main: 3 revisions ahead")
}

@Test func deskBadgeReadsUnmappedUnboundLoadingAndFailed() throws {
    let unmapped = try badge(reading(try status(.unmapped, clay: nil, mappedRevision: nil, branchCommit: nil, mappedCommit: nil)))
    #expect(unmapped.word == "Not synced")
    #expect(unmapped.symbol == "questionmark.circle")
    #expect(unmapped.spoken == "Desk aero has never synced with main")
    #expect(unmapped.action == .details)
    let unbound = try badge(.loaded(DeskReading(sync: .unbound, pending: nil, checked: checkedAt)))
    #expect(unbound.word == "No desk")
    #expect(unbound.symbol == "minus.circle")
    #expect(unbound.spoken == "No desk is bound to aero")
    #expect(unbound.action == .details)
    let loading = try badge(.loading)
    #expect(loading.word == "Checking")
    #expect(loading.symbol == nil)
    #expect(loading.spoken == "Checking the desk")
    #expect(loading.action == .wait)
    #expect(loading.hint == nil)
    let failed = try badge(.failed(.transport))
    #expect(failed.word == "Retry")
    #expect(failed.symbol == "exclamationmark.triangle")
    #expect(failed.spoken == "Desk status did not load")
    #expect(failed.action == .retry)
    #expect(failed.hint == "Loads the desk status again")
    #expect(try badge(reading(try status(.inSync))).hint == "Shows the desk status")
}

@Test func deskBadgeWordsNeverCarryASeparator() throws {
    let states: [Loadable<DeskReading>] = [
        .loading, .failed(.transport), .loaded(DeskReading(sync: .unbound, pending: nil, checked: checkedAt)),
        reading(try status(.inSync)), reading(try status(.inSync, contentsMatch: false)), reading(try status(.clayAhead, clay: 14)),
        reading(try status(.gitAhead, branchCommit: "b"), pending: try pending(["One", "Two"])),
        reading(try status(.diverged, clay: 15, branchCommit: "b"), pending: try pending(["One", "Two"])),
        reading(try status(.unmapped, clay: nil, mappedRevision: nil, branchCommit: nil, mappedCommit: nil)),
    ]
    for state in states {
        let word = try badge(state).word
        #expect(!word.contains("·"), "\(word) carries a separator that can orphan at large sizes")
        #expect(word.split(separator: " ").count <= 2, "\(word) is longer than a state and a count")
    }
}

@Test func pendingCommitsWalkFromTheBranchToTheSyncedCommit() throws {
    let walked = try pending(["Add ShipRoute", "Wire up client"])
    #expect(walked.rows.map(\.subject) == ["Add ShipRoute", "Wire up client"])
    #expect(walked.isComplete)
    #expect(walked.count == 2)
    let same = PendingCommits([try gitCommit("a", parents: [], subject: "Synced")], head: try oid("a"), base: try oid("a"))
    #expect(same.rows.isEmpty)
    #expect(same.isComplete)
    #expect(same.count == 0)
}

@Test func pendingCommitsSkipWhatTheSyncedCommitAlreadyHasThroughAMerge() throws {
    let commits = [
        try gitCommit("b", parents: ["c"], subject: "Add ShipRoute"),
        try gitCommit("c", parents: ["a", "d"], subject: "Merge feat/x"),
        try gitCommit("a", parents: ["e"], subject: "Synced"),
        try gitCommit("d", parents: ["e"], subject: "Feature work"),
        try gitCommit("e", parents: [], subject: "Initial commit"),
    ]
    let walked = PendingCommits(commits, head: try oid("b"), base: try oid("a"))
    #expect(walked.rows.map(\.subject) == ["Add ShipRoute", "Merge feat/x", "Feature work"])
    #expect(walked.isComplete)
}

@Test func pendingCommitsAreALowerBoundWhenTheWalkLeavesThePage() throws {
    let offPage = PendingCommits([
        try gitCommit("b", parents: ["a", "c"], subject: "Merge feat/y"),
        try gitCommit("a", parents: [], subject: "Synced"),
    ], head: try oid("b"), base: try oid("a"))
    #expect(offPage.rows.map(\.subject) == ["Merge feat/y"])
    #expect(!offPage.isComplete)
    #expect(offPage.count == nil)
    let noBase = PendingCommits([try gitCommit("b", parents: ["c"], subject: "Add ShipRoute")], head: try oid("b"), base: try oid("a"))
    #expect(noBase.rows.isEmpty, "a commit with no known path from the synced commit was listed as missing from the desk")
    #expect(!noBase.isComplete)
    #expect(noBase.count == nil)
    let missingHead = PendingCommits([try gitCommit("a", parents: [], subject: "Synced")], head: try oid("f"), base: try oid("a"))
    #expect(missingHead.rows.isEmpty)
    #expect(!missingHead.isComplete)
    #expect(missingHead.count == nil)
}

@Test func pendingCommitsCountExactlyWhenEveryOneDescendsFromTheSyncedCommit() throws {
    let commits = [
        try gitCommit("b", parents: ["c"], subject: "Add ShipRoute"),
        try gitCommit("c", parents: ["a"], subject: "Wire up client"),
        try gitCommit("a", parents: ["e"], subject: "Synced"),
    ]
    let walked = PendingCommits(commits, head: try oid("b"), base: try oid("a"))
    #expect(walked.rows.map(\.subject) == ["Add ShipRoute", "Wire up client"])
    #expect(walked.isComplete)
    #expect(walked.count == 2)
}

@Test func pendingCommitsLeaveOutWhatTheSyncedCommitMayHaveThroughATruncatedMerge() throws {
    let commits = [
        try gitCommit("b", parents: ["c"], subject: "Add ShipRoute"),
        try gitCommit("c", parents: ["a", "d"], subject: "Merge feat/x"),
        try gitCommit("d", parents: ["f"], subject: "Feature work"),
        try gitCommit("a", parents: ["e"], subject: "Synced"),
    ]
    let walked = PendingCommits(commits, head: try oid("b"), base: try oid("a"))
    #expect(walked.rows.map(\.subject) == ["Add ShipRoute", "Merge feat/x"], "Feature work may already be on the desk through the commit past the page")
    #expect(!walked.isComplete)
    #expect(walked.count == nil)
    let shown = try badge(reading(try status(.gitAhead, branchCommit: "b"), pending: walked))
    #expect(shown.word == "Behind 2+")
    #expect(shown.spoken == "Desk aero is at least 2 commits behind main")
    let report = DeskReport(
        DeskReading(sync: .bound(try status(.gitAhead, branchCommit: "b")), pending: walked, checked: checkedAt),
        repository: try #require(RepositoryName("aero")), now: checkedAt
    )
    #expect(report.pending.map(\.subject) == ["Add ShipRoute", "Merge feat/x"])
    #expect(report.pendingMayContinue)
}

@Test func deskReportSaysWhatToDoNextForEachState() throws {
    let aero = try #require(RepositoryName("aero"))
    func next(_ sync: DeskSync, pending: PendingCommits? = nil) -> String {
        DeskReport(DeskReading(sync: sync, pending: pending, checked: checkedAt), repository: aero, now: checkedAt).next
    }
    #expect(next(.bound(try status(.inSync))) == "Nothing to do until main or the desk changes.")
    #expect(next(.bound(try status(.inSync, contentsMatch: false))) == "The last sync matched, but some desk files differ from main; open urgit on the web to see which.")
    #expect(next(.bound(try status(.gitAhead, canApply: true))) == "Apply main to the desk from urgit on the web to bring it up to date.")
    #expect(next(.bound(try status(.gitAhead))) == "urgit cannot apply main to this desk; open urgit on the web to see why.")
    #expect(next(.bound(try status(.clayAhead, clay: 14, canPublish: true))) == "Publish the desk to main from urgit on the web so the repository has its changes.")
    #expect(next(.bound(try status(.clayAhead, clay: 14))) == "urgit cannot publish this desk to main; open urgit on the web to see why.")
    #expect(next(.bound(try status(.diverged, clay: 15))) == "Both sides changed since the last sync; reconcile them from urgit on the web.")
    #expect(next(.bound(try status(.unmapped))) == "Sync the desk with main once from urgit on the web so Aero can compare them.")
    #expect(next(.unbound) == "Bind a desk to aero from urgit on the web to compare it with a branch.")
    for sentence in [next(.unbound), next(.bound(try status(.inSync))), next(.bound(try status(.inSync, contentsMatch: false)))] {
        #expect(sentence.hasSuffix("."))
        #expect(sentence.filter { $0 == "." }.count == 1, "\(sentence) is more than one sentence")
    }
}

@Test func deskReportListsWhereEachSideStandsAndWhatIsMissing() throws {
    let aero = try #require(RepositoryName("aero"))
    let walked = try pending(["Add ShipRoute", "Wire up client"])
    let report = DeskReport(
        DeskReading(sync: .bound(try status(.diverged, clay: 15, branchCommit: "b")), pending: walked, checked: checkedAt),
        repository: aero, now: checkedAt
    )
    #expect(report.desk == "aero")
    #expect(report.headline == "Diverged 3/2")
    #expect(report.status == "Desk aero has diverged from main: 3 revisions ahead and 2 commits behind.")
    #expect(report.facts.map(\.label) == ["Desk", "main", "Last sync"])
    #expect(report.facts.map(\.values) == [["r15"], ["bbbbbbb"], ["r12", "aaaaaaa"]])
    #expect(report.facts.map(\.spoken) == ["Desk, revision 15", "main, commit bbbbbbb", "Last sync, revision 12, commit aaaaaaa"])
    #expect(report.pending.map(\.subject) == ["Add ShipRoute", "Wire up client"])
    #expect(report.pendingTitle == "Not on the desk")
    #expect(!report.pendingMayContinue)
    #expect(report.checked == "Checked just now")
    let later = DeskReport(
        DeskReading(sync: .bound(try status(.inSync)), pending: nil, checked: checkedAt),
        repository: aero, now: checkedAt.addingTimeInterval(300)
    )
    #expect(later.checked == "Checked 5 min ago")
    let differs = DeskReport(
        DeskReading(sync: .bound(try status(.inSync, contentsMatch: false)), pending: nil, checked: checkedAt),
        repository: aero, now: checkedAt
    )
    #expect(differs.headline == "Files differ")
    #expect(differs.symbol == "exclamationmark.circle")
    #expect(differs.status == "Desk aero is in sync with main but its files differ.")
    #expect(later.pending.isEmpty)
    #expect(later.pendingTitle == nil)
    let never = DeskReport(
        DeskReading(sync: .bound(try status(.unmapped, clay: nil, mappedRevision: nil, branchCommit: nil, mappedCommit: nil)), pending: nil, checked: checkedAt),
        repository: aero, now: checkedAt
    )
    #expect(never.facts.map(\.values) == [["Empty"], ["No commits"], ["Never"]])
    #expect(never.facts.map(\.spoken) == ["Desk, empty", "main, no commits", "Last sync, never"])
    let unbound = DeskReport(DeskReading(sync: .unbound, pending: nil, checked: checkedAt), repository: aero, now: checkedAt)
    #expect(unbound.desk == nil)
    #expect(unbound.facts.isEmpty)
    #expect(unbound.status == "No desk is bound to aero.")
    let partial = DeskReport(
        DeskReading(sync: .bound(try status(.gitAhead, branchCommit: "b")), pending: try pending(["One", "Two"], complete: false), checked: checkedAt),
        repository: aero, now: checkedAt
    )
    #expect(partial.pendingMayContinue)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeLoaderReadsEachStageDeskThroughTheClient() async throws {
    let aero = try #require(RepositoryName("aero"))
    func load(_ scene: ForgeScene) async -> Loadable<DeskReading>? {
        var landed: Loadable<DeskReading>?
        await ForgeLoader.deskSync(client: UrgitClient(ForgeStageAccess(scene: scene)), repo: aero, now: { checkedAt }) { landed = $0 }
        return landed
    }
    let synced = try #require(await load(.repo)?.value)
    #expect(synced.checked == checkedAt)
    #expect(synced.pending == nil)
    guard case let .bound(inSync) = synced.sync else {
        Issue.record("the repo scene desk is not bound")
        return
    }
    #expect(inSync.relation == .inSync)
    let behind = try #require(await load(.repoSyncBehind)?.value)
    #expect(behind.pending?.rows.map(\.subject) == ["Add ShipRoute", "Wire up client"])
    #expect(behind.pending?.isComplete == true)
    #expect(try badge(.loaded(behind)).spoken == "Desk aero is 2 commits behind main")
    let ahead = try #require(await load(.repoSyncAhead)?.value)
    #expect(ahead.pending == nil)
    #expect(try badge(.loaded(ahead)).spoken == "Desk aero is 2 revisions ahead of main")
    let diverged = try #require(await load(.repoSyncDiverged)?.value)
    #expect(try badge(.loaded(diverged)).word == "Diverged 3/2")
    let sheet = try #require(await load(.deskSheet)?.value)
    #expect(sheet == diverged)
    #expect(await load(.repoSyncUnbound)?.value?.sync == .unbound)
    #expect(await load(.repoSyncFailed) == .failed(.notUrgit(status: 500)))
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeLoaderKeepsTheStatusWhenTheMissingCommitsCannotBeRead() async throws {
    let aero = try #require(RepositoryName("aero"))
    let access = ForgeTestAccess(responses: [
        ForgeTestAccess.json(ForgeFixtures.deskSync(.repoSyncBehind)),
        ForgeTestAccess.json(#"{"error":"no"}"#, status: 403),
    ])
    var landed: Loadable<DeskReading>?
    await ForgeLoader.deskSync(client: UrgitClient(access), repo: aero, now: { checkedAt }) { landed = $0 }
    let reading = try #require(landed?.value)
    #expect(reading.pending == nil)
    #expect(try badge(.loaded(reading)).word == "Behind")
    #expect(access.targets == [
        "/apps/urgit/api/repository/aero/clay/status",
        "/apps/urgit/api/repository/aero/commits?ref=refs%2Fheads%2Fmain&offset=0&limit=50",
    ])
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeLoaderAsksForNoHistoryWhenTheDeskIsNotBehind() async throws {
    let aero = try #require(RepositoryName("aero"))
    let access = ForgeTestAccess(responses: [ForgeTestAccess.json(ForgeFixtures.deskSync(.repoSyncAhead))])
    var landed: Loadable<DeskReading>?
    await ForgeLoader.deskSync(client: UrgitClient(access), repo: aero, now: { checkedAt }) { landed = $0 }
    #expect(landed?.value != nil)
    #expect(access.targets == ["/apps/urgit/api/repository/aero/clay/status"])
}

@Test(.timeLimit(.minutes(1)))
func repoStateKeepsTheDeskAcrossRefsAndRetriesOnlyAFailure() async throws {
    let repository = try await UrgitClient(ForgeStageAccess(scene: .repos)).repository(try #require(RepositoryName("aero")))
    var repo = RepoState(repository: repository, revision: .ref(repository.head))
    #expect(repo.sync == .loading)
    #expect(!repo.showingDesk)
    let landed = reading(try status(.inSync))
    repo.sync = landed
    repo.showingDesk = true
    repo.switchRef(try #require(RefName.branch("feat/x")))
    #expect(repo.sync == landed, "switching the ref dropped the desk status, which follows its bound branch")
    repo.retrySync()
    #expect(repo.sync == landed, "retry reloaded a status that had landed")
    repo.sync = .failed(.transport)
    repo.retrySync()
    #expect(repo.sync == .loading)
}
