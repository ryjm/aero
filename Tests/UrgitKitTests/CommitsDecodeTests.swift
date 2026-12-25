import Foundation
import Testing
@testable import AeroKit
@testable import UrgitKit

private func decodePage(_ cursor: WireCursor) throws -> CommitPage {
    try CommitPage.decode(cursor, repository: try repo("aero"), revision: .ref(try ref("refs/heads/main")))
}

@Test func gitCommitPageDecodes() throws {
    let page = try decodePage(try Fixture.cursor("commits-git.json"))
    let expected = CommitPage(
        commits: [.git(try jakeCommit()), .git(try adaCommit())],
        offset: 0,
        total: .exact(120),
        next: .cursor(CommitCursor(repository: try repo("aero"), revision: .ref(try ref("refs/heads/main")), offset: 2))
    )
    #expect(page == expected)
}

@Test func lastGitCommitPageEndsTheHistory() throws {
    let page = try decodePage(try Fixture.cursor("commits-git-end.json"))
    #expect(page == CommitPage(commits: [.git(try adaCommit()), .git(try rootCommit())], offset: 118, total: .exact(120), next: .end))
}

@Test func inexactGitHistoryCountDecodes() throws {
    let json = try Fixture.json("commits-git.json").replacing("$.commitCountExact", with: .bool(false))
    #expect(try decodePage(cursor(json)).total == .atLeast(120))
}

@Test func clayCommitPageDecodes() throws {
    let page = try CommitPage.decode(try Fixture.cursor("commits-clay.json"), repository: try repo("aero"), revision: nil)
    let expected = CommitPage(
        commits: [.clay(try clayTwelve()), .clay(try clayEleven())],
        offset: 0,
        total: .exact(12),
        next: .cursor(CommitCursor(repository: try repo("aero"), revision: nil, offset: 2))
    )
    #expect(page == expected)
}

@Test func commitSummaryAccessors() throws {
    let git = CommitSummary.git(try jakeCommit())
    #expect(git.id == .git(try oid(OIDs.main)))
    #expect(git.parents == [.git(try oid(OIDs.second))])
    #expect(git.subject == "Add ShipRoute")
    #expect(git.author == gitSignature("Jake", "jake@example.com", 1_793_048_585, 0))
    #expect(git.committer?.when?.utcOffsetSeconds == 7200)
    let clayCommit = CommitSummary.clay(try clayTwelve())
    #expect(clayCommit.id == .clay(try clay(12)))
    #expect(clayCommit.parents == [.clay(try clay(11))])
    #expect(clayCommit.subject == "Clay revision 12")
    #expect(clayCommit.author == zodSignature(1_793_048_585))
    #expect(clayCommit.committer == zodSignature(1_793_048_585))
    #expect(try clayTwelve().parent == clay(11))
    let first = ClayCommit(revision: try clay(1), subject: "Clay revision 1", author: zodSignature(0), tako: "0v1", timestamp: Date(timeIntervalSince1970: 0), mapped: nil)
    #expect(first.parent == nil)
    #expect(CommitSummary.clay(first).parents.isEmpty)
    #expect(CommitSummary.git(try rootCommit()).parents.isEmpty)
}

private let gitPagePaths = [
    "$.historyKind", "$.commitCount", "$.commitCountExact", "$.offset", "$.nextOffset", "$.hasMore", "$.commits",
    "$.commits[0].oid", "$.commits[0].parent", "$.commits[0].parents", "$.commits[0].subject", "$.commits[0].author",
    "$.commits[0].author.name", "$.commits[0].author.email", "$.commits[0].author.timestamp", "$.commits[0].author.timezone",
    "$.commits[0].committer",
]

@Test(arguments: gitPagePaths)
func gitPageFieldRemovalAndWrongTypeAreMalformedAtThatPath(_ path: String) throws {
    try checkFieldShape("commits-git.json", path, decodePage)
}

private let clayPagePaths = [
    "$.historyKind", "$.revisionCount", "$.offset", "$.nextOffset", "$.hasMore", "$.commits",
    "$.commits[0].kind", "$.commits[0].oid", "$.commits[0].parent", "$.commits[0].parents", "$.commits[0].subject",
    "$.commits[0].author", "$.commits[0].author.name", "$.commits[0].author.email", "$.commits[0].author.timestamp",
    "$.commits[0].author.timezone", "$.commits[0].committer", "$.commits[0].revision", "$.commits[0].tako",
    "$.commits[0].timestampCase", "$.commits[0].gitCommit", "$.commits[0].direction",
]

