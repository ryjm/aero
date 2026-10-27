import Foundation
import SwiftUI
import Testing
@testable import Aero
@testable import AeroKit
@testable import UrgitKit

private func aero() async throws -> Repository {
    try await UrgitClient(ForgeStageAccess(scene: .repos)).repository(try #require(RepositoryName("aero")))
}

private func aeroTree() async throws -> FileTree {
    let client = UrgitClient(ForgeStageAccess(scene: .repo))
    let main = try #require(RefName.branch("main"))
    return FileTree(try await client.files(try #require(RepositoryName("aero")), at: .ref(main)))
}

@Test func forgeHighlightCarriesStateAcrossLinesAndMeasuresTheWidestLine() throws {
    let lines = ["let a = 1", "/* open", "still comment", "*/ let b = \"😀\"", "", "func f() {}"]
    let highlight = try #require(ForgeHighlight.make(lines: lines, language: .swift))
    #expect(highlight.language == .swift)
    #expect(highlight.tokens(line: 1).map(\.kind) == [.keyword, .plain, .number])
    #expect(highlight.tokens(line: 3) == [Syntax.Token(0..<13, .comment)])
    #expect(highlight.tokens(line: 4).first?.kind == .comment)
    #expect(highlight.tokens(line: 4).last?.kind == .string)
    #expect(highlight.tokens(line: 5).isEmpty)
    #expect(highlight.tokens(line: 0).isEmpty)
    #expect(highlight.tokens(line: 7).isEmpty)
    #expect(highlight.widestLine == 15)
    #expect(highlight == highlight)
    #expect(highlight != ForgeHighlight.make(lines: lines, language: .swift))
}

@Test func forgeHighlightOfPlainTextOnlyMeasures() throws {
    let highlight = try #require(ForgeHighlight.make(lines: ["one", "a longer line"], language: .plain))
    #expect(highlight.tokens(line: 1).isEmpty)
    #expect(highlight.tokens(line: 2).isEmpty)
    #expect(highlight.widestLine == 13)
    let empty = try #require(ForgeHighlight.make(lines: [], language: .swift))
    #expect(empty.widestLine == 0)
}

@Test func forgeHighlightStopsWhenCancelled() {
    let lines = Array(repeating: "let x = 1", count: 5_000)
    var asked = 0
    let stopped = ForgeHighlight.make(lines: lines, language: .swift) {
        asked += 1
        return asked > 2
    }
    #expect(stopped == nil)
    #expect(asked == 3)
}

@Test func forgeHighlightOfTenThousandLinesStaysInBudget() throws {
    let source = ForgeFixtures.seerHoonText.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    let lines = (0..<10_000).map { source[$0 % source.count] }
    var highlight: ForgeHighlight?
    let elapsed = ContinuousClock().measure { highlight = ForgeHighlight.make(lines: lines, language: .hoon) }
    let made = try #require(highlight)
    #expect(made.tokens(line: 1).map(\.kind) == [.comment])
    #expect(made.tokens(line: 10_000) == Syntax.tokenize(lines: lines, language: .hoon)[9_999])
    #expect(elapsed < .seconds(10), "10k Hoon lines took \(elapsed)")
}

@Test func forgeCodeRunsSplitTheLineAlongItsTokens() {
    let line = "let café = \"😀\" // ✓"
    let tokens = Syntax.tokenize(line, language: .swift).tokens
    let runs = ForgeCodeRuns.runs(line, tokens)
    #expect(runs.map(\.text).joined() == line)
    #expect(runs == [
        ForgeCodeRun(text: "let", kind: .keyword), ForgeCodeRun(text: " café = ", kind: .plain), ForgeCodeRun(text: "\"😀\"", kind: .string),
        ForgeCodeRun(text: " ", kind: .plain), ForgeCodeRun(text: "// ✓", kind: .comment),
    ])
    #expect(ForgeCodeRuns.runs("plain", []) == [ForgeCodeRun(text: "plain", kind: .plain)])
    #expect(ForgeCodeRuns.runs("", []) == [])
    #expect(ForgeCodeRuns.runs("ab", [Syntax.Token(0..<1, .keyword), Syntax.Token(1..<9, .string)]) == [
        ForgeCodeRun(text: "a", kind: .keyword), ForgeCodeRun(text: "b", kind: .string),
    ], "a stale token past the end of the line is clipped")
    #expect(ForgeCodeRuns.runs("abc", [Syntax.Token(0..<1, .keyword)]) == [
        ForgeCodeRun(text: "a", kind: .keyword), ForgeCodeRun(text: "bc", kind: .plain),
    ], "text after the last token stays plain")
}

