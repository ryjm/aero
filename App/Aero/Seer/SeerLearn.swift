import Foundation
import AeroKit

struct SeerLearn: Equatable, Sendable {
    let ease: Double
    let intervalSeconds: Double
    let box: Int

    init(_ cursor: SeerCursor) throws(SeerDecodeError) {
        ease = try Self.ease(cursor.field("ease"))
        intervalSeconds = try Self.interval(cursor.field("interval"))
        box = try Self.box(cursor.field("box"))
    }

    private static func ease(_ cursor: SeerCursor) throws(SeerDecodeError) -> Double {
        let text = try cursor.string()
        guard isRS(text), let value = Double(text.dropFirst()), value.isFinite else {
            throw cursor.error("expected finite @rs text")
        }
        return value
    }

    /// `.2.5`, `.-3` or `.1.5e-3`.
    private static func isRS(_ text: String) -> Bool {
        var rest = text.utf8[...]
        func skip(_ mark: Unicode.Scalar) -> Bool {
            guard rest.first == UInt8(ascii: mark) else { return false }
            rest.removeFirst()
            return true
        }
        func skipDigits() -> Bool {
            let digits = rest.prefix(while: isDigit)
            rest = rest[digits.endIndex...]
            return !digits.isEmpty
        }
        guard skip(".") else { return false }
        _ = skip("-")
        guard skipDigits() else { return false }
        if skip("."), !skipDigits() { return false }
        if skip("e") {
            _ = skip("+") || skip("-")
            guard skipDigits() else { return false }
        }
        return rest.isEmpty
    }

    private static func box(_ cursor: SeerCursor) throws(SeerDecodeError) -> Int {
        let text = try cursor.string()
        let groups = text.utf8.split(separator: UInt8(ascii: "."), omittingEmptySubsequences: false)
        guard groups.allSatisfy({ !$0.isEmpty && $0.allSatisfy(isDigit) }),
              groups.count == 1 || groups[0].count <= 3 && groups.dropFirst().allSatisfy({ $0.count == 3 }),
              let value = Int(groups.count == 1 ? text : text.replacingOccurrences(of: ".", with: "")) else {
            throw cursor.error("expected @u decimal text within Int range")
        }
        return value
    }

    private static func interval(_ cursor: SeerCursor) throws(SeerDecodeError) -> Double {
        let text = try cursor.string().utf8
        guard text.first == UInt8(ascii: "~") else { throw cursor.error("expected @dr duration text") }
        let parts = text.dropFirst().split(separator: UInt8(ascii: "."), omittingEmptySubsequences: false)
        let whole = parts.prefix { !$0.isEmpty }
        guard !whole.isEmpty else { throw cursor.error("expected @dr duration components") }
        var seconds = 0.0
        var previousRank = -1
        for component in whole {
            let unit: (rank: Int, multiplier: Double)
            switch component[component.startIndex] {
            case UInt8(ascii: "d"): unit = (0, 86400)
            case UInt8(ascii: "h"): unit = (1, 3600)
            case UInt8(ascii: "m"): unit = (2, 60)
            case UInt8(ascii: "s"): unit = (3, 1)
            default: throw cursor.error("expected @dr d/h/m/s component")
            }
            let digits = component.dropFirst()
            guard unit.rank > previousRank, !digits.isEmpty, digits.allSatisfy(isDigit),
                  let amount = Double(Substring(digits)), amount.isFinite else {
                throw cursor.error("expected ordered unsigned @dr components")
            }
            seconds += amount * unit.multiplier
            previousRank = unit.rank
        }
        if whole.count < parts.count {
            let groups = parts.dropFirst(whole.count + 1)
            guard (1...4).contains(groups.count) else {
                throw cursor.error("expected up to four @dr fractional hex groups")
            }
            var scale = 1.0
            for group in groups {
                guard group.count == 4, group.allSatisfy(SeerAura.isHexDigit), let fraction = UInt16(Substring(group), radix: 16) else {
                    throw cursor.error("expected four-digit @dr fractional hex group")
                }
                scale /= 65536
                seconds += Double(fraction) * scale
            }
        }
        guard seconds.isFinite else { throw cursor.error("@dr duration exceeds seconds range") }
        return seconds
    }

    private static func isDigit(_ byte: UInt8) -> Bool { (48...57).contains(byte) }
}
