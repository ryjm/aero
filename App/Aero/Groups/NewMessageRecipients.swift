import AeroKit
import Foundation

struct NewMessageRecipients: Equatable {
    let me: Ship
    private(set) var selected: [Ship] = []
    var query = ""

    init(me: Ship) {
        self.me = me
    }

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var address: Ship? {
        let text = term.lowercased()
        return Ship(text.hasPrefix("~") ? text : "~" + text)
    }

    static func contacts(_ names: GroupsNames, excluding me: Ship) -> [Ship] {
        names.contacts.keys.filter { $0 != me }.sorted { lhs, rhs in
            let order = names.name(lhs).localizedStandardCompare(names.name(rhs))
            return order == .orderedSame ? lhs.name < rhs.name : order == .orderedAscending
        }
    }

    func matches(_ contacts: [Ship], names: GroupsNames) -> [Ship] {
        let search = term
        guard !search.isEmpty else { return contacts }
        let typed = address
        let matches = contacts.filter { ship in
            ship != typed && (ship.name.localizedStandardContains(search) || names.name(ship).localizedStandardContains(search))
        }
        return typed.map { [$0] + matches } ?? matches
    }

    func targets(matching matches: [Ship]) -> [Ship]? {
        if term.isEmpty { return selected.isEmpty ? nil : selected }
        guard let ship = address, term.hasPrefix("~") || matches.count == 1 else { return nil }
        guard canChoose(ship) else { return nil }
        return selected.contains(ship) ? selected : selected + [ship]
    }

    func canChoose(_ ship: Ship) -> Bool {
        selected.isEmpty || selected.contains(ship) || (ship != me && !selected.contains(me))
    }

    mutating func toggle(_ ship: Ship) {
        guard canChoose(ship) else { return }
        if selected.contains(ship) {
            remove(ship)
        } else {
            selected.append(ship)
        }
        query = ""
    }

    mutating func remove(_ ship: Ship) {
        selected.removeAll { $0 == ship }
    }

    mutating func commit(matching matches: [Ship]) {
        guard let targets = targets(matching: matches) else { return }
        selected = targets
        query = ""
    }
}
