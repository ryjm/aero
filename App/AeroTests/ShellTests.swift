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
        #expect(outcome.address == outcome.expectedAddress)
        #expect(outcome.credential == .needsCode)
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
    #expect(harness.fleet.load().activeShip?.address == harness.address)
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

@Test @MainActor func connectingAnotherShipKeepsBothCodesAndMakesItActive() async throws {
    let h = try fleetShell()
    await h.connectBoth()
    #expect(h.codes.read(account: h.first.url.absoluteString) == "first-code")
    #expect(h.codes.read(account: h.second.url.absoluteString) == "second-code")
    #expect(h.shell.fleet.ships.map(\.id) == [ShipKey(h.second), ShipKey(h.first)])
    #expect(h.shell.fleet.active == ShipKey(h.second))
    #expect(h.store.load() == h.shell.fleet)
}

@Test @MainActor func boardingEndsNativeScopeAndClosesOldSessionBeforeLogin() async throws {
    let h = try fleetShell()
    await h.connectBoth()
    let fast = try charge("fast")
    async let opening: Void = h.shell.open(fast)
    await h.secondShip.waitUntilEntered("fast")
    h.secondShip.finish("fast", manifest: try manifest("fast"))
    await opening
    guard case let .native(_, context) = h.shell.opened else {
        Issue.record("expected native app")
        return
    }
    _ = try await context.access.subscribe(app: Term("probe"), path: ShipPath("/watch"), ship: nil)
    h.firstShip.beforeLogin = { @MainActor in
        do {
            _ = try await context.access.fetchJSON(path: ShipPath("/value"))
            Issue.record("old native scope remained open at the next login")
        } catch {
            #expect(error as? AeroError == .closed)
        }
        #expect(await h.secondShip.scopedAccess.cleanupCompletedBeforeClose == [true])
    }
    await h.shell.board(ShipKey(h.first))
    #expect(h.events.recorded == ["first.login", "first.close", "second.login", "second.close", "first.login"])
    #expect(h.shell.connection == .ready(h.first, try #require(h.firstShip.shipValue), .loaded(h.firstShip.rows)))
    #expect(h.shell.opened == nil)
    #expect(h.shell.openedCharge == nil)
}

@Test @MainActor func lateChargesFromOldShipDoNotLandAfterBoarding() async throws {
    let h = try fleetShell()
    await h.shell.connect(urlText: h.first.url.absoluteString, codeText: "first-code")
    h.secondShip.holdCharges = true
    async let connecting: Void = h.shell.connect(urlText: h.second.url.absoluteString, codeText: "second-code")
    try await h.secondShip.chargesEntered.wait()
    await h.shell.board(ShipKey(h.first))
    let ready = h.shell.connection
    let glance = h.shell.fleet.ship(ShipKey(h.first))
    await h.secondShip.releaseCharges.open()
    await connecting
    #expect(h.shell.connection == ready)
    #expect(h.shell.connection == .ready(h.first, try #require(h.firstShip.shipValue), .loaded(h.firstShip.rows)))
    #expect(h.shell.fleet.ship(ShipKey(h.first)) == glance)
}

@Test @MainActor func forgettingAnotherShipDeletesOnlyItsCodeAndEntry() async throws {
    let h = try fleetShell()
    await h.connectBoth()
    await h.shell.board(ShipKey(h.first))
    let ready = h.shell.connection
    let events = h.events.recorded
    await h.shell.forget(ShipKey(h.second))
    #expect(h.shell.connection == ready)
    #expect(h.events.recorded == events)
    #expect(h.codes.read(account: h.first.url.absoluteString) == "first-code")
    #expect(h.codes.read(account: h.second.url.absoluteString) == nil)
    #expect(h.shell.fleet.ships.map(\.address) == [h.first])
    #expect(h.store.load() == h.shell.fleet)
}

