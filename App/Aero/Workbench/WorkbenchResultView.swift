import SwiftUI
import UIKit

@MainActor
struct WorkbenchResultView: View {
    let model: WorkbenchModel

    var body: some View {
        Group {
            switch model.runState {
            case .idle: empty
            case .running:
                ProgressView(model.app.action.progress)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case let .failure(problem): problemView(problem)
            case let .result(result): content(result)
            }
        }
    }

    private var empty: some View {
        Text(model.app.action.empty)
            .foregroundStyle(Color.primary.opacity(0.72))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)
    }

    @ViewBuilder private func content(_ result: WorkbenchResult) -> some View {
        switch result {
        case .empty: empty
        case let .problem(problem): problemView(problem)
        case let .svg(svg): WorkbenchWebView(content: .svg(svg.data)).padding(16)
        case let .html(html): WorkbenchWebView(content: .html(html)).padding(16)
        case let .text(text):
            ScrollView([.horizontal, .vertical]) {
                Text(text).font(.body.monospaced()).textSelection(.enabled).padding(24)
            }
        case let .tables(commands):
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(Array(commands.enumerated()), id: \.offset) { _, command in
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(Array(command.results.enumerated()), id: \.offset) { _, result in
                                commandResult(result)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
            }
        }
    }

    @ViewBuilder private func commandResult(_ result: ObeliskResult) -> some View {
        switch result {
        case let .text(_, text): Text(text).foregroundStyle(Color.primary.opacity(0.72))
        case let .count(count): Text("\(count) rows").foregroundStyle(Color.primary.opacity(0.72))
        case let .time(kind, time): Text("\(String(describing: kind).capitalized): \(time)").font(.footnote).foregroundStyle(Color.primary.opacity(0.72))
        case let .resultSet(table): WorkbenchTable(table: table)
        }
    }

    private func problemView(_ problem: WorkbenchProblem) -> some View {
        ScrollView {
            WorkbenchProblemView(problem: problem, showEditor: {
                model.showInEditor(line: problem.line)
            }) { await model.run() }
            .padding(24)
        }
    }
}

struct WorkbenchTable: View {
    let table: ObeliskResultSet

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal) {
                Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 14) {
                    GridRow {
                        ForEach(Array(table.columns.enumerated()), id: \.offset) { _, column in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(column.name).fontWeight(.semibold)
                                Text(column.aura).font(.caption).foregroundStyle(Color.primary.opacity(0.72))
                            }
                            .accessibilityAddTraits(.isHeader)
                        }
                    }
                    ForEach(Array(WorkbenchLimits.displayedRows(table.rows).enumerated()), id: \.offset) { _, row in
                        GridRow {
                            ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                Text(cell.value).textSelection(.enabled)
                                    .accessibilityLabel("\(cell.name): \(cell.value)")
                            }
                        }
                    }
                }
                .font(.body.monospaced())
                .padding(.vertical, 4)
            }
            Text(table.rows.count > WorkbenchLimits.rows ? "Showing 500 of \(table.rows.count) rows" : "\(table.rows.count) rows").font(.footnote).foregroundStyle(Color.primary.opacity(0.72))
        }
        .accessibilityIdentifier("workbench-result-table")
    }
}

@MainActor
struct WorkbenchProblemView: View {
    let problem: WorkbenchProblem
    let showEditor: (() -> Void)?
    let retry: () async -> Void
    var alwaysRetry = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(problem.title, systemImage: "exclamationmark.triangle")
                .font(.system(.title3, design: .serif))
            Text(problem.message).fixedSize(horizontal: false, vertical: true)
            if let location = problem.location { Text(location).font(.callout) }
            if problem.line != nil, let showEditor {
                Button("Show in editor", action: showEditor).frame(minHeight: 44)
            }
            if problem.retryable || alwaysRetry {
                Button("Retry") { Task { await retry() } }.frame(minHeight: 44)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("workbench-problem")
    }
}