@Test(arguments: Syntax.Kind.allCases)
func forgeCodePaletteKeepsEveryKindLegibleOnTheShore(_ kind: Syntax.Kind) {
    let light = ForgeCodePalette.ink(kind, dark: false).contrast(with: DocketColor.shoreLight)
    let dark = ForgeCodePalette.ink(kind, dark: true).contrast(with: DocketColor.shoreDark)
    #expect(light >= 7, "\(kind) is \(light):1 on the light shore; thin glyphs such as :: and } antialias below 4.5:1 unless the ink clears 7:1")
    #expect(dark >= 7, "\(kind) is \(dark):1 on the dark shore; thin glyphs such as :: and } antialias below 4.5:1 unless the ink clears 7:1")
}

@Test func forgeCodePaletteGivesHighlightedKindsTheirOwnInk() {
    let highlighted = Syntax.Kind.allCases.filter { $0 != .plain }
    for dark in [false, true] {
        let inks = Set(highlighted.map { ForgeCodePalette.ink($0, dark: dark) })
        #expect(inks.count == highlighted.count, "two kinds share an ink in \(dark ? "dark" : "light")")
    }
}

@Test func forgeCodeScaleStaysInsideItsBounds() {
    #expect(ForgeCodeScale.clamp(1) == 1)
    #expect(ForgeCodeScale.clamp(0.1) == ForgeCodeScale.range.lowerBound)
    #expect(ForgeCodeScale.clamp(9) == ForgeCodeScale.range.upperBound)
    #expect(ForgeCodeScale.clamp(.nan) == 1)
    #expect(ForgeCodeScale.clamp(.infinity) == ForgeCodeScale.range.upperBound)
    #expect(ForgeCodeScale.pinched(1, by: 1.5) == 1.5)
    #expect(ForgeCodeScale.pinched(1.8, by: 2) == ForgeCodeScale.range.upperBound)
    #expect(ForgeCodeScale.pinched(1, by: 0) == ForgeCodeScale.range.lowerBound)
    #expect(ForgeCodeScale.range.contains(1))
    #expect(ForgeCodeScale.range.lowerBound < 1 && ForgeCodeScale.range.upperBound > 1)
}

@Test func forgeCodeLivePinchStopsAtTheBounds() {
    #expect(ForgeCodeScale.live(1, by: 1.5) == 1.5)
    #expect(abs(ForgeCodeScale.live(1.8, by: 2) - ForgeCodeScale.range.upperBound / 1.8) < 0.0001)
    #expect(ForgeCodeScale.live(ForgeCodeScale.range.lowerBound, by: 0.5) == 1)
    #expect(ForgeCodeScale.live(1, by: .nan) == 1)
    for stored in [0.7, 1, 1.4, 2] {
        for magnification in [0.2, 0.9, 1, 1.3, 4] {
            let shown = ForgeCodeScale.clamp(stored) * ForgeCodeScale.live(stored, by: magnification)
            #expect(abs(shown - ForgeCodeScale.pinched(ForgeCodeScale.clamp(stored), by: magnification)) < 0.0001, "the live pinch shows a size the gesture will not keep")
        }
    }
}

@Test func forgeCodeLinesReadAsTheirText() {
    #expect(ForgeCodeSpeech.label("let x = 1") == "let x = 1")
    #expect(ForgeCodeSpeech.label("    return") == "return", "indentation is not spoken, so the label leaves it out")
    #expect(ForgeCodeSpeech.label("                    shell.beginAdding()  ") == "shell.beginAdding()")
    #expect(ForgeCodeSpeech.label("\tlet a = \"  b\"") == "let a = \"  b\"", "spaces inside the code are kept")
    #expect(ForgeCodeSpeech.label("") == "Blank line")
    #expect(ForgeCodeSpeech.label("   \t") == "Blank line", "a line of only spaces is read as blank, not as silence")
}

