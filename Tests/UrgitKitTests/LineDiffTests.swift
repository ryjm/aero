import Foundation
import Testing
@testable import UrgitKit

private func changed(_ outcome: LineDiff.Outcome) -> LineDiff.Patch? {
    if case let .changed(patch) = outcome { return patch }
    return nil
}

private func patch(_ old: String, _ new: String, context: Int = 3) throws -> LineDiff.Patch {
    try #require(changed(LineDiff.compare(old: old, new: new, context: context)), "expected a change between \(old) and \(new)")
}

private func lines(_ patch: LineDiff.Patch) -> [LineDiff.Line] {
    patch.hunks.flatMap(\.lines)
}

private extension LineDiff.Line {
    var highlight: Range<Int>? {
        switch self {
        case .context: nil
        case let .deleted(_, _, highlight, _), let .added(_, _, highlight, _): highlight
        }
    }
}

private func replay(_ patch: LineDiff.Patch) -> (old: [String], new: [String]) {
    var old: [String] = []
    var new: [String] = []
    for line in lines(patch) {
        switch line {
        case let .context(_, _, text):
            old.append(text)
            new.append(text)
        case let .deleted(_, text, _, _):
            old.append(text)
        case let .added(_, text, _, _):
            new.append(text)
        }
    }
    return (old, new)
}

private func numbered(_ count: Int, reversed: Bool = false) -> String {
    let numbers = reversed ? Array((1...count).reversed()) : Array(1...count)
    return numbers.map { "line \($0)\n" }.joined()
}

private func twentyLines(changing changedLines: [Int]) -> (old: String, new: String) {
    let old = (1...20).map { "line \($0)" }
    var new = old
    for line in changedLines { new[line - 1] = "changed \(line)" }
    return (old.map { $0 + "\n" }.joined(), new.map { $0 + "\n" }.joined())
}

private struct Generator {
    private var seed: UInt64

    init(_ seed: UInt64) {
        self.seed = seed
    }

    mutating func next(_ bound: Int) -> Int {
        seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int((seed >> 33) % UInt64(bound))
    }

    mutating func text(upTo maxLines: Int, alphabet: Int, mixedEndings: Bool) -> String {
        let count = next(maxLines + 1)
        var text = ""
        for index in 0..<count {
            text += String(UnicodeScalar(UInt8(ascii: "a") + UInt8(next(alphabet))))
            if index == count - 1, mixedEndings, next(4) == 0 { break }
            text += mixedEndings && next(3) == 0 ? "\r\n" : "\n"
        }
        return text
    }
}

private func lcsLength(_ a: [String], _ b: [String]) -> Int {
    var table = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
    for i in 0..<a.count {
        for j in 0..<b.count {
            table[i + 1][j + 1] = a[i] == b[j] ? table[i][j] + 1 : max(table[i][j + 1], table[i + 1][j])
        }
    }
    return table[a.count][b.count]
}

@Test func identicalTextsAreIdenticalWhateverTheirEndings() {
    #expect(LineDiff.compare(old: "a\nb\n", new: "a\nb\n") == .identical(lineCount: 2))
    #expect(LineDiff.compare(old: "a\r\nb\r\n", new: "a\r\nb\r\n") == .identical(lineCount: 2))
    #expect(LineDiff.compare(old: "", new: "") == .identical(lineCount: 0))
    #expect(LineDiff.compare(old: "a", new: "a") == .identical(lineCount: 1))
    #expect(LineDiff.compare(old: numbered(20_000), new: numbered(20_000)) == .identical(lineCount: 20_000))
    let overLimit = String(repeating: "a\n", count: 20_001)
    #expect(LineDiff.compare(old: overLimit, new: overLimit) == .identical(lineCount: 20_001))
}

@Test func equalTextsWithDifferentEndingsAreEndingsOnly() {
    #expect(LineDiff.compare(old: "a\nb\n", new: "a\r\nb\r\n") == .endingsOnly(lineCount: 2))
    #expect(LineDiff.compare(old: "a\r\nb\n", new: "a\nb\r\n") == .endingsOnly(lineCount: 2))
    #expect(LineDiff.compare(old: "a\r\nb", new: "a\nb") == .endingsOnly(lineCount: 2))
}

