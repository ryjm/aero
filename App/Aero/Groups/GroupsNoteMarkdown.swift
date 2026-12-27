import AeroKit
import Foundation

enum GroupsNoteMarkdown {
    static func story(_ body: String) -> JSONValue {
        let lines = body.split(omittingEmptySubsequences: false, whereSeparator: { (character: Character) -> Bool in character.isNewline })
            .map(String.init)
        var builder = StoryBuilder()
        var index = 0
        while index < lines.count {
            let trimmed = lines[index].trimmingCharacters(in: .whitespaces)
            if let lang = fenceLanguage(trimmed), let close = fenceEnd(lines, after: index) {
                builder.close()
                builder.verses.append(block(["code": .object([
                    "code": .string(lines[(index + 1)..<close].joined(separator: "\n")),
                    "lang": .string(lang),
                ])]))
                index = close + 1
                continue
            }
            builder.add(lines[index], trimmed: trimmed)
            index += 1
        }
        builder.close()
        return .array(builder.verses)
    }

    static func inlines(_ text: String) -> [JSONValue] {
        let parser = InlineParser(chars: Array(text))
        return parser.parse(0, parser.chars.count)
    }

    fileprivate static func block(_ payload: [String: JSONValue]) -> JSONValue {
        .object(["block": .object(payload)])
    }

    private static func fenceLanguage(_ trimmed: String) -> String? {
        guard trimmed.hasPrefix("```") else { return nil }
        let info = trimmed.dropFirst(3)
        guard !info.contains("`") else { return nil }
        return tas(info.trimmingCharacters(in: .whitespaces).lowercased())
    }

    private static func tas(_ info: String) -> String {
        let letters: ClosedRange<Unicode.Scalar> = "a"..."z"
        let digits: ClosedRange<Unicode.Scalar> = "0"..."9"
        guard let first = info.unicodeScalars.first, letters.contains(first) else { return "plaintext" }
        let valid = info.unicodeScalars.allSatisfy { letters.contains($0) || digits.contains($0) || $0 == "-" }
        return valid ? info : "plaintext"
    }

    private static func fenceEnd(_ lines: [String], after start: Int) -> Int? {
        var index = start + 1
        while index < lines.count {
            if lines[index].trimmingCharacters(in: .whitespaces) == "```" { return index }
            index += 1
        }
        return nil
    }
}

private struct StoryBuilder {
    enum Open {
        case none
        case paragraph([String])
        case quote([String])
        case list(ordered: Bool, items: [String])
    }

    var verses: [JSONValue] = []
    private var open: Open = .none
    private var gap = false

    mutating func add(_ line: String, trimmed: String) {
        if trimmed.isEmpty {
            if case .list(ordered: true, items: _) = open {
                gap = true
            } else {
                close()
            }
            return
        }
        if gap, Self.listItem(trimmed)?.ordered != true { close() }
        gap = false
        if trimmed == "---" {
            close()
            verses.append(GroupsNoteMarkdown.block(["rule": .null]))
        } else if let header = Self.header(trimmed) {
            close()
            verses.append(header)
        } else if let image = Self.image(trimmed) {
            close()
            verses.append(image)
        } else if let quoted = Self.quoted(trimmed) {
            if case let .quote(lines) = open {
                open = .quote(lines + [quoted])
            } else {
                close()
                open = .quote([quoted])
            }
        } else if let item = Self.listItem(trimmed) {
            if case let .list(ordered, items) = open, ordered == item.ordered {
                open = .list(ordered: ordered, items: items + [item.text])
            } else {
                close()
                open = .list(ordered: item.ordered, items: [item.text])
            }
        } else if case let .paragraph(lines) = open {
            open = .paragraph(lines + [line])
        } else {
            close()
            open = .paragraph([line])
        }
    }

    mutating func close() {
        switch open {
        case .none:
            break
        case let .paragraph(lines):
            verses.append(.object(["inline": .array(Self.joined(lines))]))
        case let .quote(lines):
            verses.append(.object(["inline": .array([.object(["blockquote": .array(Self.joined(lines))])])]))
        case let .list(ordered, items):
            let listings: [JSONValue] = items.map { (text: String) -> JSONValue in
                .object(["item": .array(GroupsNoteMarkdown.inlines(text))])
            }
            verses.append(GroupsNoteMarkdown.block(["listing": .object(["list": .object([
                "type": .string(ordered ? "ordered" : "unordered"),
                "items": .array(listings),
                "contents": .array([]),
            ])])]))
        }
        open = .none
    }

