import AeroKit
import Foundation
import Testing
@testable import Aero

struct GraphVizWorkbenchTests {
    @Test func rendersDotAndPreservesProblemLocation() async throws {
        let access = try WorkbenchTestAccess([
            WorkbenchTestAccess.fixture("GraphViz/graphviz-hello.svg", contentType: "image/svg+xml"),
            WorkbenchTestAccess.fixture("GraphViz/graphviz-problem-parse.json", status: 422)
        ])
        let adapter = try GraphVizWorkbench(access: access)
        let source = "digraph { a -> b }"
        guard case let .svg(data) = try await adapter.run(source, document: nil) else { Issue.record("Expected SVG"); return }
        #expect(String(decoding: data.data, as: UTF8.self).contains("<svg"))
        guard case let .problem(problem) = try await adapter.run("broken", document: nil) else { Issue.record("Expected problem"); return }
        #expect(problem.line == 1204)
        #expect(problem.column == 7)
        let calls = await access.calls
        #expect(calls[0] == WorkbenchCall(request: .post(Data(source.utf8), contentType: "text/vnd.graphviz"), path: try ShipPath("/apps/graph-viz/render")))
    }

    @Test func foldersBrowseLazilyAndOpenUsesFileWire() async throws {
        let access = try WorkbenchTestAccess([
            WorkbenchTestAccess.fixture("GraphViz/workbench-browse.json"),
            WorkbenchTestAccess.fixture("GraphViz/workbench-browse.json"),
            WorkbenchTestAccess.fixture("Urui/load.json")
        ])
        let adapter = try GraphVizWorkbench(access: access)
        let sections = try await adapter.reference()
        #expect(await access.calls.count == 1)
        let folder = try #require(sections.first?.items.first)
        #expect(folder.title == "examples")
        #expect(folder.expandable)
        #expect(sections[0].items.map(\.title) == ["examples", "hello.dot"])
        let children = try await adapter.children(of: folder)
        #expect(children.map(\.title) == ["cluster.dot"])
        #expect(await access.calls.last?.request == .postJSON(.object([
            "op": .string("browse"), "scope": .array(["examples"].map(JSONValue.string))
        ])))
        #expect(!children.contains { $0.title == "hello.dot" })
        let file = try #require(children.first { !$0.expandable })
        let document = try await adapter.open(file)
        #expect(document.path == ["examples", "cluster", "txt"])
        #expect(await access.calls.last?.request == .postJSON(.object([
            "op": .string("load"), "path": .array(["examples", "cluster", "txt"].map(JSONValue.string))
        ])))
        #expect(document.editable)
        #expect(document.text.contains("digraph"))
        #expect(await access.calls.last?.path == (try ShipPath("/apps/graph-viz/files")))
    }
    @Test func mapsTxtToDotAndDropsSvgUsingRelativeRootScope() async throws {
        let access = try WorkbenchTestAccess([WorkbenchTestAccess.fixture("GraphViz/workbench-browse-mixed.json")])
        let adapter = try GraphVizWorkbench(access: access)
        let sections = try await adapter.reference()
        #expect(sections[0].items.map(\.title) == ["examples", "hello.dot"])
        #expect(await access.calls.first?.request == .postJSON(.object(["op": .string("browse"), "scope": .array([])])))
    }

    @Test func nestedFolderUsesExactRootRelativeScope() async throws {
        let access = try WorkbenchTestAccess([WorkbenchTestAccess.fixture("GraphViz/workbench-browse-mixed.json")])
        let adapter = try GraphVizWorkbench(access: access)
        let folder = ReferenceItem(id: "examples/nested", title: "nested", kind: .folder, path: ["examples", "nested"])
        let children = try await adapter.children(of: folder)
        #expect(children.map(\.title) == ["deep.dot"])
        #expect(children.first?.path == ["examples", "nested", "deep", "txt"])
        #expect(await access.calls.last?.request == .postJSON(.object([
            "op": .string("browse"), "scope": .array(["examples", "nested"].map(JSONValue.string))
        ])))
    }

}
