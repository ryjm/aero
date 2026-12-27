public enum LineDiff {
    public struct Limits: Hashable, Sendable {
        public let maxLines: Int
        public let maxBytes: Int
        public let maxSteps: Int

        public init(maxLines: Int, maxBytes: Int, maxSteps: Int) {
            self.maxLines = maxLines
            self.maxBytes = maxBytes
            self.maxSteps = maxSteps
        }

        public static let standard = Limits(maxLines: 20_000, maxBytes: 2_097_152, maxSteps: 20_000_000)
    }

    public enum Exceeded: Hashable, Sendable {
        case lines(Int)
        case bytes(Int)
        case steps(Int)
        case stopped
    }

    public enum Outcome: Hashable, Sendable {
        case identical(lineCount: Int)
        case endingsOnly(lineCount: Int)
        case changed(Patch)
        case exceeded(Exceeded)
    }

    public struct Patch: Hashable, Sendable {
        public let hunks: [Hunk]
        public let oldLineCount: Int
        public let newLineCount: Int
        public let endingsChanged: Bool

        public var added: Int {
            hunks.reduce(0) { $0 + $1.added }
        }

        public var deleted: Int {
            hunks.reduce(0) { $0 + $1.deleted }
        }
    }

    public struct Hunk: Hashable, Sendable {
        public let oldRange: Range<Int>
        public let newRange: Range<Int>
        public let lines: [Line]

        public var header: String {
            "@@ -\(Self.start(oldRange)),\(oldRange.count) +\(Self.start(newRange)),\(newRange.count) @@"
        }

        var added: Int {
            lines.reduce(0) { if case .added = $1 { $0 + 1 } else { $0 } }
        }

        var deleted: Int {
            lines.reduce(0) { if case .deleted = $1 { $0 + 1 } else { $0 } }
        }

        private static func start(_ range: Range<Int>) -> Int {
            range.isEmpty ? range.lowerBound - 1 : range.lowerBound
        }
    }

    public enum Line: Hashable, Sendable {
        case context(old: Int, new: Int, text: String)
        case deleted(old: Int, text: String, highlight: Range<Int>?, missingNewline: Bool)
        case added(new: Int, text: String, highlight: Range<Int>?, missingNewline: Bool)
    }

    static let stopPollInterval = 4096

    public static func compare(
        old: String, new: String, context: Int = 3, limits: Limits = .standard, shouldStop: @Sendable () -> Bool = { false }
    ) -> Outcome {
        if old.utf8.elementsEqual(new.utf8) {
            return .identical(lineCount: TextLines.count(old))
        }
        let lineCount = max(TextLines.count(old), TextLines.count(new))
        if lineCount > limits.maxLines {
            return .exceeded(.lines(lineCount))
        }
        let byteCount = max(old.utf8.count, new.utf8.count)
        if byteCount > limits.maxBytes {
            return .exceeded(.bytes(byteCount))
        }
        let oldLines = TextLines(old).lines
        let newLines = TextLines(new).lines
        var table = LineTable()
        let a = oldLines.map { table.id(of: $0) }
        let b = newLines.map { table.id(of: $0) }
        if a == b {
            return .endingsOnly(lineCount: a.count)
        }
        let searched = withoutActuallyEscaping(shouldStop) { stop in
            var search = Search(a: a, b: b, maxSteps: limits.maxSteps, shouldStop: stop)
            return search.run()
        }
        switch searched {
        case let .halted(exceeded):
            return .exceeded(exceeded)
        case let .script(script):
            let shown = min(max(0, context), oldLines.count + newLines.count)
            return .changed(Patch(old: oldLines, new: newLines, script: script, context: shown))
        }
    }

    static func highlights(old: String, new: String) -> (old: Range<Int>?, new: Range<Int>?) {
        let a = Array(old.utf8)
        let b = Array(new.utf8)
        if a == b { return (nil, nil) }
        var prefix = 0
        while prefix < a.count, prefix < b.count, a[prefix] == b[prefix] {
            prefix += 1
        }
        var suffix = 0
        while suffix < a.count - prefix, suffix < b.count - prefix, a[a.count - 1 - suffix] == b[b.count - 1 - suffix] {
            suffix += 1
        }
        while prefix > 0, continues(a, at: prefix) || continues(b, at: prefix) {
            prefix -= 1
        }
        while suffix > 0, continues(a, at: a.count - suffix) || continues(b, at: b.count - suffix) {
            suffix -= 1
        }
        if prefix == 0, suffix == 0 { return (nil, nil) }
        return (prefix..<(a.count - suffix), prefix..<(b.count - suffix))
    }

    private static func continues(_ bytes: [UInt8], at index: Int) -> Bool {
        index < bytes.count && bytes[index] & 0xC0 == 0x80
    }
}

