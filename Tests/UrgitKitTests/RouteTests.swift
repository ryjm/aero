import Foundation
import Testing
@testable import AeroKit
@testable import UrgitKit

private let base = "/apps/urgit/api"

private func expectRejected(_ body: () async throws -> some Any) async {
    do {
        _ = try await body()
        Issue.record("expected the fake's 404 to surface")
    } catch let error as UrgitError {
        #expect(error == .rejected(status: 404, message: "repository not found"))
    } catch {
        Issue.record("unexpected error \(error)")
    }
}

private func route(_ target: String, _ body: (UrgitClient) async throws -> some Any) async throws {
    let fake = try FakeAccess.rejecting()
    let client = UrgitClient(fake)
    await expectRejected { try await body(client) }
    #expect(await fake.calls == [FakeAccess.Call(request: .get, target: base + target)])
}

@Test func repositoriesRoute() async throws {
    try await route("/repositories") { try await $0.repositories() }
}

@Test func repositoryRoute() async throws {
    try await route("/repository/aero") { try await $0.repository(try repo("aero")) }
    try await route("/repository/My.Repo-1_x") { try await $0.repository(try repo("My.Repo-1_x")) }
}

@Test func filesRouteOmitsRefWhenRevisionIsNil() async throws {
    try await route("/repository/aero/files") { try await $0.files(try repo("aero")) }
}

@Test func filesRouteEncodesRefAndCommit() async throws {
    try await route("/repository/aero/files?ref=refs%2Fheads%2Ffeat%2Fx") {
        try await $0.files(try repo("aero"), at: .ref(try ref("refs/heads/feat/x")))
    }
    try await route("/repository/aero/files?ref=\(OIDs.feature)") {
        try await $0.files(try repo("aero"), at: .commit(try oid(OIDs.feature)))
    }
}

@Test func fileRouteSpreadsPathSegments() async throws {
    try await route("/repository/aero/file/docs/Read%20Me.md") {
        try await $0.file(try repo("aero"), try file("docs/Read Me.md"))
    }
    try await route("/repository/aero/file/assets/caf%C3%A9.png?ref=r12") {
        try await $0.file(try repo("aero"), try file("assets/café.png"), at: .clay(try clay(12)))
    }
    try await route("/repository/aero/file/README.md?ref=r1.000") {
        try await $0.file(try repo("aero"), try file("README.md"), at: .clay(try clay(1000)))
    }
    try await route("/repository/aero/file/README.md?ref=refs%2Fheads%2Fmain") {
        try await $0.file(try repo("aero"), try file("README.md"), at: .git(.ref(try ref("refs/heads/main"))))
    }
}

@Test func fileHistoryRoute() async throws {
    try await route("/repository/aero/file-history/README.md") {
        try await $0.fileHistory(try repo("aero"), try file("README.md"))
    }
    try await route("/repository/aero/file-history/Sources/App/Main.swift?ref=refs%2Fheads%2Fmain") {
        try await $0.fileHistory(try repo("aero"), try file("Sources/App/Main.swift"), at: .ref(try ref("refs/heads/main")))
    }
}

@Test func blameRoute() async throws {
    try await route("/repository/aero/file-blame/README.md") {
        try await $0.blame(try repo("aero"), try file("README.md"))
    }
    try await route("/repository/aero/file-blame/README.md?ref=r12") {
        try await $0.blame(try repo("aero"), try file("README.md"), at: .clay(try clay(12)))
    }
    try await route("/repository/aero/file-blame/README.md?ref=\(OIDs.main)") {
        try await $0.blame(try repo("aero"), try file("README.md"), at: .git(.commit(try oid(OIDs.main))))
    }
}

@Test func commitsRouteStartsAtOffsetZeroWithLimitFifty() async throws {
    try await route("/repository/aero/commits?offset=0&limit=50") {
        try await $0.commits(try repo("aero"))
    }
    try await route("/repository/aero/commits?ref=refs%2Fheads%2Fmain&offset=0&limit=50") {
        try await $0.commits(try repo("aero"), at: .ref(try ref("refs/heads/main")))
    }
}

@Test(arguments: [(50, "50"), (999, "999"), (1000, "1.000"), (10000, "10.000")])
func commitsCursorRendersOffsetsInHoonDecimal(_ offset: Int, _ rendered: String) async throws {
    let cursor = CommitCursor(repository: try repo("aero"), revision: .ref(try ref("refs/heads/main")), offset: offset)
    try await route("/repository/aero/commits?ref=refs%2Fheads%2Fmain&offset=\(rendered)&limit=50") {
        try await $0.commits(cursor)
    }
    let bare = CommitCursor(repository: try repo("aero"), revision: nil, offset: offset)
    try await route("/repository/aero/commits?offset=\(rendered)&limit=50") {
        try await $0.commits(bare)
    }
}

