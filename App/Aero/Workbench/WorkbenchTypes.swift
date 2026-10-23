import Foundation

enum WorkbenchPane: Int, CaseIterable, Sendable {
    case reference, editor, result
    var identifier: String { ["reference", "editor", "result"][rawValue] }
}

struct PaneTitles: Hashable, Sendable {
    let reference: String
    let editor: String
    let result: String

    subscript(pane: WorkbenchPane) -> String {
        switch pane {
        case .reference: reference
        case .editor: editor
        case .result: result
        }
    }
}

enum WorkbenchAction: Hashable, Sendable {
    case run, render, preview

    var label: String? {
        switch self {
        case .run: "Run"
        case .render: "Render"
        case .preview: nil
        }
    }
    var progress: String {
        switch self {
        case .run: "Running…"
        case .render: "Rendering…"
        case .preview: "Loading…"
        }
    }
    var empty: String {
        switch self {
        case .run: "Run the script to see results"
        case .render: "Render the graph to see it"
        case .preview: "Open a file to preview"
        }
    }
}

struct WorkbenchApp: Hashable, Sendable, Identifiable {
    enum ID: String, CaseIterable, Sendable { case obelisk, graphViz = "graph-viz", heathcliff }
    let id: ID
    let title: String
    let tileColor: DocketColor
    let paneTitles: PaneTitles
    let action: WorkbenchAction
    let editorLanguage: String

    func title(for pane: WorkbenchPane) -> String { paneTitles[pane] }
    var emptyReference: String {
        switch id {
        case .obelisk: "No scripts"
        case .graphViz: "No files"
        case .heathcliff: "No desks"
        }
    }
    static let obelisk = Self(id: .obelisk, title: "Obelisk", tileColor: DocketColor("0x2f.5d.62") ?? .shoreDark,
                             paneTitles: PaneTitles(reference: "Schema", editor: "Script", result: "Results"), action: .run, editorLanguage: "URQL")
    static let graphViz = Self(id: .graphViz, title: "Graph Viz", tileColor: DocketColor("0x7a.4e.9c") ?? .shoreDark,
                              paneTitles: PaneTitles(reference: "Files", editor: "Graph source", result: "Graph"), action: .render, editorLanguage: "DOT")
    static let heathcliff = Self(id: .heathcliff, title: "Heathcliff", tileColor: DocketColor("0xc4.6b.3d") ?? .shoreDark,
                                paneTitles: PaneTitles(reference: "Desks", editor: "Source", result: "Preview"), action: .preview, editorLanguage: "Text")
}

struct ReferenceSection: Hashable, Sendable, Identifiable {
    let id: String
    let title: String
    let items: [ReferenceItem]
    var problem: WorkbenchProblem? = nil
    var emptyText = "No files"
}

struct ReferenceItem: Hashable, Sendable, Identifiable {
    enum Kind: Hashable, Sendable { case file, folder, relation(draft: String), desk }
    let id: String
    let title: String
    let kind: Kind
    var path: [String] = []
    var secondary: String? = nil
    var expandable: Bool { kind == .folder || kind == .desk }
}

struct WorkbenchDocument: Hashable, Sendable {
    let title: String
    let path: [String]
    let text: String
    let editable: Bool
}

enum WorkbenchResult: Equatable, Sendable {
    case tables([ObeliskCommand]), svg(GraphVizSVG), html(String), text(String), problem(WorkbenchProblem), empty
}

struct WorkbenchProblem: Error, Hashable, Sendable {
    let title: String
    let message: String
    var line: Int? = nil
    var column: Int? = nil
    var retryable = false

    var location: String? {
        guard let line else { return nil }
        return column.map { "Line \(line), column \($0)" } ?? "Line \(line)"
    }
}

protocol WorkbenchAdapter: Sendable {
    var app: WorkbenchApp { get }
    func reference() async throws -> [ReferenceSection]
    func retrySection(_ section: ReferenceSection) async throws -> [ReferenceSection]
    func children(of item: ReferenceItem) async throws -> [ReferenceItem]
    func open(_ item: ReferenceItem) async throws -> WorkbenchDocument
    func run(_ source: String, document: WorkbenchDocument?) async throws -> WorkbenchResult
}

extension WorkbenchAdapter {
    func retrySection(_ section: ReferenceSection) async throws -> [ReferenceSection] {
        try await reference().filter { $0.id == section.id }
    }
}

enum WorkbenchLimits {
    static let rows = 500
    static let sourceLines = 2000

    static func displayedRows(_ rows: [[ObeliskCell]]) -> [[ObeliskCell]] {
        Array(rows.prefix(Self.rows))
    }

    static func sourcePreview(_ text: String) -> (text: String, truncated: Bool) {
        let lines = text.split(separator: "\n", maxSplits: sourceLines, omittingEmptySubsequences: false)
        return (lines.prefix(sourceLines).joined(separator: "\n"), lines.count > sourceLines)
    }
}
