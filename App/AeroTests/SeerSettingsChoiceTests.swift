import AeroKit
import Foundation
import Testing
@testable import Aero

/// The public Settings reads can change while the existing test ship holds the form's epoch read.
private actor SettingsReads: ShipAccess {
    let ship: SeerTestShip
    private var installed: UInt8?
    private var signIn: (phase: String, serial: UInt8)?
    private var unused = ["first"]

    init(_ ship: SeerTestShip) { self.ship = ship }
    func install(_ version: UInt8) { installed = version }
    func challenge(_ phase: String, serial: UInt8) { signIn = (phase, serial) }
    func replaceSources(with ids: [String]) { unused = ids }

    // These timestamps differ by less than Date can represent. They are different desk observations.
    private func stamp(_ serial: UInt8) -> SeerNoun {
        .atom([serial] + [UInt8](repeating: 0, count: 7) + [0x80, 0x0d, 0x9e, 0xce, 0x0c, 0, 0, 0x80])
    }

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse {
        let noun: SeerNoun
        switch (request, route.target) {
        case (.get, "/~/scry/seer/accounts.noun"):
            noun = installed.map { version in
                let row = SeerNoun.tuple([.cord("api-key"), .null, .null, .null, stamp(version), .number(1), .null, .number(1)])
                return .cell(.cell(.cord("claude"), row), .cell(.null, .null))
            } ?? .null
        case (.get, "/~/scry/seer/logins.noun"):
            noun = signIn.map { login in
                let id = SeerNoun.cord("login-claude")
                let row = SeerNoun.tuple([id, .cord("claude"), .cord(login.phase), .null, .null, .null, .null, .null, .null, .null,
                                          .null, .null, .null, .number(1), stamp(login.serial), stamp(login.serial)])
                return .cell(.cell(id, row), .cell(.null, .null))
            } ?? .null
        default: return try await ship.request(request, route: route)
        }
        return ShipResponse(status: 200, contentType: "application/x-urb-jam", body: Data(noun.jam()))
    }

    func fetchJSON(path: ShipPath) async throws -> JSONValue {
        if path.wire == "/~/scry/seer/agent-context.json", case var .object(context) = try await ship.fetchJSON(path: path) {
            let rows: [JSONValue] = SeerProvider.allCases.map { provider in
                .object(["provider": .string(provider.rawValue), "signed_in": .bool(provider == .claude && installed != nil),
                         "method": .string("api-key"), "account": .string(""), "expires_at": .null,
                         "renewing": .bool(false), "renewal_error": .string(""), "renewal_terminal": .bool(false)])
            }
            context["status"] = .string("ok")
            context["providers"] = .array(rows)
            return .object(context)
        }
        if path.wire.hasPrefix("/~/scry/seer/agent-read/") {
            for (kind, collection) in [(SeerReadQuery.Kind.context, "contexts"), (.capture, "captures"), (.change, "changes")] {
                if path.wire == (try "/~/scry/seer" + SeerReadQuery(kind: kind).path.wire + ".json") {
                    let rows: [JSONValue] = kind != .context ? [] : unused.map { id in
                        .object(["context_id": .string(id), "kind": .string("note"), "label": .string(id), "generation": .int(1),
                                 "status": .string("ready"), "active": .bool(true), "scope": .object(["kind": .string("capture"), "id": .string("removed")])])
                    }
                    return .object(["status": .string("ok"), "complete": .bool(true), collection: .array(rows)])
                }
            }
        }
        return try await ship.fetchJSON(path: path)
    }

    func scry(app: Term, path: ShipPath) async throws -> JSONValue { try await ship.scry(app: app, path: path) }
    func subscribe(app: Term, path: ShipPath, ship owner: Ship?) async throws -> Subscription {
        try await ship.subscribe(app: app, path: path, ship: owner)
    }
    func unsubscribe(_ subscription: Subscription) async throws { try await ship.unsubscribe(subscription) }
}

@MainActor private func settingsRig() throws -> (SeerStore, SettingsReads, SeerTestShip) {
    let root = try seerFixture("stacks-synthetic.json")
    let owner = try SeerCursor(root).field("pubs").field("practice").field("info").field("owner").string()
    let ship = try SeerTestShip(stacks: root), our = try #require(Ship(owner))
    let reads = SettingsReads(ship)
    return (SeerStore(client: SeerClient(access: reads, our: our), openWeb: {}), reads, ship)
}

private enum ProviderForm: CaseIterable, Sendable {
    case start, retry, cancel, exchange, logout, catalog, replace

    var action: SeerSettingsAction {
        switch self {
        case .start: .requestLogin(.claude)
        case .retry: .retryLogin(id: "login-claude")
        case .cancel: .cancelLogin(id: "login-claude")
        case .exchange: .submitLoginCode(id: "login-claude", code: "")
        case .logout: .requestLogout(.claude)
        case .catalog: .refreshCatalog(.claude)
        case .replace: .importAccount(.claude, credentials: "")
        }
    }

    func install(in reads: SettingsReads, serial: UInt8) async {
        switch self {
        case .retry: await reads.challenge("failed", serial: serial)
        case .exchange, .cancel: await reads.challenge("challenge", serial: serial)
        case .start, .logout, .catalog, .replace: await reads.install(serial)
        }
    }
}

