import Foundation
import Testing
@testable import Aero
@testable import AeroKit

private func ringCharge(_ desk: String, served: Bool = true, version: String? = nil) throws -> Charge {
    var fields: [String: JSONValue] = [
        "title": .string(desk), "href": .object(["site": .string("/custom/\(desk)")]),
        "chad": .object([served ? "site" : "install": .null])
    ]
    if let version { fields["version"] = .string(version) }
    return try #require(Charge(desk: Term(desk), json: .object(fields)))
}

private func ringManifest(_ module: String, version: String = "1.0.0") throws -> NativeManifest {
    NativeManifest(module: try ModuleID(module), minVersion: try ModuleVersion(version))
}

private func ringRegistry() throws -> NativeRegistry {
    try NativeRegistry([try ObeliskModule(), try GraphVizModule(), try HeathcliffModule(), try SeerModule()])
}

private actor RingShip: ShipSession, ShipAccess {
    let backend = ContextShip(manifest: nil)
    let rows: [Charge]
    let manifests: [String: NativeManifest]
    let failures: Set<String>
    private(set) var gates: [String: ContextGate]
    let returnsLate: Bool
    private(set) var requests: [String: Int] = [:]
    private(set) var active = 0
    private(set) var peak = 0
    private(set) var paths: [String] = []
    private var arrivals: [(Int, ContextGate)] = []

    init(rows: [Charge], manifests: [String: NativeManifest], failures: Set<String> = [], gated: [String] = [], returnsLate: Bool = false) {
        self.rows = rows
        self.manifests = manifests
        self.failures = failures
        gates = Dictionary(uniqueKeysWithValues: gated.map { ($0, ContextGate()) })
        self.returnsLate = returnsLate
    }

    var ship: Ship? { Ship("~zod") }
    func login(code: String) async throws {}
    func charges() async throws -> [Charge] { rows }
    nonisolated func access() -> any ShipAccess { self }
    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse {
        paths.append(route.target)
        return WorkbenchTestAccess.json(#"{"ok":true,"entries":[]}"#)
    }
    func scry(app: Term, path: ShipPath) async throws -> JSONValue { try await backend.scry(app: app, path: path) }
    func fetchJSON(path: ShipPath) async throws -> JSONValue { try await backend.fetchJSON(path: path) }
    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription {
        try await backend.subscribe(app: app, path: path, ship: ship)
    }
    func unsubscribe(_ subscription: Subscription) async throws { try await backend.unsubscribe(subscription) }
    func close() async throws { try await backend.close() }
    func urbauth() async -> Urbauth? { await backend.urbauth() }

    func nativeManifest(for charge: Charge) async throws -> NativeManifest? {
        let desk = charge.desk.value
        let gate = gates[desk]
        requests[desk, default: 0] += 1
        active += 1
        peak = max(peak, active)
        defer { active -= 1 }
        let count = requests.values.reduce(0, +)
        let ready = arrivals.filter { count >= $0.0 }
        arrivals.removeAll { count >= $0.0 }
        for (_, gate) in ready { await gate.open() }
        if let gate {
            if returnsLate { try await Task { try await gate.wait() }.value }
            else { try await gate.wait() }
        }
        if failures.contains(desk) { throw AeroError.closed }
        return manifests[desk]
    }

    func waitForRequests(_ count: Int) async throws {
        if requests.values.reduce(0, +) >= count { return }
        let gate = ContextGate()
        arrivals.append((count, gate))
        try await gate.wait()
    }

    func hold(_ desk: String) { gates[desk] = ContextGate() }
    func release(_ desk: String) async { await gates[desk]?.open() }
    func releaseAll() async { for gate in gates.values { await gate.open() } }
}

private struct RingCodes: CodeStoring {
    func read(account: String) -> String? { "test-code" }
    func write(account: String, code: String) throws {}
    func delete(account: String) throws {}
}

private struct RingFleet: FleetStoring {
    let fleet: Fleet
    func load() -> Fleet { fleet }
    func save(_ fleet: Fleet) {}
}

@MainActor
private struct RingHarness {
    let shell: ShipShell
    let ship: RingShip
    let opened: Charge
    let sibling: Charge
    let other: ShipAddress

    init(gated: Bool = false, returnsLate: Bool = false, throwingSibling: Bool = false) throws {
        opened = try ringCharge("obelisk")
        sibling = try ringCharge("graph-viz")
        other = try #require(ShipAddress("https://other.example"))
        var fleet = Fleet.empty
        fleet.board(other)
        ship = RingShip(rows: [opened, sibling], manifests: [
            "obelisk": try ringManifest("obelisk"), "graph-viz": try ringManifest("graph-viz")
        ], gated: gated ? ["graph-viz"] : [], returnsLate: returnsLate)
        let ship = ship
        let registry = throwingSibling
            ? try NativeRegistry([try ObeliskModule(), try ThrowingRingModule()])
            : try ringRegistry()
        shell = ShipShell(registry: registry, codes: RingCodes(), fleet: RingFleet(fleet: fleet), makeSession: { _ in ship })
    }

    func open() async throws -> NativeContext {
        await shell.connect(urlText: "https://ship.example", codeText: "test-code")
        await shell.open(opened)
        return try context()
    }

    func context() throws -> NativeContext {
        guard case let .native(_, context) = shell.opened else { throw AeroError.closed }
        return context
    }

    func finishDiscovery() async { await shell.discovery?.task.value }
}

@Test(.timeLimit(.minutes(1)))
func siblingDiscoveryResolvesInstalledChargesAndSkipsOpenedAndUnservedCharges() async throws {
    let opened = try ringCharge("obelisk")
    let alias = try ringCharge("other-graph")
    let heath = try ringCharge("heathcliff")
    let hidden = try ringCharge("hidden", served: false)
    let ship = RingShip(rows: [], manifests: [
        "other-graph": try ringManifest("graph-viz"), "heathcliff": try ringManifest("heathcliff")
    ])
    let result = await resolveNativeSiblings(rows: [opened, alias, hidden, alias, heath], excluding: opened, session: ship, registry: try ringRegistry())
    #expect(result.map(\.charge) == [heath, alias])
    #expect(result.map { $0.module.id.value } == ["heathcliff", "graph-viz"])
    #expect(await ship.requests == ["other-graph": 1, "heathcliff": 1])
}

@Test(.timeLimit(.minutes(1)))
func siblingDiscoveryExcludesMissingFailedNewerAndUnknownManifests() async throws {
    let desks = ["missing", "failed", "newer", "unknown", "healthy"]
    let rows = try desks.map { try ringCharge($0) }
    let manifests = ["newer": try ringManifest("graph-viz", version: "2.0.0"),
                     "unknown": try ringManifest("unknown"), "healthy": try ringManifest("graph-viz")]
    let ship = RingShip(rows: rows, manifests: manifests, failures: ["failed"])
    let result = await resolveNativeSiblings(rows: rows, excluding: try ringCharge("obelisk"), session: ship, registry: try ringRegistry())
    #expect(result.map(\.charge) == [rows[4]])
    #expect(result.first?.module is GraphVizModule)
    #expect(await ship.requests.count == desks.count)
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true])
func siblingDiscoveryResolvesBuiltInGroupsWithoutManifest(failing: Bool) async throws {
    let current = try ringCharge("groups", version: "12.5.0")
    let ship = RingShip(rows: [current], manifests: [:], failures: failing ? ["groups"] : [])
    let result = await resolveNativeSiblings(rows: [current], excluding: try ringCharge("obelisk"), session: ship, registry: try aeroRegistry())
    #expect(result.map(\.charge) == [current])
    #expect(result.first?.module is GroupsModule)
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true])
func siblingDiscoverySkipsOldGroupsWithoutManifest(failing: Bool) async throws {
    let old = try ringCharge("groups", version: "11.4.0")
    let ship = RingShip(rows: [old], manifests: [:], failures: failing ? ["groups"] : [])
    let result = await resolveNativeSiblings(rows: [old], excluding: try ringCharge("obelisk"), session: ship, registry: try aeroRegistry())
    #expect(result.isEmpty)
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true])
func siblingDiscoveryBoundsConcurrentRequests(cancel: Bool) async throws {
    let desks = ["a", "b", "c", "d", "e"]
    let rows = try desks.map { try ringCharge($0) }
    let manifests = try Dictionary(uniqueKeysWithValues: desks.map { ($0, try ringManifest("graph-viz")) })
    let ship = RingShip(rows: rows, manifests: manifests, gated: desks)
    let opened = try ringCharge("obelisk")
    let registry = try ringRegistry()
    let scan = Task { await resolveNativeSiblings(rows: rows, excluding: opened, session: ship, registry: registry) }
    defer { scan.cancel() }
    try await ship.waitForRequests(3)
    #expect(await ship.active == 3)
    #expect(await ship.requests.count == 3)
    if cancel { scan.cancel() }
    else {
        await ship.release("b")
        try await ship.waitForRequests(4)
        #expect(await ship.active == 3)
        #expect(await ship.requests["d"] == 1)
    }
    await ship.releaseAll()
    let results = await scan.value
    #expect(await ship.peak == 3)
    if cancel { #expect(await ship.requests.count == 3) }
    else { #expect(results.map(\.charge) == rows) }
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true]) @MainActor
func nativeWorkbenchDisplaysBeforeSiblingDiscoveryCompletesAndFailedOpenKeepsDiscovery(failFirst: Bool) async throws {
    let h = try RingHarness(gated: true)
    defer { Task { await h.ship.releaseAll() } }
    let context = try await h.open()
    let discovery = try #require(h.shell.discovery?.task)
    try await h.ship.waitForRequests(2)
    #expect(!context.siblings.loaded)
    #expect(context.siblings.entries.isEmpty)
    #expect(h.shell.openedCharge == h.opened)
    let unserved = try ringCharge("unserved", served: false)
    await h.ship.hold("unserved")
    let competing = Task { await h.shell.open(unserved) }
    defer { competing.cancel() }
    try await h.ship.waitForRequests(3)
    #expect(try h.context().id == context.id)
    #expect(try h.context().access as AnyObject === context.access as AnyObject)
    if failFirst {
        await h.ship.release("unserved")
        await competing.value
        #expect(!context.siblings.loaded)
    }
    await h.ship.release("graph-viz")
    await discovery.value
    #expect(context.siblings.loaded)
    #expect(context.siblings.entries.map(\.charge) == [h.sibling])
    await h.ship.release("unserved")
    await competing.value
    #expect(try h.context().id == context.id)
    #expect(try await context.access.fetchJSON(path: ShipPath("/value")) == .null)
    await h.shell.closeOpened()
}

@Test(.timeLimit(.minutes(1)), arguments: ["replacement", "close", "boarding", "disconnect", "fallback"])
@MainActor func lateSiblingDiscoveryCannotChangeAnotherDisplay(action: String) async throws {
    let h = try RingHarness(gated: true, returnsLate: true)
    let context = try await h.open()
    let old = try #require(h.shell.discovery?.task)
    try await h.ship.waitForRequests(2)
    let oldGate = try #require(await h.ship.gates["graph-viz"])
    defer { Task { await oldGate.open(); await h.ship.releaseAll() } }
    switch action {
    case "replacement":
        await h.ship.hold("graph-viz")
        await h.shell.open(h.opened)
        try await h.ship.waitForRequests(4)
    case "close": await h.shell.closeOpened()
    case "boarding": await h.shell.board(ShipKey(h.other))
    case "fallback": await context.openWeb()
    default: await h.shell.disconnect()
    }
    let selected = h.shell.openedCharge
    let replacement = h.shell.discovery
    await oldGate.open()
    await old.value
    if action == "replacement" {
        #expect(h.shell.discovery?.token == replacement?.token)
        #expect(h.shell.discovery != nil)
    }
    await h.ship.releaseAll()
    await replacement?.task.value
    #expect(!context.siblings.loaded)
    #expect(context.siblings.entries.isEmpty)
    context.selectCharge(h.sibling)
    #expect(h.shell.openedCharge == selected)
    if action == "replacement" {
        let current = try h.context()
        #expect(current.id != context.id)
        #expect(current.siblings.loaded)
        #expect(current.siblings.entries.map(\.charge) == [h.sibling])
    } else if action == "fallback" {
        guard case let .web(seed) = h.shell.opened else { Issue.record("Expected web fallback"); return }
        #expect(seed.url.path == "/custom/obelisk")
    } else { #expect(h.shell.opened == nil) }
    await h.shell.closeOpened()
}

@Test @MainActor
func workbenchSiblingsExcludeSeerUseAppOrderAndPreferOpenedCharge() throws {
    let opened = try ringCharge("z-opened")
    let obelisk = try ObeliskModule()
    let graph = try GraphVizModule()
    let heath = try HeathcliffModule()
    let siblings = [
        NativeSibling(charge: try ringCharge("z-graph"), module: graph),
        NativeSibling(charge: try ringCharge("seer"), module: try SeerModule()),
        NativeSibling(charge: try ringCharge("a-obelisk"), module: obelisk),
        NativeSibling(charge: try ringCharge("heathcliff"), module: heath),
        NativeSibling(charge: try ringCharge("a-graph"), module: graph)
    ]
    for candidates in [siblings, Array(siblings.reversed())] {
        let entries = workbenchEntries(opened: opened, module: obelisk, siblings: candidates)
        #expect(entries.map { $0.module.app.id } == [.obelisk, .graphViz, .heathcliff])
        #expect(entries.map { $0.charge.desk.value } == ["z-opened", "a-graph", "heathcliff"])
        let session = WorkbenchSession(adapters: try entries.map { try $0.module.adapter(WorkbenchTestAccess([])) })
        #expect(session.models.count == 3)
    }
}

@Test(.timeLimit(.minutes(1))) @MainActor
func addingSiblingsPreservesCurrentModelAndStateAndIsIdempotent() async {
    let adapter = ControlledWorkbench(app: .graphViz)
    let session = WorkbenchSession(adapters: [adapter], startingAt: .graphViz)
    let model = session.current
    await model.loadReference()
    await model.open(ControlledWorkbench.item)
    let folder = ReferenceItem(id: "folder", title: "folder", kind: .folder)
    await model.expand(folder)
    model.draft = "edited graph"
    let run = Task { await model.run() }
    await adapter.started("edited graph")
    await adapter.finish("edited graph")
    await run.value
    let pane = model.ring
    let document = model.document
    let additions: [any WorkbenchAdapter] = [ControlledWorkbench(app: .heathcliff), ControlledWorkbench(), ControlledWorkbench(app: .graphViz)]
    session.include(additions)
    let identities = session.models.map(ObjectIdentifier.init)
    session.include(additions)
    #expect(session.models.map(ObjectIdentifier.init) == identities)
    #expect(session.models.map { $0.app.id } == [.obelisk, .graphViz, .heathcliff])
    #expect(session.current === model)
    #expect(model.document == document)
    #expect(model.draft == "edited graph")
    #expect(model.runState == .result(.text("edited graph")))
    #expect(model.ring == pane)
    #expect(model.expansions == ["folder"])
    guard case let .loaded(items) = model.children["folder"], case let .loaded(sections) = model.reference else {
        Issue.record("Reference caches were lost"); return
    }
    #expect(items == [ControlledWorkbench.item])
    #expect(sections.count == 1)
}

private struct ThrowingRingModule: WorkbenchModule {
    let id: ModuleID
    let version: ModuleVersion
    let app = WorkbenchApp.graphViz
    init() throws { id = try ModuleID("graph-viz"); version = try ModuleVersion("1.0.0") }
    func adapter(_ access: any ShipAccess) throws -> any WorkbenchAdapter { throw AeroError.closed }
}

@Test(.timeLimit(.minutes(1))) @MainActor
func siblingAdapterFailureKeepsOpenedWorkbench() async throws {
    let h = try RingHarness(throwingSibling: true)
    let context = try await h.open()
    await h.finishDiscovery()
    let module = try ObeliskModule()
    let session = try module.makeSession(context)
    let original = session.current
    module.includeSiblings(in: session, context: context)
    #expect(context.siblings.entries.count == 1)
    #expect(session.models.count == 1)
    #expect(session.current === original)
    #expect(try h.context().id == context.id)
    #expect(h.shell.openedCharge == h.opened)
    await h.shell.closeOpened()
}

@Test(.timeLimit(.minutes(1))) @MainActor
func ringSelectionUpdatesOpenedChargeWithoutReopeningOrRefetchingManifests() async throws {
    let h = try RingHarness()
    let context = try await h.open()
    await h.finishDiscovery()
    let module = try ObeliskModule()
    let session = try module.makeSession(context)
    module.includeSiblings(in: session, context: context)
    let requests = await h.ship.requests
    #expect(requests == ["obelisk": 1, "graph-viz": 1])
    for delta in [1, 1, -1, -1, 1, -1] {
        session.move(delta)
        #expect(h.shell.openedCharge == (session.current.app.id == .obelisk ? h.opened : h.sibling))
        #expect(try h.context().id == context.id)
        #expect(try h.context().access as AnyObject === context.access as AnyObject)
    }
    session.switchTo(.graphViz)
    #expect(h.shell.openedCharge == h.sibling)
    session.switchTo(.obelisk)
    #expect(h.shell.openedCharge == h.opened)
    context.selectCharge(try ringCharge("outsider"))
    #expect(h.shell.openedCharge == h.opened)
    #expect(context.charge == h.opened)
    #expect(await h.ship.requests == requests)
    await h.shell.closeOpened()
}

@Test(.timeLimit(.minutes(1))) @MainActor
func openWebUsesSelectedSiblingCharge() async throws {
    let h = try RingHarness()
    let context = try await h.open()
    await h.finishDiscovery()
    let module = try ObeliskModule()
    let session = try module.makeSession(context)
    module.includeSiblings(in: session, context: context)
    session.switchTo(.graphViz)
    await context.openWeb()
    guard case let .web(seed) = h.shell.opened else { Issue.record("Expected web"); return }
    #expect(seed.url == h.sibling.pageURL(on: URL(string: "https://ship.example")!))
    #expect(h.shell.openedCharge == h.sibling)
    await #expect(throws: AeroError.closed) { try await context.access.fetchJSON(path: ShipPath("/value")) }
    context.selectCharge(h.opened)
    #expect(h.shell.openedCharge == h.sibling)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func closingWorkbenchEndsAccessForEverySibling() async throws {
    let h = try RingHarness()
    let context = try await h.open()
    await h.finishDiscovery()
    let entries = workbenchEntries(opened: context.charge, module: try ObeliskModule(), siblings: context.siblings.entries)
    let adapters = try entries.map { try $0.module.adapter(context.access) }
    #expect(adapters.count == 2)
    let folder = ReferenceItem(id: "scripts", title: "Scripts", kind: .folder, path: ["scripts"])
    var watches: [Subscription] = []
    for adapter in adapters {
        #expect(try await adapter.children(of: folder).isEmpty)
        watches.append(try await context.access.subscribe(app: Term(adapter.app.id.rawValue), path: ShipPath("/watch"), ship: nil))
    }
    let paths = await h.ship.paths
    #expect(paths == ["/apps/obelisk/files", "/apps/graph-viz/files"])
    await h.shell.closeOpened()
    for adapter in adapters {
        await #expect(throws: WorkbenchProblem.friendly(AeroError.closed)) { try await adapter.children(of: folder) }
    }
    #expect(await h.ship.paths == paths)
    #expect(await h.ship.backend.events == ["unsubscribe", "unsubscribe"])
    withExtendedLifetime(watches) {}
}
