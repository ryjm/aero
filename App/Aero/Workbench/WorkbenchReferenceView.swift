import SwiftUI

@MainActor
struct WorkbenchReferenceView: View {
    @Bindable var model: WorkbenchModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                switch model.reference {
                case .idle, .loading: ProgressView("Loading…")
                case let .failed(problem):
                    WorkbenchProblemView(problem: problem, showEditor: nil, retry: { await model.loadReference() }, alwaysRetry: true)
                case let .loaded(sections):
                    if sections.isEmpty { Text(model.app.emptyReference).foregroundStyle(Color.primary.opacity(0.72)) }
                    ForEach(sections) { section in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(section.title)
                                .font(.system(.title3, design: .serif))
                                .accessibilityLabel(WorkbenchSpoken.name(section.title))
                                .accessibilityAddTraits(.isHeader)
                            if let problem = section.problem {
                                WorkbenchProblemView(problem: problem, showEditor: nil, retry: { await model.retrySection(section) }, alwaysRetry: true)
                            } else if section.items.isEmpty {
                                Text(section.emptyText).foregroundStyle(Color.primary.opacity(0.72))
                            }
                            ForEach(section.items) { item in
                                WorkbenchReferenceRow(model: model, item: item)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

@MainActor
private struct WorkbenchReferenceRow: View {
    let model: WorkbenchModel
    let item: ReferenceItem
    @ScaledMetric(relativeTo: .body) private var iconWidth = 24.0
    private var symbol: String {
        switch item.kind {
        case .file: "doc.text"
        case .folder: "folder"
        case .relation: "tablecells"
        case .desk: "externaldrive"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                Task {
                    if item.expandable { await model.expand(item) }
                    else { await model.requestOpen(item) }
                }
            } label: {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: symbol).frame(width: iconWidth).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(item.title).font(.body.monospaced()).foregroundStyle(.primary)
                        if let secondary = item.secondary {
                            Text(secondary).font(.footnote.monospaced()).foregroundStyle(Color.primary.opacity(0.72))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if item.expandable {
                        Image(systemName: model.expansions.contains(item.id) ? "chevron.down" : "chevron.right")
                            .accessibilityHidden(true)
                    }
                }
                .padding(.vertical, 10)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel([WorkbenchSpoken.name(item.title), item.secondary.map(WorkbenchSpoken.name)].compactMap { $0 }.joined(separator: ", "))
            .accessibilityIdentifier("workbench-ref-\(item.id)")
            .accessibilityValue(item.expandable ? (model.expansions.contains(item.id) ? "Expanded" : "Collapsed") : "")
            if model.openingItemID == item.id {
                if model.opening { ProgressView("Opening…") }
                if let problem = model.openProblem {
                    WorkbenchProblemView(problem: problem, showEditor: nil, retry: { await model.retryOpen() }, alwaysRetry: true)
                }
            }
            if model.expansions.contains(item.id) {
                children.padding(.leading, 16)
            }
        }
    }

    private var children: some View {
        Group {
            switch model.children[item.id] ?? .idle {
            case .idle, .loading: ProgressView("Loading…")
            case let .failed(problem):
                WorkbenchProblemView(problem: problem, showEditor: nil, retry: { await model.expand(item, retry: true) }, alwaysRetry: true)
            case let .loaded(items):
                if items.isEmpty { Text("No files").foregroundStyle(Color.primary.opacity(0.72)) }
                ForEach(items) { child in
                    AnyView(WorkbenchReferenceRow(model: model, item: child))
                }
            }
        }
    }
}

enum WorkbenchSpoken {
    static func name(_ text: String) -> String {
        text.replacingOccurrences(of: ".", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "@", with: "")
            .replacingOccurrences(of: "·", with: ",")
    }
}
