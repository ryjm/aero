import Foundation
import Testing
import AeroKit

private let liveShipConfigured: Bool = {
    let env = ProcessInfo.processInfo.environment
    let url = env["AERO_SHIP_URL"] ?? ""
    let code = env["AERO_SHIP_CODE"] ?? ""
    return !url.isEmpty && !code.isEmpty
}()

@Test(
    .enabled(
        if: liveShipConfigured,
        "Set AERO_SHIP_URL and AERO_SHIP_CODE to run this test."
    ),
    .timeLimit(.minutes(2))
)
func liveShipRoundTrip() async throws {
    let env = ProcessInfo.processInfo.environment
    let shipURL = try #require(URL(string: env["AERO_SHIP_URL"] ?? ""))
    let code = try #require(env["AERO_SHIP_CODE"])
    let session = AeroSession(shipURL: shipURL)
    try await session.login(code: code)
    let charges = try await session.charges()
    #expect(!charges.isEmpty)
    let registry = try NativeRegistry([])
    for charge in charges {
        let manifest = try await session.nativeManifest(for: charge)
        #expect(registry.resolve(charge: charge, manifest: manifest) == nil)
    }
    let path = try ShipPath("/charges")
    let subscription = try await session.subscribe(app: try Term("docket"), path: path)
    var events = subscription.events.makeAsyncIterator()
    let first: ChannelEvent?
    do {
        first = try await events.next()
    } catch {
        try? await session.close()
        throw error
    }
    if case .fact = first {} else { Issue.record("Expected the initial charges fact, got \(String(describing: first))") }
    try await session.close()
}
