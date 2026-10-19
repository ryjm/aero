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
        guard text.range(of: #"\A\.-?[0-9]+(?:\.[0-9]+)?(?:e[+-]?[0-9]+)?\z"#, options: .regularExpression) != nil,
              let value = Double(text.dropFirst()), value.isFinite else {
            throw cursor.error("expected finite @rs text")
        }
        return value
    }

    private static func box(_ cursor: SeerCursor) throws(SeerDecodeError) -> Int {
        let text = try cursor.string()
        guard text.range(of: #"\A(?:[0-9]+|[0-9]{1,3}(?:\.[0-9]{3})+)\z"#, options: .regularExpression) != nil,
              let value = Int(text.replacingOccurrences(of: ".", with: "")) else {
            throw cursor.error("expected @u decimal text within Int range")
        }
        return value
    }

    private static func interval(_ cursor: SeerCursor) throws(SeerDecodeError) -> Double {
        let text = try cursor.string()
        guard text.first == "~" else { throw cursor.error("expected @dr duration text") }
        let parts = text.dropFirst().components(separatedBy: "..")
        guard parts.count <= 2, let whole = parts.first, !whole.isEmpty else {
            throw cursor.error("expected @dr duration components")
        }
        var seconds = 0.0
        var previousRank = -1
        for component in whole.split(separator: ".", omittingEmptySubsequences: false) {
            let unit: (rank: Int, multiplier: Double)
            switch component.first {
            case "d": unit = (0, 86400)
            case "h": unit = (1, 3600)
            case "m": unit = (2, 60)
            case "s": unit = (3, 1)
            default: throw cursor.error("expected @dr d/h/m/s component")
            }
            let digits = component.dropFirst()
            guard unit.rank > previousRank, !digits.isEmpty,
                  digits.utf8.allSatisfy({ (48...57).contains($0) }),
                  let amount = Double(digits), amount.isFinite else {
                throw cursor.error("expected ordered unsigned @dr components")
            }
            seconds += amount * unit.multiplier
            previousRank = unit.rank
        }
        if parts.count == 2 {
            let groups = parts[1].split(separator: ".", omittingEmptySubsequences: false)
            guard (1...4).contains(groups.count) else {
                throw cursor.error("expected up to four @dr fractional hex groups")
            }
            var scale = 1.0
            for group in groups {
                guard group.utf8.count == 4,
                      group.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
                      let fraction = UInt16(group, radix: 16) else {
                    throw cursor.error("expected four-digit @dr fractional hex group")
                }
                scale /= 65536
                seconds += Double(fraction) * scale
            }
        }
        guard seconds.isFinite else { throw cursor.error("@dr duration exceeds seconds range") }
        return seconds
    }
}
