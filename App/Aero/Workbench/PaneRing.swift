struct AppRing: Equatable, Sendable {
    let count: Int
    var position: Int

    init(count: Int, position: Int = 0) {
        precondition(count > 0)
        self.count = count
        self.position = position
    }

    static func modulo(_ value: Int, count: Int) -> Int {
        let remainder = value % count
        return remainder < 0 ? remainder + count : remainder
    }

    var index: Int { Self.modulo(position, count: count) }
    var canSwipe: Bool { count > 1 }

    func target(for index: Int) -> Int {
        let forward = Self.modulo(index - self.index, count: count)
        return position + (forward > count / 2 ? forward - count : forward)
    }

    func recentered(around center: Int = 3000) -> Int {
        center - Self.modulo(center, count: count) + index
    }

    mutating func move(_ delta: Int) {
        if canSwipe { position += delta }
    }
}

struct PaneRing: Equatable, Sendable {
    var position = 3000
    var pane: WorkbenchPane { WorkbenchPane(rawValue: AppRing.modulo(position, count: 3)) ?? .reference }
    func target(for pane: WorkbenchPane) -> Int { AppRing(count: 3, position: position).target(for: pane.rawValue) }
    func recentered(around center: Int = 3000) -> Int { AppRing(count: 3, position: position).recentered(around: center) }
    mutating func jump(to pane: WorkbenchPane) { position = target(for: pane) }
}
