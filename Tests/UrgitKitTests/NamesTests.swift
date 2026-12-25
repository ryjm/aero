import Foundation
import Testing
@testable import UrgitKit

@Test func repositoryNameAcceptsTheServerCharacterSet() throws {
    #expect(RepositoryName("aero")?.value == "aero")
    #expect(RepositoryName("My.Repo-1_x")?.value == "My.Repo-1_x")
    #expect(RepositoryName(String(repeating: "a", count: 100)) != nil)
}

@Test(arguments: ["", " ", "a b", "é", "a/b", "a:b", String(repeating: "a", count: 101)])
func repositoryNameRejectsOtherInput(_ raw: String) {
    #expect(RepositoryName(raw) == nil)
}

@Test func repositoryNamesOrderByBytes() throws {
    #expect(try repo("Zeta") < repo("alpha"))
    #expect(try repo("alpha") < repo("beta"))
    #expect(try [repo("b"), repo("a")].sorted() == [repo("a"), repo("b")])
}

@Test func refNameKnowsBranchesAndTags() throws {
    let main = try ref("refs/heads/main")
    #expect(main.kind == .branch)
    #expect(main.short == "main")
    let nested = try ref("refs/heads/feat/x")
    #expect(nested.kind == .branch)
    #expect(nested.short == "feat/x")
    let tag = try ref("refs/tags/v1.0.0")
    #expect(tag.kind == .tag)
    #expect(tag.short == "v1.0.0")
    let other = try ref("HEAD")
    #expect(other.kind == .other)
    #expect(other.short == "HEAD")
    #expect(RefName.branch("main") == main)
    #expect(RefName.branch("") == nil)
    #expect(RefName("") == nil)
    #expect(RefName("a\u{0}b") == nil)
    #expect(try ref("refs/heads/a") < ref("refs/heads/b"))
}

@Test func gitOIDIsFortyLowercaseHexDigits() throws {
    let value = try oid(OIDs.main)
    #expect(value.hex == OIDs.main)
    #expect(value.short == "a1a1a1a")
    #expect(GitOID(OIDs.main.uppercased()) == nil)
    #expect(GitOID(String(OIDs.main.dropLast())) == nil)
    #expect(GitOID(OIDs.main + "0") == nil)
    #expect(GitOID(String(repeating: "g", count: 40)) == nil)
    #expect(GitOID("") == nil)
}

@Test func clayRevisionStartsAtOne() throws {
    #expect(ClayRevision(0) == nil)
    #expect(ClayRevision(-3) == nil)
    #expect(ClayRevision(1)?.number == 1)
    #expect(try clay(2) < clay(10))
}

@Test func filePathSplitsAndValidatesSegments() throws {
    let nested = try file("/docs/Read Me.md")
    #expect(nested.segments == ["docs", "Read Me.md"])
    #expect(nested.name == "Read Me.md")
    #expect(try nested.parent == dir("docs"))
    #expect(try file("docs/Read Me.md") == nested)
    #expect(FilePath(segments: ["docs", "Read Me.md"]) == nested)
    let top = try file(".gitignore")
    #expect(top.name == ".gitignore")
    #expect(top.parent == .root)
    #expect(try file("a.tar.gz").name == "a.tar.gz")
    #expect(try file("name.").name == "name.")
    #expect(try file("a..b").segments == ["a..b"])
    #expect(FilePath(String(repeating: "x", count: 255)) != nil)
    #expect(try file("a/b") < file("a/c"))
    #expect(try file("a") < file("a/b"))
}

@Test(arguments: ["", "/", "a//b", "a/../b", "./a", "a/.", "a\u{0}", String(repeating: "x", count: 256), "/a/"])
func filePathRejectsInvalidInput(_ raw: String) {
    #expect(FilePath(raw) == nil)
}

