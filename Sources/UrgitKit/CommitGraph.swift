import Foundation

public struct CommitGraph<ID: Hashable & Sendable>: Hashable, Sendable {
    public struct Entry: Hashable, Sendable {
        public let id: ID
        public let parents: [ID]

        public init(id: ID, parents: [ID]) {
            self.id = id
            self.parents = parents
        }
    }

    public enum EdgeKind: Hashable, Sendable {
        case straight
        case mergeIn
        case branchOut
    }

    public struct Edge: Hashable, Sendable {
        public let from: Int
        public let to: Int
        public let kind: EdgeKind

        public init(from: Int, to: Int, kind: EdgeKind) {
            self.from = from
            self.to = to
            self.kind = kind
        }
    }

    public struct Row: Hashable, Sendable {
        public let id: ID
        public let lane: Int
        public let enters: Bool
        public let isMerge: Bool
        public let passing: [Edge]
        public let exits: [Edge]
        public let laneCount: Int
        public let collapsed: Int

        public init(id: ID, lane: Int, enters: Bool, isMerge: Bool, passing: [Edge], exits: [Edge], laneCount: Int, collapsed: Int) {
            self.id = id
            self.lane = lane
            self.enters = enters
            self.isMerge = isMerge
            self.passing = passing
            self.exits = exits
            self.laneCount = laneCount
            self.collapsed = collapsed
        }

        public var edges: [Edge] { passing + exits }
    }

    public struct Frontier: Hashable, Sendable {
        public fileprivate(set) var columns: [ID?] = []
        fileprivate var lanes: [ID: Int] = [:]
        fileprivate var vacant = Vacancies()
        fileprivate var hidden = 0
        fileprivate var limit = 0
        fileprivate var laneCount = 0

        public init() {}
    }

    public let laneLimit: Int
    public private(set) var rows: [Row] = []
    public private(set) var frontier = Frontier()

    public init(laneLimit: Int = 6) {
        self.laneLimit = max(1, laneLimit)
        frontier.limit = self.laneLimit
    }

    public init(continuing frontier: Frontier?, laneLimit: Int = 6) {
        self.init(laneLimit: laneLimit)
        guard let frontier else { return }
        self.frontier = frontier
        if frontier.limit != self.laneLimit {
            self.frontier.limit = self.laneLimit
            self.frontier.hidden = frontier.columns.indices.dropFirst(self.laneLimit).count { frontier.columns[$0] != nil }
        }
    }

    public init(_ entries: [Entry], laneLimit: Int = 6) {
        self.init(laneLimit: laneLimit)
        append(entries)
    }

    public var awaiting: [ID: Int] { frontier.lanes }

    public var laneCount: Int { frontier.laneCount }

    @discardableResult public mutating func append(_ entries: [Entry]) -> [Row] {
        let start = rows.count
        rows.reserveCapacity(rows.count + entries.count)
        for entry in entries {
            rows.append(frontier.layOut(entry))
        }
        return Array(rows[start...])
    }
}

extension CommitGraph.Frontier {
    fileprivate typealias Edge = CommitGraph.Edge

