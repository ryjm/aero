public struct TextLines: Hashable, Sendable {
    public enum Ending: Hashable, Sendable {
        case lf
        case crlf
        case none
    }

    public struct Line: Hashable, Sendable {
        public let text: String
        public let ending: Ending
    }

    public let lines: [Line]

    public init(_ text: String) {
        let pieces = text.utf8.split(separator: 0x0A, omittingEmptySubsequences: false)
        var lines: [Line] = []
        lines.reserveCapacity(pieces.count)
        for (index, piece) in pieces.enumerated() {
            if index == pieces.count - 1 {
                if !piece.isEmpty {
                    lines.append(Line(text: String(decoding: piece, as: UTF8.self), ending: .none))
                }
            } else if piece.last == 0x0D {
                lines.append(Line(text: String(decoding: piece.dropLast(), as: UTF8.self), ending: .crlf))
            } else {
                lines.append(Line(text: String(decoding: piece, as: UTF8.self), ending: .lf))
            }
        }
        self.lines = lines
    }

    public var texts: [String] {
        lines.map(\.text)
    }

    public static func count(_ text: String) -> Int {
        var count = 0
        var last: UInt8?
        for byte in text.utf8 {
            if byte == 0x0A { count += 1 }
            last = byte
        }
        if let last, last != 0x0A { count += 1 }
        return count
    }
}
