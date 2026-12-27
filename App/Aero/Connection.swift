import AeroKit
import Foundation

struct ShipAddress: Codable, Equatable, Sendable {
    let url: URL

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let address = ShipAddress(raw) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ship address")
        }
        self = address
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(url.absoluteString)
    }

    init?(_ raw: String) {
        guard let parsed = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              let components = URLComponents(url: parsed, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host?.lowercased(),
              !host.isEmpty,
              components.user == nil,
              components.password == nil
        else { return nil }
        var canonical = URLComponents()
        canonical.scheme = scheme
        canonical.host = host
        if let port = components.port {
            let defaultPort = scheme == "https" ? 443 : 80
            if port != defaultPort {
                canonical.port = port
            }
        }
        guard let url = canonical.url else { return nil }
        self.url = url
    }
}

struct AccessCode: Equatable, Sendable, CustomStringConvertible, CustomReflectable {
    let text: String

    init?(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        text = trimmed
    }

    var description: String {
        "AccessCode(redacted)"
    }

    var customMirror: Mirror {
        Mirror(self, children: [], displayStyle: .struct)
    }
}

enum Connection: Equatable, Sendable {
    case signedOut
    case connecting(ShipAddress)
    case ready(ShipAddress, Ship, ChargeList)
    case failed(ShipAddress, ConnectionFailure)
}

enum ChargeList: Equatable, Sendable {
    case loading
    case loaded([Charge])
    case failed
}

enum ConnectionFailure: Equatable, Sendable {
    case rejected
    case unreachable
    case storage
}

enum ConnectionEvent: Equatable, Sendable {
    case submit(ShipAddress)
    case restore(ShipAddress)
    case accepted(Ship)
    case rejected(ConnectionFailure)
    case listed([Charge])
    case listFailed
    case disconnect
}

func transition(_ connection: Connection, _ event: ConnectionEvent) -> Connection {
    switch event {
    case let .submit(address):
        switch connection {
        case .signedOut, .failed:
            return .connecting(address)
        case .connecting, .ready:
            return connection
        }
    case let .restore(address):
        switch connection {
        case .signedOut:
            return .connecting(address)
        case .connecting, .ready, .failed:
            return connection
        }
    case let .accepted(ship):
        guard case let .connecting(address) = connection else { return connection }
        return .ready(address, ship, .loading)
    case let .rejected(failure):
        guard case let .connecting(address) = connection else { return connection }
        return .failed(address, failure)
    case let .listed(charges):
        guard case let .ready(address, ship, _) = connection else { return connection }
        return .ready(address, ship, .loaded(charges))
    case .listFailed:
        guard case let .ready(address, ship, .loading) = connection else { return connection }
        return .ready(address, ship, .failed)
    case .disconnect:
        switch connection {
        case .ready, .failed:
            return .signedOut
        case .signedOut, .connecting:
            return connection
        }
    }
}
