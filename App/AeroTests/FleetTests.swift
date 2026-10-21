import Foundation
import Testing
@testable import Aero

@Test func boardingDeduplicatesMovesToFrontAndSetsActive() throws {
    let first = try #require(ShipAddress("https://first.example"))
    let second = try #require(ShipAddress("https://second.example"))
    var fleet = Fleet.empty
    fleet.board(first)
    fleet.board(second)
    #expect(fleet.active == ShipKey(second))
    fleet.markNeedsCode(ShipKey(first))
    fleet.board(first)
    #expect(fleet.ships.map(\.id) == [ShipKey(first), ShipKey(second)])
    #expect(fleet.activeShip?.address == first)
    #expect(fleet.activeShip?.credential == .stored)
    fleet.board(first)
    #expect(fleet.ships.count == 2)
}

@Test func forgettingActiveBoardsNextAndLastLeavesNoActive() throws {
    let first = try #require(ShipAddress("https://first.example"))
    let second = try #require(ShipAddress("https://second.example"))
    var fleet = Fleet.empty
    fleet.board(first)
    fleet.board(second)
    fleet.forget(ShipKey(second))
    #expect(fleet.active == ShipKey(first))
    #expect(fleet.ships.map(\.address) == [first])
    fleet.forget(ShipKey(first))
    #expect(fleet == .empty)
    #expect(fleet.activeShip == nil)
}

@Test func recordingAndMarkingNeedsCodeOnlyTouchTheirEntry() throws {
    let first = try #require(ShipAddress("https://first.example"))
    let second = try #require(ShipAddress("https://second.example"))
    var fleet = Fleet.empty
    fleet.board(first)
    fleet.board(second)
    let untouched = fleet.ship(ShipKey(second))
    let date = Date(timeIntervalSince1970: 1234)
    let glance = ShipGlance(apps: 3, seerDue: 7)
    fleet.record(ShipKey(first), name: "~zod", glance: glance, at: date)
    fleet.markNeedsCode(ShipKey(first))
    let recorded = try #require(fleet.ship(ShipKey(first)))
    #expect(recorded.name == "~zod")
    #expect(recorded.glance == glance)
    #expect(recorded.lastSeen == date)
    #expect(recorded.credential == .needsCode)
    #expect(fleet.ship(ShipKey(second)) == untouched)
    #expect(fleet.active == ShipKey(second))
}

@Test func fleetJSONRoundTripPreservesEntriesAndActive() throws {
    var fleet = Fleet.empty
    let first = try #require(ShipAddress("https://FIRST.example:443/path"))
    let second = try #require(ShipAddress("http://second.example:8080"))
    fleet.board(first)
    fleet.record(ShipKey(first), name: "~zod", glance: ShipGlance(apps: 3, seerDue: 2), at: Date(timeIntervalSince1970: 1234))
    fleet.markNeedsCode(ShipKey(first))
    fleet.board(second)
    let data = try JSONEncoder().encode(fleet)
    #expect(try JSONDecoder().decode(Fleet.self, from: data) == fleet)
    let addressData = try JSONEncoder().encode(first)
    #expect(try JSONDecoder().decode(String.self, from: addressData) == first.url.absoluteString)
    #expect(throws: (any Error).self) {
        try JSONDecoder().decode(ShipAddress.self, from: Data(#""file:///tmp/ship""#.utf8))
    }
}

@Test func defaultsFleetMigratesLegacyAndSaveRemovesLegacy() throws {
    let suite = "ryjm.aero.fleet.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let address = try #require(ShipAddress("https://ship.example"))
    defaults.set(address.url.absoluteString, forKey: "ryjm.aero.ship")
    let store = DefaultsFleetStore(defaults: defaults)
    let migrated = store.load()
    #expect(migrated.ships.map(\.address) == [address])
    #expect(migrated.active == ShipKey(address))
    #expect(migrated.activeShip?.credential == .stored)
    defaults.set("", forKey: "ryjm.aero.fleet")
    #expect(store.load() == migrated)
    store.save(migrated)
    #expect(defaults.object(forKey: "ryjm.aero.ship") == nil)
    let data = try #require(defaults.data(forKey: "ryjm.aero.fleet"))
    #expect(try JSONDecoder().decode(Fleet.self, from: data) == migrated)
    #expect(store.load() == migrated)
    store.save(.empty)
    #expect(store.load() == .empty)
}

@Test func shipKeyIsTheCanonicalAddressURL() throws {
    let address = try #require(ShipAddress("HTTPS://Ship.Example:443/path?ignored=1"))
    #expect(ShipKey(address).rawValue == address.url.absoluteString)
}
