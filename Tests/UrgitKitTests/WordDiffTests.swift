import Foundation
import Testing
@testable import UrgitKit

private func slices(_ line: String, _ ranges: [Range<Int>]) -> [String] {
    let units = Array(line.utf16)
    return ranges.map { String(decoding: units[$0], as: UTF16.self) }
}

private func hunk(_ lines: [LineDiff.Line]) -> LineDiff.Hunk {
    LineDiff.Hunk(oldRange: 1..<2, newRange: 1..<2, lines: lines)
}

private func deleted(_ number: Int, _ text: String) -> LineDiff.Line {
    .deleted(old: number, text: text, highlight: nil, missingNewline: false)
}

private func added(_ number: Int, _ text: String) -> LineDiff.Line {
    .added(new: number, text: text, highlight: nil, missingNewline: false)
}

@Test func wordDiffTokensSplitWordsPunctuationAndWhitespace() {
    let line = "  let x_1 = foo(\"a\"),b"
    #expect(slices(line, WordDiff.tokens(line)) == ["  ", "let", " ", "x_1", " ", "=", " ", "foo", "(", "\"", "a", "\"", ")", ",", "b"])
    #expect(WordDiff.tokens("").isEmpty)
    let operators = "a->b == c?.d; x += [1]"
    #expect(slices(operators, WordDiff.tokens(operators)) == ["a", "->", "b", " ", "==", " ", "c", "?.", "d", ";", " ", "x", " ", "+=", " ", "[", "1", "]"])
    let closers = "f(g(\"a\"])),"
    #expect(slices(closers, WordDiff.tokens(closers)) == ["f", "(", "g", "(", "\"", "a", "\"", "]", ")", ")", ","])
    let unicode = "café 😀🎉 naïve"
    #expect(slices(unicode, WordDiff.tokens(unicode)) == ["café", " ", "😀", "🎉", " ", "naïve"])
}

@Test func wordDiffOfIdenticalLinesMarksNothing() {
    let change = WordDiff.compare(old: "    static let pageLimit = 50", new: "    static let pageLimit = 50")
    #expect(change.old.isEmpty)
    #expect(change.new.isEmpty)
    #expect(!change.isWholeLine)
}

@Test func wordDiffMarksASingleChangedWord() {
    let old = "    static let pageLimit = 50"
    let new = "    static let pageLimit = 100"
    let change = WordDiff.compare(old: old, new: new)
    #expect(slices(old, change.old) == ["50"])
    #expect(slices(new, change.new) == ["100"])
    #expect(!change.isWholeLine)

    let renamedOld = "let total = sum(values)"
    let renamedNew = "let total = sum(amounts)"
    let renamed = WordDiff.compare(old: renamedOld, new: renamedNew)
    #expect(slices(renamedOld, renamed.old) == ["values"])
    #expect(slices(renamedNew, renamed.new) == ["amounts"])
}

@Test func wordDiffMarksAnInsertionOnlyOnTheNewSide() {
    let old = "guard let revision else { return route }"
    let new = "guard let revision, !revision.isEmpty else { return route }"
    let change = WordDiff.compare(old: old, new: new)
    #expect(change.old.isEmpty)
    #expect(slices(new, change.new) == [", !revision.isEmpty"])
}

@Test func wordDiffMarksADeletionOnlyOnTheOldSide() {
    let old = "try withRef(repository(name, [\"files\"]), revision?.wire)"
    let new = "try withRef(repository(name, [\"files\"]))"
    let change = WordDiff.compare(old: old, new: new)
    #expect(slices(old, change.old) == [", revision?.wire"])
    #expect(change.new.isEmpty)
}

@Test func wordDiffJoinsChangedWordsAcrossPlainSpaces() {
    let old = "the quick brown fox jumps"
    let new = "the slow red fox jumps"
    let change = WordDiff.compare(old: old, new: new)
    #expect(slices(old, change.old) == ["quick brown"])
    #expect(slices(new, change.new) == ["slow red"])
}

@Test func wordDiffKeepsGraphemesWholeAndCountsUTF16() {
    let old = "let name = \"café 😀\""
    let new = "let name = \"cafe 😃\""
    let change = WordDiff.compare(old: old, new: new)
    #expect(slices(old, change.old) == ["café 😀"])
    #expect(slices(new, change.new) == ["cafe 😃"])
    #expect(change.old == [12..<19])
    #expect(change.new == [12..<19])

    let flags = WordDiff.compare(old: "go 🇫🇷 now", new: "go 🇩🇪 now")
    #expect(flags.old == [3..<7])
    #expect(flags.new == [3..<7])
}

@Test func wordDiffMarksChangedWhitespace() {
    let spaced = WordDiff.compare(old: "let x = 1", new: "let  x = 1")
    #expect(!spaced.isWholeLine)
    #expect(spaced.old == [3..<4])
    #expect(spaced.new == [3..<5])

    let indented = WordDiff.compare(old: "  return route", new: "    return route")
    #expect(indented.old == [0..<2])
    #expect(indented.new == [0..<4])

    let trailing = WordDiff.compare(old: "return route  ", new: "return route")
    #expect(trailing.old == [12..<14])
    #expect(trailing.new.isEmpty)

    let tabbed = WordDiff.compare(old: "\tcase .tree:", new: "    case .tree:")
    #expect(slices("\tcase .tree:", tabbed.old) == ["\t"])
    #expect(slices("    case .tree:", tabbed.new) == ["    "])
}

