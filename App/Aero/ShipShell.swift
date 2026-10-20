import AeroKit
import Observation
import Security
import SwiftUI

protocol NativeScreen: NativeModule {
    @MainActor func makeView(_ context: NativeContext) -> AnyView
}

@MainActor
struct NativeContext {
    let charge: Charge
    let ship: Ship
    let access: any ShipAccess
    let openWeb: @MainActor () async -> Void

    fileprivate init(charge: Charge, ship: Ship, access: any ShipAccess, openWeb: @escaping @MainActor () async -> Void) {
        self.charge = charge
        self.ship = ship
        self.access = access
        self.openWeb = openWeb
    }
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
    case native(any NativeScreen, NativeContext)
    case web(WebSeed)
}

protocol ShipSession: AnyObject, Sendable {
    func login(code: String) async throws
    var ship: Ship? { get async }
    func charges() async throws -> [Charge]
    func nativeManifest(for charge: Charge) async throws -> NativeManifest?
    func urbauth() async -> Urbauth?
    func access() -> any ShipAccess
    func close() async throws
}

private final class LiveShip: ShipSession, Sendable {
    private let session: AeroSession

    init(_ session: AeroSession) {
        self.session = session
    }

    func login(code: String) async throws {
        try await session.login(code: code)
    }

    var ship: Ship? {
        get async { await session.ship }
    }

    func charges() async throws -> [Charge] {
        try await session.charges()
    }

    func nativeManifest(for charge: Charge) async throws -> NativeManifest? {
        try await session.nativeManifest(for: charge)
    }

    func urbauth() async -> Urbauth? {
        await session.urbauth()
    }

    func access() -> any ShipAccess {
        session
    }

    func close() async throws {
        try await session.close()
    }
}

protocol CodeStoring: Sendable {
    func read(account: String) -> String?
    func write(account: String, code: String) throws
    func delete(account: String) throws
}

protocol AddressStoring: Sendable {
    func load() -> ShipAddress?
    func save(_ address: ShipAddress)
    func delete()
}

@MainActor
@Observable
final class ShipShell {
    private(set) var connection = Connection.signedOut
    private(set) var opened: Opened?
    private(set) var openedCharge: Charge?
    private let registry: NativeRegistry
    private let codes: any CodeStoring
    private let addresses: any AddressStoring
    private let makeSession: @Sendable (URL) -> any ShipSession
    private var session: (any ShipSession)?
    private var sessionAddress: ShipAddress?
    private var openToken: UUID?
    private var displayedToken: UUID?
    private var scope: ModuleScope?
    private var teardown: Task<Void, Never>?
    private var disconnecting = false

    init(
        registry: NativeRegistry,
        codes: any CodeStoring,
        addresses: any AddressStoring,
        makeSession: @escaping @Sendable (URL) -> any ShipSession = { LiveShip(AeroSession(shipURL: $0)) }
    ) {
        self.registry = registry
        self.codes = codes
        self.addresses = addresses
        self.makeSession = makeSession
    }

    func connect(urlText: String, codeText: String) async {
        guard !disconnecting else { return }
        guard let address = ShipAddress(urlText), let code = AccessCode(codeText) else { return }
        let next = transition(connection, .submit(address))
        guard next != connection else { return }
        connection = next
        await authenticate(address: address, code: code, restoring: false)
    }

    func restore() async {
        guard !disconnecting else { return }
        guard let address = addresses.load() else { return }
        guard let stored = codes.read(account: address.url.absoluteString) else { return }
        guard let code = AccessCode(stored) else { return }
        let next = transition(connection, .restore(address))
        guard next != connection else { return }
        connection = next
        await authenticate(address: address, code: code, restoring: true)
    }

