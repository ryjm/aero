import Foundation
import Testing
@testable import UrgitKit

private typealias Walk = Divergence<String>

private func entry(_ id: String, _ parents: String...) -> CommitGraph<String>.Entry {
    CommitGraph<String>.Entry(id: id, parents: parents)
}

private func line(_ prefix: String, from top: Int, to bottom: Int, then next: String?) -> [CommitGraph<String>.Entry] {
    stride(from: top, through: bottom, by: -1).map { index in
        let parent = index == bottom ? next : "\(prefix)\(index - 1)"
        return CommitGraph<String>.Entry(id: "\(prefix)\(index)", parents: parent.map { [$0] } ?? [])
    }
}

private func exact(_ value: Int) -> Walk.Count {
    Walk.Count(value: value, isCapped: false)
}

private func capped(_ value: Int) -> Walk.Count {
    Walk.Count(value: value, isCapped: true)
}

@Test func identicalRefsAreEvenAtTheirTip() {
    let history = [entry("c", "b"), entry("b", "a"), entry("a")]
    let walk = Walk(head: history, base: history)
    #expect(walk.ahead == exact(0))
    #expect(walk.behind == exact(0))
    #expect(walk.mergeBase == "c")
    #expect(walk.aheadCommits.isEmpty)
    #expect(walk.isSettled)
}

@Test func fastForwardCountsOnlyTheHeadCommits() {
    let base = [entry("m", "x"), entry("x", "y"), entry("y")]
    let head = [entry("h2", "h1"), entry("h1", "m")] + base
    let walk = Walk(head: head, base: base)
    #expect(walk.ahead == exact(2))
    #expect(walk.behind == exact(0))
    #expect(walk.mergeBase == "m")
    #expect(walk.aheadCommits == ["h2", "h1"])
    #expect(walk.isSettled)
}

@Test func fastForwardSettlesWhenBothPagesStopShortOfTheRoot() {
    let head = [entry("h2", "h1"), entry("h1", "m"), entry("m", "x"), entry("x", "y")]
    let base = [entry("m", "x"), entry("x", "y"), entry("y", "z")]
    let walk = Walk(head: head, base: base)
    #expect(walk.ahead == exact(2))
    #expect(walk.behind == exact(0))
    #expect(walk.mergeBase == "m")
}

@Test func behindOnlyCountsTheBaseCommits() {
    let head = [entry("m", "x"), entry("x")]
    let base = [entry("b3", "b2"), entry("b2", "b1"), entry("b1", "m"), entry("m", "x"), entry("x")]
    let walk = Walk(head: head, base: base)
    #expect(walk.ahead == exact(0))
    #expect(walk.behind == exact(3))
    #expect(walk.mergeBase == "m")
    #expect(walk.aheadCommits.isEmpty)
}

@Test func divergedRefsCountBothSidesFromTheirMergeBase() {
    let shared = [entry("m", "r"), entry("r")]
    let head = [entry("h3", "h2"), entry("h2", "h1"), entry("h1", "m")] + shared
    let base = [entry("b2", "b1"), entry("b1", "m")] + shared
    let walk = Walk(head: head, base: base)
    #expect(walk.ahead == exact(3))
    #expect(walk.behind == exact(2))
    #expect(walk.mergeBase == "m")
    #expect(walk.aheadCommits == ["h3", "h2", "h1"])
}

@Test func aMergeOfTheBaseLeavesOnlyTheBranchCommitsAhead() {
    let head = [
        entry("merge", "f2", "b1"), entry("f2", "f1"), entry("b1", "m"), entry("f1", "m"), entry("m", "r"), entry("r"),
    ]
    let base = [entry("b2", "b1"), entry("b1", "m"), entry("m", "r"), entry("r")]
    let walk = Walk(head: head, base: base)
    #expect(walk.ahead == exact(3))
    #expect(walk.behind == exact(1))
    #expect(walk.mergeBase == "b1")
    #expect(walk.aheadCommits == ["merge", "f2", "f1"])
}

@Test func aMergeOfTheBaseTipMeetsAtTheBaseTipWhenPagesFollowFirstParents() {
    let head = [entry("h", "f", "b"), entry("f", "r"), entry("r")]
    let base = [entry("b", "r"), entry("r")]
    let walk = Walk(head: head, base: base)
    #expect(walk.ahead == exact(2))
    #expect(walk.behind == exact(0))
    #expect(walk.mergeBase == "b")
    #expect(walk.aheadCommits == ["h", "f"])
    let advanced = Walk(head: head, base: [entry("b2", "b")] + base)
    #expect(advanced.ahead == exact(2))
    #expect(advanced.behind == exact(1))
    #expect(advanced.mergeBase == "b")
    #expect(advanced.aheadCommits == ["h", "f"])
}

@Test func twoEquallyCloseCommonCommitsLeaveTheMergeBaseUnknown() {
    let head = [entry("h", "x", "y"), entry("x", "r"), entry("r")]
    let base = [entry("g", "y", "x"), entry("y", "r"), entry("r")]
    let walk = Walk(head: head, base: base)
    #expect(walk.ahead == exact(1))
    #expect(walk.behind == exact(1))
    #expect(walk.mergeBase == nil)
}

