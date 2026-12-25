import AeroKit

public enum WordDiff {
    public struct Limits: Hashable, Sendable {
        public let maxLength: Int
        public let maxSteps: Int
        public let maxTotalSteps: Int

        public init(maxLength: Int, maxSteps: Int, maxTotalSteps: Int) {
            self.maxLength = maxLength
            self.maxSteps = maxSteps
            self.maxTotalSteps = maxTotalSteps
        }

        public static let standard = Limits(maxLength: 1_000, maxSteps: 50_000, maxTotalSteps: 2_000_000)
    }

    public struct Change: Hashable, Sendable {
        public let old: [Range<Int>]
        public let new: [Range<Int>]
        public let isWholeLine: Bool

        static let unchanged = Change(old: [], new: [], isWholeLine: false)

        static func whole(old: String, new: String) -> Change {
            Change(old: wholeRange(old), new: wholeRange(new), isWholeLine: true)
        }
    }

    public struct Pair: Hashable, Sendable {
        public let deleted: Int
        public let added: Int

        public init(deleted: Int, added: Int) {
            self.deleted = deleted
            self.added = added
        }
    }

    public static func tokens(_ line: String) -> [Range<Int>] {
        scan(line).map(\.range)
    }

    public static func compare(old: String, new: String, limits: Limits = .standard) -> Change {
        var budget = limits.maxTotalSteps
        return compare(old: old, new: new, limits: limits, budget: &budget)
    }

    public static func pairs(deleted: [String], added: [String], limits: Limits = .standard) -> [Pair] {
        guard !deleted.isEmpty, !added.isEmpty else { return [] }
        let left = deleted.map { Bag($0, maxLength: limits.maxLength) }
        let right = added.map { Bag($0, maxLength: limits.maxLength) }
        guard left.count * right.count <= alignmentCells else {
            return zip(left.indices, right.indices).compactMap { index, other in
                left[index].similarity(right[other]) >= threshold ? Pair(deleted: index, added: other) : nil
            }
        }
        return align(left, right)
    }

    public static func marks(in hunks: [LineDiff.Hunk], limits: Limits = .standard) -> [[[Range<Int>]]] {
        var budget = limits.maxTotalSteps
        return hunks.map { hunk in
            var marks = Array(repeating: [Range<Int>](), count: hunk.lines.count)
            var start = 0
            while start < hunk.lines.count {
                guard hunk.lines[start].isChange else {
                    start += 1
                    continue
                }
                var end = start
                while end < hunk.lines.count, hunk.lines[end].isChange { end += 1 }
                mark(hunk.lines, block: start..<end, into: &marks, limits: limits, budget: &budget)
                start = end
            }
            return marks
        }
    }

    static let threshold = 0.4
    static let alignmentCells = 400

    private static func mark(
        _ lines: [LineDiff.Line], block: Range<Int>, into marks: inout [[Range<Int>]], limits: Limits, budget: inout Int
    ) {
        var deleted: [(index: Int, text: String)] = []
        var added: [(index: Int, text: String)] = []
        for index in block {
            switch lines[index] {
            case .context: break
            case let .deleted(_, text, _, _): deleted.append((index, text))
            case let .added(_, text, _, _): added.append((index, text))
            }
        }
        for pair in pairs(deleted: deleted.map(\.text), added: added.map(\.text), limits: limits) {
            let old = deleted[pair.deleted]
            let new = added[pair.added]
            let change = compare(old: old.text, new: new.text, limits: limits, budget: &budget)
            marks[old.index] = change.old
            marks[new.index] = change.new
        }
    }

    private static func compare(old: String, new: String, limits: Limits, budget: inout Int) -> Change {
        if old.utf16.elementsEqual(new.utf16) { return .unchanged }
        guard old.utf16.count <= limits.maxLength, new.utf16.count <= limits.maxLength, budget > 0 else {
            return .whole(old: old, new: new)
        }
        let a = scan(old)
        let b = scan(new)
        var table: [ByteKey<Substring>: Int32] = [:]
        func id(_ token: Token, in line: String) -> Int32 {
            let key = token.key(in: line)
            if let known = table[key] { return known }
            let fresh = Int32(table.count)
            table[key] = fresh
            return fresh
        }
        let left = a.map { id($0, in: old) }
        let right = b.map { id($0, in: new) }
        var search = Search(a: left, b: right, maxSteps: min(limits.maxSteps, budget), shouldStop: { false })
        let searched = search.run()
        budget -= search.steps
        guard case let .script(script) = searched else { return .whole(old: old, new: new) }
        let sharesWord = a.indices.contains { !script.removed[$0] && a[$0].kind != .space }
        guard sharesWord else { return .whole(old: old, new: new) }
        return Change(old: ranges(a, changed: script.removed), new: ranges(b, changed: script.inserted), isWholeLine: false)
    }