    fileprivate mutating func layOut(_ entry: CommitGraph.Entry) -> CommitGraph.Row {
        let lane: Int
        let enters: Bool
        if let placed = lanes.removeValue(forKey: entry.id) {
            lane = placed
            enters = true
            vacate(placed)
        } else {
            lane = claim(from: 0)
            enters = false
        }
        var parents: [ID] = []
        var seen: Set<ID> = [entry.id]
        for parent in entry.parents where seen.insert(parent).inserted {
            parents.append(parent)
        }
        var relocated: Int?
        if let first = parents.first, let placed = lanes[first], placed > lane {
            lanes[first] = lane
            vacate(placed)
            occupy(lane, first)
            relocated = placed
        }
        var passingEdges: [Edge] = []
        for index in 0..<min(columns.count, limit) where columns[index] != nil && index != lane {
            passingEdges.append(Edge(from: index, to: index, kind: .straight))
        }
        let passingHidden = hidden - (lane >= limit && columns[lane] != nil ? 1 : 0)
        if passingHidden > 0 {
            passingEdges.append(Edge(from: limit, to: limit, kind: .straight))
        }
        var overflow = Set<Int>()
        if lane >= limit { overflow.insert(lane) }
        if let relocated, relocated >= limit { overflow.insert(relocated) }
        var exits: [Edge] = []
        for (index, parent) in parents.enumerated() {
            let target: Int
            let kind: CommitGraph.EdgeKind
            if index == 0, relocated != nil {
                target = lane
                kind = .straight
            } else if let placed = lanes[parent] {
                target = placed
                kind = .mergeIn
            } else if columns[lane] == nil {
                occupy(lane, parent)
                lanes[parent] = lane
                target = lane
                kind = .straight
            } else {
                target = claim(from: lane + 1)
                occupy(target, parent)
                lanes[parent] = target
                kind = .branchOut
                if target >= limit { overflow.insert(target) }
            }
            let edge = Edge(from: visible(lane), to: visible(target), kind: kind)
            if !exits.contains(edge) { exits.append(edge) }
        }
        if let relocated {
            passingEdges.append(Edge(from: visible(relocated), to: visible(lane), kind: .mergeIn))
            passingEdges.sort { $0.from < $1.from }
        }
        if columns[lane] == nil {
            vacant.insert(lane)
        }
        trim()
        let widest = ([visible(lane)] + passingEdges.flatMap { [$0.from, $0.to] } + exits.flatMap { [$0.from, $0.to] }).max() ?? 0
        let row = CommitGraph.Row(
            id: entry.id,
            lane: visible(lane),
            enters: enters,
            isMerge: parents.count > 1,
            passing: passingEdges,
            exits: exits,
            laneCount: widest + 1,
            collapsed: max(0, passingHidden) + overflow.count
        )
        laneCount = max(laneCount, row.laneCount)
        return row
    }

    private mutating func claim(from start: Int) -> Int {
        var below: [Int] = []
        defer { for index in below { vacant.insert(index) } }
        while let index = vacant.popMin() {
            guard index < columns.count, columns[index] == nil else { continue }
            if index >= start { return index }
            below.append(index)
        }
        columns.append(nil)
        return columns.count - 1
    }

    private mutating func occupy(_ index: Int, _ id: ID) {
        if index >= limit, columns[index] == nil { hidden += 1 }
        columns[index] = id
    }

    private mutating func vacate(_ index: Int) {
        if index >= limit, columns[index] != nil { hidden -= 1 }
        columns[index] = nil
        vacant.insert(index)
    }

    private mutating func trim() {
        while let last = columns.last, last == nil {
            columns.removeLast()
        }
    }

    private func visible(_ lane: Int) -> Int {
        min(lane, limit)
    }
}

private struct Vacancies: Hashable, Sendable {
    private var heap: [Int] = []

    mutating func insert(_ value: Int) {
        heap.append(value)
        var child = heap.count - 1
        while child > 0 {
            let parent = (child - 1) / 2
            guard heap[child] < heap[parent] else { return }
            heap.swapAt(child, parent)
            child = parent
        }
    }

    mutating func popMin() -> Int? {
        guard let top = heap.first else { return nil }
        let last = heap.removeLast()
        guard !heap.isEmpty else { return top }
        heap[0] = last
        var parent = 0
        while true {
            let left = parent * 2 + 1
            let right = left + 1
            var smallest = parent
            if left < heap.count, heap[left] < heap[smallest] { smallest = left }
            if right < heap.count, heap[right] < heap[smallest] { smallest = right }
            guard smallest != parent else { return top }
            heap.swapAt(parent, smallest)
            parent = smallest
        }
    }
}