@Test @MainActor func disconnectRemovesOnlyActiveShipAndBoardsRemainingShip() async throws {
    let h = try fleetShell()
    await h.connectBoth()
    await h.shell.disconnect()
    #expect(h.codes.read(account: h.second.url.absoluteString) == nil)
    #expect(h.codes.read(account: h.first.url.absoluteString) == "first-code")
    #expect(h.shell.fleet.ships.map(\.address) == [h.first])
    #expect(h.shell.fleet.active == ShipKey(h.first))
    #expect(h.shell.connection == .ready(h.first, try #require(h.firstShip.shipValue), .loaded(h.firstShip.rows)))
    #expect(h.store.load() == h.shell.fleet)
}

@Test @MainActor func disconnectLastShipLeavesSignedOutAndEmptyFleet() async throws {
    let h = try fleetShell()
    await h.shell.connect(urlText: h.first.url.absoluteString, codeText: "first-code")
    await h.shell.disconnect()
    #expect(h.shell.connection == .signedOut)
    #expect(h.shell.fleet == .empty)
    #expect(h.store.load() == .empty)
    #expect(h.codes.read(account: h.first.url.absoluteString) == nil)
}

@Test(.timeLimit(.minutes(1)), arguments: ["forget", "disconnect"]) @MainActor
func removedShipStaysSavedAndUnboardableUntilItsWebDataIsWiped(path: String) async throws {
    let wipes = HeldWipes()
    let h = try fleetShell(web: wipes)
    await h.connectBoth()
    let removed = path == "forget" ? h.first : h.second
    let kept = path == "forget" ? h.second : h.first
    let removing = Task {
        if path == "forget" { await h.shell.forget(ShipKey(removed)) } else { await h.shell.disconnect() }
    }
    try await wipes.entered.wait()
    let relaunched = h.store.load()
    #expect(relaunched.ship(ShipKey(removed)) != nil)
    #expect(h.codes.read(account: removed.url.absoluteString) != nil)
    let events = h.events.recorded
    await h.shell.board(ShipKey(removed))
    await h.shell.connect(urlText: removed.url.absoluteString, codeText: "again-code")
    #expect(h.events.recorded == events)
    await wipes.release.open()
    await removing.value
    #expect(wipes.wiped == [ShipKey(removed)])
    #expect(h.store.load().ship(ShipKey(removed)) == nil)
    #expect(h.codes.read(account: removed.url.absoluteString) == nil)
    #expect(h.store.load().ship(ShipKey(kept)) != nil)
    #expect(h.shell.fleet.active == ShipKey(kept))
}

@Test @MainActor func loadedChargesRecordGlanceForActiveShipOnly() async throws {
    let h = try fleetShell()
    await h.shell.connect(urlText: h.first.url.absoluteString, codeText: "first-code")
    let first = try #require(h.shell.fleet.ship(ShipKey(h.first)))
    let before = Date()
    await h.shell.connect(urlText: h.second.url.absoluteString, codeText: "second-code")
    let second = try #require(h.shell.fleet.ship(ShipKey(h.second)))
    #expect(second.name == h.secondShip.shipValue?.name)
    #expect(second.glance == ShipGlance(apps: h.secondShip.rows.count, seerDue: nil))
    let seen = try #require(second.lastSeen)
    #expect(seen >= before && seen <= Date())
    #expect(h.shell.fleet.ship(ShipKey(h.first)) == first)
    #expect(h.store.load() == h.shell.fleet)
}

@Test(.timeLimit(.minutes(1))) @MainActor func listedChargesTakeTheNameOfTheirNativeScreenBeforeAnyManifest() async throws {
    let ship = ScriptedShip()
    ship.shipValue = try planet()
    ship.rows = [try charge("seer"), try charge("talk"), try charge("urgit")]
    let address = try shipAddress()
    let shell = ShipShell(registry: try aeroRegistry(), codes: MemoryCodes(), fleet: MemoryFleet(), makeSession: { _ in ship })
    async let connecting: Void = shell.connect(urlText: address.url.absoluteString, codeText: "test-code")
    await ship.waitUntilEntered("seer")
    ship.finish("seer", manifest: nil)
    await connecting
    #expect(!ship.hasEntered("urgit"), "the label waited for the urgit manifest")
    guard case let .ready(_, _, .loaded(rows)) = shell.connection else {
        Issue.record("the charges did not load: \(shell.connection)")
        return
    }
    #expect(rows.map(\.desk.value) == ["seer", "talk", "urgit"])
    #expect(rows.map(\.title) == ["seer", "talk", "Forge"])
    let forge = try #require(rows.last)
    let opening = Task { await shell.open(forge) }
    await ship.waitUntilEntered("urgit")
    ship.finish("urgit", manifest: try manifest("urgit"))
    await opening.value
    #expect(openedID(shell) == "urgit")
    #expect(shell.openedCharge?.title == "Forge")
    await shell.disconnect()
}

