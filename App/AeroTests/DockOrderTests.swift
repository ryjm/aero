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
    #expect(DockOrder.steps(from: 0, within: 5) == [1])
    #expect(DockOrder.steps(from: 2, within: 5) == [-1, 1])
    #expect(DockOrder.steps(from: 4, within: 5) == [-1])
    #expect(DockOrder.steps(from: 5, within: 5) == [])
    #expect(DockOrder.steps(from: 0, within: 1) == [])
    #expect(DockOrder.steps(from: -1, within: 5) == [])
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

@Test func crossingTheDockOnlyHappensAtItsBoundary() {
    #expect(DockOrder.crossesDock(from: 4, to: 5, capacity: 5))
    #expect(DockOrder.crossesDock(from: 8, to: 0, capacity: 5))
    #expect(!DockOrder.crossesDock(from: 0, to: 4, capacity: 5))
    #expect(!DockOrder.crossesDock(from: 5, to: 8, capacity: 5))
    #expect(!DockOrder.crossesDock(from: 5, to: 5, capacity: 5))
    #expect(!DockOrder.crossesDock(from: -1, to: 5, capacity: 5))
    #expect(!DockOrder.crossesDock(from: 0, to: 1, capacity: 0))
}

@Test func panelActionsAddToTheLastDockSlotAndRemoveToTheFirstMoreSlot() throws {
    let items = ["a", "b", "c", "d", "e", "f", "g"]
    let outside = DockOrder.moves(from: 6, count: 7, capacity: 5, horizontal: false, rightToLeft: true)
    #expect(outside.map(\.label) == ["Move up", "Add to dock"])
    let add = try #require(outside.first { $0.id == "dock" })
    #expect(add.delta == -2)
    #expect(DockOrder.moved(items, from: 6, to: 6 + add.delta) == ["a", "b", "c", "d", "g", "e", "f"])
    let inside = DockOrder.moves(from: 1, count: 7, capacity: 5, horizontal: false, rightToLeft: false)
    #expect(inside.map(\.label) == ["Move up", "Move down", "Remove from dock"])
    let remove = try #require(inside.first { $0.id == "undock" })
    #expect(remove.delta == 4)
    #expect(DockOrder.moved(items, from: 1, to: 1 + remove.delta) == ["a", "c", "d", "e", "f", "b", "g"])
    let boundary = DockOrder.moves(from: 5, count: 7, capacity: 5, horizontal: false, rightToLeft: false)
    #expect(boundary.map(\.id) == ["back", "forward", "dock"])
    #expect(boundary.map(\.delta) == [-1, 1, -1])
    #expect(DockOrder.moves(from: 4, count: 5, capacity: 5, horizontal: false, rightToLeft: false).map(\.label) == ["Move up"])
    #expect(DockOrder.moves(from: 7, count: 7, capacity: 5, horizontal: false, rightToLeft: false).isEmpty)
}

@Test func dockActionsStayWithinFiveAndFollowTheLayout() {
    let last = DockOrder.moves(from: 4, count: 7, capacity: 5, horizontal: true, rightToLeft: false)
    #expect(last.map(\.id) == ["back"])
    #expect(last.map(\.label) == ["Move left"])
    #expect(last.map(\.delta) == [-1])
    let rtl = DockOrder.moves(from: 0, count: 7, capacity: 5, horizontal: true, rightToLeft: true)
    #expect(rtl.map(\.label) == ["Move left"])
    #expect(DockOrder.moves(from: 5, count: 7, capacity: 5, horizontal: true, rightToLeft: false).isEmpty)
}

@Test func autoscrollRampsAtBothEdgesAndStopsInTheMiddle() {
    let viewport: ClosedRange<CGFloat> = 100...700
    #expect(DockOrder.autoscrollSpeed(position: 100, viewport: viewport) == -600)
    #expect(DockOrder.autoscrollSpeed(position: 135, viewport: viewport) == -300)
    #expect(DockOrder.autoscrollSpeed(position: 170, viewport: viewport) == 0)
    #expect(DockOrder.autoscrollSpeed(position: 400, viewport: viewport) == 0)
    #expect(DockOrder.autoscrollSpeed(position: 630, viewport: viewport) == 0)
    #expect(DockOrder.autoscrollSpeed(position: 665, viewport: viewport) == 300)
    #expect(DockOrder.autoscrollSpeed(position: 700, viewport: viewport) == 600)
    #expect(DockOrder.autoscrollSpeed(position: -500, viewport: viewport) == -600)
    #expect(DockOrder.autoscrollSpeed(position: 900, viewport: viewport) == 600)
    #expect(DockOrder.autoscrollSpeed(position: 100, viewport: viewport, edge: 0) == 0)
    #expect(DockOrder.autoscrollSpeed(position: 100, viewport: viewport, maxSpeed: 0) == 0)
    #expect(DockOrder.autoscrollSpeed(position: 100, viewport: 100...100) == 0)
    #expect(DockOrder.autoscrollSpeed(position: 120, viewport: 100...140) == 0)
}

@Test func fiveTilesAndTheToggleFitNarrowAndWidePhones() {
    let widths: [CGFloat] = [288, 320, 361, 370, 408]
    let sizes: [CGFloat] = [40, 44, 54, 80]
    for width in widths {
        for preferred in sizes {
            let size = DockOrder.dockSize(width: width, count: 5, preferred: preferred)
            #expect(size.side >= 44)
            #expect(size.side <= 54)
            #expect(size.spacing >= 0)
            #expect(size.side * 6 + size.spacing * 6 + 17 <= width + 0.001)
        }
    }
}

