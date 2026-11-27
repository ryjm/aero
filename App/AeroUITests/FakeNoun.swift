import Foundation

/// Enough of Hoon's noun wire format for the fake ship: `cue` for the `agent-read` queries the app jams into scry paths, `jam` for the `%noun` scries Eyre serves as `application/x-urb-jam`.
indirect enum FakeNoun: Equatable, Sendable {
    case atom([UInt8])
    case cell(FakeNoun, FakeNoun)

    static let null = FakeNoun.atom([])

    static func cord(_ text: String) -> FakeNoun { .atom(trim(Array(text.utf8))) }

    static func number(_ value: UInt64) -> FakeNoun {
        var bytes: [UInt8] = []
        var rest = value
        while rest > 0 {
            bytes.append(UInt8(rest & 0xFF))
            rest >>= 8
        }
        return .atom(bytes)
    }

    static func unit(_ value: FakeNoun?) -> FakeNoun { value.map { .cell(.null, $0) } ?? .null }

    static func tuple(_ items: [FakeNoun]) -> FakeNoun {
        items.dropLast().reversed().reduce(items[items.count - 1]) { .cell($1, $0) }
    }

    /// An `@da`: Unix seconds moved to the Urbit epoch in the high 64 bits.
    static func date(_ date: Date) -> FakeNoun {
        let seconds = UInt64(date.timeIntervalSince1970) + 0x8000_000C_CE9E_0D80
        return .atom(trim([UInt8](repeating: 0, count: 8) + (0..<8).map { UInt8(seconds >> (8 * UInt64($0)) & 0xFF) }))
    }

    /// A `map` with these entries, as a right-leaning tree; `cue` does not care how it is balanced.
    static func map(_ entries: [(FakeNoun, FakeNoun)]) -> FakeNoun {
        entries.reversed().reduce(FakeNoun.null) { tree, entry in .cell(.cell(entry.0, entry.1), .cell(.null, tree)) }
    }

    var text: String? {
        if case let .atom(bytes) = self { return String(decoding: bytes, as: UTF8.self) }
        return nil
    }

    var integer: Int? {
        guard case let .atom(bytes) = self, bytes.count <= 8 else { return nil }
        return Int(exactly: bytes.enumerated().reduce(UInt64(0)) { $0 | UInt64($1.element) << (8 * UInt64($1.offset)) })
    }

    /// The fields of a tuple; the last one is what remains.
    func fields(_ count: Int) -> [FakeNoun]? {
        var out: [FakeNoun] = []
        var rest = self
        for _ in 0..<(count - 1) {
            guard case let .cell(head, tail) = rest else { return nil }
            out.append(head)
            rest = tail
        }
        return out + [rest]
    }

    /// `(unit @t)` as text.
    var unitText: String? {
        if case let .cell(.atom([]), value) = self { return value.text }
        return nil
    }

    private static func trim(_ bytes: [UInt8]) -> [UInt8] {
        var bytes = bytes
        while bytes.last == 0 { bytes.removeLast() }
        return bytes
    }

    func jam() -> Data {
        var bits: [Bool] = []
        func atomBits(_ bytes: [UInt8]) -> [Bool] {
            var out: [Bool] = []
            for byte in bytes {
                for shift in 0..<8 { out.append(byte >> UInt8(shift) & 1 == 1) }
            }
            while out.last == false { out.removeLast() }
            return out
        }
        func mat(_ bytes: [UInt8]) {
            let value = atomBits(bytes)
            guard !value.isEmpty else {
                bits.append(true)
                return
            }
            let length = atomBits(FakeNoun.number(UInt64(value.count)).bytes)
            bits += Array(repeating: false, count: length.count) + [true] + length.dropLast() + value
        }
        func write(_ noun: FakeNoun) {
            switch noun {
            case let .atom(bytes):
                bits.append(false)
                mat(bytes)
            case let .cell(head, tail):
                bits += [true, false]
                write(head)
                write(tail)
            }
        }
        write(self)
        var out = [UInt8](repeating: 0, count: (bits.count + 7) / 8)
        for (index, bit) in bits.enumerated() where bit { out[index / 8] |= 1 << UInt8(index % 8) }
        return Data(FakeNoun.trim(out))
    }

    private var bytes: [UInt8] {
        if case let .atom(bytes) = self { return bytes }
        return []
    }

    /// `cue`, back-references included.
    static func cue(_ data: [UInt8]) -> FakeNoun? {
        var offset = 0
        var seen: [Int: FakeNoun] = [:]
        func bit() -> Bool? {
            guard offset / 8 < data.count else { return nil }
            defer { offset += 1 }
            return data[offset / 8] >> UInt8(offset % 8) & 1 == 1
        }
        func read(_ width: Int) -> [UInt8]? {
            guard width >= 0, width <= data.count * 8 - offset else { return nil }
            var out = [UInt8](repeating: 0, count: (width + 7) / 8)
            for index in 0..<width {
                guard let on = bit() else { return nil }
                if on { out[index / 8] |= 1 << UInt8(index % 8) }
            }
            return trim(out)
        }
        func rub() -> [UInt8]? {
            var zeros = 0
            while true {
                guard let on = bit() else { return nil }
                if on { break }
                zeros += 1
            }
            guard zeros > 0 else { return [] }
            guard zeros < Int.bitWidth, let low = read(zeros - 1) else { return nil }
            var width = 1 << (zeros - 1)
            for (index, byte) in low.enumerated() { width |= Int(byte) << (8 * index) }
            return read(width)
        }
        func next(depth: Int) -> FakeNoun? {
            guard depth <= 64 else { return nil }
            let start = offset
            guard let tag = bit() else { return nil }
            let noun: FakeNoun
            if !tag {
                guard let atom = rub() else { return nil }
                noun = .atom(atom)
            } else {
                guard let back = bit() else { return nil }
                if !back {
                    guard let head = next(depth: depth + 1), let tail = next(depth: depth + 1) else { return nil }
                    noun = .cell(head, tail)
                } else {
                    guard let position = rub(), position.count <= MemoryLayout<Int>.size else { return nil }
                    let index = position.enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
                    guard let earlier = seen[index] else { return nil }
                    noun = earlier
                }
            }
            seen[start] = noun
            return noun
        }
        return next(depth: 0)
    }

    /// `slaw %uv`: base-32 digits after `0v`, dots ignored.
    static func uv(_ text: String) -> [UInt8]? {
        guard text.hasPrefix("0v"), text.utf8.count <= 4_096 else { return nil }
        let alphabet = Array("0123456789abcdefghijklmnopqrstuv")
        var bits: [Bool] = []
        for character in text.dropFirst(2).reversed() where character != "." {
            guard let digit = alphabet.firstIndex(of: character) else { return nil }
            bits += (0..<5).map { digit >> $0 & 1 == 1 }
        }
        var out = [UInt8](repeating: 0, count: (bits.count + 7) / 8)
        for (index, bit) in bits.enumerated() where bit { out[index / 8] |= 1 << UInt8(index % 8) }
        return trim(out)
    }
}