@Test(arguments: clayPagePaths)
func clayPageFieldRemovalAndWrongTypeAreMalformedAtThatPath(_ path: String) throws {
    try checkFieldShape("commits-clay.json", path, decodePage)
}

@Test func pageEndReasonIsEndCursorOrCapped() throws {
    let ended = try Fixture.json("commits-git.json").replacing("$.hasMore", with: .bool(false))
    #expect(try decodePage(cursor(ended)).next == .end)
    let endedAtLimit = try Fixture.json("commits-git.json")
        .replacing("$.offset", with: .int(9_999))
        .replacing("$.nextOffset", with: .int(10_001))
        .replacing("$.hasMore", with: .bool(false))
    #expect(try decodePage(cursor(endedAtLimit)).next == .end)
    let atLimit = try Fixture.json("commits-git.json")
        .replacing("$.offset", with: .int(9_998))
        .replacing("$.nextOffset", with: .int(10_000))
    let reachable = CommitCursor(repository: try repo("aero"), revision: .ref(try ref("refs/heads/main")), offset: 10_000)
    #expect(try decodePage(cursor(atLimit)).next == .cursor(reachable))
    let pastLimit = try Fixture.json("commits-git.json")
        .replacing("$.offset", with: .int(9_999))
        .replacing("$.nextOffset", with: .int(10_001))
    let page = try decodePage(cursor(pastLimit))
    #expect(page.next == .capped)
    #expect(page.offset == 9_999)
    #expect(page.commits.count == 2)
}

@Test func nextOffsetMustEqualOffsetPlusCount() throws {
    try checkInvariant("commits-git.json", "$.nextOffset", .int(3), decodePage)
    try checkInvariant("commits-clay.json", "$.nextOffset", .int(1), decodePage)
}

@Test func pageCommitsMustMatchHistoryKind() throws {
    let claySummary = try Fixture.json("commits-clay.json").value(at: "$.commits[0]")
    try checkInvariant("commits-git.json", "$.commits[1]", claySummary, expecting: "$.commits[1].kind", decodePage)
    let gitSummary = try Fixture.json("commits-git.json").value(at: "$.commits[0]")
    try checkInvariant("commits-clay.json", "$.commits[1]", gitSummary, expecting: "$.commits[1].kind", decodePage)
    try checkInvariant("commits-clay.json", "$.commits[0].kind", .string("git"), decodePage)
    try checkInvariant("commits-git.json", "$.historyKind", .string("svn"), decodePage)
}

@Test func gitParentMustBeFirstOfParents() throws {
    try checkInvariant("commits-git.json", "$.commits[0].parent", .string(OIDs.root), decodePage)
    try checkInvariant("commits-git.json", "$.commits[0].parent", .string(""), decodePage)
    try checkInvariant("commits-git-end.json", "$.commits[1].parent", .string(OIDs.root), decodePage)
}

@Test func clayParentsMustBePreviousRevision() throws {
    try checkInvariant("commits-clay.json", "$.commits[0].parents", .array([.string("r10")]), decodePage)
    try checkInvariant("commits-clay.json", "$.commits[0].parents", .array([]), decodePage)
    try checkInvariant("commits-clay.json", "$.commits[0].parent", .string("r10"), decodePage)
    try checkInvariant("commits-clay.json", "$.commits[0].revision", .int(13), decodePage)
    try checkInvariant("commits-clay.json", "$.commits[0].oid", .string("r0"), decodePage)
    try checkInvariant("commits-clay.json", "$.commits[0].direction", .string("sideways"), decodePage)
    try checkInvariant("commits-clay.json", "$.commits[0].gitCommit", .string(""), decodePage)
    try checkInvariant("commits-clay.json", "$.commits[0].timestampCase", .string("2026-10-26"), decodePage)
}

