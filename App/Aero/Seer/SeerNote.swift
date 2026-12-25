import Foundation

struct SeerNote: Equatable {
    typealias Block = SeerNoteBlock<AttributedString>

    let body: String
    let blocks: [Block]
    let markdown: AttributedString
    let plainText: String
    let hasJoinedRunes: Bool

    private static let hoonTokens = try! NSRegularExpression(
        pattern: #"(?<!\w)[%@][a-z][a-z0-9-]*"#
    )

    private static let firstRuneGlyph = try! NSRegularExpression(
        pattern: #"(?<![^\s(\[{])[$%|:./^~;=?!+&*<>\-](?=[$%|:./^~;=?!+&*<>@_,#\-](?:[\s()\[\]{},.;?!]|$))"#
    )

    init(_ text: String) {
        self.init(body: SeerBody.text(text))
    }

    init(body: String) {
        self.body = body
        var spoken: [String] = []
        var joined = false
        var display = AttributedString()
        var blocks: [Block] = []
        for block in SeerNoteBlock.split(body) {
            if !blocks.isEmpty { display.characters.append("\n") }
            switch block {
            case let .code(code):
                spoken.append(code)
                display.append(AttributedString(code))
                blocks.append(.code(code))
            case let .prose(text):
                let parsed = (try? AttributedString(
                    markdown: text,
                    options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
                )) ?? AttributedString(text)
                let plain = String(parsed.characters)
                spoken.append(plain)
                let styled = Self.stylingHoonTokens(in: parsed, plainText: plain)
                let prose = Self.joiningRunes(in: styled, plainText: plain)
                joined = joined || prose != styled
                display.append(prose)
                blocks.append(.prose(prose))
            }
        }
        self.blocks = blocks
        markdown = display
        plainText = spoken.joined(separator: "\n")
        hasJoinedRunes = joined
    }

    private static func joiningRunes(in parsed: AttributedString, plainText: String) -> AttributedString {
        let matches = firstRuneGlyph.matches(in: plainText, range: NSRange(plainText.startIndex..., in: plainText))
        guard !matches.isEmpty else { return parsed }
        var display = AttributedString()
        var start = parsed.startIndex
        for match in matches {
            guard let glyph = Range(match.range, in: plainText),
                  let split = AttributedString.Index(glyph.upperBound, within: parsed) else { continue }
            display.append(parsed[start..<split])
            display.characters.append("\u{2060}")
            start = split
        }
        display.append(parsed[start...])
        return display
    }

    func preview(comparedTo other: SeerNote? = nil) -> (display: AttributedString, spoken: String) {
        if markdown.runs.contains(where: { $0.link != nil || $0.imageURL != nil }) ||
            (other?.plainText == plainText && other?.body != body) {
            return (AttributedString(body), body)
        }
        return (markdown, plainText)
    }

    private static func stylingHoonTokens(in parsed: AttributedString, plainText: String) -> AttributedString {
        var display = parsed
        for match in hoonTokens.matches(in: plainText, range: NSRange(plainText.startIndex..., in: plainText)) {
            guard let token = Range(match.range, in: plainText),
                  let lower = AttributedString.Index(token.lowerBound, within: parsed),
                  let upper = AttributedString.Index(token.upperBound, within: parsed) else { continue }
            for run in parsed[lower..<upper].runs where run.link == nil && run.imageURL == nil {
                display[run.range].inlinePresentationIntent = (run.inlinePresentationIntent ?? []).union(.code)
            }
        }
        return display
    }
}
