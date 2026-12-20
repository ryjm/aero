import AeroKit
import Testing
@testable import Aero

@Test func seerPapersSeparateNeighboringStacksAndKeepTheSameColorsOnReload() throws {
    let owner = try #require(Ship("~zod"))
    let keys = try ["alpha", "bravo", "charlie", "delta", "echo", "foxtrot", "golf", "india", "hotel", "juliet"].map {
        StackKey(owner: owner, name: try StackName($0))
    }
    let papers = SeerPapers(keys: keys)
    #expect(papers == SeerPapers(keys: keys))
    for (first, second) in zip(keys, keys.dropFirst()) {
        let difference = abs(papers[first].hue - papers[second].hue)
        #expect(min(difference, 1 - difference) > 0.1)
    }
}
