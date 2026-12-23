import AeroKit
import Foundation
import Testing
@testable import Aero

private func learn(box: Int) throws -> SeerLearn {
    try SeerLearn(SeerCursor(.object(["box": .string(String(box)), "ease": .string(".2.5"), "interval": .string("~s0")])))
}

@Test func seerGradePreviewsFollowTheNextBoxUntilIntervalsVary() throws {
    let rwkv = SeerRwkvStatus(enabled: false, fresh: false)
    let cases: [(Int, [String?])] = [
        (0, ["5 sec", "15 min", "15 min", "1 day"]),
        (1, ["5 sec", "1 day", "1 day", "1 day"]),
        (2, ["5 sec", "6 days", "6 days", "6 days"]),
        (3, ["5 sec", nil, nil, nil]),
        (4, ["5 sec", nil, nil, nil]),
        (Int.max, ["5 sec", nil, nil, nil])
    ]
    for (box, intervals) in cases {
        let card = try learn(box: box)
        let previews = SeerGrade.allCases.map { SeerGradePreview.preview($0, card, rwkv: rwkv)?.interval }
        #expect(previews == intervals)
    }
}

@Test func seerGradePreviewsExpandUnitsAndHideOnlyForFreshPredictions() throws {
    let card = try learn(box: 0)
    for enabled in [false, true] {
        for fresh in [false, true] {
            let rwkv = SeerRwkvStatus(enabled: enabled, fresh: fresh)
            let labels = SeerGrade.allCases.map { SeerGradePreview.preview($0, card, rwkv: rwkv)?.spoken }
            if enabled && fresh {
                #expect(labels == [nil, nil, nil, nil])
            } else {
                #expect(labels == ["5 seconds", "15 minutes", "15 minutes", "1 day"])
            }
        }
    }
}

@Test func seerNextReviewUsesTheStoredIntervalAndOmitsPastDates() throws {
    let owner = try #require(Ship("~zod"))
    let library = try SeerLibrary(seerFixture("stacks-synthetic.json"), our: owner)
    let last = Date(timeIntervalSince1970: 1_700_000_000.123)
    let due = last.addingTimeInterval(129_600)
    let practice = try #require(library.own[try StackName("practice")])
    let reviewed = try #require(practice.item(named: try ItemName("reviewed")))
    let fresh = try #require(practice.item(named: try ItemName("new-card")))
    #expect(reviewed.nextReview == due)
    #expect(fresh.nextReview == nil)
    #expect(library.nextReview(after: last) == due)
    #expect(library.nextReview(after: due) == nil)
    #expect(SeerLibrary(our: owner).nextReview(after: last) == nil)
}
