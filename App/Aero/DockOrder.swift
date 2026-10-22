import CoreGraphics

struct DockMove {
    let id: String
    let delta: Int
    let label: String
}

enum DockOrder {
    static func crossesDock(from: Int, to: Int, capacity: Int) -> Bool {
        from >= 0 && to >= 0 && capacity > 0 && (from < capacity) != (to < capacity)
    }

    static func moves(from index: Int, count: Int, capacity: Int, horizontal: Bool, rightToLeft: Bool) -> [DockMove] {
        let reach = horizontal ? min(count, capacity) : count
        var moves = steps(from: index, within: reach).map { delta in
            DockMove(id: delta < 0 ? "back" : "forward", delta: delta,
                     label: moveLabel(delta: delta, horizontal: horizontal, rightToLeft: rightToLeft))
        }
        if !horizontal, capacity > 0, count > capacity, (0..<count).contains(index) {
            let docked = index < capacity
            moves.append(DockMove(id: docked ? "undock" : "dock",
                                  delta: (docked ? capacity : capacity - 1) - index,
                                  label: docked ? "Remove from dock" : "Add to dock"))
        }
        return moves
    }

    static func autoscrollSpeed(position: CGFloat, viewport: ClosedRange<CGFloat>, edge: CGFloat = 70, maxSpeed: CGFloat = 600) -> CGFloat {
        guard edge > 0, maxSpeed > 0, viewport.upperBound > viewport.lowerBound else { return 0 }
        let band = min(edge, (viewport.upperBound - viewport.lowerBound) / 2)
        let top = max(0, min(1, (viewport.lowerBound + band - position) / band))
        let bottom = max(0, min(1, (position - viewport.upperBound + band) / band))
        return (bottom - top) * maxSpeed
    }

    static func dockSize(width: CGFloat, count: Int, preferred: CGFloat) -> (side: CGFloat, spacing: CGFloat) {
        let tiles = CGFloat(max(0, count) + 1)
        let gaps = tiles
        let available = width - 17
        let side = max(44, min(preferred, 54, (available - gaps * 4) / tiles))
        let spacing = min(8, max(0, (available - tiles * side) / gaps))
        return (side, spacing)
    }

    static func offset(frames: [Int: CGRect], from: Int, to: Int, horizontal: Bool, ascending: Bool) -> CGFloat {
        reorderedOffset(frames: frames, from: from, to: to, index: from, horizontal: horizontal, ascending: ascending)
    }

    static func slideOffset(frames: [Int: CGRect], origin: Int, destination: Int, index: Int, horizontal: Bool, ascending: Bool) -> CGFloat {
        guard index != origin else { return 0 }
        return reorderedOffset(frames: frames, from: origin, to: destination, index: index, horizontal: horizontal, ascending: ascending)
    }

    private static func reorderedOffset(frames: [Int: CGRect], from: Int, to: Int, index: Int, horizontal: Bool, ascending: Bool) -> CGFloat {
        let lower = min(from, to)
        let upper = max(from, to)
        guard from != to, lower >= 0, (lower...upper).contains(index) else { return 0 }
        let slots = (lower...upper).compactMap { frames[$0] }
        guard slots.count == upper - lower + 1 else { return 0 }
        let leading: (CGRect) -> CGFloat = { frame in
            if horizontal { return ascending ? frame.minX : -frame.maxX }
            return ascending ? frame.minY : -frame.maxY
        }
        let length: (CGRect) -> CGFloat = { horizontal ? $0.width : $0.height }
        let order = moved(Array(slots.indices), from: from - lower, to: to - lower)
        var position = leading(slots[0])
        for slot in slots.indices {
            let row = order[slot]
            if row == index - lower {
                return (ascending ? 1 : -1) * (position - leading(slots[row]))
            }
            if slot + 1 < slots.count {
                let gap = leading(slots[slot + 1]) - leading(slots[slot]) - length(slots[slot])
                position += length(slots[row]) + gap
            }
        }
        return 0
    }

    static func displayed<Item>(saved: [String], current: [Item], id: (Item) -> String) -> [Item] {
        var indexByID: [String: Int] = [:]
        for (index, item) in current.enumerated() where indexByID[id(item)] == nil {
            indexByID[id(item)] = index
        }
        var seen = Set<String>()
        var ordered: [Item] = []
        for key in saved {
            guard let index = indexByID[key], seen.insert(key).inserted else { continue }
            ordered.append(current[index])
        }
        for (index, item) in current.enumerated() {
            guard seen.insert(id(item)).inserted else { continue }
            ordered.append(current[index])
        }
        return ordered
    }

    static func moved<Item>(_ items: [Item], from: Int, to: Int) -> [Item] {
        guard items.indices.contains(from), items.indices.contains(to), from != to else { return items }
        var items = items
        let item = items.remove(at: from)
        items.insert(item, at: to)
        return items
    }

    static func steps(from index: Int, within reach: Int) -> [Int] {
        guard index >= 0, index < reach else { return [] }
        return [-1, 1].filter { (0..<reach).contains(index + $0) }
    }

    static func tethered(_ offset: CGFloat, limit: CGFloat) -> CGFloat {
        guard limit > 0 else { return 0 }
        let pull = abs(offset)
        return (offset < 0 ? -1 : 1) * limit * pull / (pull + limit)
    }

    static func moveLabel(delta: Int, horizontal: Bool, rightToLeft: Bool) -> String {
        guard horizontal else { return delta < 0 ? "Move up" : "Move down" }
        return (delta < 0) != rightToLeft ? "Move left" : "Move right"
    }
}