@Test func aLostTrailingNewlineIsAChangeNotAnEndingsChange() throws {
    let lost = try patch("a\n", "a")
    #expect(lost.hunks.count == 1)
    #expect(lines(lost) == [
        .deleted(old: 1, text: "a", highlight: nil, missingNewline: false),
        .added(new: 1, text: "a", highlight: nil, missingNewline: true),
    ])
    #expect(lost.hunks.first?.header == "@@ -1,1 +1,1 @@")
    #expect(lost.added == 1)
    #expect(lost.deleted == 1)
    #expect(!lost.endingsChanged)

    let gained = try patch("a", "a\n")
    #expect(lines(gained) == [
        .deleted(old: 1, text: "a", highlight: nil, missingNewline: true),
        .added(new: 1, text: "a", highlight: nil, missingNewline: false),
    ])

    let longer = try patch("a\nb\n", "a\nb")
    #expect(lines(longer) == [
        .context(old: 1, new: 1, text: "a"),
        .deleted(old: 2, text: "b", highlight: nil, missingNewline: false),
        .added(new: 2, text: "b", highlight: nil, missingNewline: true),
    ])
    #expect(longer.hunks.first?.oldRange == 1..<3)
    #expect(longer.hunks.first?.newRange == 1..<3)

    let crlfLost = try patch("a\r\n", "a")
    #expect(lines(crlfLost) == [
        .deleted(old: 1, text: "a", highlight: nil, missingNewline: false),
        .added(new: 1, text: "a", highlight: nil, missingNewline: true),
    ])
    #expect(!crlfLost.endingsChanged)
}

@Test func endingsChangedIsFlaggedOnlyWhenAMatchedLineSwitchedEndings() throws {
    let switched = try patch("a\r\nb\r\n", "a\nc\n")
    #expect(switched.endingsChanged)
    #expect(lines(switched) == [
        .context(old: 1, new: 1, text: "a"),
        .deleted(old: 2, text: "b", highlight: nil, missingNewline: false),
        .added(new: 2, text: "c", highlight: nil, missingNewline: false),
    ])
    #expect(switched.oldLineCount == 2)
    #expect(switched.newLineCount == 2)
    let plain = try patch("a\nb\n", "a\nc\n")
    #expect(!plain.endingsChanged)
    let onlyChangedLineSwitched = try patch("a\nb\r\n", "a\nc\n")
    #expect(!onlyChangedLineSwitched.endingsChanged)
}

@Test func lineNumbersAreOneBasedAndContinuous() throws {
    let patch = try patch("a\nb\nc\nd\n", "a\nx\nc\nd\n")
    #expect(patch.hunks.count == 1)
    let hunk = try #require(patch.hunks.first)
    #expect(hunk.lines == [
        .context(old: 1, new: 1, text: "a"),
        .deleted(old: 2, text: "b", highlight: nil, missingNewline: false),
        .added(new: 2, text: "x", highlight: nil, missingNewline: false),
        .context(old: 3, new: 3, text: "c"),
        .context(old: 4, new: 4, text: "d"),
    ])
    #expect(hunk.oldRange == 1..<5)
    #expect(hunk.newRange == 1..<5)
    #expect(hunk.header == "@@ -1,4 +1,4 @@")
    #expect(patch.added == 1)
    #expect(patch.deleted == 1)
}

@Test func headersPrintGitRangesIncludingAnEmptySide() throws {
    let added = try patch("", "x\ny\n")
    #expect(added.hunks.map(\.header) == ["@@ -0,0 +1,2 @@"])
    let inserted = try patch("a\nb\nc\n", "a\nb\nX\nc\n", context: 0)
    #expect(inserted.hunks.map(\.oldRange) == [3..<3])
    #expect(inserted.hunks.map(\.newRange) == [3..<4])
    #expect(inserted.hunks.map(\.header) == ["@@ -2,0 +3,1 @@"])
    let removed = try patch("a\nb\nc\n", "a\nc\n", context: 0)
    #expect(removed.hunks.map(\.oldRange) == [2..<3])
    #expect(removed.hunks.map(\.newRange) == [2..<2])
    #expect(removed.hunks.map(\.header) == ["@@ -2,1 +1,0 @@"])
    let withContext = try patch("a\nb\nc\n", "a\nb\nX\nc\n", context: 1)
    #expect(withContext.hunks.map(\.header) == ["@@ -2,2 +2,3 @@"])
}

