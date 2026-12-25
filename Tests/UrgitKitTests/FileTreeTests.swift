import Foundation
import Testing
@testable import AeroKit
@testable import UrgitKit

@Test func fixtureListingBuildsTheExpectedTree() throws {
    let listing = try FileListing.decode(try Fixture.cursor("files.json"))
    let tree = FileTree(listing)
    let main = try FileEntry(path: file("Sources/App/Main.swift"), size: 88, lastCommit: adaCommit())
    let app = FileTree.Directory(name: "App", path: try dir("Sources/App"), children: [.file(main)], fileCount: 1, lastCommit: try adaCommit())
    let cafe = try FileEntry(path: file("assets/café.png"), size: 2048, lastCommit: rootCommit())
    let readMe = try FileEntry(path: file("docs/Read Me.md"), size: 12, lastCommit: nil)
    let expected: [FileTree.Node] = [
        .directory(FileTree.Directory(name: "assets", path: try dir("assets"), children: [.file(cafe)], fileCount: 1, lastCommit: try rootCommit())),
        .directory(FileTree.Directory(name: "docs", path: try dir("docs"), children: [.file(readMe)], fileCount: 1, lastCommit: nil)),
        .directory(FileTree.Directory(name: "Sources", path: try dir("Sources"), children: [.directory(app)], fileCount: 1, lastCommit: try adaCommit())),
        .file(try FileEntry(path: file(".gitignore"), size: 8, lastCommit: nil)),
        .file(try FileEntry(path: file("README.md"), size: 1204, lastCommit: jakeCommit())),
    ]
    #expect(tree.commit == listing.commit)
    #expect(tree.children == expected)
    #expect(tree.fileCount == 5)
    #expect(tree.lastCommit == (try jakeCommit()))
    #expect(tree.children.map(\.name) == ["assets", "docs", "Sources", ".gitignore", "README.md"])
}

@Test func sameListingAlwaysGivesAnEqualTree() throws {
    let listing = try FileListing.decode(try Fixture.cursor("files.json"))
    let first = FileTree(listing)
    let second = FileTree(listing)
    #expect(first == second)
    #expect(first.hashValue == second.hashValue)
}

@Test func directoriesPrecedeFilesAndNamesFoldAsciiCaseWithRawBytesAsTieBreak() throws {
    var files: [FileEntry] = []
    for name in ["b", "B", "a", "_", "Zed", "zed"] {
        files.append(FileEntry(path: try file(name), size: 1, lastCommit: nil))
    }
    for directory in ["src", "Src"] {
        files.append(FileEntry(path: try file("\(directory)/inner"), size: 1, lastCommit: nil))
    }
    let tree = FileTree(FileListing(commit: try oid(OIDs.main), files: files))
    #expect(tree.children.map(\.name) == ["Src", "src", "_", "a", "B", "b", "Zed", "zed"])
    #expect(tree.children.prefix(2).allSatisfy { if case .directory = $0 { return true } else { return false } })
    #expect(tree.children.dropFirst(2).allSatisfy { if case .file = $0 { return true } else { return false } })
}

@Test func directoryRollUpPicksTheNewestDescendantCommit() throws {
    let early = try commit("1111111111111111111111111111111111111111", committer: 100, author: 100)
    let late = try commit("2222222222222222222222222222222222222222", committer: 300, author: 50)
    let timeless = try commit("3333333333333333333333333333333333333333", committer: nil, author: nil)
    let tree = FileTree(FileListing(commit: try oid(OIDs.main), files: [
        FileEntry(path: try file("dir/a"), size: 1, lastCommit: nil),
        FileEntry(path: try file("dir/b"), size: 1, lastCommit: early),
        FileEntry(path: try file("dir/deep/c"), size: 1, lastCommit: late),
        FileEntry(path: try file("dir/d"), size: 1, lastCommit: timeless),
    ]))
    #expect(try #require(tree.directory(at: dir("dir"))).lastCommit == late)
    #expect(try #require(tree.directory(at: dir("dir/deep"))).lastCommit == late)
    #expect(tree.lastCommit == late)
}

@Test func directoryRollUpBreaksTiesByAuthorTimeThenLowerOid() throws {
    let olderAuthor = try commit("bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb", committer: 500, author: 10)
    let newerAuthor = try commit("cccccccccccccccccccccccccccccccccccccccc", committer: 500, author: 20)
    let tied = FileTree(FileListing(commit: try oid(OIDs.main), files: [
        FileEntry(path: try file("dir/a"), size: 1, lastCommit: olderAuthor),
        FileEntry(path: try file("dir/b"), size: 1, lastCommit: newerAuthor),
    ]))
    #expect(try #require(tied.directory(at: dir("dir"))).lastCommit == newerAuthor)
    let higher = try commit("ffffffffffffffffffffffffffffffffffffffff", committer: 500, author: 20)
    let lower = try commit("0000000000000000000000000000000000000000", committer: 500, author: 20)
    let twins = FileTree(FileListing(commit: try oid(OIDs.main), files: [
        FileEntry(path: try file("dir/a"), size: 1, lastCommit: higher),
        FileEntry(path: try file("dir/b"), size: 1, lastCommit: lower),
    ]))
    #expect(try #require(twins.directory(at: dir("dir"))).lastCommit == lower)
}