    private static func ranges(_ tokens: [Token], changed: [Bool]) -> [Range<Int>] {
        var spans: [Range<Int>] = []
        var index = 0
        while index < tokens.count {
            guard changed[index] else {
                index += 1
                continue
            }
            var last = index
            var probe = index + 1
            while probe < tokens.count, changed[probe] || tokens[probe].kind == .space {
                if changed[probe] { last = probe }
                probe += 1
            }
            var lower = index
            var upper = last
            if tokens[lower...upper].contains(where: { $0.kind != .space }) {
                while tokens[lower].kind == .space { lower += 1 }
                while tokens[upper].kind == .space { upper -= 1 }
            }
            spans.append(tokens[lower].range.lowerBound..<tokens[upper].range.upperBound)
            index = last + 1
        }
        return spans
    }

    private static func align(_ left: [Bag], _ right: [Bag]) -> [Pair] {
        let rows = left.count
        let columns = right.count
        var score = Array(repeating: Array(repeating: 0.0, count: columns + 1), count: rows + 1)
        for row in 1...rows {
            for column in 1...columns {
                var best = max(score[row - 1][column], score[row][column - 1])
                let similarity = left[row - 1].similarity(right[column - 1])
                if similarity >= threshold {
                    best = max(best, score[row - 1][column - 1] + similarity)
                }
                score[row][column] = best
            }
        }
        var pairs: [Pair] = []
        var row = rows
        var column = columns
        while row > 0, column > 0 {
            if score[row][column] == score[row - 1][column] {
                row -= 1
            } else if score[row][column] == score[row][column - 1] {
                column -= 1
            } else {
                pairs.append(Pair(deleted: row - 1, added: column - 1))
                row -= 1
                column -= 1
            }
        }
        return pairs.reversed()
    }

    private static func wholeRange(_ line: String) -> [Range<Int>] {
        line.isEmpty ? [] : [0..<line.utf16.count]
    }

    enum Kind {
        case word
        case space
        case punctuation
    }

    struct Token {
        let range: Range<Int>
        let kind: Kind
        let start: String.Index
        let end: String.Index

        func key(in line: String) -> ByteKey<Substring> {
            ByteKey(line[start..<end])
        }
    }

    static func scan(_ line: String) -> [Token] {
        var tokens: [Token] = []
        var offset = 0
        var current: (kind: Kind, start: String.Index, lower: Int)?
        var index = line.startIndex
        while index < line.endIndex {
            let character = line[index]
            let kind = kind(of: character)
            let width = character.utf16.count
            if let open = current, open.kind != kind || (kind == .punctuation && !(joins(line[open.start]) && joins(character))) {
                tokens.append(Token(range: open.lower..<offset, kind: open.kind, start: open.start, end: index))
                current = nil
            }
            if current == nil { current = (kind, index, offset) }
            offset += width
            index = line.index(after: index)
        }
        if let open = current {
            tokens.append(Token(range: open.lower..<offset, kind: open.kind, start: open.start, end: line.endIndex))
        }
        return tokens
    }

    private static func joins(_ character: Character) -> Bool {
        guard character.isASCII else { return false }
        return !"()[]{}\"'`,;".contains(character)
    }

    private static func kind(of character: Character) -> Kind {
        if character.isWhitespace, character.unicodeScalars.allSatisfy(\.properties.isWhitespace) { return .space }
        if character.isLetter || character.isNumber || character == "_" { return .word }
        return .punctuation
    }

    private struct Bag {
        let counts: [ByteKey<Substring>: Int]
        let total: Int

        init(_ line: String, maxLength: Int) {
            guard line.utf16.count <= maxLength else {
                counts = [:]
                total = 0
                return
            }
            var counts: [ByteKey<Substring>: Int] = [:]
            var total = 0
            for token in WordDiff.scan(line) where token.kind != .space {
                counts[token.key(in: line), default: 0] += 1
                total += 1
            }
            self.counts = counts
            self.total = total
        }

        func similarity(_ other: Bag) -> Double {
            guard total > 0, other.total > 0 else { return 0 }
            var shared = 0
            for (token, count) in counts {
                shared += min(count, other.counts[token] ?? 0)
            }
            return 2 * Double(shared) / Double(total + other.total)
        }
    }
}

private extension LineDiff.Line {
    var isChange: Bool {
        if case .context = self { return false }
        return true
    }
}
