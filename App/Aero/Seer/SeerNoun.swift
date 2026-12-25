import Foundation

/// A Hoon noun: enough to write the jammed queries `agent-read` takes (`desk/lib/seer-read.hoon`) and to read a `%noun` scry the ship serves as `application/x-urb-jam`.
indirect enum SeerNoun: Hashable, Sendable {
    /// Little-endian bytes with no trailing zero byte; `~` and `0` are `[]`.
    case atom([UInt8])
    case cell(SeerNoun, SeerNoun)

    static let null = SeerNoun.atom([])

    static func number(_ value: UInt64) -> SeerNoun {
        var bytes: [UInt8] = []
        var rest = value
        while rest > 0 {
            bytes.append(UInt8(rest & 0xFF))
            rest >>= 8
        }
        return .atom(bytes)
    }

    /// A cord or term: its UTF-8 bytes, first character lowest.
    static func cord(_ text: String) -> SeerNoun {
        .atom(trimmed(Array(text.utf8)))
    }

    static func unit(_ value: SeerNoun?) -> SeerNoun {
        value.map { .cell(.null, $0) } ?? .null
    }

    /// `[a b c]` is `[a [b c]]`.
    static func tuple(_ items: [SeerNoun]) -> SeerNoun {
        guard let tail = items.last else { return .null }
        return items.dropLast().reversed().reduce(tail) { .cell($1, $0) }
    }

    var bytes: [UInt8]? {
        if case let .atom(bytes) = self { return bytes }
        return nil
    }

    var text: String? { bytes.flatMap { String(bytes: $0, encoding: .utf8) } }

    var integer: UInt64? {
        guard let bytes, bytes.count <= 8 else { return nil }
        return bytes.enumerated().reduce(0) { $0 | UInt64($1.element) << (8 * UInt64($1.offset)) }
    }

    fileprivate static func trimmed(_ bytes: [UInt8]) -> [UInt8] {
        var bytes = bytes
        while bytes.last == 0 { bytes.removeLast() }
        return bytes
    }

    /// `jam`, without back-references; `cue` reads it the same.
    func jam() -> [UInt8] {
        var stream = BitWriter()
        stream.jam(self)
        return SeerNoun.trimmed(stream.bytes)
    }

    enum CueError: Error, Equatable {
        case truncated
        case badReference
        case trailingData
        case limitExceeded
    }

    static let maximumJamBytes = 262_144
    /// The most bytes a cued noun's atoms may hold together, counting an atom again wherever a back-reference repeats it.
    static let maximumAtomBytes = 1_048_576

    static func cue(_ bytes: [UInt8]) throws -> SeerNoun {
        guard bytes.count <= maximumJamBytes else { throw CueError.limitExceeded }
        var reader = BitReader(bytes: bytes)
        var seen: [Int: DecodedNoun] = [:]
        let noun = try reader.cue(&seen, depth: 0).noun
        guard bytes.count == (reader.offset + 7) / 8, reader.peek(7, at: reader.offset) == 0 else {
            throw CueError.trailingData
        }
        return noun
    }
}

enum SeerAura {
    private static let base32 = Array("0123456789abcdefghijklmnopqrstuv")

    /// `@uv`: `0v` and base-32 digits in dot-separated groups of five from the right.
    static func uv(_ atom: [UInt8]) -> String {
        var digits: [Character] = []
        let reader = BitReader(bytes: atom)
        let width = SeerNoun.trimmed(atom).isEmpty ? 0 : (atom.count * 8)
        var offset = 0
        while offset < width {
            let chunk = reader.peek(5, at: offset)
            digits.append(base32[Int(chunk)])
            offset += 5
        }
        while digits.count > 1, digits.last == "0" { digits.removeLast() }
        if digits.isEmpty { return "0v0" }
        var groups: [String] = []
        var index = 0
        while index < digits.count {
            let end = min(index + 5, digits.count)
            groups.append(String(digits[index..<end].reversed()))
            index = end
        }
        return "0v" + groups.reversed().joined(separator: ".")
    }

    /// Whether `scot %ux` could have printed the text: `0x0`, or lowercase digits in dot-separated groups of four from the right.
    static func isUX(_ text: String) -> Bool {
        guard text.utf8.starts(with: "0x".utf8) else { return false }
        let groups = text.utf8.dropFirst(2).split(separator: UInt8(ascii: "."), omittingEmptySubsequences: false)
        guard let first = groups.first, (1...4).contains(first.count), first.first != UInt8(ascii: "0") || text == "0x0" else {
            return false
        }
        return groups.dropFirst().allSatisfy { $0.count == 4 } && groups.allSatisfy { $0.allSatisfy(isHexDigit) }
    }

    static func isHexDigit(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains(byte)
    }

    /// `@ud`: decimal with dots between groups of three, as `slav %ud` requires in a path.
    static func ud(_ value: Int) -> String {
        let digits = String(value)
        var out = ""
        for (index, digit) in digits.enumerated() {
            if index > 0, (digits.count - index) % 3 == 0 { out.append(".") }
            out.append(digit)
        }
        return out
    }
}

