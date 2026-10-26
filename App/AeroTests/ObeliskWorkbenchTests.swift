import AeroKit
import Testing
@testable import Aero

struct ObeliskWorkbenchTests {
    private static let scripts = WorkbenchTestAccess.json("{\"ok\":true,\"entries\":[{\"path\":[\"scripts\",\"intake\",\"txt\"],\"kind\":\"file\"},{\"path\":[\"scripts\",\"archive\"],\"kind\":\"directory\"},{\"path\":[\"scripts\",\"archive\",\"old\",\"txt\"],\"kind\":\"file\"}]}")
    private static let results = WorkbenchTestAccess.json("{\"ok\":true,\"entries\":[{\"path\":[\"results\",\"intake\",\"txt\"],\"kind\":\"file\"}]}")
    private static let empty = WorkbenchTestAccess.json("{\"ok\":true,\"entries\":[]}")

    @Test func groupsSchemaDraftsRelationsAndBrowsesEachRoot() async throws {
        let access = try WorkbenchTestAccess([
            WorkbenchTestAccess.fixture("Obelisk/obelisk-schema.json"), Self.scripts, Self.results
        ])
        let adapter = try ObeliskWorkbench(access: access, database: ObeliskDatabase("sys"))
        let sections = try await adapter.reference()
        #expect(sections.map(\.title) == ["sys.public", "Scripts", "Results"])
        let relation = try #require(sections.first?.items.first)
        #expect(relation.secondary?.contains("id @ud") == true)
        #expect(sections[0].items[1].secondary?.hasPrefix("View") == true)
        #expect(try await adapter.open(relation).text == "SELECT * FROM sys.public.items;")
        #expect(sections[1].items.map(\.title) == ["intake.txt", "archive"])
        #expect(sections[2].items.map(\.title) == ["intake.txt"])
        let calls = await access.calls
        for (index, scope) in [(1, "scripts"), (2, "results")] {
            #expect(calls[index].path == (try ShipPath("/apps/obelisk/files")))
            #expect(calls[index].request == .postJSON(.object(["op": .string("browse"), "scope": .array([.string(scope)])])))
        }
    }

    @Test func runMapsCommandsAndFailures() async throws {
        let access = try WorkbenchTestAccess([
            WorkbenchTestAccess.fixture("Obelisk/obelisk-run-small.json"),
            WorkbenchTestAccess.fixture("Obelisk/obelisk-error-timeout.json", status: 504)
        ])
        let adapter = try ObeliskWorkbench(access: access, database: ObeliskDatabase("sys"))
        guard case let .tables(commands) = try await adapter.run("SELECT 1;", document: nil) else {
            Issue.record("Expected tables"); return
        }
        #expect(!commands.isEmpty)
        guard case let .problem(problem) = try await adapter.run("SELECT 1;", document: nil) else {
            Issue.record("Expected problem"); return
        }
        #expect(problem.retryable)
    }

    @Test func fileReadOnlyIsPreserved() async throws {
        let access = try WorkbenchTestAccess([WorkbenchTestAccess.fixture("Urui/load-readonly.json")])
        let adapter = try ObeliskWorkbench(access: access, database: ObeliskDatabase("sys"))
        let document = try await adapter.open(ReferenceItem(id: "scripts/intake/txt", title: "intake.txt", kind: .file, path: ["scripts", "intake", "txt"]))
        #expect(!document.editable)
    }

    @Test func resultsAreReadOnlyEvenIfLoadClaimsEditable() async throws {
        let access = try WorkbenchTestAccess([WorkbenchTestAccess.fixture("Urui/load.json")])
        let adapter = try ObeliskWorkbench(access: access, database: ObeliskDatabase("sys"))
        let path = ["results", "archive", "intake", "txt"]
        let document = try await adapter.open(ReferenceItem(id: path.joined(separator: "/"), title: "intake.txt", kind: .file, path: path))
        #expect(!document.editable)
        #expect(document.path == path)
    }

    @Test(arguments: ["scripts", "results"])
    func fileSectionFailurePreservesOthersAndRetriesOnlyItsScope(scope: String) async throws {
        let failure = try WorkbenchTestAccess.fixture("Obelisk/obelisk-error-timeout.json", status: 504)
        let access = try WorkbenchTestAccess([
            WorkbenchTestAccess.fixture("Obelisk/obelisk-schema.json"),
            scope == "scripts" ? failure : Self.scripts,
            scope == "results" ? failure : Self.results,
            Self.empty
        ])
        let adapter = try ObeliskWorkbench(access: access, database: ObeliskDatabase("sys"))
        let sections = try await adapter.reference()
        #expect(sections.first?.items.isEmpty == false)
        let failed = try #require(sections.first { $0.id == scope })
        #expect(failed.problem != nil)
        #expect(sections.filter { $0.id != scope }.allSatisfy { $0.problem == nil && !$0.items.isEmpty })
        let retried = try await adapter.retrySection(failed)
        #expect(retried.first?.problem == nil)
        #expect(retried.first?.items.isEmpty == true)
        let calls = await access.calls
        #expect(calls.count == 4)
        #expect(calls.last?.request == .postJSON(.object(["op": .string("browse"), "scope": .array([.string(scope)])])))
    }