    private static func joined(_ lines: [String]) -> [JSONValue] {
        var out: [JSONValue] = []
        for (index, line) in lines.enumerated() {
            if index > 0 { out.append(.object(["break": .null])) }
            out.append(contentsOf: GroupsNoteMarkdown.inlines(line))
        }
        return out
    }

    private static func header(_ trimmed: String) -> JSONValue? {
        let marks = trimmed.prefix { $0 == "#" }.count
        guard (1...6).contains(marks) else { return nil }
        let rest = trimmed.dropFirst(marks)
        guard rest.first == " " else { return nil }
        let content = rest.trimmingCharacters(in: .whitespaces)
        guard !content.isEmpty else { return nil }
        return GroupsNoteMarkdown.block(["header": .object([
            "tag": .string("h\(marks)"),
            "content": .array(GroupsNoteMarkdown.inlines(content)),
        ])])
    }

    private static func image(_ trimmed: String) -> JSONValue? {
        guard trimmed.hasPrefix("!["), trimmed.hasSuffix(")"), let middle = trimmed.range(of: "](") else { return nil }
        let alt = trimmed[trimmed.index(trimmed.startIndex, offsetBy: 2)..<middle.lowerBound]
        let src = trimmed[middle.upperBound..<trimmed.index(before: trimmed.endIndex)]
        guard !alt.contains("]"), !src.isEmpty, !src.contains(where: { $0.isWhitespace }),
              src.hasPrefix("https://") || src.hasPrefix("http://"), URL(string: String(src)) != nil
        else { return nil }
        return GroupsNoteMarkdown.block(["image": .object([
            "src": .string(String(src)),
            "height": .int(0),
            "width": .int(0),
            "alt": .string(String(alt)),
        ])])
    }

    private static func quoted(_ trimmed: String) -> String? {
        if trimmed == ">" { return "" }
        guard trimmed.hasPrefix("> ") else { return nil }
        return String(trimmed.dropFirst(2))
    }

    private static func listItem(_ trimmed: String) -> (ordered: Bool, text: String)? {
        if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
            return (false, String(trimmed.dropFirst(2)))
        }
        let digits = trimmed.prefix { $0.isASCII && $0.isNumber }
        guard (1...9).contains(digits.count) else { return nil }
        let rest = trimmed.dropFirst(digits.count)
        guard rest.hasPrefix(". ") else { return nil }
        return (true, String(rest.dropFirst(2)))
    }
}

private struct InlineParser {
    let chars: [Character]

    func parse(_ start: Int, _ end: Int) -> [JSONValue] {
        var out: [JSONValue] = []
        var text = ""
        var index = start
        while index < end {
            if let found = token(at: index, end: end) {
                if !text.isEmpty {
                    out.append(.string(text))
                    text = ""
                }
                out.append(found.0)
                index = found.1
                continue
            }
            let literal = literalRun(at: index, end: end)
            text.append(contentsOf: chars[index..<literal])
            index = literal
        }
        if !text.isEmpty { out.append(.string(text)) }
        return out
    }

    private func literalRun(at index: Int, end: Int) -> Int {
        let character = chars[index]
        switch character {
        case "`":
            return run(of: "`", at: index, end: end) + index
        case "*", "~":
            return index + 1 < end && chars[index + 1] == character ? index + 2 : index + 1
        default:
            return index + 1
        }
    }

    private func token(at index: Int, end: Int) -> (JSONValue, Int)? {
        switch chars[index] {
        case "`":
            return code(at: index, end: end)
        case "*":
            if index + 1 < end && chars[index + 1] == "*" { return wrapped("*", tag: "bold", at: index, end: end) }
            return emphasis("*", at: index, end: end)
        case "_":
            return emphasis("_", at: index, end: end)
        case "~":
            if index + 1 < end && chars[index + 1] == "~" { return wrapped("~", tag: "strike", at: index, end: end) }
            return ship(at: index, end: end)
        case "[":
            return link(at: index, end: end)
        case "h":
            return bareLink(at: index, end: end)
        default:
            return nil
        }
    }

    private func run(of mark: Character, at index: Int, end: Int) -> Int {
        var count = 0
        while index + count < end && chars[index + count] == mark { count += 1 }
        return count
    }

    private func isWord(_ index: Int) -> Bool {
        guard index >= 0, index < chars.count else { return false }
        return chars[index].isLetter || chars[index].isNumber
    }

    private func code(at index: Int, end: Int) -> (JSONValue, Int)? {
        let width = run(of: "`", at: index, end: end)
        var cursor = index + width
        while cursor < end {
            guard chars[cursor] == "`" else {
                cursor += 1
                continue
            }
            let closing = run(of: "`", at: cursor, end: end)
            if closing == width && cursor > index + width {
                return (.object(["inline-code": .string(String(chars[(index + width)..<cursor]))]), cursor + closing)
            }
            cursor += closing
        }
        return nil
    }

