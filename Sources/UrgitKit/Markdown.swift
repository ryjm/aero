public struct MarkdownBlocks: Hashable, Sendable {
    public enum Block: Hashable, Sendable {
        case heading(level: Int, text: String)
        case paragraph(String)
        case item(String)
        case code(String)

        var characterCount: Int {
            switch self {
            case let .heading(_, text), let .paragraph(text), let .item(text), let .code(text): text.count
            }
        }

        func prefix(_ count: Int) -> Block {
            switch self {
            case let .heading(level, text): .heading(level: level, text: String(text.prefix(count)))
            case let .paragraph(text): .paragraph(String(text.prefix(count)))
            case let .item(text): .item(String(text.prefix(count)))
            case let .code(text): .code(String(text.prefix(count)))
            }
        }
    }

    public struct Limits: Hashable, Sendable {
        public let blocks: Int
        public let characters: Int

        public init(blocks: Int, characters: Int) {
            self.blocks = blocks
            self.characters = characters
        }

        var scanned: Int { min(max(0, characters), .max / 4) * 4 }

        public static let readme = Limits(blocks: 40, characters: 3_000)
    }

    public let blocks: [Block]
    public let truncated: Bool

    public init(_ text: String, limits: Limits = .readme) {
        var blocks: [Block] = []
        var characters = 0
        var truncated = false
        var paragraph: [String] = []
        var fence: (marker: Character, lines: [String])?

        func accept(_ block: Block) -> Bool {
            guard !truncated else { return false }
            guard blocks.count < limits.blocks else {
                truncated = true
                return false
            }
            let room = limits.characters - characters
            guard block.characterCount <= room else {
                truncated = true
                if room > 0 {
                    blocks.append(block.prefix(room))
                    characters += room
                }
                return false
            }
            blocks.append(block)
            characters += block.characterCount
            return true
        }

        func flush() {
            guard !paragraph.isEmpty else { return }
            let joined = paragraph.joined(separator: " ")
            paragraph.removeAll()
            _ = accept(.paragraph(joined))
        }

        let cut = text.utf8.count > limits.scanned
        let source = cut ? String(text.prefix(limits.scanned)) : text
        for raw in TextLines(source).texts {
            if truncated { break }
            let line = raw.trimmingCharacters(in: .whitespaces)
            if let marker = fence?.marker {
                if line.hasPrefix(String(repeating: marker, count: 3)) {
                    let code = fence?.lines.joined(separator: "\n") ?? ""
                    fence = nil
                    _ = accept(.code(code))
                } else {
                    fence?.lines.append(raw)
                }
                continue
            }
            if line.hasPrefix("```") || line.hasPrefix("~~~") {
                flush()
                fence = (marker: line.hasPrefix("`") ? "`" : "~", lines: [])
                continue
            }
            if line.isEmpty {
                flush()
                continue
            }
            if let heading = Self.atxHeading(line) {
                flush()
                _ = accept(.heading(level: heading.level, text: heading.text))
                continue
            }
            if let level = Self.setextLevel(line), paragraph.count == 1, let title = paragraph.first {
                paragraph.removeAll()
                _ = accept(.heading(level: level, text: title))
                continue
            }
            if Self.isRule(line) {
                flush()
                continue
            }
            if let item = Self.listItem(line) {
                flush()
                _ = accept(.item(item))
                continue
            }
            paragraph.append(line)
        }
        if let open = fence, !truncated {
            _ = accept(.code(open.lines.joined(separator: "\n")))
        }
        flush()
        self.blocks = blocks
        self.truncated = truncated || cut
    }

    private static func atxHeading(_ line: String) -> (level: Int, text: String)? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), line.count > hashes else { return nil }
        let rest = line.dropFirst(hashes)
        guard rest.first == " " else { return nil }
        var text = rest.trimmingCharacters(in: .whitespaces)
        let closing = text.reversed().prefix { $0 == "#" }.count
        if closing == text.count {
            text = ""
        } else if closing > 0, text.dropLast(closing).last.map({ $0 == " " || $0 == "\t" }) == true {
            text = text.dropLast(closing).trimmingCharacters(in: .whitespaces)
        }
        guard !text.isEmpty else { return nil }
        return (hashes, text)
    }

    private static func setextLevel(_ line: String) -> Int? {
        guard line.count >= 3 else { return nil }
        if line.allSatisfy({ $0 == "=" }) { return 1 }
        if line.allSatisfy({ $0 == "-" }) { return 2 }
        return nil
    }

    private static func isRule(_ line: String) -> Bool {
        let bare = line.filter { $0 != " " }
        guard bare.count >= 3, let first = bare.first, first == "-" || first == "*" || first == "_" else { return false }
        return bare.allSatisfy { $0 == first }
    }

    private static func listItem(_ line: String) -> String? {
        for marker in ["- ", "* ", "+ "] where line.hasPrefix(marker) {
            let text = line.dropFirst(marker.count).trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? nil : text
        }
        let digits = line.prefix { $0.isNumber }
        guard !digits.isEmpty, digits.count <= 9 else { return nil }
        let rest = line.dropFirst(digits.count)
        guard rest.hasPrefix(". ") || rest.hasPrefix(") ") else { return nil }
        let text = rest.dropFirst(2).trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }
}
