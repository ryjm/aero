import Foundation
import Testing
@testable import AeroKit
@testable import UrgitKit

@Test func fileListingDecodes() throws {
    let listing = try FileListing.decode(try Fixture.cursor("files.json"))
    let expected = FileListing(commit: try oid(OIDs.main), files: [
        FileEntry(path: try file("README.md"), size: 1204, lastCommit: try jakeCommit()),
        FileEntry(path: try file("Sources/App/Main.swift"), size: 88, lastCommit: try adaCommit()),
        FileEntry(path: try file("docs/Read Me.md"), size: 12, lastCommit: nil),
        FileEntry(path: try file(".gitignore"), size: 8, lastCommit: nil),
        FileEntry(path: try file("assets/café.png"), size: 2048, lastCommit: try rootCommit()),
    ])
    #expect(listing == expected)
}

private let listingPaths = [
    "$.commit", "$.files", "$.files[0].path", "$.files[0].size", "$.files[0].lastCommit", "$.files[0].lastCommit.oid",
    "$.files[0].lastCommit.parent", "$.files[0].lastCommit.parents", "$.files[0].lastCommit.subject",
    "$.files[0].lastCommit.author", "$.files[0].lastCommit.author.name", "$.files[0].lastCommit.author.email",
    "$.files[0].lastCommit.author.timestamp", "$.files[0].lastCommit.author.timezone", "$.files[0].lastCommit.committer",
    "$.files[2].lastCommit",
]

@Test(arguments: listingPaths)
func listingFieldRemovalAndWrongTypeAreMalformedAtThatPath(_ path: String) throws {
    try checkFieldShape("files.json", path) { try FileListing.decode($0) }
}

@Test func listingPathsMustBeUnique() throws {
    try checkInvariant("files.json", "$.files[1].path", .string("/README.md")) { try FileListing.decode($0) }
}

@Test func listingKeepsPathsThatOnlyLookAlike() throws {
    let decomposed = "assets/cafe\u{301}.png"
    let json = try Fixture.json("files.json").replacing("$.files[0].path", with: .string("/" + decomposed))
    let listing = try FileListing.decode(cursor(json))
    #expect(listing.files.count == 5)
    let tree = FileTree(listing)
    #expect(try tree.file(at: file(decomposed))?.size == 1204)
    #expect(try tree.file(at: file("assets/caf\u{E9}.png"))?.size == 2048)
    #expect(try tree.children(at: dir("assets"))?.count == 2)
}

@Test func listingPathCannotBeBothAFileAndADirectory() throws {
    try checkInvariant("files.json", "$.files[1].path", .string("README.md/Main.swift")) { try FileListing.decode($0) }
    try checkInvariant("files.json", "$.files[0].path", .string("Sources"), expecting: "$.files[1].path") { try FileListing.decode($0) }
    try checkInvariant("files.json", "$.files[0].path", .string("Sources/App"), expecting: "$.files[1].path") { try FileListing.decode($0) }
    let fileUnderFile = try Fixture.json("files.json").replacing("$.files[1].path", with: .string("README.md/Main.swift"))
    #expect(malformedReason { try FileListing.decode(cursor(fileUnderFile)) } == "path is both a file and a directory")
    let directoryThenFile = try Fixture.json("files.json").replacing("$.files[0].path", with: .string("Sources/App"))
    #expect(malformedReason { try FileListing.decode(cursor(directoryThenFile)) } == "path is both a file and a directory")
    let siblings = try Fixture.json("files.json").replacing("$.files[0].path", with: .string("Sources/README.md"))
    #expect(try FileListing.decode(cursor(siblings)).files.count == 5)
}

private func malformedReason<T>(_ body: () throws -> T) -> String? {
    do {
        _ = try body()
        return nil
    } catch let UrgitError.malformed(_, _, reason) {
        return reason
    } catch {
        return nil
    }
}

