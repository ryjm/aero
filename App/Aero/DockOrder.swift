import CoreGraphics

enum DockOrder {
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
