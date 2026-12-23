import AeroKit
import Foundation
import Testing

private let tallyPort = ProcessInfo.processInfo.environment["AERO_TALLY_PORT"]

private func count(_ event: ChannelEvent?) -> Int64? {
    guard case let .fact(_, .int(value), _) = event else { return nil }
    return value
}

@Test(.enabled(if: tallyPort != nil, "Run Examples/Tally/run.py --check on a disposable ship."),
      .timeLimit(.minutes(1)))
func tallyRoundTrip() async throws {
    let port = try #require(tallyPort.flatMap(UInt16.init))
    let url = try #require(URL(string: "http://127.0.0.1:\(port)"))
    let code = ProcessInfo.processInfo.environment["AERO_TALLY_CODE"]
    let session = AeroSession(shipURL: url)
    let app = try Term("tally")
    let path = try ShipPath("/count")
    do {
        try await session.login(code: #require(code))
        try #require(await session.ship?.name == "~zod")
        let charges = try await session.charges()
        let tally = try #require(charges.first { $0.desk == app })
        #expect(tally.manifestPath == "/apps/tally/aero.json")
        let manifest = try #require(try await session.nativeManifest(for: tally))
        try #require(manifest.module.value == "tally")
        #expect(manifest.minVersion.description == "1.0.0")
        let before = try await session.scry(app: app, path: path)
        try #require(before == .int(0), "Expected a fresh Tally desk")
        let watch = try await session.subscribe(app: app, path: path)
        var events = watch.events.makeAsyncIterator()
        let initial = try await events.next()
        try #require(count(initial) == 0)
        let mark = try Term("json")
        do {
            try await session.poke(app: app, mark: mark, json: .string("decrement"))
            Issue.record("Tally accepted an unsupported action")
        } catch AeroError.pokeRejected {}
        try #require(try await session.scry(app: app, path: path) == .int(0), "A rejected poke changed the count")
        try await session.poke(app: app, mark: mark, json: .string("increment"))
        let updated = try await events.next()
        #expect(count(updated) == 1)
        #expect(try await session.scry(app: app, path: path) == .int(1))
        try await session.unsubscribe(watch)
    } catch {
        try? await session.close()
        throw error
    }
    try await session.close()
}
