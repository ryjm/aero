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

}