@Test(.timeLimit(.minutes(1))) @MainActor func homeSeerSubscribesOnlyForACompatibleNativeManifest() async throws {
    for minimum in ["1.0.0", "2.0.0", nil] as [String?] {
        let ship = ScriptedShip()
        ship.shipValue = try planet()
        ship.rows = [try charge("seer")]
        let address = try shipAddress()
        let screen = ProbeScreen(id: try ModuleID("seer"), version: try ModuleVersion("1.0.0"))
        let shell = ShipShell(
            registry: try NativeRegistry([screen]), codes: MemoryCodes(), fleet: MemoryFleet(),
            makeSession: { _ in ship }
        )
        async let connecting: Void = shell.connect(urlText: address.url.absoluteString, codeText: "test-code")
        await ship.waitUntilEntered("seer")
        let manifest = try minimum.map { NativeManifest(module: try ModuleID("seer"), minVersion: try ModuleVersion($0)) }
        ship.finish("seer", manifest: manifest)
        await connecting
        if minimum == "1.0.0" {
            try await ship.scopedAccess.subscriptionEntered.wait()
            #expect(await ship.scopedAccess.subscriptions == ["seer /seertile"])
        } else {
            #expect(await ship.scopedAccess.subscriptions.isEmpty)
            #expect(shell.seerDue == nil)
            let returning = Task { await shell.closeOpened() }
            await ship.waitUntilEntered("seer")
            ship.finish("seer", manifest: manifest)
            await returning.value
            #expect(await ship.scopedAccess.subscriptions.isEmpty)
        }
        await shell.disconnect()
        #expect(await ship.scopedAccess.subscriptions.count == (minimum == "1.0.0" ? 1 : 0))
    }
}

@Test(.timeLimit(.minutes(1))) @MainActor func addingSurvivesActiveShipChargesAndEndsWhenSubmittedLoginIsAccepted() async throws {
    let h = try fleetShell()
    h.firstShip.holdCharges = true
    async let connecting: Void = h.shell.connect(urlText: h.first.url.absoluteString, codeText: "first-code")
    try await h.firstShip.chargesEntered.wait()
    h.shell.beginAdding()
    await h.firstShip.releaseCharges.open()
    await connecting
    #expect(h.shell.adding)
    await h.shell.connect(urlText: h.second.url.absoluteString, codeText: "second-code")
    #expect(!h.shell.adding)
    #expect(h.shell.fleet.active == ShipKey(h.second))
    #expect(h.shell.connection == .ready(h.second, try #require(h.secondShip.shipValue), .loaded(h.secondShip.rows)))
}