struct EditScript {
    let removed: [Bool]
    let inserted: [Bool]
}

enum Searched {
    case script(EditScript)
    case halted(LineDiff.Exceeded)
}

private struct LineKey: Hashable {
    let text: ByteKey<String>
    let missingNewline: Bool
}

struct ByteKey<Text: StringProtocol>: Hashable {
    let text: Text

    static func == (a: ByteKey, b: ByteKey) -> Bool {
        a.text.utf8.elementsEqual(b.text.utf8)
    }

    func hash(into hasher: inout Hasher) {
        let combined: Void? = text.utf8.withContiguousStorageIfAvailable { bytes in
            hasher.combine(bytes: UnsafeRawBufferPointer(bytes))
        }
        if combined == nil {
            for byte in text.utf8 { hasher.combine(byte) }
        }
    }
}

private struct LineTable {
    private var ids: [LineKey: Int32] = [:]

    mutating func id(of line: TextLines.Line) -> Int32 {
        let key = LineKey(text: ByteKey(text: line.text), missingNewline: line.ending == .none)
        if let known = ids[key] { return known }
        let fresh = Int32(ids.count)
        ids[key] = fresh
        return fresh
    }
}

struct Search {
    private let a: [Int32]
    private let b: [Int32]
    private var forward: [Int32]
    private var backward: [Int32]
    private let offset: Int
    private var removed: [Bool]
    private var inserted: [Bool]
    private(set) var steps = 0
    private let maxSteps: Int
    private let shouldStop: @Sendable () -> Bool
    private var halt: LineDiff.Exceeded?

    init(a: [Int32], b: [Int32], maxSteps: Int, shouldStop: @escaping @Sendable () -> Bool) {
        self.a = a
        self.b = b
        offset = (a.count + b.count) / 2 + 2
        forward = Array(repeating: 0, count: 2 * offset + 1)
        backward = Array(repeating: 0, count: 2 * offset + 1)
        removed = Array(repeating: false, count: a.count)
        inserted = Array(repeating: false, count: b.count)
        self.maxSteps = maxSteps
        self.shouldStop = shouldStop
    }

    mutating func run() -> Searched {
        diff(a0: 0, a1: a.count, b0: 0, b1: b.count)
        if let halt { return .halted(halt) }
        return .script(EditScript(removed: removed, inserted: inserted))
    }

    private mutating func spend() -> Bool {
        if halt != nil { return false }
        if steps >= maxSteps {
            halt = .steps(steps)
            return false
        }
        steps += 1
        if steps % LineDiff.stopPollInterval == 0, shouldStop() {
            halt = .stopped
            return false
        }
        return true
    }

    private mutating func diff(a0: Int, a1: Int, b0: Int, b1: Int) {
        var a0 = a0
        var a1 = a1
        var b0 = b0
        var b1 = b1
        while a0 < a1, b0 < b1 {
            guard spend() else { return }
            if a[a0] != b[b0] { break }
            a0 += 1
            b0 += 1
        }
        while a0 < a1, b0 < b1 {
            guard spend() else { return }
            if a[a1 - 1] != b[b1 - 1] { break }
            a1 -= 1
            b1 -= 1
        }
        if a0 == a1 {
            for j in b0..<b1 { inserted[j] = true }
            return
        }
        if b0 == b1 {
            for i in a0..<a1 { removed[i] = true }
            return
        }
        guard let snake = middleSnake(a0: a0, a1: a1, b0: b0, b1: b1) else { return }
        diff(a0: a0, a1: snake.x, b0: b0, b1: snake.y)
        diff(a0: snake.u, a1: a1, b0: snake.v, b1: b1)
    }

    private struct Snake {
        let x: Int
        let y: Int
        let u: Int
        let v: Int
    }

