import Foundation
import Testing
@testable import AeroKit
@testable import UrgitKit

@Test(arguments: ["", ".", "..", "a/b", "a\u{0}", String(repeating: "x", count: 256)])
func directoryPathRejectsTheSegmentsFilePathRejects(_ segment: String) {
    #expect(DirectoryPath(segments: [segment]) == nil)
    #expect(DirectoryPath(segments: ["ok", segment]) == nil)
    #expect(FilePath(segments: [segment]) == nil)
}

@Test func directoryPathAcceptsTheSegmentsFilePathAccepts() throws {
    #expect(DirectoryPath(segments: []) == .root)
    #expect(DirectoryPath(segments: ["a", "b"])?.segments == ["a", "b"])
    #expect(DirectoryPath(segments: ["Read Me", "café", "a..b", "name."])?.segments == ["Read Me", "café", "a..b", "name."])
    #expect(DirectoryPath(segments: [String(repeating: "x", count: 255)]) != nil)
    #expect(FilePath(segments: [String(repeating: "x", count: 255)]) != nil)
}

@Test func directoryPathParsesSlashedFormsAndDropsATrailingSlash() throws {
    #expect(DirectoryPath("") == .root)
    #expect(DirectoryPath("/") == .root)
    #expect(DirectoryPath("a/b")?.segments == ["a", "b"])
    #expect(DirectoryPath("/a/b/")?.segments == ["a", "b"])
    #expect(DirectoryPath("a/b/") == DirectoryPath("a/b"))
    #expect(DirectoryPath("a/") == DirectoryPath("a"))
}

@Test(arguments: ["//", "a//b", "a/../b", "./a", "a/.", "a\u{0}", String(repeating: "x", count: 256)])
func directoryPathRejectsInvalidSlashedInput(_ raw: String) {
    #expect(DirectoryPath(raw) == nil)
}

@Test func rootHasNoNameOrParentAndEveryOtherPathRebuildsFromItsParent() throws {
    #expect(DirectoryPath.root.isRoot)
    #expect(DirectoryPath.root.segments.isEmpty)
    #expect(DirectoryPath.root.name == nil)
    #expect(DirectoryPath.root.parent == nil)
    for slashed in ["a", "a/b", "Sources/App/Screens"] {
        let path = try dir(slashed)
        #expect(!path.isRoot)
        let name = try #require(path.name)
        #expect(path.parent?.appending(name) == path, "\(slashed)")
    }
    #expect(try dir("a").parent == .root)
    #expect(try dir("a/b").parent == dir("a"))
    #expect(try dir("a/b").name == "b")
    #expect(try DirectoryPath.root.appending("a") == dir("a"))
    #expect(DirectoryPath.root.appending("..") == nil)
    #expect(DirectoryPath.root.appending("a/b") == nil)
    #expect(DirectoryPath.root.appending("") == nil)
}

@Test func fileTreeLookupsTakeDirectoryPaths() throws {
    let tree = FileTree(try FileListing.decode(try Fixture.cursor("files.json")))
    #expect(tree.directory(at: .root) == nil)
    #expect(tree.children(at: .root) == tree.children)
    #expect(try tree.directory(at: dir("Sources/App"))?.path == dir("Sources/App"))
    #expect(try tree.children(at: dir("Sources"))?.map(\.name) == ["App"])
    #expect(try tree.children(at: dir("Sources/App"))?.map(\.name) == ["Main.swift"])
    #expect(try tree.directory(at: dir("README.md")) == nil)
    #expect(try tree.children(at: dir("README.md")) == nil)
    #expect(try tree.directory(at: dir("Sources/App/Main.swift")) == nil)
    #expect(try tree.directory(at: dir("nope")) == nil)
    #expect(try tree.directory(at: dir("sources")) == nil)
}

@Test func filePathParentIsADirectoryPathAndAncestryIsStrict() throws {
    let path = try file("a/b/c")
    #expect(try path.parent == dir("a/b"))
    #expect(try file("c").parent == .root)
    #expect(DirectoryPath.root.isAncestor(of: path))
    #expect(try dir("a").isAncestor(of: path))
    #expect(try dir("a/b").isAncestor(of: path))
    #expect(try !dir("a/b/c").isAncestor(of: path))
    #expect(try !dir("a/x").isAncestor(of: path))
    #expect(try !dir("b").isAncestor(of: path))
    #expect(try !dir("a/b/c/d").isAncestor(of: path))
}

@Test func directoryPathsOrderSegmentBySegmentShorterFirst() throws {
    #expect(try DirectoryPath.root < dir("a"))
    #expect(try dir("a") < dir("a/b"))
    #expect(try dir("a/b") < dir("a/c"))
    #expect(try dir("Z") < dir("a"))
    #expect(try dir("a/z") < dir("b"))
    #expect(try !(dir("a") < dir("a")))
    #expect(try [dir("b"), dir("a/b"), dir("a"), .root].sorted() == [.root, dir("a"), dir("a/b"), dir("b")])
    #expect(try file("a") < file("a/b"))
    #expect(try file("a/b") < file("a/c"))
}
