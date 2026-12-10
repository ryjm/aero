import Foundation
import Testing
@testable import UrgitKit

private typealias Graph = CommitGraph<String>

private func entry(_ id: String, _ parents: String...) -> Graph.Entry {
    Graph.Entry(id: id, parents: parents)
}

private func straight(_ lane: Int) -> Graph.Edge {
    Graph.Edge(from: lane, to: lane, kind: .straight)
}

private func mergeIn(_ from: Int, _ to: Int) -> Graph.Edge {
    Graph.Edge(from: from, to: to, kind: .mergeIn)
}

private func branchOut(_ from: Int, _ to: Int) -> Graph.Edge {
    Graph.Edge(from: from, to: to, kind: .branchOut)
}

@Test func linearHistoryStaysInOneLane() {
    let graph = Graph([entry("a", "b"), entry("b", "c"), entry("c", "d"), entry("d")])
    #expect(graph.rows.count == 4)
    #expect(graph.rows.map(\.id) == ["a", "b", "c", "d"])
    #expect(graph.rows.allSatisfy { $0.lane == 0 })
    #expect(graph.rows.map(\.enters) == [false, true, true, true])
    #expect(graph.rows.dropLast().allSatisfy { $0.exits == [straight(0)] })
    #expect(graph.rows.allSatisfy { $0.passing.isEmpty })
    #expect(graph.rows.last?.exits.isEmpty == true)
    #expect(graph.rows.allSatisfy { $0.laneCount == 1 })
    #expect(graph.rows.allSatisfy { $0.collapsed == 0 })
    #expect(graph.laneCount == 1)
    #expect(graph.awaiting.isEmpty)
}

@Test func oneMergeOpensASecondLaneAndClosesItAtTheForkPoint() {
    let graph = Graph([entry("m", "a", "x"), entry("a", "b"), entry("x", "b"), entry("b")])
    let rows = graph.rows
    #expect(rows[0].lane == 0)
    #expect(!rows[0].enters)
    #expect(rows[0].isMerge)
    #expect(rows[0].exits == [straight(0), branchOut(0, 1)])
    #expect(rows[0].passing.isEmpty)
    #expect(rows[0].laneCount == 2)
    #expect(rows[1].lane == 0)
    #expect(rows[1].enters)
    #expect(rows[1].exits == [straight(0)])
    #expect(rows[1].passing == [straight(1)])
    #expect(rows[2].lane == 1)
    #expect(rows[2].enters)
    #expect(rows[2].exits == [mergeIn(1, 0)])
    #expect(rows[2].passing == [straight(0)])
    #expect(rows[2].laneCount == 2)
    #expect(rows[3].lane == 0)
    #expect(rows[3].enters)
    #expect(rows[3].exits.isEmpty)
    #expect(rows[3].passing.isEmpty)
    #expect(rows[3].laneCount == 1)
    #expect(!rows[3].isMerge)
    #expect(graph.laneCount == 2)
    #expect(graph.awaiting.isEmpty)
}

@Test func crissCrossMergesShareBothParentLanes() {
    let graph = Graph([entry("m1", "x", "y"), entry("m2", "y", "x"), entry("x", "r"), entry("y", "r"), entry("r")])
    let rows = graph.rows
    #expect(rows[0].lane == 0)
    #expect(rows[0].exits == [straight(0), branchOut(0, 1)])
    #expect(rows[1].lane == 2)
    #expect(!rows[1].enters)
    #expect(rows[1].exits == [mergeIn(2, 1), mergeIn(2, 0)])
    #expect(rows[1].passing == [straight(0), straight(1)])
    #expect(rows[1].laneCount == 3)
    #expect(rows[2].lane == 0)
    #expect(rows[2].exits == [straight(0)])
    #expect(rows[2].passing == [straight(1)])
    #expect(rows[2].laneCount == 2)
    #expect(rows[3].lane == 1)
    #expect(rows[3].exits == [mergeIn(1, 0)])
    #expect(rows[3].passing == [straight(0)])
    #expect(rows[4].lane == 0)
    #expect(rows[4].laneCount == 1)
    #expect(graph.laneCount == 3)
}