    private func wrapped(_ mark: Character, tag: String, at index: Int, end: Int) -> (JSONValue, Int)? {
        let open = index + 2
        guard open < end, !chars[open].isWhitespace else { return nil }
        var cursor = open + 1
        while cursor + 1 < end {
            if chars[cursor] == mark && chars[cursor + 1] == mark && !chars[cursor - 1].isWhitespace {
                if mark == "*", run(of: mark, at: cursor, end: end) == 3 { cursor += 1 }
                return (.object([tag: .array(parse(open, cursor))]), cursor + 2)
            }
            cursor += 1
        }
        return nil
    }

    private func emphasis(_ mark: Character, at index: Int, end: Int) -> (JSONValue, Int)? {
        let open = index + 1
        guard open < end, !chars[open].isWhitespace, chars[open] != mark else { return nil }
        if mark == "_" && isWord(index - 1) { return nil }
        var cursor = open + 1
        while cursor < end {
            guard chars[cursor] == mark else {
                cursor += 1
                continue
            }
            if mark == "*" && cursor + 1 < end && chars[cursor + 1] == "*" {
                cursor += 2
                continue
            }
            if !chars[cursor - 1].isWhitespace && (mark != "_" || !isWord(cursor + 1)) {
                return (.object(["italics": .array(parse(open, cursor))]), cursor + 1)
            }
            cursor += 1
        }
        return nil
    }

    private func link(at index: Int, end: Int) -> (JSONValue, Int)? {
        guard let close = first("]", from: index + 1, end: end),
              close + 1 < end, chars[close + 1] == "(",
              let paren = closingParenthesis(from: close + 2, end: end)
        else { return nil }
        let href = String(chars[(close + 2)..<paren]).trimmingCharacters(in: .whitespaces)
        guard !href.isEmpty, !href.contains(where: { $0.isWhitespace }) else { return nil }
        let label = String(chars[(index + 1)..<close])
        return (Self.link(href: href, content: label.isEmpty ? href : label), paren + 1)
    }

    private func closingParenthesis(from start: Int, end: Int) -> Int? {
        var depth = 0
        for cursor in start..<max(start, end) {
            if chars[cursor] == "(" {
                depth += 1
            } else if chars[cursor] == ")" {
                if depth == 0 { return cursor }
                depth -= 1
            }
        }
        return first(")", from: start, end: end)
    }

    private func bareLink(at index: Int, end: Int) -> (JSONValue, Int)? {
        guard !isWord(index - 1) else { return nil }
        let scheme: Int
        if starts(with: "https://", at: index, end: end) {
            scheme = 8
        } else if starts(with: "http://", at: index, end: end) {
            scheme = 7
        } else {
            return nil
        }
        var stop = index
        while stop < end && !chars[stop].isWhitespace { stop += 1 }
        while stop > index && ".,;:!?'\"".contains(chars[stop - 1]) { stop -= 1 }
        if stop > index && chars[stop - 1] == ")" {
            let opens = chars[index..<stop].filter { $0 == "(" }.count
            let closes = chars[index..<stop].filter { $0 == ")" }.count
            if closes > opens { stop -= 1 }
        }
        guard stop > index + scheme else { return nil }
        let href = String(chars[index..<stop])
        guard URL(string: href) != nil else { return nil }
        return (Self.link(href: href, content: href), stop)
    }

    private func ship(at index: Int, end: Int) -> (JSONValue, Int)? {
        guard !isWord(index - 1) else { return nil }
        var stop = index + 1
        while stop < end && (chars[stop] == "-" || (chars[stop].isASCII && chars[stop].isLowercase)) { stop += 1 }
        while stop > index + 1 && chars[stop - 1] == "-" { stop -= 1 }
        guard stop > index + 1, !isWord(stop) || stop >= end else { return nil }
        let raw = String(chars[index..<stop])
        guard Ship(raw) != nil else { return nil }
        return (.object(["ship": .string(raw)]), stop)
    }

    private func first(_ mark: Character, from start: Int, end: Int) -> Int? {
        var cursor = start
        while cursor < end {
            if chars[cursor] == mark { return cursor }
            cursor += 1
        }
        return nil
    }

    private func starts(with prefix: String, at index: Int, end: Int) -> Bool {
        var cursor = index
        for character in prefix {
            guard cursor < end, chars[cursor] == character else { return false }
            cursor += 1
        }
        return true
    }

    private static func link(href: String, content: String) -> JSONValue {
        .object(["link": .object(["href": .string(href), "content": .string(content)])])
    }
}