@Test func allAddedAndAllDeletedGiveOneHunkWithAnEmptySide() throws {
    let added = try patch("", "x\ny\n")
    #expect(added.hunks.count == 1)
    #expect(added.hunks.first?.oldRange == 1..<1)
    #expect(added.hunks.first?.newRange == 1..<3)
    #expect(lines(added) == [
        .added(new: 1, text: "x", highlight: nil, missingNewline: false),
        .added(new: 2, text: "y", highlight: nil, missingNewline: false),
    ])
    #expect(added.added == 2)
    #expect(added.deleted == 0)
    #expect(added.oldLineCount == 0)
    #expect(added.newLineCount == 2)

    let deleted = try patch("x\ny", "")
    #expect(deleted.hunks.count == 1)
    #expect(deleted.hunks.first?.oldRange == 1..<3)
    #expect(deleted.hunks.first?.newRange == 1..<1)
    #expect(deleted.hunks.first?.header == "@@ -1,2 +0,0 @@")
    #expect(lines(deleted) == [
        .deleted(old: 1, text: "x", highlight: nil, missingNewline: false),
        .deleted(old: 2, text: "y", highlight: nil, missingNewline: true),
    ])
    #expect(deleted.added == 0)
    #expect(deleted.deleted == 2)
}

@Test func hunksCarryContextAndMergeWhenTheirContextOverlapsOrTouches() throws {
    let four = twentyLines(changing: [5, 10])
    let merged = try patch(four.old, four.new)
    #expect(merged.hunks.count == 1)
    #expect(merged.hunks.first?.oldRange == 2..<14)
    #expect(merged.hunks.first?.lines.count == 14)

    let six = twentyLines(changing: [5, 12])
    #expect(try patch(six.old, six.new).hunks.count == 1)

    let seven = twentyLines(changing: [5, 13])
    let separate = try patch(seven.old, seven.new)
    #expect(separate.hunks.map(\.oldRange) == [2..<9, 10..<17])
    #expect(separate.hunks.map(\.newRange) == [2..<9, 10..<17])
    #expect(separate.hunks.map(\.header) == ["@@ -2,7 +2,7 @@", "@@ -10,7 +10,7 @@"])
    #expect(separate.hunks.map { $0.lines.count } == [8, 8])
    #expect(separate.hunks.first?.lines.first == .context(old: 2, new: 2, text: "line 2"))
    #expect(separate.hunks.last?.lines.last == .context(old: 16, new: 16, text: "line 16"))
    #expect(separate.added == 2)
    #expect(separate.deleted == 2)

    let bare = try patch(four.old, four.new, context: 0)
    #expect(bare.hunks.map(\.oldRange) == [5..<6, 10..<11])
    #expect(bare.hunks.map { $0.lines.count } == [2, 2])
    #expect(LineDiff.compare(old: four.old, new: four.new, context: -1) == LineDiff.compare(old: four.old, new: four.new, context: 0))

    let edge = twentyLines(changing: [1, 20])
    let ends = try patch(edge.old, edge.new)
    #expect(ends.hunks.map(\.oldRange) == [1..<5, 17..<21])
}

@Test func editScriptIsMinimalAndStable() throws {
    var generator = Generator(0x5DEE_CE66_D1CE_5EED)
    for _ in 0..<200 {
        let old = generator.text(upTo: 12, alphabet: 3, mixedEndings: false)
        let new = generator.text(upTo: 12, alphabet: 3, mixedEndings: false)
        let oldTexts = TextLines(old).texts
        let newTexts = TextLines(new).texts
        let outcome = LineDiff.compare(old: old, new: new, context: oldTexts.count + newTexts.count)
        #expect(outcome == LineDiff.compare(old: old, new: new, context: oldTexts.count + newTexts.count))
        guard let patch = changed(outcome) else {
            #expect(oldTexts == newTexts, "\(old) against \(new)")
            continue
        }
        let distance = oldTexts.count + newTexts.count - 2 * lcsLength(oldTexts, newTexts)
        #expect(patch.added + patch.deleted == distance, "\(old) against \(new)")
        let replayed = replay(patch)
        #expect(replayed.old == oldTexts)
        #expect(replayed.new == newTexts)
    }
}

