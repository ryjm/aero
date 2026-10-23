import AeroKit
import Testing
@testable import Aero

struct HeathcliffWorkbenchTests {
    @Test func desksExpandAtNowAndOpenUsesDeskCasePath() async throws {
        let access = try WorkbenchTestAccess([
            WorkbenchTestAccess.fixture("Heathcliff/heathcliff-roots.json"),
            WorkbenchTestAccess.fixture("Heathcliff/heathcliff-tree.json"),
            WorkbenchTestAccess.fixture("Urui/load.json")
        ])
        let adapter = try HeathcliffWorkbench(access: access)
        let sections = try await adapter.reference()
        #expect(await access.calls.count == 1)
        let desk = try #require(sections.first?.items.first)
        #expect(desk.kind == .desk)
        let items = try await adapter.children(of: desk)
        #expect(!items.contains { $0.path.contains("sys") })
        let file = try #require(items.first { $0.kind == .file })
        #expect(file.path == ["base", "now", "desk", "bill"])
        let document = try await adapter.open(file)
        #expect(!document.editable)
        let calls = await access.calls
        #expect(calls[1].request == .postJSON(.object([
            "op": .string("tree"), "desk": .string("base"), "case": .string("now"), "scope": .array([])
        ])))
        #expect(calls[2] == WorkbenchCall(request: .postJSON(.object([
            "op": .string("load"), "path": .array(file.path.map(JSONValue.string))
        ])), path: try ShipPath("/heathcliff/files")))
    }

    @Test func markdownUsesPreviewAPIAndOtherMarksStayText() async throws {
        let access = try WorkbenchTestAccess([WorkbenchTestAccess.fixture("Heathcliff/heathcliff-markdown.json")])
        let adapter = try HeathcliffWorkbench(access: access)
        let document = WorkbenchDocument(title: "readme.md", path: ["base", "now", "readme", "md"], text: "# Hello", editable: false)
        guard case .html = try await adapter.run(document.text, document: document) else { Issue.record("Expected HTML"); return }
        #expect(try await adapter.run("plain", document: nil) == .text("plain"))
        #expect(await access.calls.count == 1)
    }
    @Test func nestedFolderUsesItsScope() async throws {
        let access = try WorkbenchTestAccess([WorkbenchTestAccess.fixture("Heathcliff/heathcliff-tree.json")])
        let adapter = try HeathcliffWorkbench(access: access)
        let folder = ReferenceItem(id: "base/now/mar", title: "mar", kind: .folder, path: ["base", "now", "mar"])
        let items = try await adapter.children(of: folder)
        #expect(items.map(\.title) == ["txt.hoon"])
        #expect(items.first?.path == ["base", "now", "mar", "txt", "hoon"])
        #expect(await access.calls.first?.request == .postJSON(.object([
            "op": .string("tree"), "desk": .string("base"), "case": .string("now"), "scope": .array([.string("mar")])
        ])))
    }

    @Test func sameNameFileAndFolderRemainDistinct() async throws {
        let access = WorkbenchTestAccess([WorkbenchTestAccess.json("""
        {"ok":true,"rev":312,"case":"now","paths":[["readme","md"],["readme.md","child","txt"],["readme.md","other","txt"]],"tombs":[]}
        """)])
        let adapter = try HeathcliffWorkbench(access: access)
        let desk = ReferenceItem(id: "base", title: "base", kind: .desk, path: ["base", "now"])
        let items = try await adapter.children(of: desk)
        #expect(items.count == 2)
        #expect(items.map(\.title) == ["readme.md", "readme.md"])
        #expect(Set(items.map(\.id)).count == 2)
        #expect(items.map(\.kind) == [.file, .folder])
    }

}
