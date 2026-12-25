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
    await #expect(throws: AeroError.notAuthenticated) {
        try await session.charges()
    }
    do {
        try await session.login(code: code)
        try #require(await session.ship != nil)
        let watch = try await session.subscribe(app: Term("docket"), path: ShipPath("/charges"))
        let charges = try await session.charges()
        try await session.unsubscribe(watch)
        #expect(!charges.isEmpty)
        for charge in charges {
            _ = try await session.nativeManifest(for: charge)
        }
    } catch {
        try? await session.close()
        throw error
    }
    try await session.close()
    #expect(await session.ship == nil)
    await #expect(throws: AeroError.closed) {
        try await session.charges()
    }
}