@Test(.timeLimit(.minutes(1))) @MainActor func cancellingSubmittedShipDuringTeardownRestoresActiveShip() async throws {
    let h = try fleetShell()
    await h.shell.connect(urlText: h.first.url.absoluteString, codeText: "first-code")
    let fast = try charge("fast")
    let opening = Task { await h.shell.open(fast) }
    await h.firstShip.waitUntilEntered("fast")
    h.firstShip.finish("fast", manifest: try manifest("fast"))
    await opening.value
    guard case let .native(_, context) = h.shell.opened else {
        Issue.record("expected native app")
        return
    }
    let watch = try await context.access.subscribe(app: Term("probe"), path: ShipPath("/watch"), ship: nil)
    await h.firstShip.scopedAccess.holdUnsubscribe()
    h.shell.beginAdding()
    let connecting = Task { await h.shell.connect(urlText: h.second.url.absoluteString, codeText: "second-code") }
    try await h.firstShip.scopedAccess.unsubscribeEntered.wait()
    await h.shell.cancelAdding()
    #expect(!h.shell.adding)
    await h.firstShip.scopedAccess.releaseUnsubscribe.open()
    await connecting.value
    #expect(h.codes.read(account: h.second.url.absoluteString) == nil)
    #expect(!h.codes.writtenAccounts.contains(h.second.url.absoluteString))
    #expect(h.store.saves.allSatisfy { $0.ship(ShipKey(h.second)) == nil })
    #expect(h.shell.fleet.active == ShipKey(h.first))
    #expect(h.shell.connection == .ready(h.first, try #require(h.firstShip.shipValue), .loaded(h.firstShip.rows)))
    #expect(h.events.recorded == ["first.login", "first.close", "first.login"])
    withExtendedLifetime(watch) {}
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true]) @MainActor
func unsuccessfulOpenKeepsHomeSeerFactsLive(missingAuth: Bool) async throws {
    let ship = ScriptedShip()
    ship.shipValue = try planet()
    ship.rows = [try charge("seer")]
    let address = try shipAddress()
    let screen = ProbeScreen(id: try ModuleID("seer"), version: try ModuleVersion("1.0.0"))
    let shell = ShipShell(registry: try NativeRegistry([screen]), codes: MemoryCodes(), fleet: MemoryFleet(), makeSession: { _ in ship })
    let connecting = Task { await shell.connect(urlText: address.url.absoluteString, codeText: "test-code") }
    await ship.waitUntilEntered("seer")
    ship.finish("seer", manifest: try manifest("seer"))
    await connecting.value
    try await ship.scopedAccess.subscriptionEntered.wait()
    let target: Charge
    if missingAuth {
        target = try charge("web")
    } else {
        target = try #require(Charge(desk: Term("unserved"), json: .object(["title": .string("Unserved")])))
    }
    let opening = Task { await shell.open(target) }
    await ship.waitUntilEntered(target.desk.value)
    ship.finish(target.desk.value, manifest: nil)
    await opening.value
    #expect(shell.opened == nil)
    #expect(await ship.scopedAccess.events.isEmpty)
    #expect(await ship.scopedAccess.subscriptions.count == 1)
    await ship.scopedAccess.emit(.fact(id: 1, json: .object(["review": .int(17)]), mark: nil))
    while shell.seerDue != 17 {
        try Task.checkCancellation()
        await Task.yield()
    }
    #expect(shell.fleet.activeShip?.glance?.seerDue == 17)
    await shell.disconnect()
}

@Test(.timeLimit(.minutes(1))) @MainActor func repeatedSeerCountsLeaveTheSavedFleetAlone() async throws {
    let ship = ScriptedShip()
    ship.shipValue = try planet()
    ship.rows = [try charge("seer")]
    let address = try shipAddress()
    let fleet = MemoryFleet()
    let screen = ProbeScreen(id: try ModuleID("seer"), version: try ModuleVersion("1.0.0"))
    let shell = ShipShell(registry: try NativeRegistry([screen]), codes: MemoryCodes(), fleet: fleet, makeSession: { _ in ship })
    let connecting = Task { await shell.connect(urlText: address.url.absoluteString, codeText: "test-code") }
    await ship.waitUntilEntered("seer")
    ship.finish("seer", manifest: try manifest("seer"))
    await connecting.value
    try await ship.scopedAccess.subscriptionEntered.wait()
    func due(_ id: Int, _ count: Int) async {
        await ship.scopedAccess.emit(.fact(id: id, json: .object(["review": .int(Int64(count))]), mark: nil))
    }
    await due(1, 17)
    while shell.seerDue != 17 {
        try Task.checkCancellation()
        await Task.yield()
    }
    let saved = fleet.saves.count
    for id in 2...6 { await due(id, 17) }
    await due(7, 18)
    while shell.seerDue != 18 {
        try Task.checkCancellation()
        await Task.yield()
    }
    #expect(fleet.saves.count == saved + 1)
    #expect(fleet.saves.last?.activeShip?.glance == ShipGlance(apps: 1, seerDue: 18))
    await shell.disconnect()
}