@Test func octopusMergeForksOneLanePerExtraParent() {
    let graph = Graph([entry("m", "a", "b", "c"), entry("a", "r"), entry("b", "r"), entry("c", "r"), entry("r")])
    let rows = graph.rows
    #expect(rows[0].isMerge)
    #expect(rows[0].exits == [straight(0), branchOut(0, 1), branchOut(0, 2)])
    #expect(rows[0].laneCount == 3)
    #expect(rows[1].lane == 0)
    #expect(rows[1].passing == [straight(1), straight(2)])
    #expect(rows[2].lane == 1)
    #expect(rows[2].exits == [mergeIn(1, 0)])
    #expect(rows[2].passing == [straight(0), straight(2)])
    #expect(rows[3].lane == 2)
    #expect(rows[3].exits == [mergeIn(2, 0)])
    #expect(rows[3].passing == [straight(0)])
    #expect(rows[3].laneCount == 3)
    #expect(rows[4].lane == 0)
    #expect(rows[4].laneCount == 1)
    #expect(graph.laneCount == 3)
}

@Test func parentsOutsideThePageKeepTheirLanesOpenPastTheLastRow() {
    let graph = Graph([entry("a", "b", "z"), entry("b", "c")])
    let rows = graph.rows
    #expect(rows[0].exits == [straight(0), branchOut(0, 1)])
    #expect(rows[1].lane == 0)
    #expect(rows[1].exits == [straight(0)])
    #expect(rows[1].passing == [straight(1)])
    #expect(rows[1].laneCount == 2)
    #expect(graph.awaiting == ["c": 0, "z": 1])
    #expect(graph.laneCount == 2)
}

private func branchyPages() -> [[Graph.Entry]] {
    var pages: [[Graph.Entry]] = []
    for page in 0..<4 {
        var entries: [Graph.Entry] = []
        for index in 0..<25 {
            let number = page * 25 + index
            var parents = ["c\(number + 1)"]
            if number.isMultiple(of: 7) { parents.append("s\(number)") }
            entries.append(Graph.Entry(id: "c\(number)", parents: parents))
            if number.isMultiple(of: 7) {
                entries.append(Graph.Entry(id: "s\(number)", parents: ["c\(number + 3)"]))
            }
        }
        pages.append(entries)
    }
    return pages
}

@Test func appendingALaterPageNeverMovesEarlierRows() {
    let pages = branchyPages()
    let all = pages.flatMap { $0 }
    let whole = Graph(all)
    var paged = Graph()
    var seen: [Graph.Row] = []
    for page in pages {
        let added = paged.append(page)
        #expect(added.count == page.count)
        #expect(Array(paged.rows.prefix(seen.count)) == seen)
        seen = paged.rows
    }
    #expect(paged.rows == whole.rows)
    #expect(paged.laneCount == whole.laneCount)
    #expect(paged.awaiting == whole.awaiting)
    #expect(whole.laneCount >= 2)
}

@Test func aGraphResumedFromItsLastRowLaysOutTheRestTheSame() {
    let all = branchyPages().flatMap { $0 }
    let whole = Graph(all)
    for split in 0...all.count {
        let head = Graph(Array(all.prefix(split)))
        var tail = Graph(continuing: head.frontier)
        tail.append(Array(all.dropFirst(split)))
        #expect(head.rows + tail.rows == whole.rows)
        #expect(tail.awaiting == whole.awaiting)
        #expect(tail.frontier == whole.frontier)
    }
    let crossing = Graph([entry("m", "a", "x"), entry("a", "b")])
    #expect(crossing.frontier.columns == ["b", "x"])
    #expect(Graph([entry("m", "a", "x")]).frontier.columns == ["a", "x"])
    var fresh = Graph(continuing: nil)
    fresh.append([entry("a", "b")])
    #expect(fresh.rows == Graph([entry("a", "b")]).rows)
    var limited = Graph(continuing: Graph([entry("m", "a", "x")], laneLimit: 1).frontier, laneLimit: 1)
    limited.append([entry("x", "z")])
    #expect(limited.laneLimit == 1)
    #expect(limited.rows[0].lane == 1)
    #expect(limited.rows[0].collapsed == 1)
}

