import AeroKit
import Foundation
import Security
import Testing
@testable import Aero
@testable import AeroKit

@Test @MainActor func restoreKeepsCredentialsWhenLoginIsNotARejection() async throws {
    let kept = try await restore(loginError: AeroError.loginRejected(status: 502))
    #expect(kept.code == "lidlut-tabwed-pillex-ridrup")
    #expect(kept.address == kept.expectedAddress)
    #expect(kept.connection == .failed(kept.expectedAddress, .unreachable))

    let unavailable = try await restore(loginError: AeroError.http(status: 503, body: "down"))
    #expect(unavailable.code == "lidlut-tabwed-pillex-ridrup")
    #expect(unavailable.address == unavailable.expectedAddress)
    #expect(unavailable.connection == .failed(unavailable.expectedAddress, .unreachable))

    let malformed = try await restore(loginError: AeroError.invalidShip("not-a-cookie"))
    #expect(malformed.code == "lidlut-tabwed-pillex-ridrup")
    #expect(malformed.address == malformed.expectedAddress)
    #expect(malformed.connection == .failed(malformed.expectedAddress, .unreachable))
}

@Test @MainActor func restoreDeletesCredentialsWhenTheShipRejectsTheCode() async throws {
    for status in [400, 401, 403] {
        let outcome = try await restore(loginError: AeroError.loginRejected(status: status))
        #expect(outcome.code == nil)
        #expect(outcome.address == nil)
        #expect(outcome.connection == .failed(outcome.expectedAddress, .rejected))
    }
}

@Test @MainActor func laterOpenReplacesAnOlderOne() async throws {
    let harness = try readyShell()
    await harness.shell.connect(urlText: "https://ship.example/ignored?x=1", codeText: "lidlut-tabwed-pillex-ridrup")
    guard case .ready = harness.shell.connection else {
        Issue.record("connect did not reach ready")
        return
    }
    let slow = try charge("slow")
    let fast = try charge("fast")
    async let openingSlow: Void = harness.shell.open(slow)
    await harness.ship.waitUntilEntered("slow")
    async let openingFast: Void = harness.shell.open(fast)
    await harness.ship.waitUntilEntered("fast")
    harness.ship.finish("fast", manifest: try manifest("fast"))
    await openingFast
    #expect(openedID(harness.shell) == "fast")
    harness.ship.finish("slow", manifest: try manifest("slow"))
    await openingSlow
    #expect(openedID(harness.shell) == "fast")
}

@Test @MainActor func aFailedSwitchKeepsTheDisplayedAppAndItsCharge() async throws {
    let harness = try readyShell()
    await harness.shell.connect(urlText: "https://ship.example/ignored?x=1", codeText: "lidlut-tabwed-pillex-ridrup")
    guard case .ready = harness.shell.connection else {
        Issue.record("connect did not reach ready")
        return
    }
    let shown = try charge("fast")
    async let opening: Void = harness.shell.open(shown)
    await harness.ship.waitUntilEntered("fast")
    harness.ship.finish("fast", manifest: try manifest("fast"))
    await opening
    #expect(harness.shell.openedCharge == shown)
    let web = try charge("web")
    async let switching: Void = harness.shell.open(web)
    await harness.ship.waitUntilEntered("web")
    harness.ship.finish("web", manifest: nil)
    await switching
    #expect(openedID(harness.shell) == "fast")
    #expect(harness.shell.openedCharge == shown)
    await harness.shell.closeOpened()
    #expect(harness.shell.openedCharge == nil)
}

@Test @MainActor func closingDropsAPendingOpen() async throws {
    let harness = try readyShell()
    await harness.shell.connect(urlText: "https://ship.example/ignored?x=1", codeText: "lidlut-tabwed-pillex-ridrup")
    guard case .ready = harness.shell.connection else {
        Issue.record("connect did not reach ready")
        return
    }
    let slow = try charge("slow")
    let fast = try charge("fast")
    async let openingSlow: Void = harness.shell.open(slow)
    await harness.ship.waitUntilEntered("slow")
    async let openingFast: Void = harness.shell.open(fast)
    await harness.ship.waitUntilEntered("fast")
    harness.ship.finish("fast", manifest: try manifest("fast"))
    await openingFast
    await harness.shell.closeOpened()
    harness.ship.finish("slow", manifest: try manifest("slow"))
    await openingSlow
    #expect(harness.shell.opened == nil)
}