@Test func listingRejectsInvalidScalars() throws {
    try checkInvariant("files.json", "$.commit", .string("")) { try FileListing.decode($0) }
    try checkInvariant("files.json", "$.files[0].path", .string("/")) { try FileListing.decode($0) }
    try checkInvariant("files.json", "$.files[0].path", .string("/a//b")) { try FileListing.decode($0) }
    try checkInvariant("files.json", "$.files[0].size", .int(-1)) { try FileListing.decode($0) }
    try checkInvariant("files.json", "$.files[0].lastCommit.parents[0]", .string("nope")) { try FileListing.decode($0) }
}

@Test func listingSignaturesAreLenientAboutGitBytes() throws {
    let json = try Fixture.json("files.json").replacing("$.files[0].lastCommit.author.timestamp", with: .string("garbage"))
    let listing = try FileListing.decode(cursor(json))
    #expect(listing.files[0].lastCommit?.author == Signature(name: "Jake", email: "jake@example.com", when: nil))
}

@Test func textFileDecodes() throws {
    let content = try FileContent.decode(try Fixture.cursor("file-text.json"))
    #expect(content == FileContent(path: try file("README.md"), blob: .text("# Aero\n")))
}

@Test func binaryFileDecodes() throws {
    let content = try FileContent.decode(try Fixture.cursor("file-binary.json"))
    #expect(content == FileContent(path: try file("assets/café.png"), blob: .binary(pngSignature)))
}

@Test(arguments: ["$.path", "$.size", "$.encoding", "$.content"])
func fileFieldRemovalAndWrongTypeAreMalformedAtThatPath(_ path: String) throws {
    try checkFieldShape("file-text.json", path) { try FileContent.decode($0) }
}

@Test func fileEncodingMustBeBase64() throws {
    try checkInvariant("file-text.json", "$.encoding", .string("hex")) { try FileContent.decode($0) }
    try checkInvariant("file-text.json", "$.encoding", .string("Base64")) { try FileContent.decode($0) }
}

@Test func fileContentLengthMustMatchSize() throws {
    try checkInvariant("file-text.json", "$.size", .int(6), expecting: "$.content") { try FileContent.decode($0) }
    try checkInvariant("file-text.json", "$.content", .string("!!")) { try FileContent.decode($0) }
}

@Test func emptyFileDecodes() throws {
    let json = try Fixture.json("file-text.json").replacing("$.size", with: .int(0)).replacing("$.content", with: .string(""))
    #expect(try FileContent.decode(cursor(json)).blob == .text(""))
}

@Test func gitFileHistoryDecodes() throws {
    let history = try FileHistory.decode(try Fixture.cursor("file-history-git.json"))
    let expected = FileHistory(path: try file("README.md"), revisions: [
        FileRevision(id: .git(try oid(OIDs.main)), parent: .git(try oid(OIDs.second)), subject: "Add ShipRoute", author: nil, presence: .present(byteCount: 1204)),
        FileRevision(id: .git(try oid(OIDs.second)), parent: .git(try oid(OIDs.root)), subject: "Wire up client", author: nil, presence: .absent),
        FileRevision(id: .git(try oid(OIDs.root)), parent: nil, subject: "Initial commit", author: nil, presence: .present(byteCount: 7)),
    ])
    #expect(history == expected)
}

@Test func clayFileHistoryDecodes() throws {
    let history = try FileHistory.decode(try Fixture.cursor("file-history-clay.json"))
    let expected = FileHistory(path: try file("README.md"), revisions: [
        FileRevision(id: .clay(try clay(12)), parent: .clay(try clay(11)), subject: "Clay revision 12", author: zodSignature(1_793_048_585), presence: .present(byteCount: 1204)),
        FileRevision(id: .clay(try clay(3)), parent: .clay(try clay(2)), subject: "Clay revision 3", author: zodSignature(1_791_014_400), presence: .absent),
        FileRevision(id: .clay(try clay(1)), parent: nil, subject: "Clay revision 1", author: zodSignature(1_790_812_800), presence: .present(byteCount: 7)),
    ])
    #expect(history == expected)
}

