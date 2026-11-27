import Foundation
import Testing
@testable import Aero

struct SeerNounTests {
    @Test func jamMatchesHoonForSmallNouns() {
        #expect(SeerNoun.number(0).jam() == [2])
        #expect(SeerNoun.number(1).jam() == [12])
        #expect(SeerNoun.number(2).jam() == [72])
        #expect(SeerNoun.cell(.null, .null).jam() == [41])
        #expect(SeerNoun.cell(.number(1), .number(2)).jam() == [0x31, 0x12])
    }

    @Test func cueReadsWhatJamWrites() throws {
        let query = SeerReadQuery(kind: .question, stack: "hoon-runes", card: "bartis", detail: true, cursor: "0v1.2abcd")
        #expect(try SeerNoun.cue(query.noun.jam()) == query.noun)
        let long = SeerNoun.cord(String(repeating: "seer ", count: 300))
        #expect(try SeerNoun.cue(long.jam()) == long)
    }

    @Test func cueFollowsBackReferences() throws {
        // [5 5] as Hoon's jam writes it: the tail is a back-reference to the atom at bit 2.
        var bits: [Bool] = [true, false]
        bits += [false, false, false, true, true, true, false, true]
        bits += [true, true, false, false, true, false, false, true]
        var bytes = [UInt8](repeating: 0, count: (bits.count + 7) / 8)
        for (index, bit) in bits.enumerated() where bit { bytes[index / 8] |= 1 << UInt8(index % 8) }
        #expect(try SeerNoun.cue(bytes) == .cell(.number(5), .number(5)))
    }

    @Test func cueRejectsTruncatedInput() {
        #expect(throws: SeerNoun.CueError.self) { try SeerNoun.cue([0x01]) }
    }

    @Test func cueBoundsRecursionAndExpandedBackReferences() {
        // Fifteen nested [a a] cells, each second branch a reference to the first.
        let repeated: [UInt8] = [0x55, 0x55, 0x55, 0x95, 0x63, 0x7e, 0x8c, 0x8f, 0xe9, 0x31, 0x3c, 0x66, 0xc7,
                                 0xe8, 0x98, 0x1c, 0x83, 0x23, 0x3e, 0xc2, 0x23, 0x3a, 0x82, 0xb3, 0x67, 0x4e, 0x02]
        #expect(throws: SeerNoun.CueError.limitExceeded) { try SeerNoun.cue(repeated) }
        #expect(throws: SeerNoun.CueError.limitExceeded) { try SeerNoun.cue(Array(repeating: 0x55, count: 100)) }
        #expect(throws: SeerNoun.CueError.trailingData) { try SeerNoun.cue([2, 2]) }
    }

    @Test func auraTextMatchesScot() {
        #expect(SeerAura.uv([]) == "0v0")
        #expect(SeerAura.uv([0x31, 0x12]) == "0v4hh")
        #expect(SeerAura.uv([0x00, 0x00, 0x00, 0x02]) == "0v1.00000")
        #expect(SeerAura.uv([0x00, 0x00, 0x00, 0x40]) == "0v10.00000")
        #expect(SeerAura.ud(999) == "999")
        #expect(SeerAura.ud(1000) == "1.000")
        #expect(SeerAura.ud(262_144) == "262.144")
    }

    @Test func daTextBecomesADate() throws {
        let noon = try #require(SeerTime.date("~2026.11.23..21.00.00"))
        #expect(noon == Date(timeIntervalSince1970: 1_795_467_600))
        #expect(SeerTime.date("~2026.11.23..21.00.00..8000") == noon.addingTimeInterval(0.5))
        #expect(SeerTime.date("~2026.11.23") == noon.addingTimeInterval(-21 * 3600))
        #expect(SeerTime.date("2026.11.23") == nil)
    }
}
