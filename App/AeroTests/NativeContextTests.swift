import Foundation
import Testing
@preconcurrency import WebKit
@testable import Aero
@testable import AeroKit

@Test @MainActor func nativeReplaceEndsPreviousScope() async throws {
    let h = try await NativeHarness.ready()
    let first = try await h.openNative()
    let watch = try await first.access.subscribe(app: Term("probe"), path: ShipPath("/watch"), ship: nil)
    await h.shell.open(h.charge)
    let second = try h.context()
    #expect(await h.ship.events == ["unsubscribe"])
    await expectEnded(first)
    #expect(try await second.access.fetchJSON(path: ShipPath("/value")) == .null)
    #expect(h.ship.accessCalls.value == 2)
    withExtendedLifetime(watch) {}
    await h.shell.closeOpened()
}

@Test(arguments: [false, true]) @MainActor
func openThatPublishesNothingKeepsCurrentScope(missingAuth: Bool) async throws {
    let h = try await NativeHarness.ready()
    let first = try await h.openNative()
    let watch = try await first.access.subscribe(app: Term("probe"), path: ShipPath("/watch"), ship: nil)
    await h.ship.configureWeb(auth: false)
    let unserved = try #require(Charge(desk: Term("unserved"), json: .object(["title": .string("Unserved")])))
    await h.shell.open(missingAuth ? h.charge : unserved)
    let current = try h.context()
    let currentID = ObjectIdentifier(current.access as AnyObject)
    let firstID = ObjectIdentifier(first.access as AnyObject)
    #expect(currentID == firstID)
    #expect(await h.ship.events == (missingAuth ? ["auth"] : []))
    #expect(try await first.access.fetchJSON(path: ShipPath("/value")) == .null)
    #expect(h.ship.accessCalls.value == 1)
    withExtendedLifetime(watch) {}
    await h.shell.closeOpened()
}

@Test @MainActor func pendingManifestKeepsCurrentScope() async throws {
    let h = try await NativeHarness.ready()
    let first = try await h.openNative()
    let watch = try await first.access.subscribe(app: Term("probe"), path: ShipPath("/watch"), ship: nil)
    await h.ship.holdManifest()
    let replacing = Task { await h.shell.open(h.charge) }
    await h.ship.manifestEntered.wait()
    let current = try h.context()
    let currentID = ObjectIdentifier(current.access as AnyObject)
    let firstID = ObjectIdentifier(first.access as AnyObject)
    #expect(currentID == firstID)
    #expect(await h.ship.events == [])
    await #expect(throws: Never.self) {
        _ = try await first.access.fetchJSON(path: ShipPath("/value"))
    }
    await h.ship.releaseManifest.open()
    await replacing.value
    #expect(await h.ship.events == ["unsubscribe"])
    withExtendedLifetime(watch) {}
    await h.shell.closeOpened()
}

@Test @MainActor func webReplacementEndsScopeOnlyAfterPreparation() async throws {
    let h = try await NativeHarness.ready()
    let first = try await h.openNative()
    let watch = try await first.access.subscribe(app: Term("probe"), path: ShipPath("/watch"), ship: nil)
    await h.ship.configureWeb(auth: true)
    await h.shell.open(h.charge)
    #expect(try h.webSeed().url.absoluteString == "https://ship.example/apps/probe/")
    #expect(await h.ship.events == ["auth", "unsubscribe"])
    await expectEnded(first)
    #expect(h.ship.accessCalls.value == 1)
    withExtendedLifetime(watch) {}
}

@Test @MainActor func closeOpenedEndsScope() async throws {
    let h = try await NativeHarness.ready()
    let context = try await h.openNative()
    let watch = try await context.access.subscribe(app: Term("probe"), path: ShipPath("/watch"), ship: nil)
    await h.shell.closeOpened()
    #expect(h.shell.opened == nil)
    #expect(await h.ship.events == ["unsubscribe"])
    await expectEnded(context)
    withExtendedLifetime(watch) {}
}

@Test @MainActor func disconnectEndsScopeBeforeClosingSession() async throws {
    let h = try await NativeHarness.ready()
    let context = try await h.openNative()
    let watch = try await context.access.subscribe(app: Term("probe"), path: ShipPath("/watch"), ship: nil)
    await h.shell.disconnect()
    #expect(await h.ship.events == ["unsubscribe", "close"])
    #expect(h.shell.opened == nil)
    #expect(h.shell.connection == .signedOut)
    await expectEnded(context)
    await h.shell.disconnect()
    #expect(await h.ship.events == ["unsubscribe", "close"])
    withExtendedLifetime(watch) {}
}

