import FuzzSupport
import Testing
@testable import UrgitKit

@Suite(.enabled(if: Fuzz.enabled)) struct DiffFuzzTests {
    @Test func patchesRebuildBothSides() {
        let report = Fuzz.run("line-diff", cases: 60_000) { random in
            let old = Self.document(&random, lines: 14)
            let new = random.oneIn(3) ? Self.document(&random, lines: 14) : Self.edited(old, &random)
            let context = random.pick([0, 1, 3, 100, .max, -1])
            let a = TextLines(old).lines
            let b = TextLines(new).lines
            switch LineDiff.compare(old: old, new: new, context: context) {
            case let .identical(count):
                try check(old.utf8.elementsEqual(new.utf8), "called different texts identical")
                try checkEqual(count, a.count, "line count")
            case let .endingsOnly(count):
                try checkEqual(a.map { Array($0.text.utf8) }, b.map { Array($0.text.utf8) }, "texts")
                try checkEqual(count, a.count, "line count")
            case let .changed(patch):
                try Self.checkPatch(patch, a, b, context: max(0, context))
            case let .exceeded(reason):
                throw FuzzFailure("gave up: \(reason)")
            }
        }
        #expect(report.failures.isEmpty)
    }

    @Test func searchFindsTheShortestScriptWithinItsBudget() {
        let report = Fuzz.run("shortest-script", cases: 60_000) { random in
            let a = (0..<random.length(upTo: 24)).map { _ in Int32(random.below(4)) }
            let b = (0..<random.length(upTo: 24)).map { _ in Int32(random.below(4)) }
            let budget = random.oneIn(3) ? random.below(200) : 1_000_000
            var search = Search(a: a, b: b, maxSteps: budget, shouldStop: { false })
            let found = search.run()
            try check(search.steps <= budget, "spent \(search.steps) of \(budget)")
            guard case let .script(script) = found else {
                try check(budget < 1_000_000, "gave up with budget left")
                return
            }
            let keptA = a.indices.filter { !script.removed[$0] }.map { a[$0] }
            let keptB = b.indices.filter { !script.inserted[$0] }.map { b[$0] }
            try checkEqual(keptA, keptB, "kept lines")
            try checkEqual(keptA.count, Self.commonLength(a, b), "kept count of \(a) and \(b)")
        }
        #expect(report.failures.isEmpty)
    }

    @Test func wordMarksCoverEveryDifference() {
        let report = Fuzz.run("word-diff", cases: 80_000) { random in
            let old = random.text(upTo: 30)
            let new = random.oneIn(4) ? random.text(upTo: 30) : random.mutated(old)
            let limits = random.oneIn(4)
                ? WordDiff.Limits(maxLength: random.below(40), maxSteps: random.below(60), maxTotalSteps: random.below(100)) : .standard
            let change = WordDiff.compare(old: old, new: new, limits: limits)
            let left = try Self.unmarked(old, change.old)
            let right = try Self.unmarked(new, change.new)
            if change.isWholeLine {
                try check(left.isEmpty && right.isEmpty, "whole line left text unmarked")
            } else {
                try checkEqual(left, right, "unmarked text of \(old.debugDescription) and \(new.debugDescription)")
            }
            try Self.checkHighlights(old, new)
        }
        #expect(report.failures.isEmpty)
    }

    @Test func linePairsKeepTheirOrder() {
        let report = Fuzz.run("word-pairs", cases: 20_000) { random in
            let deleted = (0..<random.length(upTo: 24)).map { _ in random.text(upTo: 12) }
            let added = (0..<random.length(upTo: 24)).map { _ in random.oneIn(2) && !deleted.isEmpty ? random.mutated(random.pick(deleted)) : random.text(upTo: 12) }
            var last = WordDiff.Pair(deleted: -1, added: -1)
            for pair in WordDiff.pairs(deleted: deleted, added: added) {
                try check(pair.deleted > last.deleted && pair.added > last.added, "\(pair) after \(last)")
                try check(deleted.indices.contains(pair.deleted) && added.indices.contains(pair.added), "\(pair) is out of range")
                last = pair
            }
        }
        #expect(report.failures.isEmpty)
    }

    private static func document(_ random: inout FuzzRandom, lines: Int) -> String {
        let words = ["a", "b", "", "}", "let x = 1", "e\u{301}", "é", "\r"]
        let body = (0..<random.length(upTo: lines)).map { _ in
            (random.oneIn(8) ? random.text(upTo: 6) : random.pick(words)) + random.pick(["\n", "\n", "\n", "\r\n"])
        }.joined()
        return random.oneIn(3) ? body + random.pick(words) : body
    }

    private static func edited(_ text: String, _ random: inout FuzzRandom) -> String {
        random.mutated(text, edits: 3, tokens: ["\n", "\r\n", "a\n", "\u{301}"])
    }

    private static func checkPatch(_ patch: LineDiff.Patch, _ a: [TextLines.Line], _ b: [TextLines.Line], context: Int) throws {
        try checkEqual([patch.oldLineCount, patch.newLineCount], [a.count, b.count], "line counts")
        var i = 0
        var j = 0
        for hunk in patch.hunks {
            let gap = hunk.oldRange.lowerBound - 1 - i
            try check(gap >= 0 && hunk.newRange.lowerBound - 1 - j == gap, "hunk \(hunk.header) starts out of step")
            try checkSame(a[i..<(i + gap)], b[j..<(j + gap)])
            i += gap
            j += gap
            for line in hunk.lines {
                switch line {
                case let .context(old, new, text):
                    try checkEqual([old, new], [i + 1, j + 1], "context numbers")
                    try checkSame(a[i...i], b[j...j])
                    try check(text.utf8.elementsEqual(a[i].text.utf8), "context text")
                    i += 1
                    j += 1
                case let .deleted(old, text, highlight, missing):
                    try check(old == i + 1 && text.utf8.elementsEqual(a[i].text.utf8) && missing == (a[i].ending == .none), "deleted line \(old)")
                    try checkBounds(highlight, text)
                    i += 1
                case let .added(new, text, highlight, missing):
                    try check(new == j + 1 && text.utf8.elementsEqual(b[j].text.utf8) && missing == (b[j].ending == .none), "added line \(new)")
                    try checkBounds(highlight, text)
                    j += 1
                }
            }
            try checkEqual([hunk.oldRange.upperBound, hunk.newRange.upperBound], [i + 1, j + 1], "hunk end")
        }
        try checkSame(a[i...], b[j...])
        if context >= max(a.count, b.count) { try checkEqual(patch.hunks.count, 1, "hunks with full context") }
    }

    private static func checkSame(_ a: ArraySlice<TextLines.Line>, _ b: ArraySlice<TextLines.Line>) throws {
        try checkEqual(a.map { Array($0.text.utf8) }, b.map { Array($0.text.utf8) }, "unchanged lines")
    }

    private static func checkBounds(_ highlight: Range<Int>?, _ text: String) throws {
        guard let highlight else { return }
        let bytes = Array(text.utf8)
        try check(highlight.lowerBound >= 0 && highlight.upperBound <= bytes.count, "highlight \(highlight) of \(bytes.count) bytes")
        for edge in [highlight.lowerBound, highlight.upperBound] where edge < bytes.count {
            try check(bytes[edge] & 0xC0 != 0x80, "highlight splits a character in \(text.debugDescription)")
        }
    }

    private static func checkHighlights(_ old: String, _ new: String) throws {
        let pair = LineDiff.highlights(old: old, new: new)
        try checkBounds(pair.old, old)
        try checkBounds(pair.new, new)
        guard let left = pair.old, let right = pair.new else { return }
        let a = Array(old.utf8)
        let b = Array(new.utf8)
        try check(a[..<left.lowerBound] == b[..<right.lowerBound] && a[left.upperBound...] == b[right.upperBound...], "text outside the highlight differs")
    }

    private static func unmarked(_ line: String, _ marks: [Range<Int>]) throws -> [Unicode.Scalar] {
        let units = Array(line.utf16)
        var kept: [UInt16] = []
        var end = 0
        for mark in marks {
            try check(mark.lowerBound >= end && !mark.isEmpty && mark.upperBound <= units.count, "marks \(marks) of \(units.count) units")
            kept += units[end..<mark.lowerBound]
            end = mark.upperBound
        }
        kept += units[end...]
        return String(decoding: kept, as: UTF16.self).unicodeScalars.filter { !$0.properties.isWhitespace }
    }

    private static func commonLength(_ a: [Int32], _ b: [Int32]) -> Int {
        var row = Array(repeating: 0, count: b.count + 1)
        for x in a {
            var diagonal = 0
            for (j, y) in b.enumerated() {
                let above = row[j + 1]
                row[j + 1] = x == y ? diagonal + 1 : max(above, row[j])
                diagonal = above
            }
        }
        return row[b.count]
    }
}
