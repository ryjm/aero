import Foundation
import Testing
@testable import AeroKit
@testable import UrgitKit

private func expectedAero() throws -> Repository {
    Repository(
        name: try repo("aero"),
        owner: try ship("~zod"),
        description: "Native Urbit client",
        visibility: .public,
        head: try ref("refs/heads/main"),
        refs: [
            RefEntry(name: try ref("refs/heads/feat/x"), object: try oid(OIDs.feature), commit: try oid(OIDs.feature), clayRevision: nil),
            RefEntry(name: try ref("refs/heads/main"), object: try oid(OIDs.main), commit: try oid(OIDs.main), clayRevision: try clay(1234)),
            RefEntry(name: try ref("refs/tags/v1.0.0"), object: try oid(OIDs.tag), commit: try oid(OIDs.main), clayRevision: try clay(1234)),
        ],
        protectedRefs: [try ref("refs/heads/main")],
        fileCount: 14,
        history: .atLeast(10000),
        writeTokenSet: true,
        writers: [try ship("~zod"), try ship("~nec")],
        readers: [try ship("~bud"), try ship("~wes")],
        pulls: [
            PullSummary(
                number: try #require(ItemNumber(3)),
                title: "Add route",
                state: .open,
                source: PullSource(ship: try ship("~nec"), repository: "aero-fork", ref: try ref("refs/heads/feat/x")),
                target: try ref("refs/heads/main"),
                head: try oid(OIDs.feature),
                base: try oid(OIDs.main),
                commentCount: 2
            ),
            PullSummary(
                number: try #require(ItemNumber(2)),
                title: "Old attempt",
                state: .merged,
                source: PullSource(ship: try ship("~zod"), repository: "aero", ref: try ref("refs/heads/feat/x")),
                target: try ref("refs/heads/main"),
                head: try oid(OIDs.second),
                base: try oid(OIDs.root),
                commentCount: 0
            ),
        ],
        issues: [
            IssueSummary(
                number: try #require(ItemNumber(1)),
                author: try ship("~bud"),
                title: "Crash on launch",
                state: .closed,
                labels: ["bug"],
                assignees: [try ship("~zod")],
                created: try utc(2026, 10, 20, 9, 5, 0),
                updated: try utc(2026, 10, 21, 18, 30, 12, fraction: 0.5),
                commentCount: 4
            ),
        ],
        releases: [
            ReleaseSummary(tag: "v1.0.0", title: "First release", author: try ship("~zod"), created: try utc(2026, 10, 1)),
        ],
        binding: .bound(desk: try Term("aero"), branch: try ref("refs/heads/main"), lastClay: try clay(1234), lastGit: try oid(OIDs.main)),
        peerOrigin: PeerOrigin(ship: try ship("~sampel-palnet"), repository: try repo("aero")),
        githubOrigin: nil
    )
}

private func expectedScratch() throws -> Repository {
    Repository(
        name: try repo("scratch"),
        owner: try ship("~zod"),
        description: "",
        visibility: .private,
        head: try ref("refs/heads/main"),
        refs: [],
        protectedRefs: [],
        fileCount: 0,
        history: .exact(0),
        writeTokenSet: false,
        writers: [try ship("~zod")],
        readers: [],
        pulls: [],
        issues: [],
        releases: [],
        binding: .unbound,
        peerOrigin: nil,
        githubOrigin: GitHubOrigin(owner: "urbit", repository: "scratch")
    )
}

@Test func repositoriesFixtureDecodes() throws {
    let decoded = try Repository.decodeList(try Fixture.cursor("repositories.json"))
    #expect(decoded == [try expectedAero(), try expectedScratch()])
}

@Test func singleRepositoryUsesTheSameDecoder() throws {
    let json = try Fixture.json("repositories.json").value(at: "$.repositories[0]")
    #expect(try Repository.decode(cursor(json)) == expectedAero())
}

