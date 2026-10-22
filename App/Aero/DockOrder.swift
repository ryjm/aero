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
}