@Test func garbageGitTimestampsDecodeLeniently() throws {
    let json = try Fixture.json("commits-git.json")
        .replacing("$.commits[0].author.timestamp", with: .string("garbage"))
        .replacing("$.commits[0].committer.timezone", with: .string("UTC"))
        .replacing("$.commits[1].author.timezone", with: .string("+5"))
        .replacing("$.commits[1].committer.timestamp", with: .string("-5"))
    let page = try decodePage(cursor(json))
    guard case let .git(first) = page.commits[0], case let .git(second) = page.commits[1] else {
        Issue.record("expected git summaries")
        return
    }
    #expect(first.author == Signature(name: "Jake", email: "jake@example.com", when: nil))
    #expect(first.committer == Signature(name: "Jake", email: "jake@example.com", when: nil))
    #expect(second.author?.when == nil)
    #expect(second.committer?.when == nil)
    #expect(page.total == .exact(120))
}

@Test func gitCommitDetailDecodes() throws {
    let detail = try CommitDetail.decode(try Fixture.cursor("commit-git.json"))
    let merge = GitCommit(
        oid: try oid("0707070707070707070707070707070707070707"),
        parents: [try oid(OIDs.second), try oid(OIDs.feature)],
        subject: "Merge feat/x",
        author: gitSignature("Jake", "jake@example.com", 1_793_048_585, 0),
        committer: gitSignature("Jake", "jake@example.com", 1_793_048_585, 0)
    )
    let expected = CommitDetail(
        commit: .git(merge),
        message: "Merge feat/x\n\nBrings the route builder in.\n",
        tree: OIDs.tree,
        changes: ChangeSet(items: [
            FileChange(path: try file("NOTES.md"), kind: .added(new: textBody("notes\n"))),
            FileChange(path: try file("README.md"), kind: .modified(old: textBody("hello\n"), new: textBody("# Aero\n"))),
            FileChange(path: try file(".gitignore"), kind: .deleted(old: textBody(".build/\n"))),
            FileChange(path: try file("data/big.csv"), kind: .modified(old: textBody("hello\n"), new: .tooLarge(byteCount: 300000))),
            FileChange(path: try file("assets/café.png"), kind: .added(new: .inline(.binary(pngSignature)))),
        ], total: 5)
    )
    #expect(detail == expected)
    #expect(detail.changes.isComplete)
    #expect(Blob.text("# Aero\n").byteCount == 7)
    #expect(Blob.binary(pngSignature).byteCount == 8)
}

@Test func clayCommitDetailDecodesPlaceholders() throws {
    let detail = try CommitDetail.decode(try Fixture.cursor("commit-clay.json"))
    let expected = CommitDetail(
        commit: .clay(try clayTwelve()),
        message: "Clay revision 12",
        tree: "0v3.abcde.fghij",
        changes: ChangeSet(items: [
            FileChange(path: try file("app/urgit/hoon"), kind: .modified(old: textBody("hello\n"), new: textBody("# Aero\n"))),
            FileChange(path: try file("lib/git-json/hoon"), kind: .added(new: textBody("notes\n"))),
            FileChange(path: try file("lib/git-clay-view/hoon"), kind: .modified(old: textBody("notes\n"), new: textBody(".build/\n"))),
            FileChange(path: try file("sur/git/hoon"), kind: .modified(old: textBody("hello\n"), new: textBody("notes\n"))),
            FileChange(path: try file("mar/git-action/hoon"), kind: .added(new: textBody("hello\n"))),
            FileChange(path: try file("desk/docket-0"), kind: .modified(old: textBody(".build/\n"), new: textBody("hello\n"))),
            FileChange(path: try file("lib/git-http/hoon"), kind: .modified(old: textBody("hello\n"), new: textBody("# Aero\n"))),
            FileChange(path: try file("lib/git-tree/hoon"), kind: .added(new: textBody(".build/\n"))),
            FileChange(path: try file("gen/urgit-status/hoon"), kind: .added(new: textBody("# Aero\n"))),
            FileChange(path: try file("ted/urgit-sync/hoon"), kind: .modified(old: textBody("notes\n"), new: textBody("hello\n"))),
            FileChange(path: try file("lib/git-blame/hoon"), kind: .modified(old: textBody("hello\n"), new: .tooLarge(byteCount: 300000))),
            FileChange(path: try file("mar/urgit-update/hoon"), kind: .added(new: textBody("notes\n"))),
            FileChange(path: try file("lib/git-codec/hoon"), kind: .modified(old: .notLoaded, new: .notLoaded)),
            FileChange(path: try file("old/thing/hoon"), kind: .deleted(old: textBody("hello\n"))),
        ], total: 14)
    )
    #expect(detail == expected)
    #expect(detail.changes.isComplete)
}