    private mutating func middleSnake(a0: Int, a1: Int, b0: Int, b1: Int) -> Snake? {
        let n = a1 - a0
        let m = b1 - b0
        let delta = n - m
        let odd = delta % 2 != 0
        forward[offset + 1] = 0
        backward[offset + 1] = 0
        for d in 0...((n + m + 1) / 2) {
            var k = -d
            while k <= d {
                guard spend() else { return nil }
                var x: Int
                if k == -d || (k != d && forward[offset + k - 1] < forward[offset + k + 1]) {
                    x = Int(forward[offset + k + 1])
                } else {
                    x = Int(forward[offset + k - 1]) + 1
                }
                var y = x - k
                let xStart = x
                let yStart = y
                while x < n, y < m {
                    guard spend() else { return nil }
                    if a[a0 + x] != b[b0 + y] { break }
                    x += 1
                    y += 1
                }
                forward[offset + k] = Int32(x)
                if odd, k >= delta - (d - 1), k <= delta + (d - 1), x + Int(backward[offset + delta - k]) >= n {
                    return Snake(x: a0 + xStart, y: b0 + yStart, u: a0 + x, v: b0 + y)
                }
                k += 2
            }
            k = -d
            while k <= d {
                guard spend() else { return nil }
                var x: Int
                if k == -d || (k != d && backward[offset + k - 1] < backward[offset + k + 1]) {
                    x = Int(backward[offset + k + 1])
                } else {
                    x = Int(backward[offset + k - 1]) + 1
                }
                var y = x - k
                let xStart = x
                let yStart = y
                while x < n, y < m {
                    guard spend() else { return nil }
                    if a[a1 - 1 - x] != b[b1 - 1 - y] { break }
                    x += 1
                    y += 1
                }
                backward[offset + k] = Int32(x)
                if !odd, k >= delta - d, k <= delta + d, x + Int(forward[offset + delta - k]) >= n {
                    return Snake(x: a0 + n - x, y: b0 + m - y, u: a0 + n - xStart, v: b0 + m - yStart)
                }
                k += 2
            }
        }
        for i in a0..<a1 { removed[i] = true }
        for j in b0..<b1 { inserted[j] = true }
        return nil
    }
}

private struct Entry {
    enum Kind {
        case context
        case deleted
        case added
    }

    let kind: Kind
    let oldIndex: Int
    let newIndex: Int
    var highlight: Range<Int>?
}

extension LineDiff.Patch {
    init(old: [TextLines.Line], new: [TextLines.Line], script: EditScript, context: Int) {
        var entries: [Entry] = []
        entries.reserveCapacity(old.count + new.count)
        var blocks: [Range<Int>] = []
        var endingsChanged = false
        var i = 0
        var j = 0
        var blockStart: Int?
        while i < old.count || j < new.count {
            if i < old.count, script.removed[i] || j >= new.count {
                if blockStart == nil { blockStart = entries.count }
                entries.append(Entry(kind: .deleted, oldIndex: i, newIndex: j, highlight: nil))
                i += 1
            } else if j < new.count, script.inserted[j] || i >= old.count {
                if blockStart == nil { blockStart = entries.count }
                entries.append(Entry(kind: .added, oldIndex: i, newIndex: j, highlight: nil))
                j += 1
            } else {
                if let start = blockStart {
                    blocks.append(start..<entries.count)
                    blockStart = nil
                }
                if old[i].ending != new[j].ending { endingsChanged = true }
                entries.append(Entry(kind: .context, oldIndex: i, newIndex: j, highlight: nil))
                i += 1
                j += 1
            }
        }
        if let start = blockStart {
            blocks.append(start..<entries.count)
        }
        for block in blocks {
            let deleted = block.filter { entries[$0].kind == .deleted }
            let added = block.filter { entries[$0].kind == .added }
            for (left, right) in zip(deleted, added) {
                let pair = LineDiff.highlights(old: old[entries[left].oldIndex].text, new: new[entries[right].newIndex].text)
                entries[left].highlight = pair.old
                entries[right].highlight = pair.new
            }
        }
        var extents: [Range<Int>] = []
        for block in blocks {
            let lower = max(0, block.lowerBound - context)
            let upper = min(entries.count, block.upperBound + context)
            if let open = extents.last, lower <= open.upperBound {
                extents[extents.count - 1] = open.lowerBound..<upper
            } else {
                extents.append(lower..<upper)
            }
        }
        hunks = extents.map { extent in
            var lines: [LineDiff.Line] = []
            lines.reserveCapacity(extent.count)
            var oldCount = 0
            var newCount = 0
            for entry in entries[extent] {
                switch entry.kind {
                case .context:
                    lines.append(.context(old: entry.oldIndex + 1, new: entry.newIndex + 1, text: old[entry.oldIndex].text))
                    oldCount += 1
                    newCount += 1
                case .deleted:
                    let line = old[entry.oldIndex]
                    lines.append(.deleted(old: entry.oldIndex + 1, text: line.text, highlight: entry.highlight, missingNewline: line.ending == .none))
                    oldCount += 1
                case .added:
                    let line = new[entry.newIndex]
                    lines.append(.added(new: entry.newIndex + 1, text: line.text, highlight: entry.highlight, missingNewline: line.ending == .none))
                    newCount += 1
                }
            }
            let oldStart = entries[extent.lowerBound].oldIndex + 1
            let newStart = entries[extent.lowerBound].newIndex + 1
            return LineDiff.Hunk(oldRange: oldStart..<(oldStart + oldCount), newRange: newStart..<(newStart + newCount), lines: lines)
        }
        oldLineCount = old.count
        newLineCount = new.count
        self.endingsChanged = endingsChanged
    }
}
