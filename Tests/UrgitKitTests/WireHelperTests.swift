import Foundation
import Testing
@testable import AeroKit
@testable import UrgitKit

@Test func hoonDateParsesDateOnly() throws {
    #expect(HoonDate.parse("~2026.10.26") == (try utc(2026, 10, 26)))
    #expect(HoonDate.parse("~2000.1.1") == (try utc(2000, 1, 1)))
    #expect(HoonDate.parse("~1970.1.1") == Date(timeIntervalSince1970: 0))
    #expect(HoonDate.parse("~2024.2.29") == (try utc(2024, 2, 29)))
}

@Test(arguments: [
    ("~1.1.1", -62_135_596_800), ("~1500.2.28", -14_826_758_400), ("~1500.3.1", -14_826_672_000), ("~1582.10.5", -12_220_156_800),
    ("~1582.10.14..23.59.59", -12_219_292_801), ("~1582.10.15", -12_219_292_800),
])
func hoonDateIsGregorianBeforeTheReform(_ raw: String, _ seconds: Double) {
    #expect(HoonDate.parse(raw) == Date(timeIntervalSince1970: seconds))
}

@Test func hoonDateParsesTimeWithAndWithoutPadding() throws {
    let expected = try utc(2026, 10, 26, 21, 3, 5)
    #expect(HoonDate.parse("~2026.10.26..21.03.05") == expected)
    #expect(HoonDate.parse("~2026.10.26..21.3.5") == expected)
    #expect(HoonDate.parse("~2026.10.26..0.0.0") == (try utc(2026, 10, 26)))
    #expect(HoonDate.parse("~2026.10.26..21.3.5") == Date(timeIntervalSince1970: 1_793_048_585))
}

@Test func hoonDateParsesBinaryFractions() throws {
    let base = try utc(2026, 10, 26, 21, 3, 5)
    #expect(HoonDate.parse("~2026.10.26..21.03.05..8000") == base.addingTimeInterval(0.5))
    #expect(HoonDate.parse("~2026.10.26..21.3.5..4000") == base.addingTimeInterval(0.25))
    #expect(HoonDate.parse("~2026.10.26..21.3.5..0000.8000") == base.addingTimeInterval(0.5 / 65536))
    #expect(HoonDate.parse("~2026.10.26..21.3.5..c000.0000") == base.addingTimeInterval(0.75))
}

@Test(arguments: [
    "", "2026.10.26", "~", "~2026", "~2026.10", "~2026.10.26.", "~2026.10.26..", "~2026.13.1", "~2026.0.1", "~2026.2.30",
    "~2023.2.29", "~2026.10.32", "~2026.10.26..24.0.0", "~2026.10.26..21.60.0", "~2026.10.26..21.3.60", "~2026.10.26..21.3",
    "~2026.10.26..21.3.5..zzzz", "~2026.10.26..21.3.5..80000", "~2026.10.26..21.3.5..800", "~2026.10.26..21.3.5..",
    "~-2026.1.1", "~2026.10.26 ", " ~2026.10.26", "~2026.1O.26", "~2026.10.26..21.3.5.", "~2026.10.26...21.3.5",
])
func hoonDateRejectsMalformedInput(_ raw: String) {
    #expect(HoonDate.parse(raw) == nil)
}

@Test(arguments: [
    (0, "0"), (7, "7"), (50, "50"), (999, "999"), (1000, "1.000"), (1234, "1.234"), (10000, "10.000"),
    (100000, "100.000"), (1234567, "1.234.567"), (1000000, "1.000.000"),
])
func hoonDecimalFormatsWithDotGrouping(_ value: Int, _ rendered: String) {
    #expect(HoonDecimal.format(value) == rendered)
}

@Test(arguments: [
    ("0", 0), ("7", 7), ("12", 12), ("999", 999), ("1.000", 1000), ("1.234", 1234), ("10.000", 10000), ("1.234.567", 1234567),
])
func hoonDecimalParsesStrictUDSyntax(_ text: String, _ value: Int) {
    #expect(HoonDecimal.parse(text) == value)
}

@Test(arguments: ["", "1000", "01", "1.00", "1.0000", "1,000", ".000", "1.", "-1", "a", "0.000", "00", "1.2345", "1..000", " 1"])
func hoonDecimalRejectsOtherText(_ text: String) {
    #expect(HoonDecimal.parse(text) == nil)
}

@Test func wireCursorBuildsPathsLikeTheSpec() throws {
    let json = JSONValue.object(["changes": .array([.object([:]), .object([:]), .object([:]), .object(["oldContent": .int(1)])])])
    let root = cursor(json)
    let item = try root.field("changes").array()[3]
    #expect(item.path == "$.changes[3]")
    #expect(try item.field("oldContent").path == "$.changes[3].oldContent")
    #expect(malformedPath { try item.field("oldContent").string() } == "$.changes[3].oldContent")
    #expect(malformedPath { try item.field("missing") } == "$.changes[3].missing")
    #expect(malformedPath { try root.field("changes").array()[0].array() } == "$.changes[0]")
}

@Test func wireCursorRejectsNegativeAndHugeCounts() throws {
    #expect(malformedPath { try cursor(.int(-1)).count() } == "$")
    #expect(malformedPath { try cursor(.double(1.5)).count() } == "$")
    #expect(try cursor(.int(0)).count() == 0)
    #expect(try cursor(.int(Int64(Int.max))).count() == Int.max)
}

@Test(arguments: ["ABCD", "+001", "-001", "00g0", "001", "00001", "\u{FF10}000"])
func hoonDateRefusesFractionsHoonNeverPrints(_ word: String) {
    #expect(HoonDate.parse("~2024.7.3..12.30.00..8000") != nil)
    #expect(HoonDate.parse("~2024.7.3..12.30.00..\(word)") == nil)
    #expect(HoonDate.parse("~2024.7.3..12.30.00..8000.\(word)") == nil)
}