@Test(.timeLimit(.minutes(1))) @MainActor func repeatedSeerCountsRecordTheLatestContactOncePerMinute() async throws {
    let ship = ScriptedShip()
    ship.shipValue = try planet()
    ship.rows = [try charge("seer")]
    let address = try shipAddress()
    let fleet = MemoryFleet()
    let clock = TestClock()
    let start = clock.now
    let screen = ProbeScreen(id: try ModuleID("seer"), version: try ModuleVersion("1.0.0"))
    let shell = ShipShell(registry: try NativeRegistry([screen]), codes: MemoryCodes(), fleet: fleet, now: { clock.now }, makeSession: { _ in ship })
    let connecting = Task { await shell.connect(urlText: address.url.absoluteString, codeText: "test-code") }
    await ship.waitUntilEntered("seer")
    ship.finish("seer", manifest: try manifest("seer"))
    await connecting.value
    try await ship.scopedAccess.subscriptionEntered.wait()
    func due(_ id: Int, _ count: Int) async {
        await ship.scopedAccess.emit(.fact(id: id, json: .object(["review": .int(Int64(count))]), mark: nil))
    }
    await due(1, 17)
    while shell.seerDue != 17 {
        try Task.checkCancellation()
        await Task.yield()
    }
    let saved = fleet.saves.count
    clock.now = start.addingTimeInterval(30)
    await due(2, 17)
    clock.now = start.addingTimeInterval(61)
    await due(3, 17)
    await due(4, 17)
    await due(5, 18)
    while shell.seerDue != 18 {
        try Task.checkCancellation()
        await Task.yield()
    }
    #expect(fleet.saves.count == saved + 2)
    let contact = try #require(fleet.saves.dropLast().last?.activeShip)
    #expect(contact.lastSeen == start.addingTimeInterval(61))
    #expect(contact.glance == ShipGlance(apps: 1, seerDue: 17))
    await shell.disconnect()
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true]) @MainActor
func homeSeerScopeEndsForAppAndResumesOnReturn(web: Bool) async throws {
    let ship = ScriptedShip()
    ship.shipValue = try planet()
    let seer = try charge("seer")
    ship.rows = [seer]
    let address = try shipAddress()
    let screen = ProbeScreen(id: try ModuleID("seer"), version: try ModuleVersion("1.0.0"))
    let shell = ShipShell(registry: try NativeRegistry([screen]), codes: MemoryCodes(), fleet: MemoryFleet(), makeSession: { _ in ship })
    let connecting = Task { await shell.connect(urlText: address.url.absoluteString, codeText: "test-code") }
    await ship.waitUntilEntered("seer")
    ship.finish("seer", manifest: try manifest("seer"))
    await connecting.value
    try await ship.scopedAccess.subscriptionEntered.wait()
    ship.returnsAuth = web
    let opening = Task { await shell.open(seer) }
    await ship.waitUntilEntered("seer")
    ship.finish("seer", manifest: web ? nil : try manifest("seer"))
    await opening.value
    #expect(await ship.scopedAccess.events == ["unsubscribe"])
    var watch: Subscription?
    if web {
        guard case .web = shell.opened else {
            Issue.record("expected web Seer")
            return
        }
    } else {
        guard case let .native(_, context) = shell.opened else {
            Issue.record("expected native Seer")
            return
        }
        watch = try await context.access.subscribe(app: Term("seer"), path: ShipPath("/seertile"), ship: nil)
    }
    let expectedSubscriptions = web ? 2 : 3
    let closing = Task { await shell.closeOpened() }
    await ship.waitUntilEntered("seer")
    ship.finish("seer", manifest: try manifest("seer"))
    await closing.value
    while await ship.scopedAccess.subscriptions.count < expectedSubscriptions {
        try Task.checkCancellation()
        await Task.yield()
    }
    await shell.disconnect()
    #expect(await ship.scopedAccess.events.filter { $0 == "unsubscribe" }.count == expectedSubscriptions)
    #expect(await ship.scopedAccess.subscriptions.count == expectedSubscriptions)
    #expect(shell.opened == nil)
    withExtendedLifetime(watch) {}
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true]) @MainActor
func aRefreshRestartsAHomeSeerWatchThatEndedOrNeverStarted(listFailed: Bool) async throws {
    let ship = ScriptedShip()
    ship.shipValue = try planet()
    ship.rows = [try charge("seer")]
    let address = try shipAddress()
    let screen = ProbeScreen(id: try ModuleID("seer"), version: try ModuleVersion("1.0.0"))
    let shell = ShipShell(registry: try NativeRegistry([screen]), codes: MemoryCodes(), fleet: MemoryFleet(), makeSession: { _ in ship })
    if listFailed { ship.chargesError = AeroError.http(status: 503, body: "") }
    let connecting = Task { await shell.connect(urlText: address.url.absoluteString, codeText: "test-code") }
    if !listFailed {
        await ship.waitUntilEntered("seer")
        ship.finish("seer", manifest: try manifest("seer"))
    }
    await connecting.value
    if !listFailed {
        try await ship.scopedAccess.subscriptionEntered.wait()
        await ship.scopedAccess.endFeeds()
    }
    ship.chargesError = nil
    let expected = listFailed ? 1 : 2
    for _ in 0..<2_000 where await ship.scopedAccess.subscriptions.count < expected {
        await shell.refreshCharges()
        ship.finish("seer", manifest: try manifest("seer"))
        await Task.yield()
    }
    #expect(await ship.scopedAccess.subscriptions == Array(repeating: "seer /seertile", count: expected))
    await shell.disconnect()
}

