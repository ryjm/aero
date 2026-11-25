import Foundation
import Testing
@testable import AeroKit

@Test func eventSessionsInvalidateAfterReconnects() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(shipURL: fake.url, ackTimeout: .seconds(2), reconnectBaseMS: 10, ackEvery: 100)
    try await fake.login(session)
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    let path = try #require(fake.requests().last { $0.body.contains("\"subscribe\"") }?.path)
    for reconnect in 1...3 {
        fake.dropStreams()
        try await waitFor {
            fake.requests().filter { $0.method == "GET" && $0.path == path }.count == reconnect + 1
        }
        #expect(try await firstEvent(subscription) == .interrupted(id: 1))
        fake.pushFact(.int(Int64(reconnect)))
        #expect(try await firstEvent(subscription) == .watchAck(id: 1, result: .ok))
        #expect(try await firstEvent(subscription) == .fact(id: 1, json: .int(Int64(reconnect)), mark: nil))
        try await waitFor { await session.invalidatedEventSessions == reconnect }
    }
    try await session.close()
    #expect(try await firstEvent(subscription) == nil)
    try await waitFor { await session.invalidatedEventSessions == 4 }
}

@Test func closeEndsAnAlreadyRunningWatchdog() async throws {
    let fake = FakeEyre()
    defer { fake.stop() }
    let session = AeroSession(
        shipURL: fake.url, ackTimeout: .seconds(2), reconnectBaseMS: 10,
        ackEvery: 100, idleLimit: .seconds(30)
    )
    try await fake.login(session)
    let subscription = try await session.subscribe(app: try Term("docket"), path: try ShipPath("/charges"))
    try await waitFor { await session.activeWatchdogs == 1 }
    let recoveries = await session.recoveries
    try await session.close()
    try await waitFor { await session.activeWatchdogs == 0 }
    #expect(try await firstEvent(subscription) == nil)
    #expect(await session.recoveries == recoveries)
    try await waitFor { await session.invalidatedEventSessions == 1 }
}