@Test func forgeCodeTextCaptionsTheDrawnGlyphs() {
    #expect(ForgeCodeSpeech.caption("    return") == "return")
    #expect(ForgeCodeSpeech.caption("let x = 1") == "let x = 1")
    #expect(ForgeCodeSpeech.caption("") == " ", "a blank line draws one space and its caption says so, so the audit can tell it has no glyphs")
    #expect(ForgeCodeSpeech.caption("  \t") == " ")
}

@Test @MainActor func forgeCodeTextIgnoresTheFontSoResizingKeepsItsHighlighting() throws {
    let lines = ["let a = 1", "let b = 2"]
    let highlight = try #require(ForgeHighlight.make(lines: lines, language: .swift))
    let text = ForgeCodeText(number: 1, line: lines[0], highlight: highlight)
    #expect(text == ForgeCodeText(number: 1, line: lines[0], highlight: highlight))
    #expect(text != ForgeCodeText(number: 2, line: lines[1], highlight: highlight))
    #expect(text != ForgeCodeText(number: 1, line: lines[0], highlight: ForgeHighlight.make(lines: lines, language: .swift)))
    #expect(text != ForgeCodeText(number: 1, line: lines[0], highlight: nil))
}

@Test func forgeCodeGutterReservesTheWidestNumber() {
    #expect(ForgeCodeGutter.template(lineCount: 0) == "00")
    #expect(ForgeCodeGutter.template(lineCount: 9) == "00")
    #expect(ForgeCodeGutter.template(lineCount: 99) == "00")
    #expect(ForgeCodeGutter.template(lineCount: 100) == "000")
    #expect(ForgeCodeGutter.template(lineCount: 20_000) == "00000")
}

@Test(.timeLimit(.minutes(1)))
func forgeFileRemembersItsLastCommitFromTheLoadedTree() async throws {
    let repository = try await aero()
    let tree = try await aeroTree()
    var stack = ForgeStack()
    stack.openRepo(repository, at: .ref(repository.head))
    stack.update(route: .repo(repository.name)) { $0.repo?.tree = .loaded(tree) }
    stack.enter(try #require(DirectoryPath("Sources/Kit")))
    stack.openFile(try #require(FilePath("Sources/Kit/Routes.swift")))
    let last = try #require(stack.file?.lastCommit)
    #expect(last.subject == "Add ShipRoute")
    #expect(last.author == "Jake")
    #expect(last.id == .git(try #require(GitOID(ForgeFixtures.addRouteOID))))
    stack.pop()
    stack.enter(try #require(DirectoryPath("docs")))
    stack.openFile(try #require(FilePath("docs/Read Me.md")))
    #expect(stack.file?.lastCommit == nil, "a listing entry without a commit draws no row")
}

@Test(.timeLimit(.minutes(1)))
func forgeFileWithoutALoadedTreeHasNoLastCommit() async throws {
    let repository = try await aero()
    var stack = ForgeStack()
    stack.openRepo(repository, at: .ref(repository.head))
    stack.openFile(try #require(FilePath("README.md")))
    #expect(stack.file?.lastCommit == nil)
    #expect(stack.file?.highlight == nil)
}

@Test func forgeFileReloadDropsBodyBlameAndHighlight() throws {
    var file = FileState(
        repository: try #require(RepositoryName("aero")), path: try #require(FilePath("Sources/App/Main.swift")),
        revision: .ref(try #require(RefName.branch("main")))
    )
    file.body = .loaded(.text(lines: ["let a = 1"], omitted: 0))
    file.blame = .loading
    file.highlight = ForgeHighlight.make(lines: ["let a = 1"], language: .swift)
    #expect(file.highlight != nil)
    file.reload()
    #expect(file.body == .loading)
    #expect(file.blame == .off)
    #expect(file.highlight == nil)
}