@Test func repositoryDerivedViews() throws {
    let aero = try expectedAero()
    #expect(aero.branches.map(\.name.short) == ["feat/x", "main"])
    #expect(aero.tags.map(\.name.short) == ["v1.0.0"])
    #expect(aero.headCommit == (try oid(OIDs.main)))
    #expect(aero.tags[0].isAnnotatedTag)
    #expect(!aero.branches[0].isAnnotatedTag)
    let scratch = try expectedScratch()
    #expect(scratch.headCommit == nil)
    #expect(scratch.branches.isEmpty)
}

@Test func repositoriesAreSortedByName() throws {
    let json = try Fixture.json("repositories.json")
    let swapped = JSONValue.object(["repositories": .array([try json.value(at: "$.repositories[1]"), try json.value(at: "$.repositories[0]")])])
    #expect(try Repository.decodeList(cursor(swapped)).map(\.name.value) == ["aero", "scratch"])
}

private let repositoryPaths = [
    "$.repositories",
    "$.repositories[0].name", "$.repositories[0].owner", "$.repositories[0].description", "$.repositories[0].publicRead",
    "$.repositories[0].head", "$.repositories[0].refs", "$.repositories[0].refs[0].name", "$.repositories[0].refs[0].oid",
    "$.repositories[0].refs[0].targetOid", "$.repositories[0].refs[0].clayRevision", "$.repositories[0].protectedRefs",
    "$.repositories[0].fileCount", "$.repositories[0].commitCount", "$.repositories[0].commitCountExact",
    "$.repositories[0].branchCount", "$.repositories[0].tagCount", "$.repositories[0].writeTokenSet",
    "$.repositories[0].writers", "$.repositories[0].readers", "$.repositories[0].pullRequests",
    "$.repositories[0].pullRequests[0].number", "$.repositories[0].pullRequests[0].sourceShip",
    "$.repositories[0].pullRequests[0].sourceRepository", "$.repositories[0].pullRequests[0].sourceRef",
    "$.repositories[0].pullRequests[0].targetRef", "$.repositories[0].pullRequests[0].title",
    "$.repositories[0].pullRequests[0].state", "$.repositories[0].pullRequests[0].head",
    "$.repositories[0].pullRequests[0].base", "$.repositories[0].pullRequests[0].commentCount",
    "$.repositories[0].nativeIssues", "$.repositories[0].nativeIssues[0].number", "$.repositories[0].nativeIssues[0].author",
    "$.repositories[0].nativeIssues[0].title", "$.repositories[0].nativeIssues[0].state", "$.repositories[0].nativeIssues[0].labels",
    "$.repositories[0].nativeIssues[0].assignees", "$.repositories[0].nativeIssues[0].created",
    "$.repositories[0].nativeIssues[0].updated", "$.repositories[0].nativeIssues[0].commentCount",
    "$.repositories[0].releases", "$.repositories[0].releases[0].tag", "$.repositories[0].releases[0].title",
    "$.repositories[0].releases[0].author", "$.repositories[0].releases[0].created",
    "$.repositories[0].binding", "$.repositories[0].binding.bound", "$.repositories[0].binding.desk",
    "$.repositories[0].binding.branch", "$.repositories[0].binding.lastClay", "$.repositories[0].binding.lastGit",
    "$.repositories[0].peerOrigin", "$.repositories[0].peerOrigin.ship", "$.repositories[0].peerOrigin.repository",
    "$.repositories[1].githubOrigin", "$.repositories[1].githubOrigin.owner", "$.repositories[1].githubOrigin.repository",
    "$.repositories[1].binding.bound",
]

@Test(arguments: repositoryPaths)
func repositoryFieldRemovalAndWrongTypeAreMalformedAtThatPath(_ path: String) throws {
    try checkFieldShape("repositories.json", path) { try Repository.decodeList($0) }
}

