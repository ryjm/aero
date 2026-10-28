public enum CommitSubject {
    public static func shortened(_ subject: String) -> String {
        var text = subject
        return text.withUTF8 { shorten($0) } ?? subject
    }

    private static let ellipsis: [UInt8] = [0xE2, 0x80, 0xA6]

    private static func shorten(_ bytes: UnsafeBufferPointer<UInt8>) -> String? {
        var kept: [UInt8] = []
        var copied = 0
        var index = 0
        while index < bytes.count {
            guard let hash = hash(in: bytes, at: index) else {
                index += 1
                continue
            }
            kept.append(contentsOf: bytes[copied..<hash.prefix])
            kept.append(contentsOf: ellipsis)
            copied = hash.end
            index = hash.end
        }
        guard copied > 0 else { return nil }
        kept.append(contentsOf: bytes[copied...])
        return String(decoding: kept, as: UTF8.self)
    }

    private static func hash(in bytes: UnsafeBufferPointer<UInt8>, at start: Int) -> (prefix: Int, end: Int)? {
        guard start + 1 < bytes.count, bytes[start] == 0x30, bytes[start + 1] == 0x76,
              start == 0 || !isWord(bytes, at: start - 1)
        else {
            return nil
        }
        var end = run(bytes, from: start + 2)
        guard (1...5).contains(end - start - 2) else { return nil }
        var prefix = end
        var groups = 1
        while end < bytes.count, bytes[end] == 0x2E {
            let next = run(bytes, from: end + 1)
            guard next - end - 1 == 5 else { break }
            if groups == 1 { prefix = next }
            groups += 1
            end = next
        }
        guard groups >= 3, !continues(bytes, at: end) else { return nil }
        return (prefix, end)
    }

    private static func run(_ bytes: UnsafeBufferPointer<UInt8>, from start: Int) -> Int {
        var index = start
        while index < bytes.count, isDigit(bytes[index]) {
            index += 1
        }
        return index
    }

    private static func continues(_ bytes: UnsafeBufferPointer<UInt8>, at index: Int) -> Bool {
        guard index < bytes.count else { return false }
        if isWord(bytes, at: index) { return true }
        return bytes[index] == 0x2E && index + 1 < bytes.count && isWord(bytes, at: index + 1)
    }

    private static func isDigit(_ byte: UInt8) -> Bool {
        (0x30...0x39).contains(byte) || (0x61...0x76).contains(byte)
    }

    private static func isWord(_ bytes: UnsafeBufferPointer<UInt8>, at index: Int) -> Bool {
        let byte = bytes[index]
        guard byte >= 0x80 else {
            return (0x30...0x39).contains(byte) || (0x41...0x5A).contains(byte) || (0x61...0x7A).contains(byte)
        }
        var lead = index
        while lead > 0, bytes[lead] & 0xC0 == 0x80 {
            lead -= 1
        }
        var decoder = UTF8()
        var input = bytes[lead...].makeIterator()
        guard case let .scalarValue(scalar) = decoder.decode(&input) else { return false }
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .decimalNumber, .letterNumber, .otherNumber, .nonspacingMark, .spacingMark, .enclosingMark:
            return true
        default:
            return false
        }
    }
}
