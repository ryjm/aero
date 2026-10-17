import Foundation
import Testing
@testable import AeroKit

struct DocketCharges: Equatable, Sendable {
    struct Desk: Equatable, Sendable {
        var name: String
        var chad: Chad
    }

    enum Chad: Equatable, Sendable {
        case hung(String)
        case glob(String?)
        case site(String?)
        case install
        case suspend
        case kids(String?)
    }

    var desks: [Desk]

    init(_ json: JSONValue) throws {
        guard case let .object(outer) = json, let inner = outer["initial"] else {
            throw ChargesParseError("initial")
        }
        guard case let .object(fields) = inner, !fields.isEmpty else {
            throw ChargesParseError("charges")
        }
        var desks: [Desk] = []
        for (name, value) in fields {
            try Term.check(name)
            guard case let .object(charge) = value, let chad = charge["chad"] else {
                throw ChargesParseError(name)
            }
            desks.append(Desk(name: name, chad: try Self.chad(chad)))
        }
        self.desks = desks.sorted { $0.name < $1.name }
    }

    private static func chad(_ json: JSONValue) throws -> Chad {
        guard case let .object(fields) = json, fields.count == 1, let (tag, payload) = fields.first else {
            throw ChargesParseError("chad")
        }
        switch tag {
        case "hung":
            guard case let .string(text) = payload else { throw ChargesParseError("hung") }
            return .hung(text)
        case "glob":
            return .glob(try cord(payload))
        case "site":
            return .site(try cord(payload))
        case "kids":
            return .kids(try cord(payload))
        case "install":
            return .install
        case "suspend":
            return .suspend
        default:
            throw ChargesParseError(tag)
        }
    }

    private static func cord(_ json: JSONValue) throws -> String? {
        switch json {
        case .null:
            return nil
        case let .string(text):
            return text
        default:
            throw ChargesParseError("cord")
        }
    }
}

struct ChargesParseError: Error, Equatable {
    var reason: String

    init(_ reason: String) {
        self.reason = reason
    }
}

private let liveShipConfigured: Bool = {
    let env = ProcessInfo.processInfo.environment
    let url = env["AERO_SHIP_URL"] ?? ""
    let code = env["AERO_SHIP_CODE"] ?? ""
    return !url.isEmpty && !code.isEmpty
}()

@Test func chargesDecodeToDesks() throws {
    let json = try JSONValue.parse(Data(#"""
    {"initial":{"garden":{"chad":{"glob":"0v1"},"glob":null},"base":{"chad":{"install":null},"glob":null}}}
    """#.utf8))
    let charges = try DocketCharges(json)
    #expect(charges.desks == [
        DocketCharges.Desk(name: "base", chad: .install),
        DocketCharges.Desk(name: "garden", chad: .glob("0v1")),
    ])
}

@Test func chargesRejectAnEmptyMap() {
    #expect(throws: ChargesParseError("charges")) {
        try DocketCharges(.object(["initial": .object([:])]))
    }
}

@Test func chargesRejectAnUnwrappedMap() {
    #expect(throws: ChargesParseError("initial")) {
        try DocketCharges(.object([
            "base": .object(["chad": .object(["install": .null])]),
        ]))
    }
}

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
    let charges = try DocketCharges(try await session.scry(app: "docket", path: try ShipPath("/charges")))
    #expect(!charges.desks.isEmpty)
    let path = try ShipPath("/charges")
    let subscription = try await session.subscribe(app: "docket", path: path)
    try await Task.sleep(for: .seconds(1))
    #expect(subscription.watchAck == .watchAck(id: 1, result: .ok))
    await session.close()
}
