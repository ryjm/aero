import Testing
@testable import SeerCore

@Test func cueCountsAnAtomAgainAtEachBackReference() throws {
    var largest = SeerNoun.atom([UInt8](repeating: 1, count: SeerNoun.maximumAtomBytes / 1_024))
    for _ in 0..<10 { largest = .cell(largest, largest) }
    let jam = ReferencingJam.encode(largest)
    #expect(jam.count < 2_048)
    #expect(try SeerNoun.cue(jam) == largest)
    #expect(throws: SeerNoun.CueError.limitExceeded) { try SeerNoun.cue(ReferencingJam.encode(.cell(largest, .number(1)))) }
}
