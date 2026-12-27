import AeroKit
import Foundation
import Testing
@testable import Aero
@testable import AeroKit

@Test func dockHoldsTheFirstFiveAppsInListOrder() throws {
    let charges = try ["groups", "grove", "landscape", "pals", "seer", "talk", "terminal"].map(charge)
    let plan = DockPlan(charges: charges, accessibilitySize: false)
    #expect(plan.docked.map(\.desk.value) == ["groups", "grove", "landscape", "pals", "seer"])
    #expect(plan.showsDock)
    #expect(DockPlan.capacity == 5)
    let few = DockPlan(charges: Array(charges.prefix(2)), accessibilitySize: false)
    #expect(few.docked.map(\.desk.value) == ["groups", "grove"])
    #expect(few.showsDock)
}

@Test func largestTextSizesListAppsByNameInsteadOfDocking() throws {
    let charges = try ["groups", "seer"].map(charge)
    let plan = DockPlan(charges: charges, accessibilitySize: true)
    #expect(!plan.showsDock)
    #expect(plan.docked.map(\.desk.value) == ["groups", "seer"])
}

@Test func nativeIslandOffersTheWebAndWebIslandOffersReload() throws {
    let charges = try ["groups", "seer", "talk"].map(charge)
    let native = IslandMenu(current: try Term("seer"), kind: .native, charges: charges)
    #expect(native.items == [.apps, .openWeb])
    #expect(native.others.map(\.desk.value) == ["groups", "talk"])
    let web = IslandMenu(current: try Term("talk"), kind: .web, charges: charges)
    #expect(web.items == [.apps, .reload])
    #expect(web.others.map(\.desk.value) == ["groups", "seer"])
}

@Test @MainActor func backGoesUpInsideTheAppBeforeLeavingIt() {
    let chrome = AppChrome()
    var steps: [String] = []
    #expect(chrome.backLabel == "Apps")
    chrome.inner = InnerBack(title: "Seer") { steps.append("inner") }
    #expect(chrome.backLabel == "Back to Seer")
    chrome.goBack { steps.append("apps") }
    #expect(steps == ["inner"])
    chrome.inner = nil
    #expect(chrome.backLabel == "Apps")
    chrome.goBack { steps.append("apps") }
    #expect(steps == ["inner", "apps"])
}

@Test @MainActor func interactiveBackCancelsWhenTheReaderChangesDirection() {
    let back = InnerBack(title: "Seer", drag: { _ in }) {}
    #expect(!back.commits(distance: 55, velocity: 0, furthest: 55))
    #expect(!back.commits(distance: 160, velocity: -220, furthest: 168))
    #expect(!back.commits(distance: 140, velocity: 0, furthest: 210))
    #expect(back.commits(distance: 130, velocity: 0, furthest: 135))
    #expect(back.commits(distance: 45, velocity: 920, furthest: 45))
    #expect(!back.commits(distance: 12, velocity: 920, furthest: 12))
    let ordinary = InnerBack(title: "Page") {}
    #expect(ordinary.commits(distance: 140, velocity: 0, furthest: 210))
}

@Test @MainActor func switchingAppsDropsTheOldAppsInnerBack() {
    let chrome = AppChrome()
    chrome.inner = InnerBack(title: "Seer") {}
    chrome.switched()
    #expect(chrome.inner == nil)
    #expect(chrome.backLabel == "Apps")
}

@Test @MainActor func backToAnUntitledPageSaysBack() {
    let chrome = AppChrome()
    chrome.inner = InnerBack(title: "") {}
    #expect(chrome.backLabel == "Back")
}

private func charge(_ desk: String) throws -> Charge {
    let raw = """
    {"initial":{"\(desk)":{"title":"\(desk)","color":"0x35.5f.8a","href":{"site":"/apps/\(desk)"},"chad":{"site":null}}}}
    """
    let parsed = try charges(in: try JSONValue.parse(Data(raw.utf8)))
    return try #require(parsed.first)
}

@Test func everyHomeFailureOffersAWayBack() throws {
    let address = try #require(ShipAddress("https://ship.example"))
    let ship = try #require(Ship("~sampel-palnet"))
    var fleet = Fleet.empty
    fleet.board(address)
    let entry = try #require(fleet.activeShip)
    func title(_ connection: Connection) -> String? {
        HomeStage(entry: entry, connection: connection, seerDue: nil).failure?.retryTitle
    }
    #expect(title(.ready(address, ship, .failed)) == "Try again")
    #expect(title(.failed(address, .unreachable)) == "Try again")
    #expect(title(.failed(address, .rejected)) == "Enter code")
    #expect(title(.failed(address, .storage)) == "Enter code")
    #expect(title(.ready(address, ship, .loaded([]))) == nil)
}