@Test func unreferencedCommitsStartNewLinesInTheFirstFreeLane() {
    let graph = Graph([entry("a", "r1"), entry("b", "r2"), entry("r1"), entry("c", "r3"), entry("r2"), entry("r3")])
    let rows = graph.rows
    #expect(rows[0].lane == 0)
    #expect(rows[1].lane == 1)
    #expect(!rows[1].enters)
    #expect(rows[1].passing == [straight(0)])
    #expect(rows[2].lane == 0)
    #expect(rows[2].exits.isEmpty)
    #expect(rows[2].passing == [straight(1)])
    #expect(rows[3].lane == 0)
    #expect(!rows[3].enters)
    #expect(rows[3].exits == [straight(0)])
    #expect(rows[4].lane == 1)
    #expect(rows[4].exits.isEmpty)
    #expect(rows[4].passing == [straight(0)])
    #expect(rows[5].lane == 0)
    #expect(rows[5].laneCount == 1)
    #expect(graph.laneCount == 2)
}

@Test func newParentsBranchToTheRightOfTheirCommit() {
    let graph = Graph([entry("a", "r1"), entry("b", "r2", "s"), entry("r1"), entry("s", "r2"), entry("r2")])
    let rows = graph.rows
    #expect(rows[1].lane == 1)
    #expect(rows[1].exits == [straight(1), branchOut(1, 2)])
    #expect(rows[3].lane == 2)
    #expect(rows[3].exits == [mergeIn(2, 1)])
    #expect(rows[3].passing == [straight(1)])
    #expect(graph.laneCount == 3)
}

@Test func aSideCommitListedFirstDoesNotStealTheMainLane() {
    let graph = Graph([entry("c0", "c1", "s0"), entry("s0", "c3"), entry("c1", "c2"), entry("c2", "c3"), entry("c3", "c4")])
    let rows = graph.rows
    #expect(rows[1].lane == 1)
    #expect(rows[1].exits == [straight(1)])
    #expect(rows[2].lane == 0)
    #expect(rows[2].passing == [straight(1)])
    #expect(rows[3].lane == 0)
    #expect(rows[3].exits == [straight(0)])
    #expect(rows[3].passing == [mergeIn(1, 0)])
    #expect(rows[3].laneCount == 2)
    #expect(rows[4].lane == 0)
    #expect(rows[4].enters)
    #expect(rows[4].laneCount == 1)
    #expect(graph.awaiting == ["c4": 0])
    #expect(graph.laneCount == 2)
}

@Test func aMergeWhoseFirstParentIsPlacedKeepsItsLaneForThatParent() {
    let graph = Graph([entry("t", "a"), entry("m", "a", "b"), entry("a", "r"), entry("b", "r"), entry("r")])
    let rows = graph.rows
    #expect(rows[0].lane == 0)
    #expect(rows[1].lane == 1)
    #expect(!rows[1].enters)
    #expect(rows[1].exits == [mergeIn(1, 0), straight(1)])
    #expect(rows[1].passing == [straight(0)])
    #expect(rows[2].lane == 0)
    #expect(rows[2].passing == [straight(1)])
    #expect(rows[3].lane == 1)
    #expect(rows[3].exits == [mergeIn(1, 0)])
    #expect(rows[4].laneCount == 1)
    #expect(graph.laneCount == 2)
}

@Test func repeatedAndSelfParentsAreIgnored() {
    let graph = Graph([entry("a", "b", "b", "a"), entry("b")])
    #expect(graph.rows[0].exits == [straight(0)])
    #expect(!graph.rows[0].isMerge)
    #expect(graph.rows[1].lane == 0)
    #expect(graph.laneCount == 1)
    #expect(graph.awaiting.isEmpty)
}

