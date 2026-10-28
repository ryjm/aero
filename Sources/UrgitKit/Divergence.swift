import Foundation

public struct Divergence<ID: Hashable & Sendable>: Hashable, Sendable {
    public struct Count: Hashable, Sendable {
        public let value: Int
        public let isCapped: Bool

        public init(value: Int, isCapped: Bool) {
            self.value = value
            self.isCapped = isCapped
        }
    }

    public typealias Entry = CommitGraph<ID>.Entry

    public static var standardBudget: Int { 500 }

    public let ahead: Count
    public let behind: Count
    public let mergeBase: ID?
    public let aheadCommits: [ID]

    public var isSettled: Bool {
        !ahead.isCapped && !behind.isCapped
    }

    public init(ahead: Count, behind: Count, mergeBase: ID?, aheadCommits: [ID]) {
        self.ahead = ahead
        self.behind = behind
        self.mergeBase = mergeBase
        self.aheadCommits = aheadCommits
    }

    public init(head: [Entry], base: [Entry], budget: Int = standardBudget) {
        let limit = max(1, budget)
        let headList = Array(head.prefix(limit))
        let baseList = Array(base.prefix(limit))
        guard let headTip = headList.first?.id, let baseTip = baseList.first?.id else {
            ahead = Count(value: 0, isCapped: true)
            behind = Count(value: 0, isCapped: true)
            mergeBase = nil
            aheadCommits = []
            return
        }
        var parents: [ID: [ID]] = [:]
        for entry in headList + baseList where parents[entry.id] == nil {
            parents[entry.id] = entry.parents
        }
        let fromHead = Self.reach(headTip, parents: parents)
        let fromBase = Self.reach(baseTip, parents: parents)
        let headOnly = Self.ordered(headList, in: fromHead, outside: fromBase)
        let baseOnly = Self.ordered(baseList, in: fromBase, outside: fromHead)
        let headOpen = Self.isOpen(headOnly, parents: parents)
        let baseOpen = Self.isOpen(baseOnly, parents: parents)
        ahead = Self.count(headOnly.count, open: headOpen, otherOpen: baseOpen)
        behind = Self.count(baseOnly.count, open: baseOpen, otherOpen: headOpen)
        aheadCommits = ahead.value > 0 || !ahead.isCapped ? headOnly : []
        mergeBase = Self.best(fromHead.intersection(fromBase), parents: parents)
    }

    private static func reach(_ tip: ID, parents: [ID: [ID]]) -> Set<ID> {
        var seen: Set<ID> = [tip]
        var pending = [tip]
        while let next = pending.popLast() {
            for parent in parents[next] ?? [] where parents[parent] != nil && seen.insert(parent).inserted {
                pending.append(parent)
            }
        }
        return seen
    }

    private static func best(_ common: Set<ID>, parents: [ID: [ID]]) -> ID? {
        var best = common
        for id in common {
            best.subtract(parents[id] ?? [])
        }
        return best.count == 1 ? best.first : nil
    }

    private static func ordered(_ list: [Entry], in reached: Set<ID>, outside other: Set<ID>) -> [ID] {
        var listed: Set<ID> = []
        var order: [ID] = []
        for entry in list where reached.contains(entry.id) && !other.contains(entry.id) && listed.insert(entry.id).inserted {
            order.append(entry.id)
        }
        return order
    }

    private static func isOpen(_ region: [ID], parents: [ID: [ID]]) -> Bool {
        region.contains { id in
            (parents[id] ?? []).contains { parents[$0] == nil }
        }
    }

    private static func count(_ found: Int, open: Bool, otherOpen: Bool) -> Count {
        switch (open, otherOpen) {
        case (false, false): Count(value: found, isCapped: false)
        case (true, false): Count(value: found, isCapped: true)
        case (false, true): found == 0 ? Count(value: 0, isCapped: false) : Count(value: 0, isCapped: true)
        case (true, true): Count(value: 0, isCapped: true)
        }
    }
}
