import Foundation

extension FuzzRandom {
    /// Text that mixes plain ASCII with the characters that break naive splitting, counting and comparing.
    public mutating func text(upTo limit: Int = 24, alphabet: [String] = FuzzRandom.awkward) -> String {
        var out = ""
        for _ in 0..<length(upTo: limit) {
            if oneIn(3) {
                out += pick(alphabet)
            } else {
                out.unicodeScalars.append(Unicode.Scalar(UInt8(32 + below(95))))
            }
        }
        return out
    }

    public static let awkward: [String] = [
        "\n", "\r", "\r\n", "\t", "\u{0}", "\u{7F}", "\u{85}", "\u{2028}", "\u{FEFF}", "\u{200D}", "\u{202E}",
        "\u{301}", "\u{338}", "é", "e\u{301}", "👨‍👩‍👧‍👦", "🇺🇸", "👍🏽", "1\u{FE0F}\u{20E3}", "\u{212A}", "\u{37E}",
        "/", "//", "..", "~", "-", "--", ".", "0", "9", "\\", "\"", "'", "`", "```", "<", ">", "&", "%", "#", "|",
        "\u{10FFFF}", "\u{FFFD}", "ß", "İ", "ﬁ", "漢字", "٣",
    ]

    /// Raw bytes biased toward the delimiters of the wire formats.
    public mutating func bytes(upTo limit: Int = 64) -> [UInt8] {
        (0..<length(upTo: limit)).map { _ in
            oneIn(3) ? pick(Self.delimiters) : UInt8(truncatingIfNeeded: next())
        }
    }

    private static let delimiters = Array("\n\r:{}[]\",\\/0 ".utf8) + [0x00, 0x7F, 0x80, 0xC3, 0xE2, 0xF0, 0xFF]

    /// `bytes` with one to `edits` random edits: flips, cuts, copies, splices and dictionary tokens.
    public mutating func mutated(_ bytes: [UInt8], edits: Int = 4, tokens: [String] = []) -> [UInt8] {
        var out = bytes
        for _ in 0...below(edits) {
            let at = below(out.count + 1)
            switch below(tokens.isEmpty ? 6 : 7) {
            case 0 where at < out.count: out[at] ^= 1 << UInt8(below(8))
            case 1 where at < out.count: out.remove(at: at)
            case 2: out.insert(contentsOf: self.bytes(upTo: 4), at: at)
            case 3 where at < out.count: out.removeSubrange(at..<min(out.count, at + 1 + below(32)))
            case 4 where at < out.count:
                let slice = Array(out[at..<min(out.count, at + 1 + below(64))])
                out.insert(contentsOf: slice, at: below(out.count + 1))
            case 5: out.removeSubrange(at...)
            case 6: out.insert(contentsOf: Array(pick(tokens).utf8), at: at)
            default: break
            }
        }
        return out
    }

    /// `text` after byte edits, with any broken UTF-8 replaced the way the app decodes it.
    public mutating func mutated(_ text: String, edits: Int = 3, tokens: [String] = FuzzRandom.awkward) -> String {
        String(decoding: mutated(Array(text.utf8), edits: edits, tokens: tokens), as: UTF8.self)
    }

    /// Splits `total` bytes into chunk lengths, sometimes one byte at a time and sometimes empty.
    public mutating func chunks(total: Int) -> [Int] {
        let widest = pick([1, 2, 7, 64, max(1, total)])
        var out: [Int] = []
        var left = total
        while left > 0 {
            let width = min(left, below(widest + 1))
            out.append(width)
            left -= width
        }
        return out
    }
}