@Test @MainActor func disconnectDropsAPendingOpen() async throws {
    let harness = try readyShell()
    await harness.shell.connect(urlText: "https://ship.example/ignored?x=1", codeText: "lidlut-tabwed-pillex-ridrup")
    guard case .ready = harness.shell.connection else {
        Issue.record("connect did not reach ready")
        return
    }
    let slow = try charge("slow")
    async let openingSlow: Void = harness.shell.open(slow)
    await harness.ship.waitUntilEntered("slow")
    await harness.shell.disconnect()
    harness.ship.finish("slow", manifest: try manifest("slow"))
    await openingSlow
    #expect(harness.shell.opened == nil)
    #expect(harness.shell.connection == .signedOut)
}

@Test @MainActor func disconnectKeepsTheAddressWhenKeychainDeleteFails() async throws {
    let harness = try readyShell()
    await harness.shell.connect(urlText: "https://ship.example/ignored?x=1", codeText: "lidlut-tabwed-pillex-ridrup")
    guard case .ready = harness.shell.connection else {
        Issue.record("connect did not reach ready")
        return
    }
    let account = harness.address.url.absoluteString
    harness.codes.deleteError = KeychainCodeError(status: errSecAuthFailed)
    await harness.shell.disconnect()
    #expect(harness.addresses.load() == harness.address)
    #expect(harness.codes.read(account: account) == "lidlut-tabwed-pillex-ridrup")
    #expect(harness.shell.opened == nil)
    #expect(harness.shell.connection == .failed(harness.address, .storage))
}

@Test func codeStoreUsesWhenUnlockedThisDeviceOnly() throws {
    let store = KeychainCodeStore()
    let account = "ryjm.aero.test.\(UUID().uuidString)"
    defer { try? store.delete(account: account) }
    do {
        try store.write(account: account, code: "lidlut-tabwed-pillex-ridrup")
    } catch {
        print("keychain write failed \(error)")
        throw error
    }

    let expected = kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String
    var item: CFTypeRef?
    let status = SecItemCopyMatching(attributeQuery(account: account) as CFDictionary, &item)
    let attributes = item as? [String: Any]
    if let accessible = attributes?[kSecAttrAccessible as String] as? String {
        if status != errSecSuccess || accessible != expected {
            print("keychain accessible \(accessible) status \(status)")
        }
        #expect(status == errSecSuccess)
        #expect(accessible == expected)
        return
    }

    let wanted = protectionStatus(account: account, accessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly)
    let unlocked = protectionStatus(account: account, accessible: kSecAttrAccessibleWhenUnlocked)
    if wanted != errSecSuccess || unlocked != errSecItemNotFound {
        let keys = attributes?.keys.sorted() ?? []
        print("keychain attribute missing status \(status) keys \(keys) wanted \(wanted) unlocked \(unlocked)")
    }
    #expect(wanted == errSecSuccess)
    #expect(unlocked == errSecItemNotFound)
}

private func attributeQuery(account: String) -> [String: Any] {
    [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "ryjm.aero.code",
        kSecAttrAccount as String: account,
        kSecReturnAttributes as String: true,
        kSecMatchLimit as String: kSecMatchLimitOne,
    ]
}

private func protectionStatus(account: String, accessible: CFString) -> OSStatus {
    let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "ryjm.aero.code",
        kSecAttrAccount as String: account,
        kSecAttrAccessible as String: accessible,
        kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    return SecItemCopyMatching(query as CFDictionary, nil)
}

@Test func accessCodeDumpOmitsTheText() throws {
    let secret = "lidlut-tabwed-pillex-ridrup"
    let code = try #require(AccessCode(secret))
    var dumped = ""
    dump(code, to: &dumped)
    #expect(!dumped.contains(secret))
    #expect(!String(reflecting: code).contains(secret))
    let mirrored = Mirror(reflecting: code).children.map { String(describing: $0.value) }
    #expect(mirrored.allSatisfy { !$0.contains(secret) })
}

private struct RestoreOutcome {
    var code: String?
    var address: ShipAddress?
    var expectedAddress: ShipAddress
    var connection: Connection
}

@MainActor
private func restore(loginError: Error) async throws -> RestoreOutcome {
    let codes = MemoryCodes()
    let addresses = MemoryAddresses()
    let address = try shipAddress()
    let account = address.url.absoluteString
    codes.seed(account, "lidlut-tabwed-pillex-ridrup")
    addresses.seed(address)
    let ship = ScriptedShip()
    ship.loginError = loginError
    let shell = ShipShell(
        registry: try NativeRegistry([]),
        codes: codes,
        addresses: addresses,
        makeSession: { _ in ship }
    )
    await shell.restore()
    return RestoreOutcome(
        code: codes.read(account: account),
        address: addresses.load(),
        expectedAddress: address,
        connection: shell.connection
    )
}

