import Foundation

enum SeerNoteBlock<Prose: Equatable>: Equatable {
    case prose(Prose)
    case code(String)
}

extension SeerNoteBlock where Prose == String {
    static func split(_ body: String) -> [Self] {
        let lines = body.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        var blocks: [Self] = []
        var start = 0
        var index = 0

        func text(_ range: Range<Int>) -> String {
            guard !range.isEmpty else { return "" }
            return String(body[lines[range.lowerBound].startIndex..<lines[range.upperBound - 1].endIndex])
        }

        func flushProse() {
            if start < index { blocks.append(.prose(text(start..<index))) }
        }

        while index < lines.count {
            let line = lines[index]
            if let fence = openingFence(line) {
                flushProse()
                index += 1
                let first = index
                while index < lines.count, !closes(lines[index], fence: fence) { index += 1 }
                blocks.append(.code(text(first..<index)))
                if index < lines.count { index += 1 }
            } else if isRuneLine(line) {
                flushProse()
                let first = index
                index += 1
                while index < lines.count, continuesRuneBlock(lines[index]) { index += 1 }
                blocks.append(.code(text(first..<index)))
            } else if let rune = quotedRune(line) {
                flushProse()
                blocks.append(.code(String(rune)))
                index += 1
            } else {
                index += 1
                continue
            }
            start = index
        }
        flushProse()
        return blocks
    }

    private static func openingFence(_ line: Substring) -> Substring? {
        let trimmed = line.drop(while: \.isWhitespace)
        guard let marker = trimmed.first, marker == "`" || marker == "~" else { return nil }
        let fence = trimmed.prefix(while: { $0 == marker })
        guard fence.count >= 3 else { return nil }
        if marker == "`", trimmed.dropFirst(fence.count).contains("`") { return nil }
        return fence
    }

    private static func closes(_ line: Substring, fence: Substring) -> Bool {
        let trimmed = line.drop(while: \.isWhitespace)
        return trimmed.hasPrefix(fence) && trimmed.drop(while: { $0 == fence.first }).allSatisfy(\.isWhitespace)
    }

    private static func quotedRune(_ line: Substring) -> Substring? {
        guard line.first == "`", line.last == "`" else { return nil }
        let code = line.dropFirst().dropLast()
        return !code.contains("`") && isRuneLine(code) ? code : nil
    }

    private static func continuesRuneBlock(_ line: Substring) -> Bool {
        if isRuneLine(line) { return true }
        guard line.hasPrefix("  ") || line.hasPrefix("\t") else { return false }
        return openingFence(line) == nil
    }

    private static func isRuneLine(_ line: Substring) -> Bool {
        line.range(of: #"^\h*[$%|:./^~;=?!+&*<>\-][$%|:./^~;=?!+&*<>@_,#\-](?:\h{2}|\t|$)"#,
                   options: .regularExpression) != nil
    }
}
