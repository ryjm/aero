import AeroKit
import Foundation
import FuzzSupport
import Testing
@testable import SeerCore

@Suite(.enabled(if: Fuzz.enabled)) struct SeerPageFuzzTests {
    @Test func renderedCardsReadBack() {
        let report = Fuzz.run("rendered-head", cases: 40_000) { random in
            let owner = random.pick(SeerSamples.ships), stack = random.stored(), item = random.stored()
            let text = SeerRenderedText(title: random.text(), origin: random.text(), box: SeerAura.ud(random.below(5_000)), front: random.text(), back: random.text())
            let page = ReviewPage.card("\(owner.name)|\(stack)|\(item)", text)
            guard case let .card(key, read) = try SeerRenderedHead.read(Data(page.utf8)) else { throw FuzzFailure("no card in \(page)") }
            try checkEqual(key.address, "\(owner.name)/\(stack)/\(item)", "card key")
            for (got, want) in [(read.title, text.title), (read.origin, text.origin), (read.box, text.box), (read.front, text.front), (read.back, text.back)] {
                try checkEqual(Array(got.utf8), Array(want.utf8), "text")
            }
            let broken = random.mutated(Array(page.utf8), tokens: ["<", ">", "</div>", "<div>", "<!--", "--", "&amp;", "&", "\"", "'", "/", "<script>", "</script", "<br>", "<article data-review-card=\"\">"])
            _ = try? SeerRenderedHead.read(Data(broken))
        }
        #expect(report.failures.isEmpty)
    }

    @Test func noteBlocksKeepEveryLine() {
        let report = Fuzz.run("note-blocks", cases: 60_000) { random in
            let body = Self.note(&random)
            let lines = body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            var next = 0
            var blanks = 0
            func skip(_ line: Substring) throws {
                if line.isEmpty, blanks > 0 { blanks -= 1 } else { try check(Self.isFence(line), "dropped line \(line.debugDescription) of \(body.debugDescription)") }
                next += 1
            }
            for block in SeerNoteBlock<String>.split(body) {
                let text = switch block { case let .prose(text), let .code(text): text }
                if text.isEmpty { blanks += 1 }
                for part in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) where !text.isEmpty {
                    let quoted = "`" + part + "`"
                    while next < lines.count, lines[next] != part, lines[next] != quoted || Self.isFence(lines[next]) { try skip(lines[next]) }
                    try check(next < lines.count, "invented line \(part.debugDescription) of \(body.debugDescription)")
                    next += 1
                }
            }
            while next < lines.count { try skip(lines[next]) }
        }
        #expect(report.failures.isEmpty)
    }

    @Test func notesReadTheSameWithStyling() {
        let report = Fuzz.run("notes", cases: 20_000) { random in
            let note = SeerNote(body: Self.note(&random))
            try checkEqual(Self.unjoined(String(note.markdown.characters)), Self.unjoined(note.plainText), "shown and spoken text of \(note.body.debugDescription)")
            _ = note.preview(comparedTo: SeerNote(body: note.body))

            let prose = (0..<random.length(upTo: 12)).map { _ in random.pick(Self.words) }.joined(separator: random.pick([" ", ""]))
            guard SeerNoteBlock<String>.split(prose) == [.prose(prose)] else { return }
            let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            let unstyled = (try? AttributedString(markdown: prose, options: options)) ?? AttributedString(prose)
            let styled = SeerNote(body: prose)
            try checkEqual(styled.plainText, String(unstyled.characters), "styling changed \(prose.debugDescription)")
            try checkEqual(styled.markdown.runs.compactMap(\.link), unstyled.runs.compactMap(\.link), "styling moved a link in \(prose.debugDescription)")
        }
        #expect(report.failures.isEmpty)
    }

    private static let words = ["word", "%noun", "@p", "%foo-bar", "`", "``", "*", "**", "_", "[x](https://example.com/%c3%a9)", "<https://example.com/%e2>",
                                "(", ")", "[", "]", "\\", "|=", "?:", ".", ",", "é", "&amp;", "!"]

    private static func note(_ random: inout FuzzRandom) -> String {
        let lines = ["```", "```hoon", "~~~", "````", "|=  a=@", "  ++  arm", "`|=`", "`", "text", "", "  indented", "\t^-  noun", "```\u{301}", "~~~\u{338}", "%term here", "a ` b"]
        var out = ""
        for _ in 0..<random.length(upTo: 16) {
            out += random.oneIn(4) ? random.text(upTo: 10) : random.pick(lines)
            out += random.pick(["\n", "\n", "\r\n", "\r", "\u{2028}", ""])
        }
        return out
    }

    private static func isFence(_ line: Substring) -> Bool {
        let scalars = line.unicodeScalars.drop { $0.properties.isWhitespace }
        return scalars.starts(with: "```".unicodeScalars) || scalars.starts(with: "~~~".unicodeScalars)
    }

    private static func unjoined(_ text: String) -> [Unicode.Scalar] { text.unicodeScalars.filter { $0 != "\u{2060}" } }
}

enum ReviewPage {
    static func card(_ key: String, _ text: SeerRenderedText) -> String {
        """
        <html><head><title>Seer</title><script>if (1 < 2) { }</script></head><body><main><section data-review="" data-remaining="3">\
        <div><article class="review-card" data-review-card="" data-key-item="review|\(key)" aria-label="\(escaped(text.title))">\
        <strong>\(escaped(text.title))</strong><span class="review-stack">\(escaped(text.origin))</span><span class="pill">\(escaped(text.box))</span>\
        <div class="review-prompt">\(escaped(text.front))</div><div class="review-answer">\(escaped(text.back))</div></article></div></section></main></body></html>
        """
    }

    static func escaped(_ text: String) -> String {
        var out: [UInt8] = []
        for byte in text.utf8 {
            switch byte {
            case UInt8(ascii: "&"): out += Array("&amp;".utf8)
            case UInt8(ascii: "<"): out += Array("&lt;".utf8)
            case UInt8(ascii: ">"): out += Array("&gt;".utf8)
            case UInt8(ascii: "\""): out += Array("&quot;".utf8)
            case UInt8(ascii: "'"): out += Array("&#39;".utf8)
            default: out.append(byte)
            }
        }
        return String(decoding: out, as: UTF8.self)
    }
}