@Test func patchesReplayBothSidesOverRandomPairs() throws {
    var generator = Generator(0xC0FF_EE00_0BAD_F00D)
    for _ in 0..<500 {
        let old = generator.text(upTo: 300, alphabet: 6, mixedEndings: true)
        let new = generator.text(upTo: 300, alphabet: 6, mixedEndings: true)
        let oldTexts = TextLines(old).texts
        let newTexts = TextLines(new).texts
        let outcome = LineDiff.compare(old: old, new: new, context: oldTexts.count + newTexts.count)
        guard let patch = changed(outcome) else {
            #expect(oldTexts == newTexts)
            continue
        }
        #expect(patch.hunks.count == 1)
        #expect(patch.oldLineCount == oldTexts.count)
        #expect(patch.newLineCount == newTexts.count)
        let replayed = replay(patch)
        #expect(replayed.old == oldTexts)
        #expect(replayed.new == newTexts)
        var oldNumber = 1
        var newNumber = 1
        for line in lines(patch) {
            switch line {
            case let .context(old, new, _):
                #expect(old == oldNumber)
                #expect(new == newNumber)
                oldNumber += 1
                newNumber += 1
            case let .deleted(old, _, _, _):
                #expect(old == oldNumber)
                oldNumber += 1
            case let .added(new, _, _, _):
                #expect(new == newNumber)
                newNumber += 1
            }
        }
    }
}

@Test func highlightsPairDeletedAndAddedLinesInsideOneBlock() throws {
    let accent = try patch("café au lait\n", "cafe au lait\n")
    #expect(lines(accent) == [
        .deleted(old: 1, text: "café au lait", highlight: 3..<5, missingNewline: false),
        .added(new: 1, text: "cafe au lait", highlight: 3..<4, missingNewline: false),
    ])

    let insertion = try patch("ab\n", "aXb\n")
    #expect(lines(insertion) == [
        .deleted(old: 1, text: "ab", highlight: 1..<1, missingNewline: false),
        .added(new: 1, text: "aXb", highlight: 1..<2, missingNewline: false),
    ])

    let unrelated = try patch("abc\n", "xyz\n")
    #expect(lines(unrelated) == [
        .deleted(old: 1, text: "abc", highlight: nil, missingNewline: false),
        .added(new: 1, text: "xyz", highlight: nil, missingNewline: false),
    ])

    let block = try patch("foo1\nbar1\n", "foo2\nbar2\nbaz\n")
    #expect(lines(block) == [
        .deleted(old: 1, text: "foo1", highlight: 3..<4, missingNewline: false),
        .deleted(old: 2, text: "bar1", highlight: 3..<4, missingNewline: false),
        .added(new: 1, text: "foo2", highlight: 3..<4, missingNewline: false),
        .added(new: 2, text: "bar2", highlight: 3..<4, missingNewline: false),
        .added(new: 3, text: "baz", highlight: nil, missingNewline: false),
    ])

    let scalar = try patch("\u{E9}x\n", "\u{E8}x\n")
    #expect(lines(scalar) == [
        .deleted(old: 1, text: "\u{E9}x", highlight: 0..<2, missingNewline: false),
        .added(new: 1, text: "\u{E8}x", highlight: 0..<2, missingNewline: false),
    ])

    let emoji = try patch("a😀b\n", "a😃b\n")
    #expect(lines(emoji) == [
        .deleted(old: 1, text: "a😀b", highlight: 1..<5, missingNewline: false),
        .added(new: 1, text: "a😃b", highlight: 1..<5, missingNewline: false),
    ])

    let separateBlocks = try patch("a1\nsame\nb1\n", "a2\nsame\nb2\n", context: 0)
    #expect(separateBlocks.hunks.count == 2)
    #expect(lines(separateBlocks).map(\.highlight) == [1..<2, 1..<2, 1..<2, 1..<2])
}