private struct BitWriter {
    private(set) var bytes: [UInt8] = []
    private var count = 0

    mutating func bit(_ on: Bool) {
        if count % 8 == 0 { bytes.append(0) }
        if on { bytes[count / 8] |= 1 << UInt8(count % 8) }
        count += 1
    }

    mutating func bits(of atom: [UInt8], width: Int) {
        for index in 0..<width {
            let byte = index / 8 < atom.count ? atom[index / 8] : 0
            bit(byte >> UInt8(index % 8) & 1 == 1)
        }
    }

    mutating func jam(_ noun: SeerNoun) {
        switch noun {
        case let .atom(atom):
            bit(false)
            mat(SeerNoun.trimmed(atom))
        case let .cell(head, tail):
            bit(true)
            bit(false)
            jam(head)
            jam(tail)
        }
    }

    /// `mat`: a self-delimiting length, then the atom's bits.
    private mutating func mat(_ atom: [UInt8]) {
        let width = Self.width(atom)
        guard width > 0 else {
            bit(true)
            return
        }
        let lengthWidth = Self.width(SeerNoun.number(UInt64(width)).bytes ?? [])
        for _ in 0..<lengthWidth { bit(false) }
        bit(true)
        bits(of: SeerNoun.number(UInt64(width)).bytes ?? [], width: lengthWidth - 1)
        bits(of: atom, width: width)
    }

    static func width(_ atom: [UInt8]) -> Int {
        guard let last = atom.last else { return 0 }
        return (atom.count - 1) * 8 + (8 - last.leadingZeroBitCount)
    }
}

private struct DecodedNoun {
    let noun: SeerNoun
    let height: Int
    let nodes: Int
    let atomBytes: Int
}

private struct BitReader {
    let bytes: [UInt8]
    var offset = 0

    func peek(_ count: Int, at start: Int) -> UInt64 {
        var value: UInt64 = 0
        for index in 0..<count {
            let position = start + index
            guard position / 8 < bytes.count else { break }
            if bytes[position / 8] >> UInt8(position % 8) & 1 == 1 { value |= 1 << UInt64(index) }
        }
        return value
    }

    private mutating func bit() throws -> Bool {
        guard offset / 8 < bytes.count else { throw SeerNoun.CueError.truncated }
        defer { offset += 1 }
        return bytes[offset / 8] >> UInt8(offset % 8) & 1 == 1
    }

    private mutating func read(_ width: Int) throws -> [UInt8] {
        var out = [UInt8](repeating: 0, count: (width + 7) / 8)
        for index in 0..<width where try bit() {
            out[index / 8] |= 1 << UInt8(index % 8)
        }
        return SeerNoun.trimmed(out)
    }

    /// `rub`, the inverse of `mat`.
    private mutating func rub() throws -> [UInt8] {
        var zeros = 0
        while try !bit() {
            zeros += 1
            guard zeros < Int.bitWidth else { throw SeerNoun.CueError.truncated }
        }
        guard zeros > 0 else { return [] }
        let low = try read(zeros - 1)
        var width = 1 << (zeros - 1)
        for (index, byte) in low.enumerated() { width |= Int(byte) << (8 * index) }
        guard width <= bytes.count * 8 - offset else { throw SeerNoun.CueError.truncated }
        return try read(width)
    }

    // Bound both encoded recursion and the expanded tree: a short back-reference
    // can repeat a large subtree without consuming many bits on the wire.
    mutating func cue(_ seen: inout [Int: DecodedNoun], depth: Int) throws -> DecodedNoun {
        guard depth < 128, seen.count < 32_768 else { throw SeerNoun.CueError.limitExceeded }
        let start = offset
        let decoded: DecodedNoun
        if try !bit() {
            let atom = try rub()
            decoded = DecodedNoun(noun: .atom(atom), height: 1, nodes: 1, atomBytes: atom.count)
        } else if try !bit() {
            let head = try cue(&seen, depth: depth + 1)
            let tail = try cue(&seen, depth: depth + 1)
            let height = 1 + max(head.height, tail.height)
            let nodes = 1 + head.nodes + tail.nodes
            let atomBytes = head.atomBytes + tail.atomBytes
            guard height <= 128, nodes <= 32_768, atomBytes <= SeerNoun.maximumAtomBytes else {
                throw SeerNoun.CueError.limitExceeded
            }
            decoded = DecodedNoun(noun: .cell(head.noun, tail.noun), height: height, nodes: nodes, atomBytes: atomBytes)
        } else {
            let position = try rub()
            guard let raw = SeerNoun.atom(position).integer, let index = Int(exactly: raw),
                  let earlier = seen[index] else { throw SeerNoun.CueError.badReference }
            decoded = earlier
        }
        seen[start] = decoded
        return decoded
    }
}