@Test(.timeLimit(.minutes(1))) @MainActor
func submittingAgainWhileConnectingSignsInOnce() async throws {
    let ship = ScriptedShip()
    ship.shipValue = try planet()
    let entered = ContextGate(), release = ContextGate()
    ship.beforeLogin = {
        await entered.open()
        try? await release.wait()
    }
    let address = try shipAddress()
    let shell = ShipShell(registry: try NativeRegistry([]), codes: MemoryCodes(), fleet: MemoryFleet(), makeSession: { _ in ship })
    let connecting = Task { await shell.connect(urlText: address.url.absoluteString, codeText: "test-code") }
    try await entered.wait()
    #expect(shell.connection == .connecting(address))
    ship.beforeLogin = nil
    await shell.connect(urlText: "https://other.example", codeText: "other-code")
    #expect(shell.connection == .connecting(address))
    await release.open()
    await connecting.value
    guard case .ready(address, _, _) = shell.connection else {
        Issue.record("The first sign-in did not finish")
        return
    }
    #expect(ship.events.recorded.filter { $0 == "ship.login" }.count == 1)
    await shell.disconnect()
}

@Test(.timeLimit(.minutes(1)), arguments: ["board", "disconnect", "native"]) @MainActor
func homeSeerScopeEndsWhenLeavingHome(path: String) async throws {
    func waitUntil(_ condition: @MainActor () async -> Bool) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(5))
        while !(await condition()) {
            try #require(clock.now < deadline, "Timed out leaving home via \(path)")
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    func run(_ operation: @escaping @MainActor () async -> Void) async throws {
        var completed = false
        let task = Task {
            await operation()
            completed = true
        }
        defer { task.cancel() }
        try await waitUntil { completed }
    }

    let ship = ScriptedShip()
    ship.shipValue = try planet()
    ship.rows = [try charge("seer")]
    let address = try shipAddress()
    let otherAddress = try #require(ShipAddress("https://other.example"))
    let otherShip = ScriptedShip()
    otherShip.shipValue = Ship("~zod")
    let codes = MemoryCodes()
    codes.seed(otherAddress.url.absoluteString, "other-code")
    let fleet = MemoryFleet()
    fleet.seed(otherAddress)
    let seer = ProbeScreen(id: try ModuleID("seer"), version: try ModuleVersion("1.0.0"))
    let fast = ProbeScreen(id: try ModuleID("fast"), version: try ModuleVersion("1.0.0"))
    let sessions = [address.url: ship, otherAddress.url: otherShip]
    let shell = ShipShell(
        registry: try NativeRegistry([seer, fast]), codes: codes, fleet: fleet,
        makeSession: { sessions[$0]! }
    )
    var connected = false
    let connecting = Task {
        await shell.connect(urlText: address.url.absoluteString, codeText: "test-code")
        connected = true
    }
    defer { connecting.cancel() }
    try await waitUntil { ship.hasEntered("seer") }
    ship.finish("seer", manifest: try manifest("seer"))
    try await waitUntil { connected }
    try await waitUntil { await ship.scopedAccess.subscriptions == ["seer /seertile"] }
    try await waitUntil {
        await ship.scopedAccess.emit(.fact(id: 1, json: .object(["review": .int(17)]), mark: nil))
        return shell.seerDue == 17
    }
    #expect(await ship.scopedAccess.subscriptions == ["seer /seertile"])
    #expect(await ship.scopedAccess.events.isEmpty)

    switch path {
    case "board":
        try await run { await shell.board(ShipKey(otherAddress)) }
        #expect(shell.fleet.active == ShipKey(otherAddress))
    case "disconnect":
        try await run { await shell.disconnect() }
        #expect(shell.fleet.active == ShipKey(otherAddress))
    case "native":
        let target = try charge("fast")
        var opened = false
        let opening = Task {
            await shell.open(target)
            opened = true
        }
        defer { opening.cancel() }
        try await waitUntil { ship.hasEntered("fast") }
        ship.finish("fast", manifest: try manifest("fast"))
        try await waitUntil { opened }
        #expect(openedID(shell) == "fast")
    default:
        Issue.record("unknown home exit path")
        return
    }

    try await waitUntil { await ship.scopedAccess.events.contains("unsubscribe") }
    #expect(await ship.scopedAccess.events.filter { $0 == "unsubscribe" } == ["unsubscribe"])
    #expect(await ship.scopedAccess.subscriptions == ["seer /seertile"])
    if shell.fleet.active != ShipKey(address) {
        try await run { await shell.forget(ShipKey(address)) }
    }
    try await run { await shell.disconnect() }
}

