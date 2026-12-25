import FuzzSupport
import Testing
@testable import AeroKit
@testable import UrgitKit

@Suite(.serialized, .enabled(if: Bench.enabled)) struct UrgitBenchTests {
    private static let source = (0..<2_000).map { index in
        index.isMultiple(of: 7) ? "" : "    let value\(index % 300) = compute(\"item \(index % 50)\", scale: \(index)) // café"
    }

    @Test func diffBenchmarks() {
        let old = Self.source.joined(separator: "\n")
        let new = Self.source.enumerated().map { $0.offset.isMultiple(of: 25) ? $0.element + " changed" : $0.element }.joined(separator: "\n")
        Bench.measure("diff.lines.2000", bytes: old.utf8.count + new.utf8.count, items: 2_000) { LineDiff.compare(old: old, new: new) }
        guard case let .changed(patch) = LineDiff.compare(old: old, new: new) else { return }
        Bench.measure("diff.words.marks", items: patch.added) { WordDiff.marks(in: patch.hunks) }
        let shuffled = Self.source.reversed().joined(separator: "\n")
        Bench.measure("diff.lines.reversed", items: 2_000) { LineDiff.compare(old: old, new: shuffled) }
    }

    @Test func textBenchmarks() {
        let bytes = Self.source.reduce(0) { $0 + $1.utf8.count }
        for language in [Syntax.Language.swift, .hoon, .markdown] {
            Bench.measure("syntax.\(language).2000", bytes: bytes, items: 2_000) { Syntax.tokenize(lines: Self.source, language: language) }
        }
        let readme = String(repeating: "# Title\n\nSome prose about *things* and more.\n\n- item\n- item\n\n", count: 40)
        Bench.measure("markdown.readme", bytes: readme.utf8.count) { MarkdownBlocks(readme) }
        for lines in [400, 1_600, 6_400] {
            let fence = "```\n" + String(repeating: "x\n", count: lines) + "```\n"
            Bench.measure("markdown.fence.\(lines)", bytes: fence.utf8.count, items: lines) {
                MarkdownBlocks(fence, limits: .init(blocks: 40, characters: 20_000))
            }
        }
    }

    @Test func historyBenchmarks() throws {
        let entries = (0..<5_000).reversed().map { id in
            CommitGraph<Int>.Entry(id: id, parents: id == 0 ? [] : id.isMultiple(of: 5) ? [id - 1, max(0, id - 9)] : [id - 1])
        }
        Bench.measure("graph.layout.5000", items: 5_000) { CommitGraph(entries) }
        let commit = try oid(OIDs.main)
        let listing = FileListing(commit: commit, files: try (0..<5_000).map { index in
            FileEntry(path: try file("src/module\(index % 80)/part\(index % 7)/file\(index).swift"), size: index, lastCommit: nil)
        })
        Bench.measure("tree.build.5000", items: 5_000) { FileTree(listing) }
        let tree = FileTree(listing)
        let paths = listing.files.map(\.path)
        Bench.measure("tree.file.5000", items: 5_000) { paths.reduce(0) { $0 + (tree.file(at: $1)?.size ?? 0) } }
        let sizes = Dictionary(uniqueKeysWithValues: listing.files.map { ($0.path, $0.size) })
        Bench.measure("paths.lookup.5000", items: 5_000) { paths.reduce(0) { $0 + (sizes[$1] ?? 0) } }
        let answer = cursor(.object([
            "commit": .string(OIDs.main),
            "files": .array(paths.map { .object(["path": .string("/" + $0.segments.joined(separator: "/")), "size": .int(1), "lastCommit": .null]) }),
        ]))
        try Bench.measure("files.decode.5000", items: 5_000) { try FileListing.decode(answer) }
        let page = try Fixture.cursor("commits-git.json")
        try Bench.measure("commits.decode.page") { try CommitPage.decode(page, repository: try repo("aero"), revision: nil) }
    }
}
