import Foundation

struct ShipKey: Hashable, Codable, Sendable {
    let rawValue: String

    init(_ address: ShipAddress) {
        rawValue = address.url.absoluteString
    }
}

enum CredentialState: String, Codable, Sendable {
    case stored, needsCode
}

struct ShipGlance: Codable, Equatable, Sendable {
    var apps: Int
    var seerDue: Int?
}

struct SavedShip: Identifiable, Codable, Equatable, Sendable {
    let id: ShipKey
    let address: ShipAddress
    var name: String?
    var lastSeen: Date?
    var glance: ShipGlance?
    var credential: CredentialState
    var dockOrder: [String]

    init(id: ShipKey, address: ShipAddress, name: String? = nil, lastSeen: Date? = nil, glance: ShipGlance? = nil, credential: CredentialState, dockOrder: [String] = []) {
        self.id = id
        self.address = address
        self.name = name
        self.lastSeen = lastSeen
        self.glance = glance
        self.credential = credential
        self.dockOrder = dockOrder
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(ShipKey.self, forKey: .id)
        address = try container.decode(ShipAddress.self, forKey: .address)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        lastSeen = try container.decodeIfPresent(Date.self, forKey: .lastSeen)
        glance = try container.decodeIfPresent(ShipGlance.self, forKey: .glance)
        credential = try container.decode(CredentialState.self, forKey: .credential)
        dockOrder = try container.decodeIfPresent([String].self, forKey: .dockOrder) ?? []
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(address, forKey: .address)
        try container.encodeIfPresent(name, forKey: .name)
        try container.encodeIfPresent(lastSeen, forKey: .lastSeen)
        try container.encodeIfPresent(glance, forKey: .glance)
        try container.encode(credential, forKey: .credential)
        try container.encode(dockOrder, forKey: .dockOrder)
    }

    private enum CodingKeys: String, CodingKey {
        case id, address, name, lastSeen, glance, credential, dockOrder
    }
}

struct Fleet: Codable, Equatable, Sendable {
    private(set) var ships: [SavedShip] = []
    private(set) var active: ShipKey?
    static let empty = Fleet()

    func ship(_ key: ShipKey) -> SavedShip? { ships.first { $0.id == key } }
    var activeShip: SavedShip? { active.flatMap { ship($0) } }

    mutating func board(_ address: ShipAddress) {
        let key = ShipKey(address)
        var entry = ship(key) ?? SavedShip(id: key, address: address, credential: .stored)
        entry.credential = .stored
        ships.removeAll { $0.id == key }
        ships.insert(entry, at: 0)
        active = key
    }

    mutating func forget(_ key: ShipKey) {
        ships.removeAll { $0.id == key }
        if active == key { active = ships.first?.id }
    }

    mutating func record(_ key: ShipKey, name: String, glance: ShipGlance, at date: Date) {
        guard let index = ships.firstIndex(where: { $0.id == key }) else { return }
        ships[index].name = name
        ships[index].glance = glance
        ships[index].lastSeen = date
    }

    mutating func markNeedsCode(_ key: ShipKey) {
        guard let index = ships.firstIndex(where: { $0.id == key }) else { return }
        ships[index].credential = .needsCode
    }

    mutating func setDockOrder(_ desks: [String], for key: ShipKey) {
        guard let index = ships.firstIndex(where: { $0.id == key }) else { return }
        ships[index].dockOrder = desks
    }
}

protocol FleetStoring: Sendable {
    func load() -> Fleet
    func save(_ fleet: Fleet)
}

struct DefaultsFleetStore: FleetStoring, @unchecked Sendable {
    private let defaults: UserDefaults
    private let key = "ryjm.aero.fleet"

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func load() -> Fleet {
        if let data = defaults.data(forKey: key), let fleet = try? JSONDecoder().decode(Fleet.self, from: data) {
            return fleet
        }
        var fleet = Fleet.empty
        if let raw = defaults.string(forKey: "ryjm.aero.ship"), let address = ShipAddress(raw) {
            fleet.board(address)
        }
        return fleet
    }

    func save(_ fleet: Fleet) {
        guard let data = try? JSONEncoder().encode(fleet) else { return }
        defaults.set(data, forKey: key)
        defaults.removeObject(forKey: "ryjm.aero.ship")
    }
}
