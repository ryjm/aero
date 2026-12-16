import AeroKit
import Observation
import os
import Security
import SwiftUI
@preconcurrency import WebKit

protocol NativeScreen: NativeModule {
    @MainActor func makeView(_ context: NativeContext) -> AnyView
}

struct NativeSibling: Sendable {
    let charge: Charge
    let module: any NativeModule
}

@MainActor @Observable
final class NativeSiblings {
    private(set) var entries: [NativeSibling] = []
    private(set) var loaded = false

    func complete(_ entries: [NativeSibling]) {
        self.entries = entries
        loaded = true
    }
}

func resolveNativeSiblings(rows: [Charge], excluding opened: Charge, session: any ShipSession, registry: NativeRegistry) async -> [NativeSibling] {
    guard let base = URL(string: "https://localhost") else { return [] }
    var seen: Set<Term> = [opened.desk]
    let candidates = rows.filter { seen.insert($0.desk).inserted && $0.pageURL(on: base) != nil }
    return await withTaskGroup(of: NativeSibling?.self) { group in
        var next = candidates.makeIterator()
        func enqueue(_ charge: Charge) {
            group.addTask {
                guard !Task.isCancelled else { return nil }
                let manifest = try? await session.nativeManifest(for: charge)
                guard !Task.isCancelled, let module = registry.resolve(charge: charge, manifest: manifest) else { return nil }
                return NativeSibling(charge: charge, module: module)
            }
        }
        for _ in 0..<3 {
            if !Task.isCancelled, let charge = next.next() { enqueue(charge) }
        }
        var entries: [NativeSibling] = []
        for await entry in group {
            if let entry { entries.append(entry) }
            if !Task.isCancelled, let charge = next.next() { enqueue(charge) }
        }
        return entries.sorted { $0.charge.desk.value < $1.charge.desk.value }
    }
}

/// A hidden page can use the ship's web session only while the native module that requested it is current.
@MainActor
struct NativeWebPage {
    let isCurrent: @MainActor () -> Bool
    let makePage: @MainActor () async -> (any NativePageSession)?
}

@MainActor
protocol NativePageSession: AnyObject {
    func load(_ html: String, section: Term) async -> Bool
    func evaluate(_ script: String) async throws -> Any?
    func close()
}

@MainActor
private final class ShellPageSession: NSObject, NativePageSession, WKNavigationDelegate {
    private var view: WKWebView?
    private let baseURL: URL
    private let isCurrent: @MainActor () -> Bool
    private var loading: CheckedContinuation<Bool, Never>?

    init(view: WKWebView, baseURL: URL, isCurrent: @escaping @MainActor () -> Bool) {
        self.view = view
        self.baseURL = baseURL
        self.isCurrent = isCurrent
        super.init()
        view.navigationDelegate = self
    }

    func load(_ html: String, section: Term) async -> Bool {
        guard isCurrent(), let view, loading == nil else { return false }
        return await withCheckedContinuation { continuation in
            loading = continuation
            if view.loadHTMLString(html, baseURL: baseURL.appending(path: section.value)) == nil { close() }
        }
    }

    func evaluate(_ script: String) async throws -> Any? {
        guard isCurrent(), let view else { throw CancellationError() }
        let result = try await view.callAsyncJavaScript(script, contentWorld: .page)
        guard isCurrent(), self.view === view else { throw CancellationError() }
        return result
    }