@MainActor
private struct FleetHarness {
    let shell: ShipShell
    let first: ShipAddress
    let second: ShipAddress
    let firstShip: ScriptedShip
    let secondShip: ScriptedShip
    let codes: MemoryCodes
    let store: MemoryFleet
    let events: ShipEvents

    func connectBoth() async {
        await shell.connect(urlText: first.url.absoluteString, codeText: "first-code")
        await shell.connect(urlText: second.url.absoluteString, codeText: "second-code")
    }
}

@MainActor
private func fleetShell(web: any WebStoring = WebSpace()) throws -> FleetHarness {
    let first = try #require(ShipAddress("https://first.example"))
    let second = try #require(ShipAddress("https://second.example"))
    let firstShip = ScriptedShip()
    let secondShip = ScriptedShip()
    firstShip.shipValue = Ship("~zod")
    secondShip.shipValue = Ship("~nec")
    firstShip.rows = [try charge("groups")]
    secondShip.rows = [try charge("pals"), try charge("terminal")]
    let events = ShipEvents()
    firstShip.events = events
    secondShip.events = events
    firstShip.eventName = "first"
    secondShip.eventName = "second"
    let codes = MemoryCodes()
    let store = MemoryFleet()
    let sessions = [first.url: firstShip, second.url: secondShip]
    let screen = ProbeScreen(id: try ModuleID("fast"), version: try ModuleVersion("1.0.0"))
    let shell = ShipShell(registry: try NativeRegistry([screen]), codes: codes, fleet: store, web: web, makeSession: { sessions[$0]! })
    return FleetHarness(shell: shell, first: first, second: second, firstShip: firstShip, secondShip: secondShip, codes: codes, store: store, events: events)
}

private struct RestoreOutcome {
    var code: String?
    var address: ShipAddress?
    var credential: CredentialState?
    var expectedAddress: ShipAddress
    var connection: Connection
}

@MainActor
private func restore(loginError: Error) async throws -> RestoreOutcome {
    let codes = MemoryCodes()
    let fleet = MemoryFleet()
    let address = try shipAddress()
    let account = address.url.absoluteString
    codes.seed(account, "lidlut-tabwed-pillex-ridrup")
    fleet.seed(address)
    let ship = ScriptedShip()
    ship.loginError = loginError
    let shell = ShipShell(
        registry: try NativeRegistry([]),
        codes: codes,
        fleet: fleet,
        makeSession: { [sessions = [address.url: ship]] in sessions[$0]! }
    )
    await shell.restore()
    return RestoreOutcome(
        code: codes.read(account: account),
        address: fleet.load().activeShip?.address,
        credential: fleet.load().activeShip?.credential,
        expectedAddress: address,
        connection: shell.connection
    )
}

