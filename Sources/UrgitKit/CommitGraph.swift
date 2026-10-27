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
        public let frontier: [ID?]

        public init(
            id: ID, lane: Int, enters: Bool, isMerge: Bool, passing: [Edge], exits: [Edge], laneCount: Int, collapsed: Int,
            frontier: [ID?] = []
        ) {
            self.id = id
            self.lane = lane
            self.enters = enters
            self.isMerge = isMerge
            self.passing = passing
            self.exits = exits
            self.laneCount = laneCount
            self.collapsed = collapsed
            self.frontier = frontier
        }

        public var edges: [Edge] { passing + exits }
    }

    public let laneLimit: Int
    public private(set) var rows: [Row] = []
    public private(set) var laneCount = 0
    private var columns: [ID?] = []
    private var lanes: [ID: Int] = [:]

    public init(laneLimit: Int = 6) {
        self.laneLimit = max(1, laneLimit)
    }

    public init(continuing row: Row?, laneLimit: Int = 6) {
        self.init(laneLimit: laneLimit)
        guard let row else { return }
        columns = row.frontier
        for (index, column) in row.frontier.enumerated() {
            if let column { lanes[column] = index }
        }
        laneCount = row.laneCount
    }

    public init(_ entries: [Entry], laneLimit: Int = 6) {
        self.init(laneLimit: laneLimit)
        append(entries)
    }

    public var awaiting: [ID: Int] { lanes }

    @discardableResult public mutating func append(_ entries: [Entry]) -> [Row] {
        let start = rows.count
        rows.reserveCapacity(rows.count + entries.count)
        for entry in entries {
            rows.append(layOut(entry))
        }
        return Array(rows[start...])
    }

    private mutating func layOut(_ entry: Entry) -> Row {
        let lane: Int
        let enters: Bool
        if let placed = lanes.removeValue(forKey: entry.id) {
            lane = placed
            enters = true
            columns[placed] = nil
        } else {
            lane = claim(from: 0)
            enters = false
        }
        var parents: [ID] = []
        for parent in entry.parents where parent != entry.id && !parents.contains(parent) {
            parents.append(parent)
        }
        var passing = Set<Int>()
        var relocated: Int?
        if let first = parents.first, let placed = lanes[first], placed > lane {
            lanes[first] = lane
            columns[lane] = first
            columns[placed] = nil
            relocated = placed
        }
        for (index, column) in columns.enumerated() where column != nil && index != lane {
            passing.insert(index)
        }
        var exits: [Edge] = []
        for (index, parent) in parents.enumerated() {
            let target: Int
            let kind: EdgeKind
            if index == 0, relocated != nil {
                target = lane
                kind = .straight
            } else if let placed = lanes[parent] {
                target = placed
                kind = .mergeIn
            } else if columns[lane] == nil {
                columns[lane] = parent
                lanes[parent] = lane
                target = lane
                kind = .straight
            } else {
                target = claim(from: lane + 1)
                columns[target] = parent
                lanes[parent] = target
                kind = .branchOut
            }
            let edge = Edge(from: visible(lane), to: visible(target), kind: kind)
            if !exits.contains(edge) { exits.append(edge) }
        }
        var overflow = Set<Int>()
        for index in passing where index >= laneLimit { overflow.insert(index) }
        if lane >= laneLimit { overflow.insert(lane) }
        if let relocated, relocated >= laneLimit { overflow.insert(relocated) }
        var passingEdges: [Edge] = []
        for index in passing.sorted() {
            let edge = Edge(from: visible(index), to: visible(index), kind: .straight)
            if !passingEdges.contains(edge) { passingEdges.append(edge) }
        }
        if let relocated {
            passingEdges.append(Edge(from: visible(relocated), to: visible(lane), kind: .mergeIn))
            passingEdges.sort { $0.from < $1.from }
        }
        for (index, parent) in parents.enumerated() where !(index == 0 && relocated != nil) {
            if let placed = lanes[parent], placed >= laneLimit { overflow.insert(placed) }
        }
        trim()
        let widest = ([visible(lane)] + passingEdges.flatMap { [$0.from, $0.to] } + exits.flatMap { [$0.from, $0.to] }).max() ?? 0
        let row = Row(
            id: entry.id,
            lane: visible(lane),
            enters: enters,
            isMerge: parents.count > 1,
            passing: passingEdges,
            exits: exits,
            laneCount: widest + 1,
            collapsed: overflow.count,
            frontier: columns
        )
        laneCount = max(laneCount, row.laneCount)
        return row
    }

    private mutating func claim(from start: Int) -> Int {
        var index = start
        while index < columns.count {
            if columns[index] == nil { return index }
            index += 1
        }
        columns.append(contentsOf: Array(repeating: nil, count: index - columns.count + 1))
        return index
    }

    private mutating func trim() {
        while let last = columns.last, last == nil {
            columns.removeLast()
        }
    }

    private func visible(_ lane: Int) -> Int {
        min(lane, laneLimit)
    }
}