@Test func displacedRowsAndTheLiftSettleAcrossTheSectionGap() {
    let frames = [
        3: CGRect(x: 0, y: 180, width: 300, height: 60),
        4: CGRect(x: 0, y: 240, width: 300, height: 80),
        5: CGRect(x: 0, y: 360, width: 300, height: 60),
        6: CGRect(x: 0, y: 420, width: 300, height: 90)
    ]
    #expect(DockOrder.slideOffset(frames: frames, origin: 6, destination: 3, index: 4, horizontal: false, ascending: true) == 130)
    #expect(DockOrder.slideOffset(frames: frames, origin: 3, destination: 6, index: 5, horizontal: false, ascending: true) == -100)
    #expect(DockOrder.slideOffset(frames: frames, origin: 6, destination: 3, index: 6, horizontal: false, ascending: true) == 0)
    #expect(DockOrder.slideOffset(frames: frames, origin: 5, destination: 6, index: 3, horizontal: false, ascending: true) == 0)
    #expect(DockOrder.offset(frames: frames, from: 6, to: 4, horizontal: false, ascending: true) == -180)
    #expect(DockOrder.offset(frames: frames, from: 4, to: 5, horizontal: false, ascending: true) == 100)
    #expect(DockOrder.offset(frames: frames, from: 4, to: 4, horizontal: false, ascending: true) == 0)
    #expect(DockOrder.offset(frames: frames, from: 0, to: 4, horizontal: false, ascending: true) == 0)
}

@Test func unequalPanelRowsPreviewTheirCommittedLayoutWithoutOverlap() throws {
    let heights: [CGFloat] = [60, 110, 70, 90, 80, 140, 100]
    let gaps: [CGFloat] = [4, 8, 2, 6, 40, 10]
    var frames: [Int: CGRect] = [:]
    var top: CGFloat = 120
    for index in heights.indices {
        frames[index] = CGRect(x: 16, y: top, width: 300, height: heights[index])
        top += heights[index]
        if index < gaps.count { top += gaps[index] }
    }
    for from in heights.indices {
        for to in heights.indices {
            let order = DockOrder.moved(Array(heights.indices), from: from, to: to)
            var committedTop: CGFloat = 120
            var previousBottom: CGFloat?
            for (slot, row) in order.enumerated() {
                let frame = try #require(frames[row])
                let offset = row == from
                    ? DockOrder.offset(frames: frames, from: from, to: to, horizontal: false, ascending: true)
                    : DockOrder.slideOffset(frames: frames, origin: from, destination: to, index: row, horizontal: false, ascending: true)
                let preview = frame.offsetBy(dx: 0, dy: offset)
                #expect(preview.minY == committedTop)
                #expect(preview.height == heights[row])
                if let previousBottom {
                    #expect(preview.minY >= previousBottom)
                    #expect(preview.minY - previousBottom == gaps[slot - 1])
                    if slot == 5 { #expect(preview.minY - previousBottom == 40) }
                }
                previousBottom = preview.maxY
                committedTop += heights[row]
                if slot < gaps.count { committedTop += gaps[slot] }
            }
        }
    }
}

@Test func reorderOffsetsNeedEveryMeasuredSlotBetweenTheEndpoints() {
    let frames = [
        0: CGRect(x: 0, y: 0, width: 44, height: 60),
        2: CGRect(x: 0, y: 180, width: 44, height: 80)
    ]
    #expect(DockOrder.offset(frames: frames, from: 0, to: 2, horizontal: false, ascending: true) == 0)
    #expect(DockOrder.slideOffset(frames: frames, origin: 0, destination: 2, index: 2, horizontal: false, ascending: true) == 0)
    #expect(DockOrder.offset(frames: frames, from: -1, to: 2, horizontal: false, ascending: true) == 0)
}

@Test func horizontalPreviewsAndSettlesPreserveSlotGapsInBothDirections() throws {
    for ascending in [true, false] {
        let frames = [
            0: CGRect(x: ascending ? 0 : 200, y: 0, width: 44, height: 44),
            1: CGRect(x: ascending ? 52 : 148, y: 0, width: 44, height: 44),
            2: CGRect(x: ascending ? 108 : 92, y: 0, width: 44, height: 44)
        ]
        for from in 0..<3 {
            for to in 0..<3 {
                let order = DockOrder.moved([0, 1, 2], from: from, to: to)
                for (slot, row) in order.enumerated() {
                    let frame = try #require(frames[row])
                    let committed = try #require(frames[slot])
                    let offset = row == from
                        ? DockOrder.offset(frames: frames, from: from, to: to, horizontal: true, ascending: ascending)
                        : DockOrder.slideOffset(frames: frames, origin: from, destination: to, index: row, horizontal: true, ascending: ascending)
                    #expect(frame.offsetBy(dx: offset, dy: 0) == committed)
                }
            }
        }
    }
}

@Test func displacedDockTilesUseTheirMeasuredSlotsInRightToLeft() {
    let frames = [
        0: CGRect(x: 200, y: 0, width: 44, height: 44),
        1: CGRect(x: 148, y: 0, width: 44, height: 44),
        2: CGRect(x: 96, y: 0, width: 44, height: 44)
    ]
    #expect(DockOrder.slideOffset(frames: frames, origin: 0, destination: 2, index: 1, horizontal: true, ascending: false) == 52)
    #expect(DockOrder.slideOffset(frames: frames, origin: 2, destination: 0, index: 1, horizontal: true, ascending: false) == -52)
    #expect(DockOrder.offset(frames: frames, from: 0, to: 2, horizontal: true, ascending: false) == -104)
}