@Test func filePathRejectsInvalidSegments() {
    #expect(FilePath(segments: []) == nil)
    #expect(FilePath(segments: ["a", ""]) == nil)
    #expect(FilePath(segments: ["a/b"]) == nil)
    #expect(FilePath(segments: [".."]) == nil)
}

@Test func itemNumberAndSearchQueryBounds() {
    #expect(ItemNumber(0) == nil)
    #expect(ItemNumber(1)?.value == 1)
    #expect(SearchQuery("a") == nil)
    #expect(SearchQuery("ab")?.text == "ab")
    #expect(SearchQuery("é") != nil)
    #expect(SearchQuery(String(repeating: "x", count: 200)) != nil)
    #expect(SearchQuery(String(repeating: "x", count: 201)) == nil)
    #expect(SearchQuery(String(repeating: "é", count: 101)) == nil)
}

@Test func commitIdentifiersRenderForTheWire() throws {
    #expect(CommitID.git(try oid(OIDs.main)).pathSegment == OIDs.main)
    #expect(CommitID.clay(try clay(12)).pathSegment == "r12")
    #expect(CommitID.clay(try clay(999)).pathSegment == "r999")
    #expect(CommitID.clay(try clay(1000)).pathSegment == "r1.000.")
    #expect(CommitID.git(try oid(OIDs.main)).description == OIDs.main)
    #expect(CommitID.clay(try clay(1000)).description == "r1000")
    #expect(GitRevision.ref(try ref("refs/heads/main")).wire == "refs/heads/main")
    #expect(GitRevision.commit(try oid(OIDs.main)).wire == OIDs.main)
    #expect(Revision.git(.ref(try ref("refs/heads/main"))).wire == "refs/heads/main")
    #expect(Revision.clay(try clay(7)).wire == "r7")
}

@Test(arguments: ["\u{301}x", "\u{200D}", "\u{FE0F}/a"])
func namesSplitAtSlashBytesBeforeACombiningMark(_ name: String) throws {
    let branch = try ref("refs/heads/" + name)
    #expect(branch.kind == .branch)
    #expect(branch.short == name)
    let tag = try ref("refs/tags/" + name)
    #expect(tag.kind == .tag)
    #expect(tag.short == name)
    let segments = ["src"] + name.unicodeScalars.split(separator: "/").map(String.init)
    #expect(FilePath("/src/" + name)?.segments == segments)
    #expect(DirectoryPath("/src/" + name + "/")?.segments == segments)
    #expect(FilePath("/" + name)?.segments == Array(segments.dropFirst()))
}

@Test func namesThatOnlyLookAlikeStayApart() throws {
    let composed = "caf\u{E9}", decomposed = "cafe\u{301}"
    let refs = try [ref("refs/heads/" + decomposed), ref("refs/heads/" + composed)]
    #expect(refs[0] != refs[1])
    #expect(Set(refs).count == 2)
    #expect(refs[0] < refs[1] && !(refs[1] < refs[0]))
    let files = try [file("src/\(decomposed)/a"), file("src/\(composed)/a")]
    #expect(files[0] != files[1])
    #expect(Set(files).count == 2)
    #expect(files[0] < files[1] && !(files[1] < files[0]))
    #expect(files[0].parent != files[1].parent)
    #expect(Set(files.map(\.parent)).count == 2)
    #expect(files[0].parent.isAncestor(of: files[0]))
    #expect(!files[0].parent.isAncestor(of: files[1]))
    #expect(try file("src/\(composed)/a") == files[1])
}

@Test func slashedPathsKeepTheirEdges() {
    #expect(FilePath("") == nil)
    #expect(FilePath("/") == nil)
    #expect(FilePath("a/") == nil)
    #expect(FilePath("//a") == nil)
    #expect(DirectoryPath("") == .root)
    #expect(DirectoryPath("/") == .root)
    #expect(DirectoryPath("//") == nil)
    #expect(DirectoryPath("a//") == nil)
    #expect(DirectoryPath("/a/b/")?.segments == ["a", "b"])
}