@Test func wordDiffWithNothingInCommonIsWholeLine() {
    let change = WordDiff.compare(old: "abc", new: "xyz")
    #expect(change.isWholeLine)
    #expect(change.old == [0..<3])
    #expect(change.new == [0..<3])

    let spacesOnly = WordDiff.compare(old: "alpha beta", new: "gamma delta")
    #expect(spacesOnly.isWholeLine)
}

@Test func wordDiffFallsBackToWholeLineForLongLines() {
    let old = String(repeating: "word ", count: 400) + "end"
    let new = String(repeating: "word ", count: 400) + "stop"
    let change = WordDiff.compare(old: old, new: new, limits: WordDiff.Limits(maxLength: 1_000, maxSteps: 1_000_000, maxTotalSteps: 1_000_000))
    #expect(change.isWholeLine)
    #expect(change.old == [0..<old.utf16.count])
    #expect(change.new == [0..<new.utf16.count])

    let roomy = WordDiff.compare(old: old, new: new, limits: WordDiff.Limits(maxLength: 5_000, maxSteps: 1_000_000, maxTotalSteps: 1_000_000))
    #expect(!roomy.isWholeLine)
    #expect(slices(new, roomy.new) == ["stop"])
}

@Test func wordDiffFallsBackToWholeLineWhenTheStepBudgetRunsOut() {
    let old = (0..<60).map { "a\($0)" }.joined(separator: " ")
    let new = (0..<60).map { $0.isMultiple(of: 2) ? "b\($0)" : "a\($0)" }.joined(separator: " ")
    let tight = WordDiff.compare(old: old, new: new, limits: WordDiff.Limits(maxLength: 1_000, maxSteps: 20, maxTotalSteps: 1_000))
    #expect(tight.isWholeLine)
    let standard = WordDiff.compare(old: old, new: new)
    #expect(!standard.isWholeLine)
    #expect(slices(new, standard.new).first == "b0")
}

@Test func wordDiffPairsEqualRunsInOrder() {
    let pairs = WordDiff.pairs(
        deleted: ["static let pageLimit = 50", "let name = \"files\""],
        added: ["static let pageLimit = 100", "let name = \"tree\""]
    )
    #expect(pairs == [WordDiff.Pair(deleted: 0, added: 0), WordDiff.Pair(deleted: 1, added: 1)])
}

@Test func wordDiffPairsUnevenRunsBySimilarity() {
    let pairs = WordDiff.pairs(
        deleted: ["guard let revision else { return route }"],
        added: ["# keep empty refs off the wire", "guard let revision, !revision.isEmpty else { return route }"]
    )
    #expect(pairs == [WordDiff.Pair(deleted: 0, added: 1)])

    let unrelated = WordDiff.pairs(deleted: ["import Foundation"], added: ["struct Route {", "}"])
    #expect(unrelated.isEmpty)
    #expect(WordDiff.pairs(deleted: [], added: ["a"]).isEmpty)
}

@Test func wordDiffMarksFollowTheHunkLines() {
    let lines: [LineDiff.Line] = [
        .context(old: 1, new: 1, text: "enum Routes {"),
        deleted(2, "    static let pageLimit = 50"),
        deleted(3, "    static let unused = true"),
        added(2, "    static let pageLimit = 100"),
        .context(old: 4, new: 3, text: "}"),
        added(4, "# trailing note"),
    ]
    let marks = WordDiff.marks(in: [hunk(lines)])
    #expect(marks.count == 1)
    #expect(marks[0].count == lines.count)
    #expect(marks[0][0].isEmpty)
    #expect(slices("    static let pageLimit = 50", marks[0][1]) == ["50"])
    #expect(marks[0][2].isEmpty)
    #expect(slices("    static let pageLimit = 100", marks[0][3]) == ["100"])
    #expect(marks[0][4].isEmpty)
    #expect(marks[0][5].isEmpty)
}

@Test func wordDiffMarksShareOneBudgetAcrossHunks() {
    let pair: [LineDiff.Line] = [deleted(1, "let a = compute(1, 2, 3, 4)"), added(1, "let a = compute(1, 2, 9, 4)")]
    let hunks = Array(repeating: hunk(pair), count: 40)
    let full = WordDiff.marks(in: hunks)
    #expect(full.allSatisfy { slices("let a = compute(1, 2, 9, 4)", $0[1]) == ["9"] })

    let limits = WordDiff.Limits(maxLength: 1_000, maxSteps: 10_000, maxTotalSteps: 300)
    let capped = WordDiff.marks(in: hunks, limits: limits)
    #expect(capped.count == 40)
    #expect(slices("let a = compute(1, 2, 9, 4)", capped[0][1]) == ["9"])
    let whole = capped.last?[1]
    #expect(whole == [0..<"let a = compute(1, 2, 9, 4)".utf16.count])
}

@Test(arguments: [("caf\u{E9} bar", "cafe\u{301} bar", "caf\u{E9}", "cafe\u{301}"), ("a b; c", "a b\u{37E} c", ";", "\u{37E}")])
func wordDiffMarksTextThatOnlyLooksTheSame(old: String, new: String, removed: String, added: String) {
    let change = WordDiff.compare(old: old, new: new)
    #expect(slices(old, change.old).map { Array($0.utf8) } == [Array(removed.utf8)])
    #expect(slices(new, change.new).map { Array($0.utf8) } == [Array(added.utf8)])
}

@Test func wordDiffMarksAnAccentOnASpace() {
    let change = WordDiff.compare(old: "a b", new: "a \u{301}b")
    #expect(slices("a \u{301}b", change.new).map { Array($0.utf8) } == [Array(" \u{301}".utf8)])
}
