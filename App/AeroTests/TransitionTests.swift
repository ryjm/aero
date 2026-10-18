import AeroKit
import Foundation
import Testing
@testable import Aero
@testable import AeroKit

@Test func submitStartsConnectingFromSignedOutAndFailed() throws {
    let address = try shipAddress()
    let other = try shipAddress("http://127.0.0.1:8080/apps")
    #expect(transition(.signedOut, .submit(address)) == .connecting(address))
    let failed = Connection.failed(address, .rejected)
    #expect(transition(failed, .submit(other)) == .connecting(other))
}

@Test func submitWhileConnectingOrReadyDoesNothing() throws {
    let address = try shipAddress()
    let other = try shipAddress("https://other.example")
    let connecting = Connection.connecting(address)
    let first = transition(connecting, .submit(other))
    let second = transition(first, .submit(other))
    #expect(first == connecting)
    #expect(second == connecting)
    let ready = Connection.ready(address, try planet(), .loading)
    #expect(transition(ready, .submit(other)) == ready)
}

@Test func restoreStartsConnectingOnlyFromSignedOut() throws {
    let address = try shipAddress()
    let other = try shipAddress("https://other.example")
    #expect(transition(.signedOut, .restore(address)) == .connecting(address))
    let connecting = Connection.connecting(address)
    #expect(transition(connecting, .restore(other)) == connecting)
    let ready = Connection.ready(address, try planet(), .loaded([]))
    #expect(transition(ready, .restore(other)) == ready)
    let failed = Connection.failed(address, .unreachable)
    #expect(transition(failed, .restore(other)) == failed)
}

@Test func acceptedLoadsOnlyFromConnecting() throws {
    let address = try shipAddress()
    let ship = try planet()
    #expect(transition(.connecting(address), .accepted(ship)) == .ready(address, ship, .loading))
    #expect(transition(.signedOut, .accepted(ship)) == .signedOut)
    let ready = Connection.ready(address, ship, .loaded([]))
    #expect(transition(ready, .accepted(ship)) == ready)
    let failed = Connection.failed(address, .rejected)
    #expect(transition(failed, .accepted(ship)) == failed)
}

@Test func rejectedFailsOnlyFromConnecting() throws {
    let address = try shipAddress()
    #expect(transition(.connecting(address), .rejected(.rejected)) == .failed(address, .rejected))
    #expect(transition(.connecting(address), .rejected(.unreachable)) == .failed(address, .unreachable))
    let ready = Connection.ready(address, try planet(), .loading)
    #expect(transition(ready, .rejected(.rejected)) == ready)
    #expect(transition(.signedOut, .rejected(.unreachable)) == .signedOut)
    let failed = Connection.failed(address, .rejected)
    #expect(transition(failed, .rejected(.unreachable)) == failed)
}

@Test func listedReplacesTheRows() throws {
    let address = try shipAddress()
    let ship = try planet()
    let first = try row(desk: "groups")
    let second = try row(desk: "seer")
    let loading = Connection.ready(address, ship, .loading)
    let loaded = transition(loading, .listed([first]))
    #expect(loaded == .ready(address, ship, .loaded([first])))
    let replaced = transition(loaded, .listed([second]))
    #expect(replaced == .ready(address, ship, .loaded([second])))
    let failedList = Connection.ready(address, ship, .failed)
    #expect(transition(failedList, .listed([first, second])) == .ready(address, ship, .loaded([first, second])))
    #expect(transition(.signedOut, .listed([first])) == .signedOut)
    #expect(transition(.connecting(address), .listed([first])) == .connecting(address))
}

@Test func listFailedMarksTheLoadingList() throws {
    let address = try shipAddress()
    let ship = try planet()
    let loading = Connection.ready(address, ship, .loading)
    #expect(transition(loading, .listFailed) == .ready(address, ship, .failed))
    let loaded = Connection.ready(address, ship, .loaded([]))
    #expect(transition(loaded, .listFailed) == loaded)
    let failedList = Connection.ready(address, ship, .failed)
    #expect(transition(failedList, .listFailed) == failedList)
    #expect(transition(.connecting(address), .listFailed) == .connecting(address))
    #expect(transition(.signedOut, .listFailed) == .signedOut)
}

@Test func disconnectSignsOutFromReadyAndFailed() throws {
    let address = try shipAddress()
    let ready = Connection.ready(address, try planet(), .loaded([]))
    #expect(transition(ready, .disconnect) == .signedOut)
    let failed = Connection.failed(address, .unreachable)
    #expect(transition(failed, .disconnect) == .signedOut)
    let connecting = Connection.connecting(address)
    #expect(transition(connecting, .disconnect) == connecting)
    #expect(transition(.signedOut, .disconnect) == .signedOut)
}

private func shipAddress(_ raw: String = "https://ship.example/ignored?x=1") throws -> ShipAddress {
    try #require(ShipAddress(raw))
}

private func planet() throws -> Ship {
    try #require(Ship("~sampel-palnet"))
}

private func row(desk: String) throws -> Charge {
    let raw = """
    {"initial":{"\(desk)":{"title":"\(desk)","info":"info","color":"0x0","href":{"site":"/apps/\(desk)"},"image":null,"version":"1.0.0","license":"MIT","website":"https://example.com","chad":{"site":null}}}}
    """
    let parsed = try charges(in: try JSONValue.parse(Data(raw.utf8)))
    return try #require(parsed.first)
}