@Test func repositoryRejectsInvalidScalars() throws {
    let decode: (WireCursor) throws -> [Repository] = { try Repository.decodeList($0) }
    try checkInvariant("repositories.json", "$.repositories[0].owner", .string("~zodd"), decode)
    try checkInvariant("repositories.json", "$.repositories[0].head", .string(""), decode)
    try checkInvariant("repositories.json", "$.repositories[0].refs[0].oid", .string("abc"), decode)
    try checkInvariant("repositories.json", "$.repositories[0].refs[0].clayRevision", .int(-1), decode)
    try checkInvariant("repositories.json", "$.repositories[0].pullRequests[0].number", .int(0), decode)
    try checkInvariant("repositories.json", "$.repositories[0].pullRequests[0].state", .string("draft"), decode)
    try checkInvariant("repositories.json", "$.repositories[0].nativeIssues[0].state", .string("merged"), decode)
    try checkInvariant("repositories.json", "$.repositories[0].nativeIssues[0].created", .string("2026-10-20"), decode)
    try checkInvariant("repositories.json", "$.repositories[0].nativeIssues[0].assignees[0]", .string("zod"), decode)
    try checkInvariant("repositories.json", "$.repositories[0].binding.desk", .string("Aero"), decode)
    try checkInvariant("repositories.json", "$.repositories[0].binding.lastClay", .string("1234"), decode)
    try checkInvariant("repositories.json", "$.repositories[0].binding.lastGit", .string("zz"), decode)
    try checkInvariant("repositories.json", "$.repositories[0].peerOrigin.ship", .string("sampel-palnet"), decode)
}

@Test func listSkipsRepositoriesWithInvalidNamesAndSingleDecodeStaysStrict() throws {
    let json = try Fixture.json("repositories.json").replacing("$.repositories[0].name", with: .string("a b"))
    #expect(try Repository.decodeList(cursor(json)) == [try expectedScratch()])
    let single = try json.value(at: "$.repositories[0]")
    #expect(malformedPath { try Repository.decode(cursor(single)) } == "$.name")
    let bothInvalid = try json.replacing("$.repositories[1].name", with: .string(""))
    #expect(try Repository.decodeList(cursor(bothInvalid)).isEmpty)
    let otherwiseMalformed = try json.replacing("$.repositories[1].owner", with: .string("zod"))
    #expect(malformedPath { try Repository.decodeList(cursor(otherwiseMalformed)) } == "$.repositories[1].owner")
}

@Test func peerSuppliedSourceRepositoryIsKeptAsSent() throws {
    let json = try Fixture.json("repositories.json").replacing("$.repositories[0].pullRequests[0].sourceRepository", with: .string("a b"))
    let decoded = try Repository.decodeList(cursor(json))
    #expect(decoded[0].pulls[0].source.repository == "a b")
    #expect(try Repository.decode(cursor(try json.value(at: "$.repositories[0]"))).pulls[0].source.repository == "a b")
    try checkInvariant("repositories.json", "$.repositories[0].peerOrigin.repository", .string("a b")) { try Repository.decodeList($0) }
}

@Test func branchCountMismatchIsMalformed() throws {
    try checkInvariant("repositories.json", "$.repositories[0].branchCount", .int(3)) { try Repository.decodeList($0) }
}

@Test func tagCountMismatchIsMalformed() throws {
    try checkInvariant("repositories.json", "$.repositories[0].tagCount", .int(0)) { try Repository.decodeList($0) }
}

@Test func bindingNoneValuesDecodeToNil() throws {
    let json = try Fixture.json("repositories.json")
        .replacing("$.repositories[0].binding.lastClay", with: .string(""))
        .replacing("$.repositories[0].binding.lastGit", with: .string(""))
    let decoded = try Repository.decodeList(cursor(json))
    #expect(decoded[0].binding == .bound(desk: try Term("aero"), branch: try ref("refs/heads/main"), lastClay: nil, lastGit: nil))
    let zero = try Fixture.json("repositories.json").replacing("$.repositories[0].binding.lastClay", with: .string("0"))
    guard case let .bound(_, _, lastClay, _) = try Repository.decodeList(cursor(zero))[0].binding else {
        Issue.record("expected bound")
        return
    }
    #expect(lastClay == nil)
}

@Test func exactHistoryCountDecodes() throws {
    let json = try Fixture.json("repositories.json").replacing("$.repositories[0].commitCountExact", with: .bool(true))
    #expect(try Repository.decodeList(cursor(json))[0].history == .exact(10000))
}
