import Foundation
import Testing
@testable import SeerCore

private func codeRuns(_ note: SeerNote) -> [String] {
    note.markdown.runs.filter { $0.inlinePresentationIntent?.contains(.code) == true }
        .map { String(note.markdown[$0.range].characters) }
}

@Test(arguments: ["https://example.com/%c3%a9", "https://example.com/@user/%e2"])
func seerNoteKeepsLinksThatHoldHoonTokens(_ address: String) {
    let named = SeerNote(body: "See [%noun docs](\(address)) for %noun.")
    #expect(named.markdown.runs.compactMap(\.link).map(\.absoluteString) == [address])
    #expect(named.plainText == "See %noun docs for %noun.")
    #expect(codeRuns(named) == ["%noun"])

    let bare = SeerNote(body: "<\(address)>")
    #expect(bare.markdown.runs.compactMap(\.link).map(\.absoluteString) == [address])
    #expect(bare.plainText == address)
}

@Test(arguments: [("a ` b %noun", "a ` b %noun"), (#"a \%noun"#, "a %noun"), ("**%noun**", "%noun"), ("`` %noun", "`` %noun")])
func seerNoteStylesTokensWithoutAddingText(_ body: String, _ plain: String) {
    let note = SeerNote(body: body)
    #expect(note.plainText == plain)
    #expect(codeRuns(note) == ["%noun"])
}

@Test(arguments: [
    "~2026.7.3", "~2026.07.03", "~2026.12.31", "~2026.7.3..00.00.01", "~2026.7.3..00.00.00..0001", "~2026.7.3..23.59.59..abcd.0000.0000.0001",
    "~1-.2.29", "~292277024401-.1.1", "~99999999999999999999999.1.1", "~2000.2.29",
])
func seerEpochTakesEveryDateHoonPrints(_ raw: String) {
    #expect(SeerEpoch(raw)?.rawValue == raw)
}

@Test(arguments: [
    "", "~", "~.1.1", "~-.1.1", "2026.7.3", "~2026.7", "~2026.7.3.", "~2026.07.3", "~2026.7.03", "~2026.0.1", "~2026.13.1", "~2026.2.29", "~1900.2.29",
    "~02026.7.3", "~0.1.1", "~292277024402-.1.1", "~2026--.7.3", "~2026.007.3", "~+2026.7.3", "~2026.+7.3",
    "~2026.7.3..00.00.00", "~2026.7.3..24.00.00", "~2026.7.3..1.00.00", "~2026.7.3..01.60.00", "~2026.7.3..01.00.60", "~2026.7.3.x.01.00.00",
    "~2026.7.3..abcd", "~2026.7.3..01.00.00..", "~2026.7.3..01.00.00..0000", "~2026.7.3..01.00.00..ABCD", "~2026.7.3..01.00.00..abc",
    "~2026.7.3..01.00.00..0001.0000", "~2026.7.3..01.00.00..0001.0001.0001.0001.0001", "~2026.7.3..01.00.00..0001 ", "~2026.7.3\u{301}", "~2026.7.\u{663}",
])
func seerEpochRefusesDatesHoonNeverPrints(_ raw: String) {
    #expect(SeerEpoch(raw) == nil)
}

@Test(arguments: [
    ("~1.1.1", -62_135_596_800, "1 Jan 1, 00:00 UTC"), ("~1500.2.28", -14_826_758_400, "28 Feb 1500, 00:00 UTC"),
    ("~1500.3.1", -14_826_672_000, "1 Mar 1500, 00:00 UTC"), ("~1582.10.5", -12_220_156_800, "5 Oct 1582, 00:00 UTC"),
    ("~1582.10.14..23.59.59", -12_219_292_801, "14 Oct 1582, 23:59 UTC"), ("~1582.10.15", -12_219_292_800, "15 Oct 1582, 00:00 UTC"),
    ("~2026.11.23..21.00.00", 1_795_467_600, "23 Nov 2026, 21:00 UTC"), ("~9999.12.31..23.59.59", 253_402_300_799, "31 Dec 9999, 23:59 UTC"),
])
func seerDatesKeepHoonsCalendar(_ raw: String, _ seconds: Double, _ shown: String) throws {
    let date = try #require(SeerTime.date(raw))
    #expect(date.timeIntervalSince1970 == seconds)
    #expect(SeerTime.display(date) == shown)
}

@Test func seerEvidenceReferencesFollowHoonHexadecimal() throws {
    let longest = "0x" + Array(repeating: "ffff", count: 16).joined(separator: ".")
    for raw in ["0x0", "0x1", "0xabcd", "0x1.0000", longest] {
        #expect(try SeerEvidence.reference(raw) == raw)
    }
    for raw in ["", "0x", "0", "0x00", "0x0.0000", "0x0001", "0xABCD", "0x12345", "0x1.000", "0x1.", "0x.0000", "0x1..0000", "0x1.0000 ", "0x1\u{301}", "0x1." + longest.dropFirst(2)] {
        #expect(throws: SeerDecodeError.self) { try SeerEvidence.reference(raw) }
    }
}