@Test @MainActor func disconnectJoinsReplacementTeardown() async throws {
    let h = try await NativeHarness.ready()
    let context = try await h.openNative()
    let watch = try await context.access.subscribe(app: Term("probe"), path: ShipPath("/watch"), ship: nil)
    await h.ship.holdUnsubscribe()
    let replacing = Task { await h.shell.open(h.charge) }
    await h.ship.unsubscribeEntered.wait()
    let disconnecting = Task { await h.shell.disconnect() }
    await context.openWeb()
    #expect(await h.ship.events == ["unsubscribe-start"])
    await h.ship.releaseUnsubscribe.open()
    await replacing.value
    await disconnecting.value
    #expect(await h.ship.events == ["unsubscribe-start", "unsubscribe", "close"])
    #expect(h.shell.opened == nil)
    withExtendedLifetime(watch) {}
}

@Test @MainActor func openWebEndsScopeAndSeedsSameCharge() async throws {
    let h = try await NativeHarness.ready()
    let context = try await h.openNative()
    #expect(context.charge == h.charge)
    #expect(context.ship == Ship("~sampel-palnet"))
    let watch = try await context.access.subscribe(app: Term("probe"), path: ShipPath("/watch"), ship: nil)
    await context.openWeb()
    let seed = try h.webSeed()
    #expect(seed.url.absoluteString == "https://ship.example/apps/probe/")
    #expect(await h.ship.events == ["unsubscribe", "auth"])
    let cookies = await seed.store.httpCookieStore.allCookies()
    #expect(cookies.contains { $0.name == "urbauth-~sampel-palnet" && $0.value == "test-cookie" })
    await expectEnded(context)
    withExtendedLifetime(watch) {}
}

@Test @MainActor func openWebAfterEndDoesNothing() async throws {
    let h = try await NativeHarness.ready()
    let context = try await h.openNative()
    await context.openWeb()
    let seed = try h.webSeed()
    await context.openWeb()
    #expect(try h.webSeed().token == seed.token)
    #expect(await h.ship.events == ["auth"])
}

@Test @MainActor func openWebAfterTokenMovesDoesNothing() async throws {
    let h = try await NativeHarness.ready()
    let context = try await h.openNative()
    await h.ship.holdManifest()
    let replacing = Task { await h.shell.open(h.charge) }
    await h.ship.manifestEntered.wait()
    await context.openWeb()
    #expect(await h.ship.events == [])
    await h.ship.releaseManifest.open()
    await replacing.value
    let replacement = try h.context()
    await context.openWeb()
    #expect(await h.ship.events == [])
    #expect(try await replacement.access.fetchJSON(path: ShipPath("/value")) == .null)
    await h.shell.closeOpened()
}

@Test @MainActor func openWebAfterCloseDoesNotReopen() async throws {
    let h = try await NativeHarness.ready()
    let context = try await h.openNative()
    await h.shell.closeOpened()
    await context.openWeb()
    #expect(h.shell.opened == nil)
    #expect(await h.ship.events == [])
}

@Test @MainActor func webOpenBuildsNoScope() async throws {
    let h = try await NativeHarness.ready(manifest: nil)
    await h.shell.open(h.charge)
    #expect(try h.webSeed().url == h.charge.pageURL(on: URL(string: "https://ship.example")!))
    #expect(h.ship.accessCalls.value == 0)
    await h.shell.disconnect()
    #expect(await h.ship.events == ["auth", "close"])
}

@Test @MainActor func minimumVersionFailureOpensWeb() async throws {
    let manifest = NativeManifest(module: try ModuleID("probe"), minVersion: try ModuleVersion("2.0.0"))
    let h = try await NativeHarness.ready(manifest: manifest)
    await h.shell.open(h.charge)
    #expect(h.ship.accessCalls.value == 0)
    #expect(try h.webSeed().url.absoluteString == "https://ship.example/apps/probe/")
}

@Test @MainActor func nonScreenModuleOpensWeb() async throws {
    let module = AccessOnlyModule(id: try ModuleID("probe"), version: try ModuleVersion("1.0.0"))
    let h = try await NativeHarness.ready(module: module)
    await h.shell.open(h.charge)
    #expect(try h.webSeed().url.absoluteString == "https://ship.example/apps/probe/")
    #expect(h.ship.accessCalls.value == 0)
}

@Test @MainActor func nativeOpenRequiresReadySession() async throws {
    let h = try NativeHarness()
    await h.shell.open(h.charge)
    #expect(h.shell.opened == nil)
    #expect(h.ship.accessCalls.value == 0)
}

@MainActor private func expectEnded(_ context: NativeContext) async {
    do {
        _ = try await context.access.fetchJSON(path: ShipPath("/value"))
        Issue.record("ended scope admitted a read")
    } catch {
        #expect(error as? AeroError == .closed)
    }
}

@Test @MainActor func pendingOpenWebCannotReplaceNewerNativeOpen() async throws {
    let h = try await NativeHarness.ready()
    let context = try await h.openNative()
    await h.ship.holdAuth()
    let fallback = Task { await context.openWeb() }
    await h.ship.authEntered.wait()
    await h.shell.open(h.charge)
    let replacement = try h.context()
    await h.ship.releaseAuth.open()
    await fallback.value
    _ = try h.context()
    #expect(try await replacement.access.fetchJSON(path: ShipPath("/value")) == .null)
    #expect(h.ship.accessCalls.value == 2)
    await h.shell.closeOpened()
}