@MainActor
private func readyShell() throws -> (shell: ShipShell, ship: ScriptedShip, codes: MemoryCodes, addresses: MemoryAddresses, address: ShipAddress) {
    let codes = MemoryCodes()
    let addresses = MemoryAddresses()
    let address = try shipAddress()
    let ship = ScriptedShip()
    ship.shipValue = try planet()
    let slow = ProbeScreen(id: try ModuleID("slow"), version: try ModuleVersion("1.0.0"))
    let fast = ProbeScreen(id: try ModuleID("fast"), version: try ModuleVersion("1.0.0"))
    let shell = ShipShell(
        registry: try NativeRegistry([slow, fast]),
        codes: codes,
        addresses: addresses,
        makeSession: { _ in ship }
    )
    return (shell, ship, codes, addresses, address)
}

@MainActor
private func openedID(_ shell: ShipShell) -> String? {
    guard case let .native(screen, _) = shell.opened else { return nil }
    return screen.id.value
}

private func manifest(_ name: String) throws -> NativeManifest {
    NativeManifest(module: try ModuleID(name), minVersion: try ModuleVersion("1.0.0"))
}

private func charge(_ desk: String) throws -> Charge {
    let href = #"{"glob":{"base":"\#(desk)","glob-reference":{"hash":"0v1","location":{"http":"https://example.com"}}}}"#
    let raw = """
    {"initial":{"\(desk)":{"title":"\(desk)","info":"info","color":"0x0","href":\(href),"image":null,"version":"1.0.0","license":"MIT","website":"https://example.com","chad":{"glob":null}}}}
    """
    let parsed = try charges(in: try JSONValue.parse(Data(raw.utf8)))
    return try #require(parsed.first)
}

private func shipAddress() throws -> ShipAddress {
    try #require(ShipAddress("https://ship.example/ignored?x=1"))
}

private func planet() throws -> Ship {
    try #require(Ship("~sampel-palnet"))
}

private final class MemoryCodes: CodeStoring, @unchecked Sendable {
    private var saved: [String: String] = [:]
    var deleteError: Error?

    func seed(_ account: String, _ code: String) {
        saved[account] = code
    }

    func read(account: String) -> String? {
        saved[account]
    }

    func write(account: String, code: String) throws {
        saved[account] = code
    }

    func delete(account: String) throws {
        if let deleteError { throw deleteError }
        saved[account] = nil
    }
}

private final class MemoryAddresses: AddressStoring, @unchecked Sendable {
    private var saved: ShipAddress?

    func seed(_ address: ShipAddress) {
        saved = address
    }

    func load() -> ShipAddress? {
        saved
    }

    func save(_ address: ShipAddress) {
        saved = address
    }

    func delete() {
        saved = nil
    }
}

private final class ScriptedShip: ShipSession, @unchecked Sendable {
    var loginError: Error?
    var shipValue: Ship?
    private let scopedAccess = ContextShip(manifest: nil)

    func access() -> any ShipAccess { scopedAccess }
    func close() async throws { try await scopedAccess.close() }
    private let lock = NSLock()
    private var started: Set<String> = []
    private var enteredWaiters: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var pending: [String: [CheckedContinuation<NativeManifest?, Error>]] = [:]

    func login(code: String) async throws {
        if let loginError { throw loginError }
    }

    var ship: Ship? {
        get async { shipValue }
    }

    func charges() async throws -> [Charge] {
        []
    }

    func nativeManifest(for charge: Charge) async throws -> NativeManifest? {
        let key = charge.desk.value
        return try await withCheckedThrowingContinuation { continuation in
            let waiters = self.enqueue(key, continuation)
            for waiter in waiters {
                waiter.resume()
            }
        }
    }

    func urbauth() async -> Urbauth? {
        nil
    }

    func waitUntilEntered(_ desk: String) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            if !self.parkUntilEntered(desk, continuation) {
                continuation.resume()
            }
        }
    }

    func finish(_ desk: String, manifest: NativeManifest?) {
        let continuations = takePending(desk)
        for continuation in continuations {
            continuation.resume(returning: manifest)
        }
    }

    private func enqueue(_ key: String, _ continuation: CheckedContinuation<NativeManifest?, Error>) -> [CheckedContinuation<Void, Never>] {
        lock.lock()
        defer { lock.unlock() }
        pending[key, default: []].append(continuation)
        started.insert(key)
        return enteredWaiters.removeValue(forKey: key) ?? []
    }

    private func parkUntilEntered(_ desk: String, _ continuation: CheckedContinuation<Void, Never>) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if started.contains(desk) {
            return false
        }
        enteredWaiters[desk, default: []].append(continuation)
        return true
    }

    private func takePending(_ desk: String) -> [CheckedContinuation<NativeManifest?, Error>] {
        lock.lock()
        defer { lock.unlock() }
        return pending.removeValue(forKey: desk) ?? []
    }
}
