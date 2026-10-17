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
    )
)
func liveShipRoundTrip() async throws {
    let env = ProcessInfo.processInfo.environment
    let shipURL = try #require(URL(string: env["AERO_SHIP_URL"] ?? ""))
    let code = try #require(env["AERO_SHIP_CODE"])
    let session = AeroSession(shipURL: shipURL)
    try await session.login(code: code)
    let charges = try await session.charges()
    #expect(!charges.apps.isEmpty)
    let registry = try NativeRegistry([])
    for charge in charges.apps {
        let manifest = try await session.nativeManifest(for: charge)
        #expect(manifest == nil)
        guard case .web = registry.resolve(charge: charge, manifest: manifest) else {
            Issue.record("\(charge.desk.value) resolves to web")
            continue
        }
    }
    let path = try ShipPath("/charges")
    let subscription = try await session.subscribe(app: try Term("docket"), path: path)
    try await Task.sleep(for: .seconds(1))
    try await session.close()
    _ = subscription
}