@Test func comparisonDecodes() throws {
    let comparison = try Comparison.decode(try Fixture.cursor("compare.json"))
    let expected = Comparison(
        base: try oid(OIDs.main),
        head: try oid(OIDs.feature),
        changes: ChangeSet(items: [
            FileChange(path: try file("README.md"), kind: .modified(old: textBody("hello\n"), new: textBody("# Aero\n"))),
            FileChange(path: try file(".gitignore"), kind: .deleted(old: textBody(".build/\n"))),
        ], total: 2)
    )
    #expect(comparison == expected)
}

@Test func blobWithNULByteIsBinary() throws {
    let json = try Fixture.json("commit-git.json")
        .replacing("$.changes[0].newContent", with: .string("YQBi"))
        .replacing("$.changes[0].newSize", with: .int(3))
    let detail = try CommitDetail.decode(cursor(json))
    #expect(detail.changes.items[0].kind == .added(new: .inline(.binary(Data([0x61, 0x00, 0x62])))))
}

@Test func invalidUTF8IsBinary() throws {
    let json = try Fixture.json("commit-git.json")
        .replacing("$.changes[0].newContent", with: .string("/w=="))
        .replacing("$.changes[0].newSize", with: .int(1))
    let detail = try CommitDetail.decode(cursor(json))
    #expect(detail.changes.items[0].kind == .added(new: .inline(.binary(Data([0xFF])))))
}

private let gitDetailPaths = [
    "$.commit", "$.commit.oid", "$.commit.parents", "$.tree", "$.message", "$.changedCount", "$.changes",
    "$.changes[0].path", "$.changes[0].status", "$.changes[0].oldSize", "$.changes[0].newSize", "$.changes[0].oldContent",
    "$.changes[0].newContent", "$.changes[0].truncated", "$.changes[3].truncated",
]

@Test(arguments: gitDetailPaths)
func gitDetailFieldRemovalAndWrongTypeAreMalformedAtThatPath(_ path: String) throws {
    try checkFieldShape("commit-git.json", path) { try CommitDetail.decode($0) }
}

private let clayDetailPaths = [
    "$.commit", "$.commit.kind", "$.commit.revision", "$.tree", "$.message", "$.changedCount",
    "$.changesTruncated", "$.changes", "$.changes[10].newSize", "$.changes[12].truncated", "$.changes[13].status",
]

@Test func clayDetailHistoryKindMustBeAString() throws {
    try checkInvariant("commit-clay.json", "$.historyKind", .int(7)) { try CommitDetail.decode($0) }
    let removed = try Fixture.json("commit-clay.json").removing("$.historyKind")
    #expect(malformedPath { try CommitDetail.decode(cursor(removed)) } == "$.commit.kind")
}

@Test(arguments: clayDetailPaths)
func clayDetailFieldRemovalAndWrongTypeAreMalformedAtThatPath(_ path: String) throws {
    try checkFieldShape("commit-clay.json", path) { try CommitDetail.decode($0) }
}

private let comparePaths = ["$.base", "$.head", "$.changedCount", "$.changesTruncated", "$.changes", "$.changes[1].oldContent"]

@Test(arguments: comparePaths)
func compareFieldRemovalAndWrongTypeAreMalformedAtThatPath(_ path: String) throws {
    try checkFieldShape("compare.json", path) { try Comparison.decode($0) }
}

private func decodeDetail(_ cursor: WireCursor) throws -> CommitDetail {
    try CommitDetail.decode(cursor)
}

@Test func addedChangeMustHaveEmptyOldSide() throws {
    try checkInvariant("commit-git.json", "$.changes[0].oldSize", .int(3), decodeDetail)
    try checkInvariant("commit-git.json", "$.changes[0].oldContent", .string("aGVsbG8K"), decodeDetail)
}

@Test func deletedChangeMustHaveEmptyNewSide() throws {
    try checkInvariant("commit-git.json", "$.changes[2].newContent", .string("aGVsbG8K"), decodeDetail)
    try checkInvariant("commit-git.json", "$.changes[2].newSize", .int(6), decodeDetail)
}

@Test func withheldContentRequiresTruncatedFlag() throws {
    try checkInvariant("commit-git.json", "$.changes[3].truncated", .bool(false), decodeDetail)
}