@MainActor
private func readyShell() throws -> (shell: ShipShell, ship: ScriptedShip, codes: MemoryCodes, fleet: MemoryFleet, address: ShipAddress) {
    let codes = MemoryCodes()
    let fleet = MemoryFleet()
    let address = try shipAddress()
    let ship = ScriptedShip()
    ship.shipValue = try planet()
    let slow = ProbeScreen(id: try ModuleID("slow"), version: try ModuleVersion("1.0.0"))
    let fast = ProbeScreen(id: try ModuleID("fast"), version: try ModuleVersion("1.0.0"))
    let shell = ShipShell(
        registry: try NativeRegistry([slow, fast]),
        codes: codes,
        fleet: fleet,
        makeSession: { [sessions = [address.url: ship]] in sessions[$0]! }
    )
    return (shell, ship, codes, fleet, address)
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
    private(set) var writtenAccounts: [String] = []

    func seed(_ account: String, _ code: String) {
        saved[account] = code
    }

    func read(account: String) -> String? {
        saved[account]
    }

    func write(account: String, code: String) throws {
        writtenAccounts.append(account)
        saved[account] = code
    }

    func delete(account: String) throws {
        if let deleteError { throw deleteError }
        saved[account] = nil
    }
}

private final class MemoryFleet: FleetStoring, @unchecked Sendable {
    private var saved = Fleet.empty
    private(set) var saves: [Fleet] = []

    func seed(_ address: ShipAddress) { saved.board(address) }
    func load() -> Fleet { saved }
    func save(_ fleet: Fleet) {
        saves.append(fleet)
        saved = fleet
    }
}

private final class TestClock: @unchecked Sendable {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
}

@MainActor
private final class HeldWipes: WebStoring {
    let space = WebSpace(name: UUID().uuidString)
    let entered = ContextGate()
    let release = ContextGate()
    private(set) var wiped: [ShipKey] = []

    func harbor(for ship: ShipKey) -> WebHarbor { space.harbor(for: ship) }

    func wipe(_ ship: ShipKey) async {
        await entered.open()
        try? await release.wait()
        await space.wipe(ship)
        wiped.append(ship)
    }
}

private final class ScriptedShip: ShipSession, @unchecked Sendable {
    var returnsAuth = false
    var loginError: Error?
    var shipValue: Ship?
    let scopedAccess = ContextShip(manifest: nil)
    var rows: [Charge] = []
    var chargesError: Error?
    var holdCharges = false
    let chargesEntered = ContextGate()
    let releaseCharges = ContextGate()
    var eventName = "ship"
    var events = ShipEvents()
    var beforeLogin: (@MainActor @Sendable () async -> Void)?

    func access() -> any ShipAccess { scopedAccess }
    func close() async throws {
        try await scopedAccess.close()
        events.append("\(eventName).close")
    }
    private let lock = NSLock()
    private var started: Set<String> = []
    private var enteredWaiters: [String: [CheckedContinuation<Void, Never>]] = [:]
    private var pending: [String: [CheckedContinuation<NativeManifest?, Error>]] = [:]

    func login(code: String) async throws {
        await beforeLogin?()
        events.append("\(eventName).login")
        if let loginError { throw loginError }
    }

    var ship: Ship? {
        get async { shipValue }
    }

    func charges() async throws -> [Charge] {
        if holdCharges {
            await chargesEntered.open()
            try await releaseCharges.wait()
        }
        if let chargesError { throw chargesError }
        return rows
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
        returnsAuth ? Urbauth(name: "urbauth-~sampel-palnet", value: "test-cookie") : nil
    }

    func hasEntered(_ desk: String) -> Bool {
        lock.withLock { started.contains(desk) }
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
        started.remove(desk)
        return pending.removeValue(forKey: desk) ?? []
    }
}

private final class ShipEvents: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []

    func append(_ event: String) { lock.withLock { values.append(event) } }
    var recorded: [String] { lock.withLock { values } }
}