private let gitHistoryPaths = ["$.path", "$.commits", "$.commits[0].oid", "$.commits[0].parent", "$.commits[0].subject", "$.commits[0].present", "$.commits[0].size"]

@Test(arguments: gitHistoryPaths)
func gitHistoryFieldRemovalAndWrongTypeAreMalformedAtThatPath(_ path: String) throws {
    try checkFieldShape("file-history-git.json", path) { try FileHistory.decode($0) }
}

private let clayHistoryPaths = [
    "$.path", "$.commits", "$.commits[0].kind", "$.commits[0].oid", "$.commits[0].parent", "$.commits[0].parents",
    "$.commits[0].revision", "$.commits[0].author", "$.commits[0].present", "$.commits[0].size", "$.commits[2].parents",
]

@Test func clayHistoryKindMustBeAString() throws {
    try checkInvariant("file-history-clay.json", "$.historyKind", .int(7)) { try FileHistory.decode($0) }
    let removed = try Fixture.json("file-history-clay.json").removing("$.historyKind")
    #expect(malformedPath { try FileHistory.decode(cursor(removed)) } == "$.commits[0].oid")
}

@Test(arguments: clayHistoryPaths)
func clayHistoryFieldRemovalAndWrongTypeAreMalformedAtThatPath(_ path: String) throws {
    try checkFieldShape("file-history-clay.json", path) { try FileHistory.decode($0) }
}

@Test func absentHistoryEntryMustHaveZeroSize() throws {
    try checkInvariant("file-history-git.json", "$.commits[1].size", .int(3)) { try FileHistory.decode($0) }
    try checkInvariant("file-history-clay.json", "$.commits[1].size", .int(3)) { try FileHistory.decode($0) }
}

@Test func clayHistoryKindMustBeKnown() throws {
    try checkInvariant("file-history-clay.json", "$.historyKind", .string("git")) { try FileHistory.decode($0) }
}

@Test func clayHistoryParentsMustBeThePreviousRevision() throws {
    try checkInvariant("file-history-clay.json", "$.commits[2].parents", .array([.string("r1")])) { try FileHistory.decode($0) }
    try checkInvariant("file-history-clay.json", "$.commits[2].parents", .array([.string("r0")]), expecting: "$.commits[2].parents[0]") { try FileHistory.decode($0) }
}

@Test func gitBlameDecodes() throws {
    let blame = try Blame.decode(try Fixture.cursor("blame-git.json"))
    let expected = Blame(
        sources: [.git(try jakeCommit()), .git(try rootCommit())],
        runs: [BlameRun(lines: 1...2, source: 0), BlameRun(lines: 3...4, source: 1), BlameRun(lines: 5...5, source: 0)],
        lineCount: 5,
        isComplete: true
    )
    #expect(blame == expected)
    #expect(blame.source(ofLine: 3) == .git(try rootCommit()))
    #expect(blame.source(ofLine: 5) == .git(try jakeCommit()))
    #expect(blame.source(ofLine: 0) == nil)
    #expect(blame.source(ofLine: 6) == nil)
}

@Test func clayBlameDecodes() throws {
    let blame = try Blame.decode(try Fixture.cursor("blame-clay.json"))
    #expect(blame == Blame(sources: [.clay(try clayTwelve())], runs: [BlameRun(lines: 1...3, source: 0)], lineCount: 3, isComplete: false))
}

@Test func emptyBlameDecodes() throws {
    let json = try Fixture.json("blame-git.json")
        .replacing("$.lines", with: .array([]))
        .replacing("$.sources", with: .array([]))
        .replacing("$.lineCount", with: .int(0))
        .replacing("$.sourceCount", with: .int(0))
    #expect(try Blame.decode(cursor(json)) == Blame(sources: [], runs: [], lineCount: 0, isComplete: true))
}