    @MainActor @Test func modelRetryPreservesOtherSections() async throws {
        let access = try WorkbenchTestAccess([
            WorkbenchTestAccess.fixture("Obelisk/obelisk-schema.json"), Self.scripts,
            WorkbenchTestAccess.fixture("Obelisk/obelisk-error-timeout.json", status: 504), Self.results
        ])
        let model = WorkbenchModel(adapter: try ObeliskWorkbench(access: access, database: ObeliskDatabase("sys")))
        await model.loadReference()
        guard case let .loaded(before) = model.reference else { Issue.record("Expected sections"); return }
        let results = try #require(before.first { $0.id == "results" })
        await model.retrySection(results)
        guard case let .loaded(after) = model.reference else { Issue.record("Expected sections"); return }
        #expect(Array(after.prefix(2)) == Array(before.prefix(2)))
        #expect(after.last?.problem == nil)
        #expect(after.last?.items.map(\.title) == ["intake.txt"])
        #expect(await access.calls.count == 4)
    }

    @Test func schemaFailurePreservesScriptsAndResults() async throws {
        let access = try WorkbenchTestAccess([
            WorkbenchTestAccess.fixture("Obelisk/obelisk-error-timeout.json", status: 504), Self.scripts, Self.results
        ])
        let adapter = try ObeliskWorkbench(access: access, database: ObeliskDatabase("sys"))
        let sections = try await adapter.reference()
        #expect(sections.first?.id == "schema")
        #expect(sections.first?.problem != nil)
        #expect(sections[1].problem == nil)
        #expect(sections[1].items.map(\.title) == ["intake.txt", "archive"])
        #expect(sections[2].problem == nil)
        #expect(sections[2].items.map(\.title) == ["intake.txt"])
    }
    @MainActor @Test func schemaRetryReplacesErrorWithNamespacesWithoutBrowsingFiles() async throws {
        let access = try WorkbenchTestAccess([
            WorkbenchTestAccess.fixture("Obelisk/obelisk-error-timeout.json", status: 504), Self.scripts, Self.results,
            WorkbenchTestAccess.fixture("Obelisk/obelisk-schema.json")
        ])
        let model = WorkbenchModel(adapter: try ObeliskWorkbench(access: access, database: ObeliskDatabase("sys")))
        await model.loadReference()
        guard case let .loaded(before) = model.reference else { Issue.record("Expected sections"); return }
        let schema = try #require(before.first)
        await model.retrySection(schema)
        guard case let .loaded(after) = model.reference else { Issue.record("Expected sections"); return }
        #expect(after.map(\.title) == ["sys.public", "Scripts", "Results"])
        #expect(after.first?.problem == nil)
        #expect(Array(after.suffix(2)) == Array(before.suffix(2)))
        #expect(await access.calls.count == 4)
    }

    @Test func schemaWithoutADatabaseAsksTheShipForItsDefault() async throws {
        let access = try WorkbenchTestAccess([
            WorkbenchTestAccess.fixture("Obelisk/obelisk-schema.json"), Self.scripts, Self.results
        ])
        let adapter = try ObeliskWorkbench(access: access)
        let sections = try await adapter.reference()
        #expect(sections.map(\.title) == ["sys.public", "Scripts", "Results"])
        #expect(await access.calls.first?.request == .postJSON(.object(["type": .string("schema")])))
    }

    @Test func runUsesTheDefaultLearnedFromTheSchema() async throws {
        let access = try WorkbenchTestAccess([
            WorkbenchTestAccess.fixture("Obelisk/obelisk-schema.json"), Self.scripts, Self.results,
            WorkbenchTestAccess.fixture("Obelisk/obelisk-run-small.json")
        ])
        let adapter = try ObeliskWorkbench(access: access)
        _ = try await adapter.reference()
        guard case .tables = try await adapter.run("SELECT 1;", document: nil) else {
            Issue.record("Expected tables"); return
        }
        let calls = await access.calls
        #expect(calls.count == 4)
        #expect(calls[3].request == Self.run("SELECT 1;", database: "sys"))
    }

    @Test func runBeforeTheSchemaLoadsItFirst() async throws {
        let access = try WorkbenchTestAccess([
            WorkbenchTestAccess.fixture("Obelisk/obelisk-schema.json"),
            WorkbenchTestAccess.fixture("Obelisk/obelisk-run-small.json")
        ])
        let adapter = try ObeliskWorkbench(access: access)
        guard case .tables = try await adapter.run("SELECT 1;", document: nil) else {
            Issue.record("Expected tables"); return
        }
        let calls = await access.calls
        #expect(calls.count == 2)
        #expect(calls[0].request == .postJSON(.object(["type": .string("schema")])))
        #expect(calls[1].request == Self.run("SELECT 1;", database: "sys"))
    }