private struct AccessOnlyModule: NativeModule {
    let id: ModuleID
    let version: ModuleVersion
}

@MainActor struct NativeHarness {
    let shell: ShipShell
    let ship: ContextShip
    let charge: Charge

    init(module: (any NativeModule)? = nil, manifest: NativeManifest? = NativeManifest(module: try! ModuleID("probe"), minVersion: try! ModuleVersion("1.0.0"))) throws {
        let probe = ProbeScreen(id: try ModuleID("probe"), version: try ModuleVersion("1.0.0"))
        ship = ContextShip(manifest: manifest)
        let ship = ship
        shell = ShipShell(registry: try NativeRegistry([module ?? probe]), codes: ContextCodes(), addresses: ContextAddresses(), makeSession: { _ in ship })
        let raw = #"{"initial":{"probe":{"title":"Probe","info":"","color":"0x0","href":{"glob":{"base":"probe","glob-reference":{"hash":"0v1","location":{"http":"https://example.com"}}}},"image":null,"version":"1.0.0","license":"MIT","website":"https://example.com","chad":{"glob":null}}}}"#
        let parsed = try charges(in: JSONValue.parse(Data(raw.utf8)))
        charge = try #require(parsed.first)
    }

    static func ready(module: (any NativeModule)? = nil, manifest: NativeManifest? = NativeManifest(module: try! ModuleID("probe"), minVersion: try! ModuleVersion("1.0.0"))) async throws -> Self {
        let h = try Self(module: module, manifest: manifest)
        await h.shell.connect(urlText: "https://ship.example", codeText: "test-code")
        return h
    }

    func openNative() async throws -> NativeContext {
        await shell.open(charge)
        return try context()
    }

    func context() throws -> NativeContext {
        guard case let .native(_, context) = shell.opened else {
            throw ContextTestError.notNative
        }
        return context
    }

    func webSeed() throws -> WebSeed {
        guard case let .web(seed) = shell.opened else { throw ContextTestError.notWeb }
        return seed
    }
}

private enum ContextTestError: Error { case notNative, notWeb }

actor ContextGate {
    private var opened = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if opened { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        opened = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending { waiter.resume() }
    }
}

final class AccessCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}

actor ContextShip: ShipSession, ShipAccess {
    nonisolated let accessCalls = AccessCounter()
    let unsubscribeEntered = ContextGate()
    let releaseUnsubscribe = ContextGate()
    let manifestEntered = ContextGate()
    let releaseManifest = ContextGate()
    let authEntered = ContextGate()
    let releaseAuth = ContextGate()
    private var manifest: NativeManifest?
    private var returnsAuth = true
    private var blockUnsubscribe = false
    private var blockManifest = false
    private var blockAuth = false
    private var streams: [UUID: AsyncThrowingStream<ChannelEvent, Error>.Continuation] = [:]
    private(set) var events: [String] = []

    init(manifest: NativeManifest?) { self.manifest = manifest }
    var ship: Ship? { Ship("~sampel-palnet") }
    func login(code: String) async throws {}
    func charges() async throws -> [Charge] { [] }
    nonisolated func access() -> any ShipAccess {
        accessCalls.increment()
        return self
    }
    func close() async throws { events.append("close") }
    func holdUnsubscribe() { blockUnsubscribe = true }
    func holdManifest() { blockManifest = true }
    func holdAuth() { blockAuth = true }
    func configureWeb(auth: Bool) {
        manifest = nil
        returnsAuth = auth
    }
    func nativeManifest(for charge: Charge) async throws -> NativeManifest? {
        if blockManifest {
            await manifestEntered.open()
            await releaseManifest.wait()
        }
        return manifest
    }
    func urbauth() async -> Urbauth? {
        events.append("auth")
        if blockAuth {
            await authEntered.open()
            await releaseAuth.wait()
        }
        guard returnsAuth else { return nil }
        return Urbauth(name: "urbauth-~sampel-palnet", value: "test-cookie")
    }
    func scry(app: Term, path: ShipPath) async throws -> JSONValue { .null }
    func fetchJSON(path: ShipPath) async throws -> JSONValue { .null }
    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription {
        let token = UUID()
        let (stream, continuation) = AsyncThrowingStream<ChannelEvent, Error>.makeStream()
        streams[token] = continuation
        return Subscription(events: stream, token: token)
    }
    func unsubscribe(_ subscription: Subscription) async throws {
        if blockUnsubscribe {
            events.append("unsubscribe-start")
            await unsubscribeEntered.open()
            await releaseUnsubscribe.wait()
        }
        events.append("unsubscribe")
        streams.removeValue(forKey: subscription.token)?.finish()
    }
}

private struct ContextCodes: CodeStoring {
    func read(account: String) -> String? { nil }
    func write(account: String, code: String) throws {}
    func delete(account: String) throws {}
}

private struct ContextAddresses: AddressStoring {
    func load() -> ShipAddress? { nil }
    func save(_ address: ShipAddress) {}
    func delete() {}
}
