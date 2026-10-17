import Foundation
import Testing
@testable import AeroKit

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
    )
)
func liveShipRoundTrip() async throws {
    let env = ProcessInfo.processInfo.environment
    let shipURL = try #require(URL(string: env["AERO_SHIP_URL"] ?? ""))
    let code = try #require(env["AERO_SHIP_CODE"])
    let session = AeroSession(
        shipURL: shipURL,
        pokeAckTimeout: .seconds(30),
        reconnectBaseMS: 750,
        ackEvery: 0
    )
    try await session.login(code: code)
    let charges = try await session.scry(app: "docket", path: try ShipPath("/charges"))
    #expect(charges != .null)
    _ = try await session.subscribe(app: "docket", path: try ShipPath("/charges"))
    try await Task.sleep(for: .seconds(1))
    await session.close()
}