@Test func bothParentsOfAMergeOnTheHeadSideCountOnce() {
    let head = [entry("merge", "left", "right"), entry("left", "m"), entry("right", "m"), entry("m")]
    let base = [entry("m")]
    let walk = Walk(head: head, base: base)
    #expect(walk.ahead == exact(3))
    #expect(walk.behind == exact(0))
    #expect(walk.mergeBase == "m")
}

@Test func unrelatedHistoriesCountEverythingAndHaveNoMergeBase() {
    let head = [entry("h2", "h1"), entry("h1")]
    let base = [entry("b3", "b2"), entry("b2", "b1"), entry("b1")]
    let walk = Walk(head: head, base: base)
    #expect(walk.ahead == exact(2))
    #expect(walk.behind == exact(3))
    #expect(walk.mergeBase == nil)
    #expect(walk.aheadCommits == ["h2", "h1"])
    #expect(walk.isSettled)
}

@Test func reachingTheBudgetCapsTheHeadCountAtTheBudget() {
    let base = [entry("m", "r"), entry("r")]
    let head = line("h", from: 600, to: 1, then: "m") + base
    let walk = Walk(head: head, base: base, budget: 500)
    #expect(walk.ahead == capped(500))
    #expect(walk.behind == capped(0))
    #expect(walk.mergeBase == nil)
    #expect(walk.aheadCommits.count == 500)
    #expect(walk.aheadCommits.first == "h600")
    #expect(!walk.isSettled)
}

@Test func theDefaultBudgetIsFiveHundredCommitsPerSide() {
    #expect(Walk.standardBudget == 500)
    let base = [entry("m")]
    let head = line("h", from: 501, to: 1, then: "m") + base
    #expect(Walk(head: head, base: base).ahead == capped(500))
    let within = line("h", from: 499, to: 1, then: "m") + base
    #expect(Walk(head: within, base: base).ahead == exact(499))
}

@Test func aMissingParentCapsTheCountInsteadOfCallingItExact() {
    let head = [entry("h3", "h2"), entry("h2", "h1")]
    let base = [entry("m")]
    let walk = Walk(head: head, base: base)
    #expect(walk.ahead == capped(2))
    #expect(walk.behind == capped(0))
    #expect(walk.mergeBase == nil)
    #expect(!walk.isSettled)
}

@Test func aMissingBaseParentCapsBehindAndLeavesAheadUnknown() {
    let head = [entry("h1", "m"), entry("m", "r"), entry("r")]
    let base = [entry("b2", "b1"), entry("b1", "b0")]
    let walk = Walk(head: head, base: base)
    #expect(walk.behind == capped(2))
    #expect(walk.ahead == capped(0))
    #expect(walk.aheadCommits.isEmpty)
    #expect(!walk.isSettled)
}

@Test func anOpenSideWithNothingExclusiveOnTheOtherKeepsTheOtherExact() {
    let head = [entry("h2", "h1"), entry("h1", "m"), entry("m", "x")]
    let base = [entry("m", "x")]
    let walk = Walk(head: head, base: base)
    #expect(walk.ahead == exact(2))
    #expect(walk.behind == exact(0))
    let open = Walk(head: [entry("h2", "h1")], base: [entry("h2", "h1")])
    #expect(open.ahead == exact(0))
    #expect(open.behind == exact(0))
    #expect(open.mergeBase == "h2")
}

@Test func bothSidesOpenWithoutMeetingCountNeitherSide() {
    let head = [entry("h2", "h1")]
    let base = [entry("b2", "b1")]
    let walk = Walk(head: head, base: base)
    #expect(walk.ahead == capped(0))
    #expect(walk.behind == capped(0))
    #expect(walk.mergeBase == nil)
}

@Test func emptySidesAreUnknownRatherThanEven() {
    let walk = Walk(head: [], base: [entry("m")])
    #expect(walk.ahead == capped(0))
    #expect(walk.behind == capped(0))
    #expect(walk.mergeBase == nil)
    #expect(!walk.isSettled)
}

@Test func repeatedEntriesAcrossPagesCountOnce() {
    let base = [entry("m")]
    let head = [entry("h2", "h1"), entry("h1", "m"), entry("h1", "m"), entry("m")]
    #expect(Walk(head: head, base: base).ahead == exact(2))
}

@Test func clayHistoriesMeasureLikeLinearGitHistories() throws {
    let revision = { (number: Int) throws -> CommitID in .clay(try #require(ClayRevision(number))) }
    let head = try (1...12).reversed().map { number in
        CommitGraph<CommitID>.Entry(id: try revision(number), parents: number > 1 ? [try revision(number - 1)] : [])
    }
    let base = Array(head.dropFirst(4))
    let walk = Divergence(head: head, base: base)
    #expect(walk.ahead == Divergence<CommitID>.Count(value: 4, isCapped: false))
    #expect(walk.behind == Divergence<CommitID>.Count(value: 0, isCapped: false))
    #expect(walk.mergeBase == (try revision(8)))
}

@Test func aStoredDivergenceKeepsWhatItWasGiven() {
    let stored = Walk(ahead: capped(500), behind: exact(2), mergeBase: "m", aheadCommits: ["h"])
    #expect(stored.ahead == capped(500))
    #expect(stored.behind == exact(2))
    #expect(stored.mergeBase == "m")
    #expect(stored.aheadCommits == ["h"])
    #expect(!stored.isSettled)
}
