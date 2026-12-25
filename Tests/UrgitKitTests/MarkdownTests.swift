import Foundation
import Testing
@testable import UrgitKit

private typealias Block = MarkdownBlocks.Block

@Test func markdownSplitsHeadingsParagraphsListsAndCode() {
    let text = """
    # aero

    Native Urbit client for iPhone.
    It runs on your ship.

    ## Build
    - Open the project
    * Run the scheme
    1. Connect

    ```swift
    let shell = ShipShell()

    shell.restore()
    ```
    Trailing line
    """
    let blocks = MarkdownBlocks(text)
    #expect(blocks.blocks == [
        .heading(level: 1, text: "aero"),
        .paragraph("Native Urbit client for iPhone. It runs on your ship."),
        .heading(level: 2, text: "Build"),
        .item("Open the project"),
        .item("Run the scheme"),
        .item("Connect"),
        .code("let shell = ShipShell()\n\nshell.restore()"),
        .paragraph("Trailing line"),
    ])
    #expect(!blocks.truncated)
}

@Test func markdownReadsSetextHeadingsAndSkipsRules() {
    let text = """
    Title
    =====

    Section
    -------

    ---

    Body text
    """
    #expect(MarkdownBlocks(text).blocks == [
        .heading(level: 1, text: "Title"),
        .heading(level: 2, text: "Section"),
        .paragraph("Body text"),
    ])
}

@Test func markdownDropsOnlyASpaceSeparatedClosingHashRun() {
    #expect(MarkdownBlocks("# C#").blocks == [.heading(level: 1, text: "C#")])
    #expect(MarkdownBlocks("## F# and C##").blocks == [.heading(level: 2, text: "F# and C##")])
    #expect(MarkdownBlocks("# #hashtag").blocks == [.heading(level: 1, text: "#hashtag")])
    #expect(MarkdownBlocks("# Title ##").blocks == [.heading(level: 1, text: "Title")])
    #expect(MarkdownBlocks("## Title #   ").blocks == [.heading(level: 2, text: "Title")])
    #expect(MarkdownBlocks("# C# #").blocks == [.heading(level: 1, text: "C#")])
    #expect(MarkdownBlocks("# Title\t#").blocks == [.heading(level: 1, text: "Title")])
}

@Test func markdownKeepsAnUnclosedFenceAndIgnoresHeadingDepthPastSix() {
    #expect(MarkdownBlocks("```\ncode\nmore").blocks == [.code("code\nmore")])
    #expect(MarkdownBlocks("####### not a heading").blocks == [.paragraph("####### not a heading")])
    #expect(MarkdownBlocks("###### six").blocks == [.heading(level: 6, text: "six")])
    #expect(MarkdownBlocks("#nospace").blocks == [.paragraph("#nospace")])
    #expect(MarkdownBlocks("").blocks.isEmpty)
    #expect(MarkdownBlocks("\n\n  \n").blocks.isEmpty)
    #expect(MarkdownBlocks("a\r\nb").blocks == [.paragraph("a b")])
}

@Test func markdownStopsAtTheBlockLimitAndReportsIt() {
    let text = (1...50).map { "Paragraph \($0)" }.joined(separator: "\n\n")
    let bounded = MarkdownBlocks(text, limits: MarkdownBlocks.Limits(blocks: 10, characters: 10_000))
    #expect(bounded.blocks.count == 10)
    #expect(bounded.truncated)
    #expect(bounded.blocks.last == .paragraph("Paragraph 10"))
    let unbounded = MarkdownBlocks(text, limits: MarkdownBlocks.Limits(blocks: 100, characters: 10_000))
    #expect(unbounded.blocks.count == 50)
    #expect(!unbounded.truncated)
}

@Test func markdownCutsTheBlockThatCrossesTheCharacterLimit() {
    let text = "# Title\n\n" + String(repeating: "word ", count: 100) + "\n\nAfter"
    let bounded = MarkdownBlocks(text, limits: MarkdownBlocks.Limits(blocks: 40, characters: 120))
    #expect(bounded.blocks.count == 2)
    #expect(bounded.truncated)
    guard case let .paragraph(long)? = bounded.blocks.last else {
        Issue.record("Expected the long paragraph to be cut, got \(String(describing: bounded.blocks.last))")
        return
    }
    #expect(long.count == 115)
    #expect(long.hasPrefix("word word"))
    let code = MarkdownBlocks("```\n" + String(repeating: "x", count: 50) + "\n```", limits: MarkdownBlocks.Limits(blocks: 40, characters: 20))
    #expect(code.blocks == [.code(String(repeating: "x", count: 20))])
    #expect(code.truncated)
    let full = MarkdownBlocks("# T\n\nbody", limits: MarkdownBlocks.Limits(blocks: 40, characters: 1))
    #expect(full.blocks == [.heading(level: 1, text: "T")])
    #expect(full.truncated)
    let exact = MarkdownBlocks("abc\n\ndef", limits: MarkdownBlocks.Limits(blocks: 40, characters: 6))
    #expect(exact.blocks == [.paragraph("abc"), .paragraph("def")])
    #expect(!exact.truncated)
}

@Test func markdownDefaultLimitsBoundAReadme() {
    #expect(MarkdownBlocks.Limits.readme.blocks == 40)
    #expect(MarkdownBlocks.Limits.readme.characters == 3_000)
    let huge = MarkdownBlocks(String(repeating: "x", count: 100_000))
    #expect(huge.blocks == [.paragraph(String(repeating: "x", count: 3_000))])
    #expect(huge.truncated)
}

@Test func markdownScansABoundedPrefixOfTheText() {
    let blankRun = "# T" + String(repeating: "\n", count: 20_000) + "tail"
    let hidden = MarkdownBlocks(blankRun)
    #expect(hidden.blocks == [.heading(level: 1, text: "T")])
    #expect(hidden.truncated)
    let lines = String(repeating: "word\n", count: 50_000)
    let joined = MarkdownBlocks(lines)
    #expect(joined.blocks.count == 1)
    #expect(joined.blocks.first.map { if case let .paragraph(text) = $0 { text.count } else { 0 } } == 3_000)
    #expect(joined.truncated)
    let small = MarkdownBlocks("# T\n\n" + String(repeating: " ", count: 100) + "\n\nend")
    #expect(small.blocks == [.heading(level: 1, text: "T"), .paragraph("end")])
    #expect(!small.truncated)
}

@Test func markdownTakesAnyLimit() {
    let unlimited = MarkdownBlocks("# a\n\ntext", limits: .init(blocks: .max, characters: .max))
    #expect(unlimited.blocks == [.heading(level: 1, text: "a"), .paragraph("text")])
    #expect(!unlimited.truncated)
    for characters in [0, -1, Int.min] {
        let none = MarkdownBlocks("# a\n\ntext", limits: .init(blocks: 5, characters: characters))
        #expect(none.blocks.isEmpty)
        #expect(none.truncated)
    }
}
