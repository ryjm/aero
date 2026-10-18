import AeroKit
import Observation
import Security
import SwiftUI

protocol NativeScreen: NativeModule {
    @MainActor func makeView() -> AnyView
}

enum Destination {
    case native(any NativeScreen)
    case web(URL)

    static func choose(charge: Charge, module: (any NativeModule)?, ship: URL) -> Destination? {
        guard let page = charge.pageURL(on: ship) else { return nil }
        if let screen = module as? any NativeScreen {
            return .native(screen)
        }
        return .web(page)
    }
}

@MainActor
enum Opened {
    case native(any NativeScreen)
    case web(WebSeed)
}

@MainActor
@Observable
final class ShipShell {
    private(set) var connection = Connection.signedOut
    private(set) var opened: Opened?
    private let registry: NativeRegistry
    private let codes: KeychainCodeStore
    private let addresses: DefaultsAddressStore
    private var session: AeroSession?
    private var sessionAddress: ShipAddress?

    init(registry: NativeRegistry, codes: KeychainCodeStore, addresses: DefaultsAddressStore) {
        self.registry = registry
        self.codes = codes
        self.addresses = addresses
    }

    func connect(urlText: String, codeText: String) async {
        guard let address = ShipAddress(urlText), let code = AccessCode(codeText) else { return }
        let next = transition(connection, .submit(address))
        guard next != connection else { return }
        connection = next
        await authenticate(address: address, code: code, restoring: false)
    }

    func restore() async {
        guard let address = addresses.load() else { return }
        guard let stored = codes.read(account: address.url.absoluteString) else { return }
        guard let code = AccessCode(stored) else { return }
        let next = transition(connection, .restore(address))
        guard next != connection else { return }
        connection = next
        await authenticate(address: address, code: code, restoring: true)
    }

    func open(_ charge: Charge) async {
        guard case let .ready(address, _, _) = connection, let session else { return }
        let fetched: NativeManifest?? = try? await session.nativeManifest(for: charge)
        guard self.session === session, case .ready = connection else { return }
        let manifest: NativeManifest? = fetched ?? nil
        let module = registry.resolve(charge: charge, manifest: manifest)
        switch Destination.choose(charge: charge, module: module, ship: address.url) {
        case let .native(screen):
            opened = .native(screen)
        case let .web(page):
            guard let auth = await session.urbauth() else { return }
            guard self.session === session, case .ready = connection else { return }
            guard let seed = await WebSeed.make(url: page, auth: auth) else { return }
            guard self.session === session, case .ready = connection else { return }
            opened = .web(seed)
        case nil:
            return
        }
    }

    func disconnect() {
        let next = transition(connection, .disconnect)
        guard next != connection else { return }
        let current = address(in: connection)
        if let current {
            codes.delete(account: current.url.absoluteString)
        }
        if let stored = addresses.load(), stored != current {
            codes.delete(account: stored.url.absoluteString)
        }
        addresses.delete()
        session = nil
        sessionAddress = nil
        opened = nil
        connection = next
    }

    func closeOpened() {
        opened = nil
    }

    private func authenticate(address: ShipAddress, code: AccessCode, restoring: Bool) async {
        let session = session(for: address)
        do {
            try await session.login(code: code.text)
            if !restoring {
                try remember(address: address, code: code)
            }
            guard let ship = await session.ship else {
                connection = transition(connection, .rejected(.unreachable))
                return
            }
            connection = transition(connection, .accepted(ship))
            guard case .ready = connection else { return }
            await loadCharges(session)
        } catch {
            let failure = Self.failure(for: error)
            if restoring, failure == .rejected {
                codes.delete(account: address.url.absoluteString)
                addresses.delete()
            }
            connection = transition(connection, .rejected(failure))
        }
    }

    private func loadCharges(_ session: AeroSession) async {
        do {
            let rows = try await session.charges()
            guard self.session === session else { return }
            connection = transition(connection, .listed(rows))
        } catch {
            guard self.session === session else { return }
            connection = transition(connection, .listFailed)
        }
    }

    private func remember(address: ShipAddress, code: AccessCode) throws {
        let previous = addresses.load()
        try codes.write(account: address.url.absoluteString, code: code.text)
        addresses.save(address)
        if let previous, previous != address {
            codes.delete(account: previous.url.absoluteString)
        }
    }

    private func session(for address: ShipAddress) -> AeroSession {
        if let session, sessionAddress == address {
            return session
        }
        let created = AeroSession(shipURL: address.url)
        session = created
        sessionAddress = address
        return created
    }

    private func address(in connection: Connection) -> ShipAddress? {
        switch connection {
        case let .ready(address, _, _), let .failed(address, _), let .connecting(address):
            return address
        case .signedOut:
            return nil
        }
    }

    private static func failure(for error: Error) -> ConnectionFailure {
        guard let aero = error as? AeroError else { return .unreachable }
        switch aero {
        case .loginRejected, .invalidShip:
            return .rejected
        default:
            return .unreachable
        }
    }
}

struct KeychainCodeError: Error, Equatable {
    var status: OSStatus
}

struct KeychainCodeStore: Sendable {
    private static let service = "ryjm.aero.code"

    func read(account: String) -> String? {
        var query = baseQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    func write(account: String, code: String) throws {
        let data = Data(code.utf8)
        let query = baseQuery(account: account)
        let attributes = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ] as CFDictionary
        let updated = SecItemUpdate(query as CFDictionary, attributes)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else {
            throw KeychainCodeError(status: updated)
        }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let added = SecItemAdd(add as CFDictionary, nil)
        guard added == errSecSuccess else {
            throw KeychainCodeError(status: added)
        }
    }

    func delete(account: String) {
        SecItemDelete(baseQuery(account: account) as CFDictionary)
    }

    private func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: account,
        ]
    }
}

struct DefaultsAddressStore: Sendable {
    private let key = "ryjm.aero.ship"

    func load() -> ShipAddress? {
        guard let raw = UserDefaults.standard.string(forKey: key) else { return nil }
        return ShipAddress(raw)
    }

    func save(_ address: ShipAddress) {
        UserDefaults.standard.set(address.url.absoluteString, forKey: key)
    }

    func delete() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}