@Test func timelessCommitsLoseToAnyTimedCommitAndStandAlone() throws {
    let timeless = try commit("3333333333333333333333333333333333333333", committer: nil, author: nil)
    let authorOnly = try commit("4444444444444444444444444444444444444444", committer: nil, author: 5)
    let alone = FileTree(FileListing(commit: try oid(OIDs.main), files: [
        FileEntry(path: try file("dir/a"), size: 1, lastCommit: timeless),
        FileEntry(path: try file("dir/b"), size: 1, lastCommit: nil),
    ]))
    #expect(try #require(alone.directory(at: dir("dir"))).lastCommit == timeless)
    let mixed = FileTree(FileListing(commit: try oid(OIDs.main), files: [
        FileEntry(path: try file("dir/a"), size: 1, lastCommit: timeless),
        FileEntry(path: try file("dir/b"), size: 1, lastCommit: authorOnly),
    ]))
    #expect(try #require(mixed.directory(at: dir("dir"))).lastCommit == authorOnly)
    let silent = FileTree(FileListing(commit: try oid(OIDs.main), files: [
        FileEntry(path: try file("dir/a"), size: 1, lastCommit: nil),
    ]))
    #expect(try #require(silent.directory(at: dir("dir"))).lastCommit == nil)
    #expect(silent.lastCommit == nil)
}