@Test func truncatedFlagRequiresAWithheldSideOutsidePlaceholders() throws {
    try checkInvariant("commit-git.json", "$.changes[1].truncated", .bool(true), decodeDetail)
    try checkInvariant("commit-clay.json", "$.changes[0].truncated", .bool(true), decodeDetail)
}

@Test func invalidBase64IsMalformed() throws {
    try checkInvariant("commit-git.json", "$.changes[0].newContent", .string("!!!!"), decodeDetail)
    try checkInvariant("commit-git.json", "$.changes[2].oldContent", .string("aGVsbG8"), decodeDetail)
}

@Test func decodedLengthMustMatchSize() throws {
    try checkInvariant("commit-git.json", "$.changes[0].newSize", .int(5), expecting: "$.changes[0].newContent", decodeDetail)
    try checkInvariant("commit-git.json", "$.changes[1].oldSize", .int(7), expecting: "$.changes[1].oldContent", decodeDetail)
}

@Test func changeCountCannotExceedChangedCount() throws {
    try checkInvariant("commit-git.json", "$.changedCount", .int(4), decodeDetail)
    try checkInvariant("compare.json", "$.changedCount", .int(1)) { try Comparison.decode($0) }
}

@Test func changesTruncatedMustAgreeWithCounts() throws {
    try checkInvariant("compare.json", "$.changesTruncated", .bool(true)) { try Comparison.decode($0) }
    try checkInvariant("commit-clay.json", "$.changesTruncated", .bool(true), decodeDetail)
}

@Test func unknownChangeStatusIsMalformed() throws {
    try checkInvariant("commit-git.json", "$.changes[0].status", .string("renamed"), decodeDetail)
    try checkInvariant("commit-git.json", "$.changes[0].status", .string("Added"), decodeDetail)
}

@Test func detailKindMustMatchItsSummary() throws {
    let gitSummary = try Fixture.json("commit-git.json").value(at: "$.commit")
    try checkInvariant("commit-clay.json", "$.commit", gitSummary, expecting: "$.commit.kind", decodeDetail)
    let claySummary = try Fixture.json("commit-clay.json").value(at: "$.commit")
    try checkInvariant("commit-git.json", "$.commit", claySummary, expecting: "$.commit.kind", decodeDetail)
    try checkInvariant("commit-clay.json", "$.historyKind", .string("git"), decodeDetail)
}

@Test func incompleteChangeSetsAreGeneratedFromATemplate() throws {
    let template = try Fixture.json("compare.json").value(at: "$.changes[0]")
    let many = JSONValue.array(Array(repeating: template, count: 1000))
    let compare = try Fixture.json("compare.json")
        .replacing("$.changes", with: many)
        .replacing("$.changedCount", with: .int(1003))
        .replacing("$.changesTruncated", with: .bool(true))
    let comparison = try Comparison.decode(cursor(compare))
    #expect(comparison.changes.items.count == 1000)
    #expect(comparison.changes.total == 1003)
    #expect(!comparison.changes.isComplete)
    let detail = try Fixture.json("commit-git.json")
        .replacing("$.changes", with: many)
        .replacing("$.changedCount", with: .int(1003))
    let decoded = try CommitDetail.decode(cursor(detail))
    #expect(!decoded.changes.isComplete)
    #expect(decoded.changes.items.count == 1000)
    let clayCapped = try Fixture.json("commit-clay.json")
        .replacing("$.changes", with: many)
        .replacing("$.changedCount", with: .int(1000))
        .replacing("$.changesTruncated", with: .bool(false))
    #expect(try CommitDetail.decode(cursor(clayCapped)).changes.isComplete)
    let clayShort = try Fixture.json("commit-clay.json")
        .replacing("$.changedCount", with: .int(700))
        .replacing("$.changesTruncated", with: .bool(false))
    #expect(!(try CommitDetail.decode(cursor(clayShort)).changes.isComplete))
}

@Test func commitPageRefusesAnOffsetPastTheLargestInteger() throws {
    let json = try Fixture.json("commits-git.json")
        .replacing("$.offset", with: .int(.max))
        .replacing("$.nextOffset", with: .int(.max))
    #expect(throws: UrgitError.self) { try decodePage(cursor(json)) }
}
