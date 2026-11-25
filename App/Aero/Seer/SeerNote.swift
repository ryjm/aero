import Foundation

struct SeerNote: Equatable {
    let body: String
    let markdown: AttributedString
    let plainText: String
    let hasJoinedRunes: Bool

    private static let hoonTokens = try! NSRegularExpression(
        pattern: #"(?<!`)(`+)(?!`)[\s\S]*?(?<!`)\1(?!`)|(?<!\w)[%@][a-z][a-z0-9-]*"#
    )

    // Match the first glyph of a standalone two-glyph rune, not punctuation inside a word or URL.
    private static let firstRuneGlyph = try! NSRegularExpression(
        pattern: #"(?<![^\s(\[{])[$%|:./^~;=?!+&*<>\-](?=[$%|:./^~;=?!+&*<>@_,#\-](?:[\s()\[\]{},.;?!]|$))"#
    )

    init(_ text: String) {
        body = SeerBody.text(text)
        let parsed = (try? AttributedString(
            markdown: Self.stylingHoonTokens(in: body),
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(body)
        plainText = String(parsed.characters)
        let matches = Self.firstRuneGlyph.matches(in: plainText, range: NSRange(plainText.startIndex..., in: plainText))
        hasJoinedRunes = !matches.isEmpty
        guard hasJoinedRunes else {
            markdown = parsed
            return
        }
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
        markdown = display
    }

    private static func stylingHoonTokens(in text: String) -> String {
        let range = NSRange(text.startIndex..., in: text)
        let matches = hoonTokens.matches(in: text, range: range)
        guard matches.contains(where: { $0.range(at: 1).location == NSNotFound }) else { return text }
        var result = ""
        result.reserveCapacity(text.utf8.count)
        var start = text.startIndex
        for match in matches where match.range(at: 1).location == NSNotFound {
            guard let token = Range(match.range, in: text) else { continue }
            result.append(contentsOf: text[start..<token.lowerBound])
            result.append("`")
            result.append(contentsOf: text[token])
            result.append("`")
            start = token.upperBound
        }
        result.append(contentsOf: text[start...])
        return result
    }
}
