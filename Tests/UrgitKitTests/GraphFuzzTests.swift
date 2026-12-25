import FuzzSupport
import Testing
@testable import UrgitKit

@Suite(.enabled(if: Fuzz.enabled)) struct GraphFuzzTests {
    private typealias Graph = CommitGraph<Int>

    @Test func lanesConnectFromRowToRow() {
        let report = Fuzz.run("commit-graph", cases: 40_000) { random in
            var entries = Self.history(&random, commits: 24)
            if random.oneIn(4) { Self.damage(&entries, &random) }
            let limit = random.pick([1, 2, 3, 6, 40])
            let graph = Graph(entries, laneLimit: limit)
            try checkEqual(graph.rows.map(\.id), entries.map(\.id), "row order")
            var leaving: Set<Int> = []
            for row in graph.rows {
                let arriving = Set(row.passing.map(\.from) + (row.enters ? [row.lane] : []))
                try checkEqual(arriving.sorted(), leaving.sorted(), "lanes into \(row.id)")
                leaving = Set(row.passing.map(\.to) + row.exits.map(\.to))
                let lanes = row.edges.flatMap { [$0.from, $0.to] } + [row.lane]
                try check(lanes.allSatisfy { (0..<row.laneCount).contains($0) } && row.laneCount <= limit + 1, "lanes of \(row)")
                try check(row.collapsed >= 0 && row.laneCount <= graph.laneCount, "counts of \(row)")
            }
            for (id, column) in graph.awaiting {
                try checkEqual(graph.frontier.columns[column], id, "awaited commit")
            }
            try checkEqual(graph.awaiting.count, graph.frontier.columns.count { $0 != nil }, "open columns")

            var paged = Graph(laneLimit: limit)
            var rest = entries[...]
            while !rest.isEmpty {
                let width = 1 + random.below(8)
                var next = Graph(continuing: paged.frontier, laneLimit: limit)
                let rows = next.append(Array(rest.prefix(width)))
                let start = entries.count - rest.count
                try checkEqual(rows, Array(graph.rows[start..<(start + rows.count)]), "rows from \(start)")
                paged = next
                rest = rest.dropFirst(width)
            }
        }
        #expect(report.failures.isEmpty)
    }

    @Test func divergenceAgreesWithTheWholeHistory() {
        let report = Fuzz.run("divergence", cases: 60_000) { random in
            let history = Self.history(&random, commits: 16)
            guard !history.isEmpty else { return }
            let parents = Dictionary(uniqueKeysWithValues: history.map { ($0.id, $0.parents) })
            let ancestors = Self.ancestors(history)
            let head = random.pick(history).id
            let base = random.pick(history).id
            let budget = random.oneIn(2) ? 500 : 1 + random.below(10)
            func log(_ tip: Int) -> [Graph.Entry] { history.filter { ancestors[tip]!.contains($0.id) } }
            let found = Divergence(head: log(head), base: log(base), budget: budget)
            let ahead = ancestors[head]!.subtracting(ancestors[base]!)
            let behind = ancestors[base]!.subtracting(ancestors[head]!)
            for (count, truth) in [(found.ahead, ahead.count), (found.behind, behind.count)] {
                try check(count.isCapped ? count.value <= truth : count.value == truth, "counted \(count) of \(truth)")
            }
            try check(Set(found.aheadCommits).isSubset(of: ahead), "ahead commits \(found.aheadCommits)")
            guard budget == 500 else { return }
            try check(found.isSettled, "did not settle a whole history")
            let common = ancestors[head]!.intersection(ancestors[base]!)
            let best = common.filter { id in !common.contains { $0 != id && ancestors[$0]!.contains(id) } }
            try checkEqual(found.mergeBase, best.count == 1 ? best.first : nil, "merge base of \(head) and \(base) in \(parents)")
        }
        #expect(report.failures.isEmpty)
    }

    private static func history(_ random: inout FuzzRandom, commits: Int) -> [Graph.Entry] {
        (0..<random.length(upTo: commits)).reversed().map { id in
            let count = id == 0 ? 0 : random.pick([0, 1, 1, 1, 1, 2, 2, 3])
            return Graph.Entry(id: id, parents: Array(Set((0..<count).map { _ in max(0, id - 1 - random.below(5)) })).sorted())
        }
    }

    private static func damage(_ entries: inout [Graph.Entry], _ random: inout FuzzRandom) {
        for _ in 0..<random.below(4) where !entries.isEmpty {
            let at = random.below(entries.count)
            switch random.below(4) {
            case 0: entries.remove(at: at)
            case 1: entries.insert(entries[at], at: random.below(entries.count))
            case 2: entries.swapAt(at, random.below(entries.count))
            default: entries[at] = Graph.Entry(id: entries[at].id, parents: entries[at].parents + [entries[at].id, 99, 99])
            }
        }
    }

    private static func ancestors(_ history: [Graph.Entry]) -> [Int: Set<Int>] {
        history.reversed().reduce(into: [:]) { known, entry in
            known[entry.id] = entry.parents.reduce(into: [entry.id]) { $0.formUnion(known[$1] ?? []) }
        }
    }
}