@Test func limitsRefuseLargeInputsBeforeAnyWork() {
    let manyLines = String(repeating: "a\n", count: 20_001)
    #expect(LineDiff.compare(old: "", new: manyLines) == .exceeded(.lines(20_001)))
    #expect(LineDiff.compare(old: manyLines, new: "b\n") == .exceeded(.lines(20_001)))
    let manyBytes = String(repeating: "x", count: 2_097_153)
    #expect(LineDiff.compare(old: "y", new: manyBytes) == .exceeded(.bytes(2_097_153)))
    #expect(LineDiff.compare(old: String(repeating: "x", count: 2_097_152), new: "y") == .changed(LineDiff.Patch(
        hunks: [LineDiff.Hunk(oldRange: 1..<2, newRange: 1..<2, lines: [
            .deleted(old: 1, text: String(repeating: "x", count: 2_097_152), highlight: nil, missingNewline: true),
            .added(new: 1, text: "y", highlight: nil, missingNewline: true),
        ])],
        oldLineCount: 1, newLineCount: 1, endingsChanged: false
    )))
    let tight = LineDiff.Limits(maxLines: 10, maxBytes: 100, maxSteps: 1_000)
    #expect(LineDiff.compare(old: numbered(11), new: "", limits: tight) == .exceeded(.lines(11)))
    #expect(LineDiff.compare(old: String(repeating: "x", count: 101), new: "", limits: tight) == .exceeded(.bytes(101)))
    #expect(LineDiff.compare(old: numbered(10), new: "", limits: tight) == LineDiff.compare(old: numbered(10), new: ""))
}

@Test func stepBudgetStopsTheReversedFileAtTheLimitInsideTheTimeBound() {
    let forward = numbered(20_000)
    let backward = numbered(20_000, reversed: true)
    let clock = ContinuousClock()
    var reversed: LineDiff.Outcome = .identical(lineCount: 0)
    let reversedTime = clock.measure { reversed = LineDiff.compare(old: forward, new: backward) }
    #expect(reversed == .exceeded(.steps(20_000_000)))
    var identical: LineDiff.Outcome = .identical(lineCount: 0)
    let identicalTime = clock.measure { identical = LineDiff.compare(old: forward, new: String(forward)) }
    #expect(identical == .identical(lineCount: 20_000))
    #if DEBUG
    #expect(reversedTime > .zero)
    #expect(identicalTime > .zero)
    #else
    #expect(reversedTime < .milliseconds(300), "reversed pair took \(reversedTime)")
    #expect(identicalTime < .milliseconds(20), "identical pair took \(identicalTime)")
    #endif
    let tight = LineDiff.Limits(maxLines: 20_000, maxBytes: 2_097_152, maxSteps: 100)
    #expect(LineDiff.compare(old: numbered(200), new: numbered(200, reversed: true), limits: tight) == .exceeded(.steps(100)))
    #expect(LineDiff.compare(old: "a\n", new: "b\n", limits: tight) != .exceeded(.steps(100)))
}

@Test func shouldStopIsPolledAndReportsStopped() {
    #expect(LineDiff.compare(old: numbered(20_000), new: numbered(20_000, reversed: true), shouldStop: { true }) == .exceeded(.stopped))
    #expect(changed(LineDiff.compare(old: "a\n", new: "b\n", shouldStop: { true })) != nil)
    let counter = PollCounter()
    #expect(LineDiff.compare(old: numbered(200), new: numbered(200, reversed: true), shouldStop: { counter.poll() }) == .exceeded(.stopped))
    #expect(counter.polls == 1)
}

private final class PollCounter: @unchecked Sendable {
    private(set) var polls = 0

    func poll() -> Bool {
        polls += 1
        return true
    }
}

@Test func lineDiffShowsTheWholeFileForAnyLargeContext() throws {
    let whole = try patch("a\nb\nc\nd\n", "a\nb\nx\nd\n", context: 10)
    #expect(try patch("a\nb\nc\nd\n", "a\nb\nx\nd\n", context: .max) == whole)
    #expect(whole.hunks.map(\.oldRange) == [1..<5])
}