@Test func lanesCollapseIntoOneOverflowLaneBeyondTheLimit() {
    let parents = (1...5).map { "p\($0)" }
    let graph = Graph([Graph.Entry(id: "m", parents: parents)] + parents.map { Graph.Entry(id: $0, parents: ["r"]) } + [entry("r")], laneLimit: 2)
    let rows = graph.rows
    #expect(rows[0].exits == [straight(0), branchOut(0, 1), branchOut(0, 2)])
    #expect(rows[0].collapsed == 3)
    #expect(rows[0].laneCount == 3)
    #expect(rows[1].lane == 0)
    #expect(rows[1].passing == [straight(1), straight(2)])
    #expect(rows[1].collapsed == 3)
    #expect(rows[3].lane == 2)
    #expect(rows[3].exits == [mergeIn(2, 0)])
    #expect(rows[3].passing == [straight(0), straight(2)])
    #expect(rows[3].collapsed == 3)
    #expect(rows[5].lane == 2)
    #expect(rows[5].passing == [straight(0)])
    #expect(rows[5].collapsed == 1)
    #expect(rows[6].lane == 0)
    #expect(rows[6].collapsed == 0)
    #expect(rows.allSatisfy { row in row.lane <= 2 && row.edges.allSatisfy { $0.from <= 2 && $0.to <= 2 } })
    #expect(graph.laneCount == 3)
    #expect(graph.laneLimit == 2)
    #expect(Graph().laneLimit == 6)
}

@Test func fiveThousandCommitsLayOutWithinBudget() {
    var entries: [Graph.Entry] = []
    for number in 0..<5_000 {
        var parents = ["c\(number + 1)"]
        if number.isMultiple(of: 10) { parents.append("s\(number)") }
        entries.append(Graph.Entry(id: "c\(number)", parents: parents))
        if number.isMultiple(of: 10) {
            entries.append(Graph.Entry(id: "s\(number)", parents: ["c\(number + 4)"]))
        }
    }
    let started = ContinuousClock().now
    let graph = Graph(entries)
    let elapsed = ContinuousClock().now - started
    #expect(graph.rows.count == entries.count)
    #expect(graph.laneCount == 2)
    #expect(graph.awaiting == ["c5000": 0])
    #expect(elapsed < .seconds(2))
    var paged = Graph()
    let pagedStart = ContinuousClock().now
    var offset = 0
    while offset < entries.count {
        let end = min(offset + 50, entries.count)
        paged.append(Array(entries[offset..<end]))
        offset = end
    }
    #expect(ContinuousClock().now - pagedStart < .seconds(2))
    #expect(paged.rows == graph.rows)
}

@Test func thousandsOfUnresolvedParentsLayOutWithinBudget() {
    func measureLayout(_ count: Int) -> (elapsed: Duration, result: Graph) {
        let entries = (0..<count).map { number in
            Graph.Entry(id: "c\(number)", parents: ["c\(number + 1)", "gone\(number)"])
        }
        return fastestOfThree {
            var graph = Graph()
            for offset in stride(from: 0, to: count, by: 50) {
                graph.append(Array(entries[offset..<min(offset + 50, count)]))
            }
            return graph
        }
    }

    let count = 10_000
    let baseline = measureLayout(count / 4)
    let full = measureLayout(count)
    let growth = full.elapsed / baseline.elapsed
    #expect(growth < 9, "4× as many unresolved parents took \(growth)× as long")
    let graph = full.result
    #expect(graph.rows.count == count)
    #expect(graph.awaiting.count == count + 1)
    #expect(graph.rows.allSatisfy { $0.lane == 0 })
    #expect(graph.rows.allSatisfy { $0.laneCount <= graph.laneLimit + 1 })
    #expect(graph.rows.allSatisfy { $0.passing.count <= graph.laneLimit + 1 && $0.exits.count <= 2 })
    #expect(graph.rows[0].exits == [straight(0), branchOut(0, 1)])
    #expect(graph.rows[1].passing == [straight(1)])
    #expect(graph.rows[1].exits == [straight(0), branchOut(0, 2)])
    #expect(graph.rows[5].exits == [straight(0), branchOut(0, 6)])
    #expect(graph.rows[5].collapsed == 1)
    #expect(graph.rows[6].passing == (1...6).map(straight))
    #expect(graph.rows[6].collapsed == 2)
    #expect(graph.rows[count - 1].collapsed == count - 5)
    #expect(graph.laneCount == graph.laneLimit + 1)
}
