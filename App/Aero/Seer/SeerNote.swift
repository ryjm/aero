import Foundation

struct SeerNote {
    let body: String
    let markdown: AttributedString
    let accessibilityLabel: String

    init(_ text: String) {
        body = Self.body(in: text)
        markdown = (try? AttributedString(
            markdown: body,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(body)
        accessibilityLabel = String(markdown.characters)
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
