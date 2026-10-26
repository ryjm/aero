import Foundation
import Testing
@testable import Aero

private let forgeNow = Date(timeIntervalSince1970: 1_800_000_000)

private let ageCases: [(Double, String)] = [
    (30.0, "now"),
    (59.0, "now"),
    (60.0, "1 min"),
    (300.0, "5 min"),
    (10_800.0, "3 h"),
    (172_800.0, "2 d"),
    (1_123_200.0, "13 d"),
    (3_628_800.0, "6 wk"),
    (5_097_600.0, "8 wk"),
    (5_184_000.0, "2 mo"),
    (36_806_400.0, "14 mo"),
    (95_040_000.0, "3 yr"),
    (-3600.0, "now"),
]

@Test(.timeLimit(.minutes(1)), arguments: ageCases)
func ageDescribesElapsedTimeInAscii(elapsed: Double, expected: String) {
    let described = Age.describe(forgeNow.addingTimeInterval(-elapsed), from: forgeNow)
    #expect(described == expected)
    #expect(described.utf8.allSatisfy { $0 < 128 })
}

@Test(.timeLimit(.minutes(1)))
func byteSizeDescribesCountsWithoutLocale() {
    #expect(ByteSize.describe(8) == "8 bytes")
    #expect(ByteSize.describe(1023) == "1023 bytes")
    #expect(ByteSize.describe(2048) == "2 KB")
    #expect(ByteSize.describe(1_310_720) == "1.2 MB")
}
