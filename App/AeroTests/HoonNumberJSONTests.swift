import AeroKit
import Foundation
import Testing
@testable import Aero

@Test(arguments: [
    ("1.000", "1000"), ("1.000.000", "1000000"), ("1.234.567", "1234567"),
    ("", ""),
    (#"["\u0022",1.000]"#, #"["\u0022",1000]"#),
    ("999", "999"), ("0", "0"), ("1000", "1000"),
    (#"[1.000,{"n":1.000.000},1.234.567 ]"#, #"[1000,{"n":1000000},1234567 ]"#),
    (" \t1.000\n", " \t1000\n"),
    (#"["1.000","a\"1.000","\\",1.000]"#, #"["1.000","a\"1.000","\\",1000]"#),
    (#"["é ~2026.8.1",1000]"#, #"["é ~2026.8.1",1000]"#),
    ("[-1,1e3,1E+3,1e-3]", "[-1,1e3,1E+3,1e-3]")
])
func hoonNumberRepairPreservesStringsAndRepairsOnlyGroupedNumbers(input: String, expected: String) throws {
    #expect(try HoonNumberJSON.repair(Data(input.utf8)) == Data(expected.utf8))
}

@Test(arguments: [
    "1.5", "1.00", "1.0000", "01.000", "1000.000", "1..000", "1.000.", "0.000", ".5", "-1.000", "1.000e3",
    "1.00.000", "1.000.00"
])
func hoonNumberRepairRejectsInvalidGroupingWithTheOriginalToken(_ token: String) {
    #expect(throws: HoonNumberJSONError.badNumber(token)) {
        try HoonNumberJSON.repair(Data("[\(token)]".utf8))
    }
}

@Test(arguments: [
    ("0", UInt64(0)), ("7", 7), ("999", 999), ("1000", 1000), ("1.000", 1000),
    ("1.000.000", 1000000), ("1.234.567", 1234567), ("18.446.744.073.709.551.615", UInt64.max)
])
func hoonNumberUDReadsPlainAndGroupedUnsignedIntegers(text: String, expected: UInt64) {
    #expect(HoonNumberJSON.ud(text) == expected)
}

@Test(arguments: [
    "", "01", "1.00", "1,000", "1.000.", "-1", "18.446.744.073.709.551.616", "18446744073709551616", "1e3", " 1", "٠",
    "1.00.000"
])
func hoonNumberUDRejectsMalformedOrOverflowingIntegers(_ text: String) {
    #expect(HoonNumberJSON.ud(text) == nil)
}
