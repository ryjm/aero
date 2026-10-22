import Foundation
import Testing
@testable import Aero

@Test func newAppsAppendAfterTheSavedOrder() {
    let shown = DockOrder.displayed(saved: ["b", "a"], current: ["a", "b", "c"], id: { $0 })
    #expect(shown == ["b", "a", "c"])
}

@Test func removedAppsDropOutWithoutDisturbingTheRest() {
    let shown = DockOrder.displayed(saved: ["a", "gone", "b", "later"], current: ["c", "a", "b"], id: { $0 })
    #expect(shown == ["a", "b", "c"])
}

@Test func duplicatesInTheSavedOrderOrTheCurrentListCannotRepeat() {
    let shown = DockOrder.displayed(saved: ["a", "a", "b", "a"], current: ["b", "a", "a", "c", "b"], id: { $0 })
    #expect(shown == ["a", "b", "c"])
    #expect(DockOrder.displayed(saved: [], current: ["b", "a", "b"], id: { $0 }) == ["b", "a"])
}

@Test func movingATileKeepsTheRestAndRoundTripsThroughTheSavedOrder() {
    let moved = DockOrder.moved(["a", "b", "c", "d"], from: 0, to: 2)
    #expect(moved == ["b", "c", "a", "d"])
    #expect(DockOrder.displayed(saved: moved, current: ["d", "c", "b", "a", "e"], id: { $0 }) == ["b", "c", "a", "d", "e"])
    #expect(DockOrder.moved(["a", "b"], from: 0, to: 0) == ["a", "b"])
    #expect(DockOrder.moved(["a", "b"], from: 4, to: 1) == ["a", "b"])
    #expect(DockOrder.moved(["a", "b"], from: 0, to: -1) == ["a", "b"])
}

@Test func dockOrderStaysWithItsShipAcrossBoardForgetAndJSON() throws {
    let first = try #require(ShipAddress("https://first.example"))
    let second = try #require(ShipAddress("https://second.example"))
    var fleet = Fleet.empty
    fleet.board(first)
    fleet.setDockOrder(["groups", "talk"], for: ShipKey(first))
    fleet.board(second)
    fleet.setDockOrder(["pals"], for: ShipKey(second))
    fleet.board(first)
    #expect(fleet.ship(ShipKey(first))?.dockOrder == ["groups", "talk"])
    #expect(fleet.ship(ShipKey(second))?.dockOrder == ["pals"])
    #expect(fleet.active == ShipKey(first))
    fleet.setDockOrder(["nope"], for: ShipKey(try #require(ShipAddress("https://missing.example"))))
    #expect(fleet.ships.count == 2)
    let encoded = try JSONEncoder().encode(fleet)
    #expect(try JSONDecoder().decode(Fleet.self, from: encoded) == fleet)
    fleet.forget(ShipKey(second))
    #expect(fleet.ship(ShipKey(first))?.dockOrder == ["groups", "talk"])
    #expect(fleet.ships.map(\.id) == [ShipKey(first)])
    fleet.forget(ShipKey(first))
    fleet.board(first)
    #expect(fleet.ship(ShipKey(first))?.dockOrder == [])
}

@Test func aFleetSavedBeforeDockOrderStillLoads() throws {
    var fleet = Fleet.empty
    let address = try #require(ShipAddress("https://ship.example"))
    fleet.board(address)
    fleet.record(ShipKey(address), name: "~zod", glance: ShipGlance(apps: 2, seerDue: nil), at: Date(timeIntervalSince1970: 1_700_000_000))
    fleet.setDockOrder(["seer"], for: ShipKey(address))
    let encoded = try JSONEncoder().encode(fleet)
    let root = try #require(try JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    var ships = try #require(root["ships"] as? [[String: Any]])
    ships[0].removeValue(forKey: "dockOrder")
    var stripped = root
    stripped["ships"] = ships
    let legacy = try JSONSerialization.data(withJSONObject: stripped)
    let decoded = try JSONDecoder().decode(Fleet.self, from: legacy)
    #expect(decoded.ship(ShipKey(address))?.dockOrder == [])
    #expect(decoded.ship(ShipKey(address))?.name == "~zod")
    #expect(decoded.ship(ShipKey(address))?.glance == ShipGlance(apps: 2, seerDue: nil))
    #expect(decoded.active == fleet.active)
}

@Test func defaultsFleetStorePersistsDockOrderPerShip() throws {
    let suite = "ryjm.aero.fleet.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = DefaultsFleetStore(defaults: defaults)
    let first = try #require(ShipAddress("https://first.example"))
    let second = try #require(ShipAddress("https://second.example"))
    var fleet = Fleet.empty
    fleet.board(first)
    fleet.setDockOrder(["groups", "talk"], for: ShipKey(first))
    fleet.board(second)
    fleet.setDockOrder(["pals", "terminal"], for: ShipKey(second))
    store.save(fleet)
    let loaded = DefaultsFleetStore(defaults: defaults).load()
    #expect(loaded == fleet)
    #expect(loaded.ship(ShipKey(first))?.dockOrder == ["groups", "talk"])
    #expect(loaded.ship(ShipKey(second))?.dockOrder == ["pals", "terminal"])
}

@Test func movesStayInsideTheTilesTheyCanReach() {
    #expect(DockOrder.steps(from: 0, within: 4) == [1])
    #expect(DockOrder.steps(from: 2, within: 4) == [-1, 1])
    #expect(DockOrder.steps(from: 3, within: 4) == [-1])
    #expect(DockOrder.steps(from: 4, within: 4) == [])
    #expect(DockOrder.steps(from: 0, within: 1) == [])
    #expect(DockOrder.steps(from: -1, within: 4) == [])
}

@Test func moveLabelsFollowTheLayout() {
    #expect(DockOrder.moveLabel(delta: -1, horizontal: true, rightToLeft: false) == "Move left")
    #expect(DockOrder.moveLabel(delta: 1, horizontal: true, rightToLeft: false) == "Move right")
    #expect(DockOrder.moveLabel(delta: -1, horizontal: true, rightToLeft: true) == "Move right")
    #expect(DockOrder.moveLabel(delta: 1, horizontal: true, rightToLeft: true) == "Move left")
    #expect(DockOrder.moveLabel(delta: -1, horizontal: false, rightToLeft: true) == "Move up")
    #expect(DockOrder.moveLabel(delta: 1, horizontal: false, rightToLeft: false) == "Move down")
}

@Test func aLiftedTileStretchesOffTheDockWithoutLeavingIt() {
    #expect(DockOrder.tethered(0, limit: 30) == 0)
    #expect(DockOrder.tethered(30, limit: 30) == 15)
    #expect(DockOrder.tethered(-30, limit: 30) == -15)
    #expect(DockOrder.tethered(10_000, limit: 30) < 30)
    #expect(DockOrder.tethered(10_000, limit: 30) > 29)
    #expect(DockOrder.tethered(12, limit: 0) == 0)
}