@Test func commitRouteTakesGitAndClayIdentifiers() async throws {
    try await route("/repository/aero/commit/\(OIDs.main)") {
        try await $0.commit(try repo("aero"), .git(try oid(OIDs.main)))
    }
    try await route("/repository/aero/commit/r12") {
        try await $0.commit(try repo("aero"), .clay(try clay(12)))
    }
    try await route("/repository/aero/commit/r1.234.") {
        try await $0.commit(try repo("aero"), .clay(try clay(1234)))
    }
}

private func wrongCommit(_ fake: FakeAccess, _ id: CommitID) async -> UrgitError? {
    do {
        _ = try await UrgitClient(fake).commit(try repo("aero"), id)
        Issue.record("expected the reply for another commit to be refused")
        return nil
    } catch let error as UrgitError {
        return error
    } catch {
        Issue.record("unexpected error \(error)")
        return nil
    }
}

@Test func commitRefusesAReplyForAnotherCommit() async throws {
    let merge = try oid("0707070707070707070707070707070707070707")
    let git = FakeAccess(response: try Fixture.response("commit-git.json"))
    #expect(await wrongCommit(git, .git(try oid(OIDs.main))) == .wrongCommit(requested: .git(try oid(OIDs.main)), received: .git(merge)))
    let clayDetail = FakeAccess(response: try Fixture.response("commit-clay.json"))
    #expect(await wrongCommit(clayDetail, .clay(try clay(1234))) == .wrongCommit(requested: .clay(try clay(1234)), received: .clay(try clay(12))))
    let mixed = FakeAccess(response: try Fixture.response("commit-clay.json"))
    #expect(await wrongCommit(mixed, .git(merge)) == .wrongCommit(requested: .git(merge), received: .clay(try clay(12))))
}

@Test func commitAcceptsTheReplyForTheRequestedCommit() async throws {
    let merge = try oid("0707070707070707070707070707070707070707")
    let git = FakeAccess(response: try Fixture.response("commit-git.json"))
    #expect(try await UrgitClient(git).commit(try repo("aero"), .git(merge)).commit.id == .git(merge))
    let clayDetail = FakeAccess(response: try Fixture.response("commit-clay.json"))
    #expect(try await UrgitClient(clayDetail).commit(try repo("aero"), .clay(try clay(12))).commit.id == .clay(try clay(12)))
}

@Test func compareRoute() async throws {
    try await route("/repository/aero/compare?base=refs%2Fheads%2Fmain&head=\(OIDs.feature)") {
        try await $0.compare(try repo("aero"), base: .ref(try ref("refs/heads/main")), head: .commit(try oid(OIDs.feature)))
    }
}

@Test func searchRoute() async throws {
    try await route("/repository/aero/search?q=route") {
        try await $0.search(try repo("aero"), try #require(SearchQuery("route")))
    }
    try await route("/repository/aero/search?q=a%20%2B%20b&ref=refs%2Fheads%2Fmain") {
        try await $0.search(try repo("aero"), try #require(SearchQuery("a + b")), at: .ref(try ref("refs/heads/main")))
    }
}

@Test func deskSyncRoute() async throws {
    try await route("/repository/aero/clay/status") { try await $0.deskSync(try repo("aero")) }
}

@Test func activitySubscribesToPeerActivityOnOurShip() async throws {
    let fake = FakeAccess()
    let client = UrgitClient(fake)
    let feed = try await client.activity()
    defer { withExtendedLifetime(feed) {} }
    let watch = FakeAccess.Watch(app: try Term("urgit"), path: try ShipPath("/peer/activity"), ship: nil)
    #expect(await fake.watches == [watch])
    #expect(await fake.calls.isEmpty)
}

@Test func successfulCallsSendNoBodyAndDecodeTheReply() async throws {
    let fake = FakeAccess(responses: [try Fixture.response("commits-git.json"), try Fixture.response("commits-git-end.json")])
    let client = UrgitClient(fake)
    let first = try await client.commits(try repo("aero"), at: .ref(try ref("refs/heads/main")))
    guard case let .cursor(next) = first.next else {
        Issue.record("expected a cursor, got \(first.next)")
        return
    }
    let second = try await client.commits(next)
    #expect(second.next == .end)
    #expect(second.offset == 118)
    #expect(await fake.calls.map(\.request) == [.get, .get])
    #expect(await fake.calls.map(\.target) == [
        base + "/repository/aero/commits?ref=refs%2Fheads%2Fmain&offset=0&limit=50",
        base + "/repository/aero/commits?ref=refs%2Fheads%2Fmain&offset=2&limit=50",
    ])
}
