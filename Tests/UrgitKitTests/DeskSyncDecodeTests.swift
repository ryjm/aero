import Foundation
import Testing
@testable import AeroKit
@testable import UrgitKit

@Test func unboundStatusDecodes() throws {
    #expect(try DeskSync.decode(try Fixture.cursor("clay-status-unbound.json")) == .unbound)
}

@Test func inSyncStatusDecodes() throws {
    let expected = DeskSyncStatus(
        desk: try Term("aero"),
        branch: try ref("refs/heads/main"),
        relation: .inSync,
        contentsMatch: true,
        clayRevision: try clay(12),
        branchCommit: try oid(OIDs.main),
        mappedRevision: try clay(12),
        mappedCommit: try oid(OIDs.main),
        canApply: false,
        canPublish: false
    )
    #expect(try DeskSync.decode(try Fixture.cursor("clay-status-in-sync.json")) == .bound(expected))
}

@Test func gitAheadStatusDecodes() throws {
    let expected = DeskSyncStatus(
        desk: try Term("aero"),
        branch: try ref("refs/heads/main"),
        relation: .gitAhead,
        contentsMatch: false,
        clayRevision: try clay(12),
        branchCommit: try oid(OIDs.feature),
        mappedRevision: try clay(12),
        mappedCommit: try oid(OIDs.main),
        canApply: true,
        canPublish: true
    )
    #expect(try DeskSync.decode(try Fixture.cursor("clay-status-git-ahead.json")) == .bound(expected))
}

@Test func zerosAndEmptyStringsMeanNone() throws {
    let expected = DeskSyncStatus(
        desk: try Term("aero"),
        branch: try ref("refs/heads/main"),
        relation: .unmapped,
        contentsMatch: false,
        clayRevision: nil,
        branchCommit: nil,
        mappedRevision: nil,
        mappedCommit: nil,
        canApply: false,
        canPublish: false
    )
    #expect(try DeskSync.decode(try Fixture.cursor("clay-status-diverged-unmapped-zeros.json")) == .bound(expected))
}

@Test func remainingRelationsDecode() throws {
    let diverged = try Fixture.json("clay-status-git-ahead.json").replacing("$.relation", with: .string("diverged"))
    guard case let .bound(status) = try DeskSync.decode(cursor(diverged)) else {
        Issue.record("expected bound")
        return
    }
    #expect(status.relation == .diverged)
    let clayAhead = try Fixture.json("clay-status-git-ahead.json").replacing("$.relation", with: .string("clay-ahead"))
    guard case let .bound(ahead) = try DeskSync.decode(cursor(clayAhead)) else {
        Issue.record("expected bound")
        return
    }
    #expect(ahead.relation == .clayAhead)
    let canonical = try Fixture.json("clay-status-in-sync.json")
        .replacing("$.contentsMatch", with: .bool(false))
        .replacing("$.canonicalDifference", with: .bool(true))
    guard case let .bound(difference) = try DeskSync.decode(cursor(canonical)) else {
        Issue.record("expected bound")
        return
    }
    #expect(difference.relation == .inSync)
    #expect(!difference.contentsMatch)
}

private let boundPaths = [
    "$.bound", "$.desk", "$.branch", "$.relation", "$.contentsMatch", "$.canonicalDifference", "$.clayRevision",
    "$.branchCommit", "$.mappedRevision", "$.mappedCommit", "$.canApply", "$.canPublish",
]

@Test(arguments: boundPaths)
func boundStatusFieldRemovalAndWrongTypeAreMalformedAtThatPath(_ path: String) throws {
    try checkFieldShape("clay-status-in-sync.json", path) { try DeskSync.decode($0) }
}

@Test(arguments: ["$.bound", "$.relation"])
func unboundStatusFieldRemovalAndWrongTypeAreMalformedAtThatPath(_ path: String) throws {
    try checkFieldShape("clay-status-unbound.json", path) { try DeskSync.decode($0) }
}

@Test func canonicalDifferenceMustMatchRelationAndContents() throws {
    try checkInvariant("clay-status-in-sync.json", "$.canonicalDifference", .bool(true)) { try DeskSync.decode($0) }
    try checkInvariant("clay-status-git-ahead.json", "$.canonicalDifference", .bool(true)) { try DeskSync.decode($0) }
}

@Test func unknownRelationIsMalformed() throws {
    try checkInvariant("clay-status-in-sync.json", "$.relation", .string("sideways")) { try DeskSync.decode($0) }
    try checkInvariant("clay-status-in-sync.json", "$.relation", .string("unbound")) { try DeskSync.decode($0) }
    try checkInvariant("clay-status-unbound.json", "$.relation", .string("in-sync")) { try DeskSync.decode($0) }
}

@Test func statusRejectsInvalidScalars() throws {
    try checkInvariant("clay-status-in-sync.json", "$.clayRevision", .int(-1)) { try DeskSync.decode($0) }
    try checkInvariant("clay-status-in-sync.json", "$.branchCommit", .string("abc")) { try DeskSync.decode($0) }
    try checkInvariant("clay-status-in-sync.json", "$.desk", .string("")) { try DeskSync.decode($0) }
    try checkInvariant("clay-status-in-sync.json", "$.branch", .string("")) { try DeskSync.decode($0) }
}