    @Test func runWithoutAReachableSchemaIsARetryableProblem() async throws {
        let access = try WorkbenchTestAccess([
            WorkbenchTestAccess.fixture("Obelisk/obelisk-error-timeout.json", status: 504)
        ])
        let adapter = try ObeliskWorkbench(access: access)
        guard case let .problem(problem) = try await adapter.run("SELECT 1;", document: nil) else {
            Issue.record("Expected problem"); return
        }
        #expect(problem.retryable)
        #expect(await access.calls.count == 1)
    }

    @Test func aSuppliedDatabaseIsKeptOverTheShipDefault() async throws {
        let access = try WorkbenchTestAccess([
            WorkbenchTestAccess.fixture("Obelisk/obelisk-schema.json"), Self.scripts, Self.results,
            WorkbenchTestAccess.fixture("Obelisk/obelisk-run-small.json")
        ])
        let adapter = try ObeliskWorkbench(access: access, database: ObeliskDatabase("example"))
        _ = try await adapter.reference()
        _ = try await adapter.run("SELECT 1;", document: nil)
        let calls = await access.calls
        #expect(calls[0].request == .postJSON(.object(["type": .string("schema"), "defaultDatabase": .string("example")])))
        #expect(calls[3].request == Self.run("SELECT 1;", database: "example"))
    }

    @Test func unreadableDefaultDatabaseIsAnUnreadableReply() async throws {
        let access = WorkbenchTestAccess([
            WorkbenchTestAccess.json("{\"type\":\"schema\",\"value\":{\"defaultDatabase\":\"Bad DB\",\"databases\":[]}}")
        ])
        let adapter = try ObeliskWorkbench(access: access)
        guard case let .problem(problem) = try await adapter.run("SELECT 1;", document: nil) else {
            Issue.record("Expected problem"); return
        }
        #expect(problem.title == "Unreadable reply")
        #expect(await access.calls.count == 1)
    }

    @Test(arguments: [false, true])
    func concurrentRunsKeepTheFirstLearnedDefault(laterReplyFirst: Bool) async throws {
        let access = SchemaGateAccess()
        let adapter = try ObeliskWorkbench(access: access)
        let first = Task { try await adapter.run("SELECT 1;", document: nil) }
        await access.waitForSchemaRequests(1)
        let second = Task { try await adapter.run("SELECT 2;", document: nil) }
        await access.waitForSchemaRequests(2)
        let order = laterReplyFirst ? [(1, "other"), (0, "sys")] : [(0, "sys"), (1, "other")]
        let tasks = [first, second]
        for (index, database) in order {
            await access.releaseSchema(index, defaultDatabase: database)
            guard case .tables = try await tasks[index].value else {
                Issue.record("Expected tables"); return
            }
        }
        let learned = order[0].1
        let runs = await access.calls.filter { $0.request != Self.schemaRequest }
        #expect(runs.map(\.request) == order.map { index, _ in Self.run("SELECT \(index + 1);", database: learned) })
    }

    private static let schemaRequest = ShipRequest.postJSON(.object(["type": .string("schema")]))

    private static func run(_ script: String, database: String) -> ShipRequest {
        .postJSON(.object(["type": .string("run"), "defaultDatabase": .string(database), "script": .string(script)]))
    }
}

private actor SchemaGateAccess: ShipAccess {
    private(set) var calls: [WorkbenchCall] = []
    private var parked: [Int: CheckedContinuation<ShipResponse, Error>] = [:]
    private var arrivals = 0
    private var waiters: [(count: Int, continuation: CheckedContinuation<Void, Never>)] = []

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse {
        guard let path = route.shipPath else {
            Issue.record("Non-path route \(route.target)")
            throw AeroError.invalidPath(route.target)
        }
        calls.append(WorkbenchCall(request: request, path: path))
        guard request == .postJSON(.object(["type": .string("schema")])) else {
            return try WorkbenchTestAccess.fixture("Obelisk/obelisk-run-small.json")
        }
        return try await withCheckedThrowingContinuation { continuation in
            parked[arrivals] = continuation
            arrivals += 1
            let ready = waiters.filter { $0.count <= arrivals }
            waiters.removeAll { $0.count <= arrivals }
            ready.forEach { $0.continuation.resume() }
        }
    }

    func waitForSchemaRequests(_ count: Int) async {
        if arrivals >= count { return }
        await withCheckedContinuation { waiters.append((count, $0)) }
    }

    func releaseSchema(_ index: Int, defaultDatabase: String) {
        let reply = WorkbenchTestAccess.json("{\"type\":\"schema\",\"value\":{\"defaultDatabase\":\"\(defaultDatabase)\",\"databases\":[]}}")
        parked.removeValue(forKey: index)?.resume(returning: reply)
    }

    func scry(app: Term, path: ShipPath) async throws -> JSONValue { throw AeroError.closed }
    func fetchJSON(path: ShipPath) async throws -> JSONValue { throw AeroError.closed }
    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription { throw AeroError.closed }
    func unsubscribe(_ subscription: Subscription) async throws { throw AeroError.closed }
}