private let blamePaths = [
    "$.historyKind", "$.lineCount", "$.sourceCount", "$.truncated", "$.sources", "$.sources[0].oid", "$.sources[1].author",
    "$.lines", "$.lines[0].line", "$.lines[0].source",
]

@Test(arguments: blamePaths)
func blameFieldRemovalAndWrongTypeAreMalformedAtThatPath(_ path: String) throws {
    try checkFieldShape("blame-git.json", path) { try Blame.decode($0) }
}

@Test(arguments: ["$.historyKind", "$.sources[0].kind", "$.sources[0].revision", "$.lines[2].source"])
func clayBlameFieldRemovalAndWrongTypeAreMalformedAtThatPath(_ path: String) throws {
    try checkFieldShape("blame-clay.json", path) { try Blame.decode($0) }
}

@Test func blameSourceIndexMustBeInRange() throws {
    try checkInvariant("blame-git.json", "$.lines[2].source", .int(2)) { try Blame.decode($0) }
}

@Test func blameLinesMustBeConsecutiveFromOne() throws {
    try checkInvariant("blame-git.json", "$.lines[2].line", .int(4)) { try Blame.decode($0) }
    try checkInvariant("blame-git.json", "$.lines[0].line", .int(0)) { try Blame.decode($0) }
}

@Test func blameSourcesMustAllBeUsed() throws {
    let json = try Fixture.json("blame-git.json")
        .replacing("$.lines[2].source", with: .int(0))
        .replacing("$.lines[3].source", with: .int(0))
    #expect(malformedPath { try Blame.decode(cursor(json)) } == "$.sources")
}

@Test func blameCountsMustMatch() throws {
    try checkInvariant("blame-git.json", "$.lineCount", .int(4)) { try Blame.decode($0) }
    try checkInvariant("blame-git.json", "$.sourceCount", .int(3)) { try Blame.decode($0) }
    try checkInvariant("blame-git.json", "$.historyKind", .string("svn")) { try Blame.decode($0) }
}

@Test func searchResultsDecode() throws {
    let results = try SearchResults.decode(try Fixture.cursor("search.json"))
    let secondLine = "Each screen asks the client for one repository at a time and answers from cache so every route is built under the api base"
    let expected = SearchResults(matches: [
        SearchMatch(path: try file("Sources/App/Main.swift"), line: 3, byteColumn: 5, preview: "let route = Routes.files", previewByteOffset: 0),
        SearchMatch(path: try file("docs/Read Me.md"), line: 10, byteColumn: 90, preview: String(secondLine.dropFirst(9)), previewByteOffset: 9),
    ], filesScanned: 14, isComplete: true)
    #expect(results == expected)
    let second = results.matches[1]
    let lineBytes = Array(secondLine.utf8)
    let hit = second.byteColumn - 1
    #expect(Array(lineBytes[hit..<(hit + 5)]) == Array("route".utf8))
    let previewBytes = Array(second.preview.utf8)
    let previewHit = hit - second.previewByteOffset
    #expect(Array(previewBytes[previewHit..<(previewHit + 5)]) == Array("route".utf8))
}

private let searchPaths = [
    "$.matchCount", "$.filesScanned", "$.truncated", "$.results", "$.results[0].path", "$.results[0].line", "$.results[0].column",
    "$.results[0].preview", "$.results[0].previewOffset",
]

@Test(arguments: searchPaths)
func searchFieldRemovalAndWrongTypeAreMalformedAtThatPath(_ path: String) throws {
    try checkFieldShape("search.json", path) { try SearchResults.decode($0) }
}

@Test func searchMatchCountMustMatch() throws {
    try checkInvariant("search.json", "$.matchCount", .int(3)) { try SearchResults.decode($0) }
    let truncated = try Fixture.json("search.json").replacing("$.truncated", with: .bool(true))
    #expect(!(try SearchResults.decode(cursor(truncated)).isComplete))
}