@Test(arguments: ProviderForm.allCases) @MainActor private func seerSettingsSendsNothingForAReplacedAccountOrLogin(_ form: ProviderForm) async throws {
    let (store, reads, ship) = try settingsRig()
    await form.install(in: reads, serial: 1)
    let page = await SeerSettingsProviders.read(store.client)
    let original = try #require(page.choice(.claude))
    await ship.holdNext(.epoch)
    let command = try #require(store.submit(form.action, for: .account(original)))
    await ship.waitUntilHeld(.epoch)
    await form.install(in: reads, serial: 2)
    await ship.release(.epoch)
    if case .notSent = await command.value {} else { Issue.record("The previous row authorized a form for its replacement") }
    #expect(await ship.posts.isEmpty)
    #expect(await ship.receiptQueries.isEmpty)

    let replacement = await SeerSettingsProviders.read(store.client)
    let current = try #require(replacement.choice(.claude))
    #expect(page.accounts == replacement.accounts)
    // The replacement keeps even the original login's ID, status and attempt number.
    #expect(original.login?.attempt == current.login?.attempt)
    await ship.drop(.htmlWithoutReceipt)
    let next = try #require(store.submit(form.action, for: .account(current)))
    _ = await next.value
    #expect(await ship.posts.map(\.route) == [form.action.route])
}

@Test @MainActor func seerRetirementNeverMovesTheConsentToANewEpoch() async throws {
    let (store, _, ship) = try settingsRig()
    let consent = try await store.client.currentEpoch()
    await ship.holdNext(.epoch)
    let clear = try #require(store.submit(.retireOperationEpoch, for: .history(consent)))
    await ship.waitUntilHeld(.epoch)
    let newer = try #require(SeerEpoch("~2027.2.1"))
    await ship.retire(to: newer.rawValue)
    await ship.release(.epoch)
    if case .notSent = await clear.value {} else { Issue.record("Consent cleared the replacement history") }
    #expect(await ship.posts.isEmpty)
    #expect(await ship.epoch == newer.rawValue)
    let fresh = try #require(store.submit(.retireOperationEpoch, for: .history(newer)))
    if case .confirmed = await fresh.value {} else { Issue.record("Fresh consent did not clear the selected epoch") }
    #expect(await ship.posts.map { $0.form["idempotency-epoch"] } == [newer.rawValue])
}

@Test @MainActor func seerArchiveRequiresTheUnusedSourcesThatWereShown() async throws {
    let (store, reads, ship) = try settingsRig()
    let epoch = try await store.client.currentEpoch(), library = try await store.client.library()
    let shown = try await SeerSourceInventory.read(store.client).unused(in: library)
    #expect(shown.map(\.id) == ["first"])
    await ship.holdNext(.epoch)
    let archive = try #require(store.submit(.archiveOrphanContexts, for: .unusedSources(epoch, shown)))
    await ship.waitUntilHeld(.epoch)
    await reads.replaceSources(with: ["second"])
    await ship.release(.epoch)
    if case .notSent = await archive.value {} else { Issue.record("Archive acted on a source the page never listed") }
    #expect(await ship.posts.isEmpty)
    let current = try await SeerSourceInventory.read(store.client).unused(in: library)
    #expect(current.map(\.id) == ["second"])
    let next = try #require(store.submit(.archiveOrphanContexts, for: .unusedSources(epoch, current)))
    _ = await next.value
    #expect(await ship.posts.map(\.route) == ["archive-orphan-contexts"])
}

@Test @MainActor func seerSettingsLeavesAnUnsentFormBehindOnBack() async throws {
    let (store, _, ship) = try settingsRig()
    let page = await SeerSettingsProviders.read(store.client)
    let choice = try #require(page.choice(.codex))
    store.mutationFormPresented = true
    await ship.holdNext(.epoch)
    let submission = store.submit(.requestLogin(.codex), for: .account(choice), while: { store.mutationFormPresented })
    let start = try #require(submission)
    await ship.waitUntilHeld(.epoch)
    store.mutationFormPresented = false
    await ship.release(.epoch)
    if case .notSent = await start.value {} else { Issue.record("A departed Settings page started a sign-in") }
    #expect(await ship.posts.isEmpty)
    #expect(await ship.receiptQueries.isEmpty)
}

@Test @MainActor func seerRefusedSettingsFormRequiresAnotherPresentation() async throws {
    let (store, _, ship) = try settingsRig()
    let page = await SeerSettingsProviders.read(store.client)
    let choice = try #require(page.choice(.codex)), revision = store.contentRevision
    func press() -> Task<SeerMutationOutcome, Never>? {
        store.submit(.requestLogin(.codex), for: .account(choice), while: { store.contentRevision == revision })
    }
    await ship.refuse("request-login", status: "blocked", reason: "action-not-applicable")
    let first = try #require(press())
    #expect(press() == nil)
    if case .refused = await first.value {} else { Issue.record("The matching refusal did not settle the start") }
    let second = press()
    _ = await second?.value
    #expect(second == nil)
    #expect(await ship.posts.map(\.route) == ["request-login"])
}

@Test func aSignInPollKeepsWhatIsShownWhenItsReadIsIncomplete() throws {
    let epoch = try #require(SeerEpoch("~2026.11.23")), next = try #require(SeerEpoch("~2026.11.24"))
    func providers(_ epoch: SeerEpoch?, slots: Bool = true, logins: Bool = true) -> SeerSettingsProviders {
        SeerSettingsProviders(epoch: epoch, accounts: epoch == nil ? nil : [:], slots: slots ? [:] : nil, logins: logins ? [] : nil)
    }
    let shown = providers(epoch)
    #expect(SeerSignInPoll(shown: shown, read: providers(epoch)) == .publish)
    #expect(SeerSignInPoll(shown: shown, read: providers(nil)) == .wait)
    #expect(SeerSignInPoll(shown: shown, read: providers(epoch, slots: false)) == .wait)
    #expect(SeerSignInPoll(shown: shown, read: providers(epoch, logins: false)) == .wait)
    #expect(SeerSignInPoll(shown: shown, read: providers(next)) == .reload)
    #expect(SeerSignInPoll(shown: providers(nil), read: providers(epoch)) == .reload)
}
