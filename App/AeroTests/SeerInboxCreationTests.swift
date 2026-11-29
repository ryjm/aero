import Testing
@testable import Aero

@Test func seerInboxCreationRoutesUseTheOriginalFormPair() {
    let first = "aero-00000000-0000-0000-0000-000000000001"
    let second = "aero-00000000-0000-0000-0000-000000000002"
    // +form-id at 47720e2: independent jam, SHA-256 bytes as a little-endian atom, ungrouped @uv.
    let vectors = [
        ("~2026.11.23..21.00.00", first, "0vidkhm5jfu9l5h8r0ucokus3cg4vco3jmi5j4jvrs8lfmlcame2u"),
        ("~2026.11.24", first, "0v1ncm3rg1nn8v6rlee4uc0np7o07vv2baamli9k19o7h95rpork51"),
        ("~2026.11.23..21.00.00", second, "0v1k3vekaprvk7k9h19f4cdm7q9cdhgrh8qlqrlj5imm97rfqd4ft0"),
    ]
    for (epoch, operation, suffix) in vectors {
        func receipt(_ action: String) -> SeerReceipt {
            SeerReceipt(epoch: epoch, operation: operation, action: action, status: "ok", reason: "ok", effect: "none")
        }
        let capture = receipt("begin-capture"), change = receipt("request-change")
        #expect(SeerInboxCreation.capture.route(for: capture) == .capture("capture-" + suffix))
        #expect(SeerInboxCreation.change.route(for: change) == .change("change-" + suffix))
        #expect(SeerInboxCreation.capture.route(for: change) == nil)
        #expect(SeerInboxCreation.change.route(for: capture) == nil)
    }
}
