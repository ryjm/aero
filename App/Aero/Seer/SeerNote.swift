import Foundation

struct SeerNote {
    let body: String
    let markdown: AttributedString
    let accessibilityLabel: String

    private static let hoonTokens = try! NSRegularExpression(
        pattern: #"(?<!`)(`+)(?!`)[\s\S]*?(?<!`)\1(?!`)|(?<!\w)[%@][a-z][a-z0-9-]*"#
    )

    init(_ text: String) {
        body = Self.body(in: text)
        markdown = (try? AttributedString(
            markdown: Self.stylingHoonTokens(in: body),
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(body)
        accessibilityLabel = String(markdown.characters)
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

    private static func body(in text: String) -> String {
        guard text.hasPrefix(":-  :~") else { return text }
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: .newlines)
        guard lines.first == ":-  :~", let end = lines.firstIndex(of: ";>") else { return text }
        let remaining = lines[(end + 1)...]
        let nonblank = remaining.drop(while: { $0.trimmingCharacters(in: .whitespaces).isEmpty })
        guard let last = nonblank.lastIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else {
            return ""
        }
        return nonblank[...last].joined(separator: "\n")
    }
}
