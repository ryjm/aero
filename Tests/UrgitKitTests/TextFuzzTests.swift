import FuzzSupport
import Testing
@testable import UrgitKit

@Suite(.enabled(if: Fuzz.enabled)) struct TextFuzzTests {
    private static let code = [
        "\"\"\"", "\"", "'", "`", "```", "~~~~", "/*", "*/", "//", "::", "#\"", "\"#", "##", "\\", "\\(", "$(", "${", "|=", "=/", "+$", "@p",
        "~zod", "0x1f", "0b", "1_000", "1e-", "let", "fn", "[a](b)", "**", "<", ">", "{", "}", "%tas", "%", "--", "==", "    ", "- ", "# ",
    ] + FuzzRandom.awkward

    @Test func tokensTileEveryLine() {
        let report = Fuzz.run("syntax", cases: 80_000) { random in
            let language = random.pick(Syntax.Language.allCases)
            var state = Syntax.State.initial
            for _ in 0..<(1 + random.below(5)) {
                let line = random.text(upTo: 40, alphabet: Self.code).filter { $0 != "\n" && $0 != "\r\n" }
                let scanned = Syntax.tokenize(line, language: language, state: state)
                var end = 0
                for token in scanned.tokens {
                    try check(token.range.lowerBound == end && !token.range.isEmpty, "\(language) \(line.debugDescription): gap at \(end)")
                    end = token.range.upperBound
                }
                try checkEqual(end, line.utf16.count, "\(language) \(line.debugDescription): covered")
                try checkEqual(scanned.tokens.map { String($0.slice(line)) }.joined(), line, "\(language) joined")
                state = scanned.next
            }
        }
        #expect(report.failures.isEmpty)
    }

    @Test func markdownStaysInsideItsLimits() {
        let marks = ["# ", "\n", "\n\n", "```\n", "~~~\n", "- ", "1. ", "---\n", "===\n", "***\n", "٣. ", "½. "] + FuzzRandom.awkward
        let report = Fuzz.run("markdown", cases: 60_000) { random in
            let text = random.text(upTo: 120, alphabet: marks)
            let limits = random.oneIn(2) ? .readme
                : MarkdownBlocks.Limits(blocks: random.pick([0, 1, 3, .max]), characters: random.pick([0, 1, 20, .max]))
            let parsed = MarkdownBlocks(text, limits: limits)
            try check(parsed.blocks.count <= limits.blocks, "\(parsed.blocks.count) blocks")
            try check(parsed.blocks.reduce(0) { $0 + $1.characterCount } <= limits.characters, "characters")
            if limits.blocks == .max, limits.characters == .max { try check(!parsed.truncated, "truncated without a limit") }
        }
        #expect(report.failures.isEmpty)
    }

    @Test func subjectsLoseOnlyHashes() {
        let report = Fuzz.run("commit-subject", cases: 80_000) { random in
            let hash = ["0v", "0v3.abcde.fghij", "abcde", ".", "0v1.00000.11111.22222", "…", "é", "e\u{301}"]
            let subject = random.text(upTo: 16, alphabet: hash)
            let short = CommitSubject.shortened(subject)
            try checkEqual(CommitSubject.shortened(short), short, "shortening twice \(subject.debugDescription)")
            try check(short.utf8.count <= subject.utf8.count, "grew \(subject.debugDescription)")
            if !subject.contains("0v") { try checkEqual(short, subject, "touched a plain subject") }
        }
        #expect(report.failures.isEmpty)
    }
}