    func open(_ charge: Charge) async {
        guard !disconnecting, case .ready = connection, let session else { return }
        let token = UUID()
        let shown = displayedToken
        openToken = token
        defer {
            if openToken == token, displayedToken == shown { openToken = shown }
        }
        let fetched: NativeManifest?? = try? await session.nativeManifest(for: charge)
        guard openToken == token, self.session === session, case let .ready(address, ship, _) = connection else { return }
        let manifest: NativeManifest? = fetched ?? nil
        let module = registry.resolve(charge: charge, manifest: manifest)
        switch Destination.choose(charge: charge, module: module, ship: address.url) {
        case let .native(screen):
            let ended = await endScope()
            guard openToken == token, self.session === session, case .ready = connection else {
                clearIfStillDisplayed(ended)
                return
            }
            let scope = ModuleScope(session.access())
            self.scope = scope
            let context = NativeContext(charge: charge, ship: ship, access: scope) { [weak self] in
                guard let self else { return }
                guard self.openToken == token, self.scope === scope else { return }
                let ended = await self.endScope()
                defer { self.clearIfStillDisplayed(ended) }
                guard self.openToken == token, self.session === session, case .ready = self.connection else { return }
                guard case let .web(page) = Destination.choose(charge: charge, module: nil, ship: address.url) else { return }
                await self.openWeb(page: page, charge: charge, session: session, token: token)
            }
            opened = .native(screen, context)
            openedCharge = charge
            displayedToken = token
        case let .web(page):
            await openWeb(page: page, charge: charge, session: session, token: token)
        case nil:
            return
        }
    }

    private func openWeb(page: URL, charge: Charge, session: any ShipSession, token: UUID) async {
        guard let auth = await session.urbauth() else { return }
        guard openToken == token, self.session === session, case .ready = connection else { return }
        guard let seed = await WebSeed.make(url: page, auth: auth) else { return }
        guard openToken == token, self.session === session, case .ready = connection else { return }
        let ended = await endScope()
        guard openToken == token, self.session === session, case .ready = connection else {
            clearIfStillDisplayed(ended)
            return
        }
        opened = .web(seed)
        openedCharge = charge
        displayedToken = seed.token
    }

    private func endScope() async -> UUID? {
        let endedDisplay = scope == nil ? nil : displayedToken
        if let scope {
            self.scope = nil
            let previous = teardown
            teardown = Task {
                await previous?.value
                await scope.end()
            }
        }
        await teardown?.value
        return endedDisplay
    }

    private func clearIfStillDisplayed(_ ended: UUID?) {
        guard let ended, displayedToken == ended else { return }
        opened = nil
        openedCharge = nil
        displayedToken = nil
    }

    func disconnect() async {
        guard !disconnecting else { return }
        let next = transition(connection, .disconnect)
        guard next != connection else { return }
        let current = address(in: connection)
        disconnecting = true
        defer { disconnecting = false }
        openToken = nil
        _ = await endScope()
        try? await session?.close()
        opened = nil
        openedCharge = nil
        displayedToken = nil
        session = nil
        sessionAddress = nil
        do {
            if let current {
                try codes.delete(account: current.url.absoluteString)
            }
            if let stored = addresses.load(), stored != current {
                try codes.delete(account: stored.url.absoluteString)
            }
            addresses.delete()
            connection = next
        } catch {
            if let current {
                connection = .failed(current, .storage)
            } else {
                connection = next
            }
        }
    }

    func closeOpened() async {
        let closingDisplay = displayedToken
        openToken = nil
        let ended = await endScope()
        clearIfStillDisplayed(ended)
        guard displayedToken == closingDisplay else { return }
        opened = nil
        openedCharge = nil
        displayedToken = nil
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
                do {
                    try codes.delete(account: address.url.absoluteString)
                    addresses.delete()
                } catch {
                    connection = .failed(address, .storage)
                    return
                }
            }
            connection = transition(connection, .rejected(failure))
        }
    }

    private func loadCharges(_ session: any ShipSession) async {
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
        if let previous, previous != address {
            try codes.delete(account: previous.url.absoluteString)
        }
        addresses.save(address)
    }

    private func session(for address: ShipAddress) -> any ShipSession {
        if let session, sessionAddress == address {
            return session
        }
        let created = makeSession(address.url)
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
        if error is KeychainCodeError { return .storage }
        guard let aero = error as? AeroError, aero.isCredentialRejection else {
            return .unreachable
        }
        return .rejected
    }
}

struct KeychainCodeError: Error, Equatable {
    var status: OSStatus
}

struct KeychainCodeStore: CodeStoring {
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
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ] as CFDictionary
        let updated = SecItemUpdate(query as CFDictionary, attributes)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else {
            throw KeychainCodeError(status: updated)
        }
        var add = query
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let added = SecItemAdd(add as CFDictionary, nil)
        guard added == errSecSuccess else {
            throw KeychainCodeError(status: added)
        }
    }

    func delete(account: String) throws {
        let status = SecItemDelete(baseQuery(account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainCodeError(status: status)
        }
    }

    private func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: account,
        ]
    }
}

struct DefaultsAddressStore: AddressStoring {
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