    func close() {
        guard let view else { return }
        self.view = nil
        view.navigationDelegate = nil
        view.stopLoading()
        // Replace the document to terminate its worker and outstanding fetches.
        view.loadHTMLString("", baseURL: nil)
        loading?.resume(returning: false)
        loading = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard view === webView else { return }
        loading?.resume(returning: isCurrent())
        loading = nil
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { close() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { close() }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { close() }
}

@MainActor
struct NativeContext {
    let id = UUID()
    let charge: Charge
    let ship: Ship
    let access: any ShipAccess
    let siblings: NativeSiblings
    let selectCharge: @MainActor (Charge) -> Void
    let webPage: NativeWebPage
    private let requestWeb: @MainActor (ShipPath?, @escaping @MainActor () -> Bool) async -> Void

    func openWeb() async { await requestWeb(nil, { true }) }

    /// Asks for one of the charge's own web pages, such as Settings, while this screen and its scope
    /// stay usable. The page replaces the screen only if the request is not cancelled and `wanted`
    /// still holds in the main-actor turn that publishes it; otherwise nothing changes.
    func openWebPage(_ section: ShipPath, while wanted: @escaping @MainActor () -> Bool = { true }) async {
        await requestWeb(section, wanted)
    }

    fileprivate init(charge: Charge, ship: Ship, access: any ShipAccess, siblings: NativeSiblings, selectCharge: @escaping @MainActor (Charge) -> Void, webPage: NativeWebPage, requestWeb: @escaping @MainActor (ShipPath?, @escaping @MainActor () -> Bool) async -> Void) {
        self.charge = charge
        self.ship = ship
        self.access = access
        self.siblings = siblings
        self.selectCharge = selectCharge
        self.webPage = webPage
        self.requestWeb = requestWeb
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

@MainActor
@Observable
final class ShipShell {
    private(set) var connection = Connection.signedOut
    private(set) var opened: Opened?
    private(set) var openedCharge: Charge?
    private let registry: NativeRegistry
    private let codes: any CodeStoring
    private let fleetStore: any FleetStoring
    private let makeSession: @Sendable (URL) -> any ShipSession
    private let web: any WebStoring
    private let now: () -> Date
    private var session: (any ShipSession)?
    private var sessionAddress: ShipAddress?
    @ObservationIgnored private var harbor: WebHarbor?
    private var openToken: UUID?
    private var displayedToken: UUID?
    private var scope: ModuleScope?
    private var teardown: Task<Void, Never>?
    @ObservationIgnored private(set) var discovery: (token: UUID, task: Task<Void, Never>)?
    private var disconnecting = false
    private var connectToken: UUID?
    private var lastListed: Date?
    private var refreshing = false

    init(
        registry: NativeRegistry,
        codes: any CodeStoring,
        fleet: any FleetStoring,
        web: any WebStoring = WebSpace(),
        now: @escaping () -> Date = Date.init,
        makeSession: @escaping @Sendable (URL) -> any ShipSession = { LiveShip(AeroSession(shipURL: $0)) }
    ) {
        self.registry = registry
        self.codes = codes
        self.fleetStore = fleet
        self.fleet = fleet.load()
        self.web = web
        self.now = now
        self.makeSession = makeSession
    }

    private(set) var fleet: Fleet = .empty
    private(set) var seerDue: Int?
    private(set) var adding = false

    private var homeScope: ModuleScope?
    private var homeTask: Task<Void, Never>?

    func beginAdding() {
        adding = true
    }

    func cancelAdding() async {
        adding = false
        connectToken = nil
        if disconnecting { return }
        if let key = fleet.active {
            await board(key)
        }
    }

    func board(_ key: ShipKey) async {
        guard !disconnecting, let entry = fleet.ship(key) else { return }
        if fleet.active == key, case .ready = connection {
            await refreshCharges()
            return
        }
        disconnecting = true
        await Trace.span("Leave") { await leave() }
        fleet.board(entry.address)
        if entry.credential == .needsCode { fleet.markNeedsCode(key) }
        fleetStore.save(fleet)
        disconnecting = false
        await restore()
    }

    func reorderDock(_ desks: [String], on key: ShipKey) {
        guard fleet.ship(key) != nil else { return }
        fleet.setDockOrder(desks, for: key)
        fleetStore.save(fleet)
    }

    func forget(_ key: ShipKey) async {
        if fleet.active == key { await disconnect(); return }
        guard !disconnecting, fleet.ship(key) != nil else { return }
        disconnecting = true
        defer { disconnecting = false }
        await web.wipe(key)
        do {
            try codes.delete(account: key.rawValue)
            fleet.forget(key)
            fleetStore.save(fleet)
        } catch {}
    }

    func connect(urlText: String, codeText: String) async {
        guard !disconnecting else { return }
        guard let address = ShipAddress(urlText), let code = AccessCode(codeText) else { return }
        if case .connecting = connection { return }
        let token = UUID()
        connectToken = token
        disconnecting = true
        await leave()
        disconnecting = false
        guard connectToken == token else {
            await restore()
            return
        }
        connection = .connecting(address)
        await authenticate(address: address, code: code, restoring: false)
    }

    func restore() async {
        guard !disconnecting, case .signedOut = connection, let entry = fleet.activeShip else { return }
        guard entry.credential != .needsCode,
              let stored = codes.read(account: entry.id.rawValue), let code = AccessCode(stored) else {
            connection = .failed(entry.address, .rejected)
            return
        }
        connection = .connecting(entry.address)
        await authenticate(address: entry.address, code: code, restoring: true)
    }

    func ownProfile() async -> ContactProfile? {
        guard case .ready = connection, let session,
              let json = try? await session.access().scry(app: Term("contacts"), path: ShipPath("/v1/self")),
              self.session === session else { return nil }
        return GroupsContactsWire.profile(json)
    }

    func open(_ charge: Charge) async {
        guard !disconnecting, case .ready = connection, let session else { return }
        let trace = Trace.signposter.beginInterval("Open", id: Trace.signposter.makeSignpostID())
        let token = UUID()
        let shown = displayedToken
        openToken = token
        defer {
            if openToken == token, displayedToken == shown { openToken = shown }
            if openToken == token, opened == nil { openToken = nil }
            resumeHomeScope()
            Trace.signposter.endInterval("Open", trace)
        }
        let fetched: NativeManifest?? = await Trace.span("Manifest") { try? await session.nativeManifest(for: charge) }
        guard openToken == token, self.session === session, case let .ready(address, ship, _) = connection else { return }
        let manifest: NativeManifest? = fetched ?? nil
        let module = registry.resolve(charge: charge, manifest: manifest)
        switch Destination.choose(charge: charge, module: module, ship: address.url) {
        case let .native(screen):
            await endHomeScope()
            guard openToken == token, self.session === session, case .ready = connection else { return }
            let ended = await endScope()
            guard openToken == token, self.session === session, case .ready = connection else {
                clearIfStillDisplayed(ended)
                return
            }
            let scope = ModuleScope(session.access())
            self.scope = scope
            let siblings = NativeSiblings()
            let workbench = screen as? any WorkbenchModule
            let current: @MainActor () -> Bool = { [weak self] in
                guard let self, !Task.isCancelled, self.openToken == token, self.displayedToken == token,
                      self.scope === scope, self.session === session, case let .ready(active, _, _) = self.connection else { return false }
                return active == address
            }
            let webPage = NativeWebPage(isCurrent: current) { [weak self] in
                guard let self, current(), let auth = await session.urbauth(), current() else { return nil }
                let harbor = self.harbor ?? self.web.harbor(for: ShipKey(address))
                self.harbor = harbor
                guard let baseURL = charge.pageURL(on: address.url),
                      let seed = await harbor.seed(url: baseURL, auth: auth), current() else { return nil }
                let configuration = WKWebViewConfiguration()
                configuration.websiteDataStore = seed.store
                return ShellPageSession(view: WKWebView(frame: .zero, configuration: configuration), baseURL: baseURL, isCurrent: current)
            }
            let context = NativeContext(charge: charge, ship: ship, access: scope, siblings: siblings, selectCharge: { [weak self] selected in
                guard let self, self.displayedToken == token, self.session === session,
                      self.scope === scope, case .ready = self.connection else { return }
                guard selected == charge || workbench.map({ workbenchEntries(opened: charge, module: $0, siblings: siblings.entries)
                    .contains { $0.charge == selected } }) == true else { return }
                self.openedCharge = selected
            }, webPage: webPage) { [weak self] section, wanted in
                guard let self, section?.knots.contains(where: { $0 == "." || $0 == ".." }) != true else { return }
                guard self.openToken == token, self.scope === scope, self.session === session,
                      case .ready = self.connection, let selected = self.openedCharge else { return }
                if let section {
                    // A page the screen asked for, such as Settings: the screen and its scope stay
                    // usable while the page is prepared, and a withdrawn request publishes nothing.
                    guard case let .web(page) = Destination.choose(charge: selected, module: nil, ship: address.url) else { return }
                    let destination = section.knots.reduce(page) { $0.appendingPathComponent($1, isDirectory: false) }
                    await self.openWeb(page: destination, charge: selected, session: session, token: token, from: scope, while: wanted)
                    return
                }
                let ended = await self.endScope()
                defer {
                    self.clearIfStillDisplayed(ended)
                    self.resumeHomeScope()
                }
                guard self.openToken == token, self.session === session, case .ready = self.connection else { return }
                guard case let .web(page) = Destination.choose(charge: selected, module: nil, ship: address.url) else { return }
                await self.openWeb(page: page, charge: selected, session: session, token: token)
            }
            opened = .native(screen, context)
            openedCharge = charge
            displayedToken = token
            if workbench != nil {
                let rows: [Charge]
                if case let .ready(_, _, .loaded(loaded)) = connection { rows = loaded }
                else { rows = [] }
                discovery = (token, Task { [weak self, registry] in
                    let entries = await resolveNativeSiblings(rows: rows, excluding: charge, session: session, registry: registry)
                    guard let self else { return }
                    defer { if self.discovery?.token == token { self.discovery = nil } }
                    guard !Task.isCancelled, self.session === session, case .ready = self.connection,
                          self.displayedToken == token, self.scope === scope else { return }
                    siblings.complete(entries)
                })
            }
        case let .web(page):
            await openWeb(page: page, charge: charge, session: session, token: token)
        case nil:
            return
        }
    }

    /// With `native`, the request comes from that displayed screen: it is withdrawn when cancelled, when
    /// `wanted` stops holding, or when that screen is no longer displayed.
    ///
    /// The last validity check, publishing the page and detaching the displayed scope share one
    /// main-actor turn, so a withdrawal either lands before it and changes nothing (the screen keeps a
    /// live scope) or after it, when the screen it would have kept is already gone. The old scope's
    /// teardown is joined only once the page is published.
    private func openWeb(page: URL, charge: Charge, session: any ShipSession, token: UUID, from native: ModuleScope? = nil,
                         while wanted: @escaping @MainActor () -> Bool = { true }) async {
        func requested() -> Bool { native.map { wanted() && !Task.isCancelled && self.scope === $0 } ?? true }
        guard let auth = await session.urbauth() else { return }
        guard requested(), openToken == token, self.session === session, case let .ready(address, _, _) = connection else { return }
        let harbor = harbor ?? web.harbor(for: ShipKey(address))
        self.harbor = harbor
        guard let seed = await Trace.span("Seed", { await harbor.seed(url: page, auth: auth) }) else { return }
        guard requested(), openToken == token, self.session === session, case .ready = connection else { return }
        await Trace.span("Unwatch") { await endHomeScope() }
        guard requested(), openToken == token, self.session === session, case .ready = connection else { return }
        detachScope()
        opened = .web(seed)
        openedCharge = charge
        displayedToken = seed.token
        await teardown?.value
    }

    /// Takes the displayed scope out of service in the caller's turn; its subscriptions end after any
    /// earlier teardown. Returns the display that scope belonged to.
    @discardableResult private func detachScope() -> UUID? {
        discovery?.task.cancel()
        discovery = nil
        guard let scope else { return nil }
        self.scope = nil
        let previous = teardown
        teardown = Task {
            await previous?.value
            await scope.end()
        }
        return displayedToken
    }

    private func endScope() async -> UUID? {
        let endedDisplay = detachScope()
        await teardown?.value
        return endedDisplay
    }

    private func clearIfStillDisplayed(_ ended: UUID?) {
        guard let ended, displayedToken == ended else { return }
        opened = nil
        openedCharge = nil
        displayedToken = nil
        if openToken == ended { openToken = nil }
    }

    private func resumeHomeScope() {
        guard let session, opened == nil, openToken == nil else { return }
        Task { await startHomeScope(session) }
    }

    private func leave() async {
        openToken = nil
        let old = session
        session = nil
        sessionAddress = nil
        harbor = nil
        _ = await endScope()
        await endHomeScope()
        try? await old?.close()
        opened = nil
        openedCharge = nil
        displayedToken = nil
        seerDue = nil
        lastListed = nil
        connection = .signedOut
    }

    func disconnect() async {
        guard !disconnecting, let entry = fleet.activeShip else { return }
        disconnecting = true
        await leave()
        await web.wipe(entry.id)
        do {
            try codes.delete(account: entry.id.rawValue)
            fleet.forget(entry.id)
            fleetStore.save(fleet)
        } catch {
            connection = .failed(entry.address, .storage)
            disconnecting = false
            return
        }
        disconnecting = false
        await restore()
    }

    func closeOpened() async {
        let closingDisplay = displayedToken
        openToken = nil
        let ended = await endScope()
        clearIfStillDisplayed(ended)
        guard displayedToken == closingDisplay || displayedToken == nil else { return }
        opened = nil
        openedCharge = nil
        displayedToken = nil
        if let session { await startHomeScope(session) }
    }

    private func authenticate(address: ShipAddress, code: AccessCode, restoring: Bool) async {
        let session = session(for: address)
        let listed = await Trace.span("Board") { await signIn(session, address: address, code: code, restoring: restoring) }
        if listed { await startHomeScope(session) }
    }

    private func signIn(_ session: any ShipSession, address: ShipAddress, code: AccessCode, restoring: Bool) async -> Bool {
        do {
            try await session.login(code: code.text)
            guard self.session === session else { return false }
            let authenticatedShip = await session.ship
            guard self.session === session else { return false }
            guard let ship = authenticatedShip else {
                connection = transition(connection, .rejected(.unreachable))
                return false
            }
            if !restoring {
                try remember(address: address, code: code)
            }
            connection = transition(connection, .accepted(ship))
            guard case .ready = connection else { return false }
            if !restoring { adding = false }
            return await loadCharges(session)
        } catch {
            guard self.session === session else { return false }
            let failure = Self.failure(for: error)
            if restoring, failure == .rejected {
                do {
                    try codes.delete(account: address.url.absoluteString)
                    fleet.markNeedsCode(ShipKey(address))
                    fleetStore.save(fleet)
                } catch {
                    connection = .failed(address, .storage)
                    return false
                }
            }
            connection = transition(connection, .rejected(failure))
            return false
        }
    }

    private func loadCharges(_ session: any ShipSession) async -> Bool {
        do {
            let rows = registry.labeled(try await session.charges())
            guard self.session === session else { return false }
            connection = transition(connection, .listed(rows))
            lastListed = now()
            recordGlance()
            return true
        } catch {
            guard self.session === session else { return false }
            connection = transition(connection, .listFailed)
            return false
        }
    }

    func foregrounded() async {
        if let lastListed, now().timeIntervalSince(lastListed) < 30 { return }
        await refreshCharges()
    }

    func refreshCharges() async {
        guard !refreshing, !disconnecting, opened == nil, openToken == nil, let session,
              case let .ready(address, ship, list) = connection, list != .loading else { return }
        let token = connectToken
        refreshing = true
        defer { refreshing = false }
        guard let fetched = try? await session.charges() else { return }
        guard self.session === session, !disconnecting, connectToken == token, opened == nil, openToken == nil,
              case let .ready(currentAddress, currentShip, current) = connection,
              currentAddress == address, currentShip == ship, current != .loading else { return }
        connection = .ready(address, ship, .loaded(registry.labeled(fetched)))
        lastListed = now()
        recordGlance()
    }

    private func endHomeScope() async {
        homeTask?.cancel()
        homeTask = nil
        if let homeScope {
            self.homeScope = nil
            let ending = Task { await homeScope.end() }
            let previous = teardown
            teardown = Task {
                await previous?.value
                await ending.value
            }
            await ending.value
        }
    }

    private func startHomeScope(_ session: any ShipSession) async {
        guard self.session === session, opened == nil, openToken == nil, homeScope == nil,
              case let .ready(_, _, .loaded(rows)) = connection,
              let charge = rows.first(where: { $0.desk.value == "seer" }) else { return }
        let fetched: NativeManifest?? = try? await session.nativeManifest(for: charge)
        guard self.session === session, opened == nil, openToken == nil, homeScope == nil,
              let manifest = fetched ?? nil,
              let module = registry.resolve(charge: charge, manifest: manifest),
              module.id.value == "seer" else { return }
        let scope = ModuleScope(session.access())
        homeScope = scope
        homeTask = Task { [weak self] in
            do {
                let subscription = try await scope.subscribe(app: Term("seer"), path: ShipPath("/seertile"), ship: nil)
                for try await event in subscription.events {
                    guard !Task.isCancelled, let self, self.session === session, self.homeScope === scope else { return }
                    guard case .fact = event, let tile = try? SeerTile(event) else { continue }
                    if tile.review != self.seerDue {
                        self.seerDue = tile.review
                        self.recordGlance()
                    } else if self.fleet.activeShip?.lastSeen.map({ self.now().timeIntervalSince($0) >= 60 }) ?? true {
                        self.recordGlance()
                    }
                }
            } catch {}
        }
    }

    private func recordGlance() {
        guard case let .ready(address, ship, .loaded(rows)) = connection,
              fleet.active == ShipKey(address) else { return }
        fleet.record(ShipKey(address), name: ship.name, glance: ShipGlance(apps: rows.count, seerDue: seerDue ?? (rows.contains { $0.desk.value == "seer" } ? fleet.ship(ShipKey(address))?.glance?.seerDue : nil)), at: now())
        fleetStore.save(fleet)
    }

    private func remember(address: ShipAddress, code: AccessCode) throws {
        try codes.write(account: address.url.absoluteString, code: code.text)
        fleet.board(address)
        fleetStore.save(fleet)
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
