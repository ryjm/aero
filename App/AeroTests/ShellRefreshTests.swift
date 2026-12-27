import AeroKit
import Foundation
import Testing
@testable import Aero
@testable import AeroKit

@Test(.timeLimit(.minutes(1)), arguments: ["board", "foreground"]) @MainActor
func refreshedChargesOpenAnUpdatedDeskNativelyWithoutSigningInAgain(path: String) async throws {
    let h = try refreshHarness(versions: ["11.4.0", "12.5.0"])
    await h.signIn()
    let old = try h.groups()
    #expect(old.version == DocketVersion("11.4.0"))
    await h.shell.open(old)
    guard case .web = h.shell.opened else {
        Issue.record("Groups 11.4.0 must open the web page: \(String(describing: h.shell.opened))")
        return
    }
    await h.shell.closeOpened()

    if path == "board" {
        await h.shell.board(h.key)
    } else {
        h.clock.now += 31
        await h.shell.foregrounded()
    }
    let fresh = try h.groups()
    #expect(fresh.version == DocketVersion("12.5.0"))
    await h.shell.open(fresh)
    guard case let .native(screen, _) = h.shell.opened else {
        Issue.record("Groups 12.5.0 must open natively: \(String(describing: h.shell.opened))")
        return
    }
    #expect(screen.id.value == "groups")
    #expect(h.ship.logins == 1)
    #expect(h.ship.chargeCalls == 2)
    await h.shell.disconnect()
}

@Test(.timeLimit(.minutes(1))) @MainActor func foregroundWithinThirtySecondsOfTheLastLoadDoesNotFetch() async throws {
    let h = try refreshHarness(versions: ["11.4.0", "12.5.0", "12.6.0"])
    await h.signIn()
    h.clock.now += 29
    await h.shell.foregrounded()
    #expect(h.ship.chargeCalls == 1)

    h.clock.now += 2
    await h.shell.foregrounded()
    #expect(h.ship.chargeCalls == 2)

    h.clock.now += 20
    await h.shell.foregrounded()
    #expect(h.ship.chargeCalls == 2)
    #expect(try h.groups().version == DocketVersion("12.5.0"))
    await h.shell.disconnect()
}

@Test(.timeLimit(.minutes(1))) @MainActor func aRunningRefreshKeepsTheOldRowsShown() async throws {
    let h = try refreshHarness(versions: ["11.4.0", "12.5.0"])
    await h.signIn()
    let before = h.shell.connection
    h.ship.hold = true
    let refreshing = Task { await h.shell.board(h.key) }
    await h.ship.waitForHeldCharges()
    #expect(h.shell.connection == before)
    await h.shell.refreshCharges()
    #expect(h.ship.chargeCalls == 2)
    h.ship.releaseHeldCharges()
    await refreshing.value
    #expect(try h.groups().version == DocketVersion("12.5.0"))
    #expect(h.ship.logins == 1)
    await h.shell.disconnect()
}

@Test(.timeLimit(.minutes(1))) @MainActor func aFailedRefreshKeepsTheOldRowsAndReadyState() async throws {
    let h = try refreshHarness(versions: ["11.4.0", "12.5.0"])
    await h.signIn()
    let before = h.shell.connection
    h.ship.chargesError = AeroError.http(status: 503, body: "down")
    await h.shell.board(h.key)
    #expect(h.ship.chargeCalls == 2)
    #expect(h.shell.connection == before)
    await h.shell.disconnect()
}

@Test(.timeLimit(.minutes(1)), arguments: [AeroError.loginRejected(status: 400), .unauthorized, .forbidden]) @MainActor
func aRefreshTheShipRefusesAsksForANewCode(_ refusal: AeroError) async throws {
    let h = try refreshHarness(versions: ["11.4.0"])
    await h.signIn()
    h.ship.chargesError = refusal
    h.ship.loginError = AeroError.loginRejected(status: 400)
    h.clock.now += 31
    await h.shell.foregrounded()
    #expect(h.shell.connection == .failed(h.address, .rejected))
    #expect(h.shell.fleet.ship(h.key)?.credential == .needsCode)
    #expect(h.ship.logins == 2)
    await h.shell.disconnect()
}

@Test(.timeLimit(.minutes(1))) @MainActor func aRefusedRefreshWithAGoodCodeSignsBackIn() async throws {
    let h = try refreshHarness(versions: ["11.4.0", "12.5.0"])
    await h.signIn()
    h.ship.nextChargesError = AeroError.forbidden
    h.clock.now += 31
    await h.shell.foregrounded()
    #expect(try h.groups().version == DocketVersion("12.5.0"))
    #expect(h.shell.fleet.ship(h.key)?.credential != .needsCode)
    #expect(h.ship.logins == 2)
    await h.shell.disconnect()
}