@Test func lookupsAnswerDirectoriesAndRejectFilesAndMissingPaths() throws {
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

@Test func fileLookupAnswersLeavesWithTheirListingEntry() throws {
    let tree = FileTree(try FileListing.decode(try Fixture.cursor("files.json")))
    let main = try #require(tree.file(at: file("Sources/App/Main.swift")))
    #expect(main.size == 88)
    #expect(main.lastCommit == (try adaCommit()))
    #expect(try tree.file(at: file("README.md"))?.lastCommit == jakeCommit())
    #expect(try tree.file(at: file("docs/Read Me.md"))?.lastCommit == nil)
    #expect(try tree.file(at: file("Sources/App")) == nil)
    #expect(try tree.file(at: file("Sources/App/main.swift")) == nil)
    #expect(try tree.file(at: file("Sources/Kit/Main.swift")) == nil)
    #expect(try tree.file(at: file("nope")) == nil)
}

@Test func generatedListingKeepsEveryLeafOnceAndEveryPrefixOnce() throws {
    var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
    func next(_ bound: Int) -> Int {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((seed >> 33) % UInt64(bound))
    }
    let segments = ["Alpha", "alpha", "beta", "Gamma", "delta", "_x", "Read Me", "caf\u{E9}", "cafe\u{301}"]
    var paths: Set<FilePath> = []
    while paths.count < 200 {
        let depth = 1 + next(5)
        let picked = (0..<depth).map { _ in segments[next(segments.count)] } + ["leaf\(next(40))"]
        if let path = FilePath(segments: picked) { paths.insert(path) }
    }
    var files: [FileEntry] = []
    for path in paths {
        let stamped = next(3) == 0 ? nil : try commit(String(repeating: "a", count: 40), committer: next(1000), author: nil)
        files.append(FileEntry(path: path, size: next(5000), lastCommit: stamped))
    }
    let listing = FileListing(commit: try oid(OIDs.main), files: files)
    let tree = FileTree(listing)

    #expect(tree.fileCount == files.count)
    #expect(tree.commit == listing.commit)
    for entry in files {
        let siblings = try #require(tree.children(at: entry.path.parent))
        #expect(siblings.filter { $0 == .file(entry) }.count == 1)
        var prefix = DirectoryPath.root
        for segment in entry.path.parent.segments {
            let level = try #require(tree.children(at: prefix))
            let matches = level.filter {
                if case let .directory(directory) = $0 { return directory.name.utf8.elementsEqual(segment.utf8) } else { return false }
            }
            #expect(matches.count == 1, "\(segment) under \(prefix.segments) appears \(matches.count) times")
            prefix = try #require(prefix.appending(segment))
            #expect(tree.directory(at: prefix)?.path == prefix)
        }
    }
    var expectedLeaves = 0
    checkLevel(tree.children, in: tree, under: .root, leaves: &expectedLeaves)
    #expect(expectedLeaves == files.count)
}

private func checkLevel(_ nodes: [FileTree.Node], in tree: FileTree, under path: DirectoryPath, leaves: inout Int) {
    var seenFile = false
    var previous: FileTree.Node?
    for node in nodes {
        switch node {
        case let .directory(directory):
            #expect(!seenFile, "directory \(directory.name) after a file under \(path.segments)")
            #expect(directory.path == path.appending(directory.name))
            var inner = 0
            checkLevel(directory.children, in: tree, under: directory.path, leaves: &inner)
            #expect(directory.fileCount == inner, "fileCount under \(directory.path.segments)")
            let newest = directory.children.reduce(nil as GitCommit?) { FileTree.newer($0, $1.lastCommit) }
            #expect(directory.lastCommit == newest)
            leaves += inner
        case let .file(file):
            seenFile = true
            #expect(file.path.parent == path)
            leaves += 1
        }
        if let previous, (previous.isDirectory == node.isDirectory) {
            #expect(FileTree.precedes(previous.name, node.name), "\(previous.name) before \(node.name) under \(path.segments)")
        }
        previous = node
    }
}

@Test func tenThousandPathsBuildUnderFiftyMilliseconds() throws {
    var files: [FileEntry] = []
    files.reserveCapacity(10_000)
    for index in 0..<10_000 {
        let segments = [
            "d\(index % 7)", "e\(index / 7 % 5)", "f\(index / 35 % 4)", "g\(index / 140 % 3)", "h\(index / 420 % 2)", "file\(index).txt",
        ]
        files.append(FileEntry(path: try #require(FilePath(segments: segments)), size: index, lastCommit: nil))
    }
    let listing = FileListing(commit: try oid(OIDs.main), files: files)
    var count = 0
    var elapsed = Duration.seconds(1)
    for _ in 0..<3 {
        elapsed = min(elapsed, ContinuousClock().measure { count = FileTree(listing).fileCount })
    }
    #expect(count == 10_000)
    #if DEBUG
    #expect(elapsed > .zero)
    #else
    #expect(elapsed < .milliseconds(50), "built in \(elapsed)")
    #endif
}

private extension FileTree.Node {
    var isDirectory: Bool {
        if case .directory = self { return true }
        return false
    }
}

private func commit(_ hex: String, committer: Int?, author: Int?) throws -> GitCommit {
    GitCommit(
        oid: try oid(hex),
        parents: [],
        subject: "Commit \(hex.prefix(4))",
        author: author.map { gitSignature("Author", "author@example.com", $0, 0) },
        committer: committer.map { gitSignature("Committer", "committer@example.com", $0, 0) }
    )
}

@Test func treeFindsTheReadmeAtEachLevelPreferringMarkdown() throws {
    let tree = FileTree(FileListing(commit: try oid(OIDs.main), files: [
        FileEntry(path: try file("readme.txt"), size: 1, lastCommit: nil),
        FileEntry(path: try file("README.md"), size: 1, lastCommit: nil),
        FileEntry(path: try file("README"), size: 1, lastCommit: nil),
        FileEntry(path: try file("docs/Read Me.md"), size: 1, lastCommit: nil),
        FileEntry(path: try file("docs/readme.markdown"), size: 1, lastCommit: nil),
        FileEntry(path: try file("lib/README.txt"), size: 1, lastCommit: nil),
        FileEntry(path: try file("lib/README.md.bak"), size: 1, lastCommit: nil),
        FileEntry(path: try file("src/readme/index.md"), size: 1, lastCommit: nil),
        FileEntry(path: try file("src/main.swift"), size: 1, lastCommit: nil),
    ]))
    #expect(tree.readme(at: .root)?.path == (try file("README.md")))
    #expect(tree.readme(at: try dir("docs"))?.path == (try file("docs/readme.markdown")))
    #expect(tree.readme(at: try dir("lib"))?.path == (try file("lib/README.txt")))
    #expect(tree.readme(at: try dir("src")) == nil)
    #expect(tree.readme(at: try dir("src/readme")) == nil)
    #expect(tree.readme(at: try dir("missing")) == nil)
    let bare = FileTree(FileListing(commit: try oid(OIDs.main), files: [FileEntry(path: try file("README"), size: 1, lastCommit: nil)]))
    #expect(bare.readme(at: .root)?.path == (try file("README")))
}

@Test func deepestPathStillFitsATree() throws {
    let deepest = Array(repeating: "a", count: PathSegment.maxDepth)
    let path = try #require(FilePath(segments: deepest))
    let listing = FileListing(commit: try oid(String(repeating: "a", count: 40)), files: [FileEntry(path: path, size: 1, lastCommit: nil)])
    let tree = FileTree(listing)
    #expect(tree == FileTree(listing))
    #expect(tree.file(at: path) == listing.files[0])
    #expect(FilePath(segments: deepest + ["a"]) == nil)
    #expect(FilePath(String(repeating: "a/", count: 100_000) + "a") == nil)
    #expect(DirectoryPath(segments: deepest + ["a"]) == nil)
    #expect(DirectoryPath(segments: deepest)?.appending("a") == nil)
}