@Test(.timeLimit(.minutes(1))) @MainActor func aRefreshWhileAnAppIsOpenDoesNothing() async throws {
    let h = try refreshHarness(versions: ["11.4.0", "12.5.0"])
    await h.signIn()
    await h.shell.open(try h.groups())
    #expect(h.shell.opened != nil)
    let before = h.shell.connection
    await h.shell.board(h.key)
    h.clock.now += 60
    await h.shell.foregrounded()
    #expect(h.ship.chargeCalls == 1)
    #expect(h.shell.connection == before)
    await h.shell.disconnect()
}

@MainActor
private struct RefreshHarness {
    let shell: ShipShell
    let ship: RefreshShip
    let clock: RefreshClock
    let address: ShipAddress

    var key: ShipKey { ShipKey(address) }

    func signIn() async {
        await shell.connect(urlText: address.url.absoluteString, codeText: "lidlut-tabwed-pillex-ridrup")
    }

    func groups() throws -> Charge {
        guard case let .ready(_, _, .loaded(rows)) = shell.connection else {
            throw RefreshTestError.notLoaded
        }
        return try #require(rows.first { $0.desk.value == "groups" })
    }
}

private enum RefreshTestError: Error {
    case notLoaded
}

@MainActor
private func refreshHarness(versions: [String]) throws -> RefreshHarness {
    let address = try #require(ShipAddress("https://ship.example"))
    let ship = RefreshShip(lists: try versions.map { [try groupsCharge(version: $0)] })
    let clock = RefreshClock()
    let shell = ShipShell(
        registry: try aeroRegistry(),
        codes: RefreshCodes(),
        fleet: RefreshFleet(),
        web: WebSpace(name: UUID().uuidString),
        now: { clock.now },
        makeSession: { _ in ship }
    )
    return RefreshHarness(shell: shell, ship: ship, clock: clock, address: address)
}

private func groupsCharge(version: String) throws -> Charge {
    try #require(Charge(desk: Term("groups"), json: .object([
        "title": .string("Groups"),
        "version": .string(version),
        "href": .object(["glob": .object([
            "base": .string("groups"),
            "glob-reference": .object(["hash": .string("0v1"), "location": .object(["http": .string("https://example.com")])]),
        ])]),
        "chad": .object(["glob": .null]),
    ])))
}

private final class RefreshClock: @unchecked Sendable {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
}

private final class RefreshShip: ShipSession, @unchecked Sendable {
    private let lock = NSLock()
    private var lists: [[Charge]]
    private var held: CheckedContinuation<Void, Never>?
    private var heldWaiter: CheckedContinuation<Void, Never>?
    private(set) var logins = 0
    private(set) var chargeCalls = 0
    var hold = false
    var chargesError: Error?
    var nextChargesError: Error?
    var loginError: Error?
    let scopedAccess = ContextShip(manifest: nil)

    init(lists: [[Charge]]) {
        self.lists = lists
    }

    func login(code: String) async throws {
        lock.withLock { logins += 1 }
        if let loginError { throw loginError }
    }

    var ship: Ship? {
        get async { Ship("~sampel-palnet") }
    }

    func charges() async throws -> [Charge] {
        let shouldHold = lock.withLock {
            chargeCalls += 1
            return hold
        }
        if shouldHold {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let waiter = lock.withLock {
                    held = continuation
                    let waiter = heldWaiter
                    heldWaiter = nil
                    return waiter
                }
                waiter?.resume()
            }
        }
        if let chargesError { throw chargesError }
        if let error = lock.withLock({ defer { nextChargesError = nil }; return nextChargesError }) { throw error }
        return lock.withLock { lists.count > 1 ? lists.removeFirst() : lists[0] }
    }

    func waitForHeldCharges() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let ready = lock.withLock {
                if held != nil { return true }
                heldWaiter = continuation
                return false
            }
            if ready { continuation.resume() }
        }
    }

    func releaseHeldCharges() {
        let continuation = lock.withLock {
            hold = false
            let continuation = held
            held = nil
            return continuation
        }
        continuation?.resume()
    }

    func nativeManifest(for charge: Charge) async throws -> NativeManifest? { nil }

    func urbauth() async -> Urbauth? {
        Urbauth(name: "urbauth-~sampel-palnet", value: "test-cookie")
    }

    func access() -> any ShipAccess { scopedAccess }

    func close() async throws {
        try await scopedAccess.close()
    }
}

private final class RefreshCodes: CodeStoring, @unchecked Sendable {
    private var saved: [String: String] = [:]
    func read(account: String) -> String? { saved[account] }
    func write(account: String, code: String) throws { saved[account] = code }
    func delete(account: String) throws { saved[account] = nil }
}

private final class RefreshFleet: FleetStoring, @unchecked Sendable {
    private var saved = Fleet.empty
    func load() -> Fleet { saved }
    func save(_ fleet: Fleet) { saved = fleet }
}
