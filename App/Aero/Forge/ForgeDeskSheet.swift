import AeroKit
import SwiftUI
import UrgitKit

struct ForgeDeskSheet: View {
    let sync: Loadable<DeskReading>
    let repository: RepositoryName
    let now: @MainActor () -> Date
    let retry: @MainActor () -> Void
    let close: @MainActor () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    content
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(ForgeInk.surface)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button(action: close) {
                        Image(systemName: "xmark")
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Close")
                    .accessibilityIdentifier("forge-desk-sheet-close")
                }
            }
            .modifier(SideToolbars(followsSideStatus: false))
        }
        .tint(.tide)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(ForgeInk.surface)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("forge-desk-sheet")
    }

    @ViewBuilder private var content: some View {
        switch sync {
        case let .loaded(reading), let .refreshing(reading):
            ForgeDeskReportView(report: DeskReport(reading, repository: repository, now: now()), now: now)
        case .loading:
            ForgeDeskTitle(desk: nil)
            HStack(spacing: 10) {
                ProgressView()
                    .accessibilityHidden(true)
                Text("Checking the desk")
                    .font(.body)
                    .foregroundStyle(ForgeInk.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 16)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("forge-desk-sheet-loading")
        case let .failed(problem):
            ForgeDeskTitle(desk: nil)
            ForgeDeskFailure(problem: problem, retry: retry)
                .padding(.top, 16)
        }
    }
}

private struct ForgeDeskTitle: View {
    let desk: String?
    @State private var copied = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 8) {
                title
                Spacer(minLength: 0)
                copy
            }
            VStack(alignment: .leading, spacing: 4) {
                title
                copy
            }
        }
    }

    private var shown: String {
        guard let desk else { return "Desk" }
        let name = "%\(desk)"
        return typeSize.isAccessibilitySize ? name.softWrapped : name
    }

    private var title: some View {
        Text(shown)
            .font(ForgeType.display)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(desk.map { "Desk \($0)" } ?? "Desk")
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("forge-desk-sheet-name")
    }

    @ViewBuilder private var copy: some View {
        if let desk {
            Button {
                ForgeClipboard.copy("%\(desk)")
                copied = true
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.body.weight(.medium))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .foregroundStyle(Color.tide)
            .sensoryFeedback(.success, trigger: copied) { _, new in new }
            .accessibilityLabel("Copy desk name")
            .accessibilityIdentifier("forge-desk-copy")
            .task(id: copied) {
                guard copied else { return }
                try? await Task.sleep(for: .seconds(1.5))
                copied = false
            }
        }
    }
}

private struct ForgeDeskReportView: View {
    let report: DeskReport
    let now: @MainActor () -> Date

    var body: some View {
        ForgeDeskTitle(desk: report.desk)
        status
            .padding(.top, 12)
        if !report.facts.isEmpty {
            ForgeRule()
                .padding(.top, 18)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(report.facts) { fact in
                    ForgeDeskFactRow(fact: fact)
                }
            }
            .padding(.top, 6)
        }
        if let title = report.pendingTitle {
            pending(title)
                .padding(.top, 22)
        }
    }

    private var status: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: report.symbol)
                    .foregroundStyle(Color.tide)
                    .accessibilityHidden(true)
                Text(report.status)
                    .font(.body.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("forge-desk-sheet-status")
            }
            Text(report.next)
                .font(.subheadline)
                .foregroundStyle(ForgeInk.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("forge-desk-sheet-next")
            Text(report.checked)
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(ForgeInk.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("forge-desk-sheet-checked")
        }
    }

    private func pending(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(ForgeType.heading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .padding(.bottom, 6)
            ForEach(report.pending) { row in
                ForgeDeskPendingRow(row: row, now: now)
            }
            if report.pendingMayContinue {
                Text("More commits may be missing from the desk too.")
                    .font(.footnote)
                    .foregroundStyle(ForgeInk.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
                    .accessibilityIdentifier("forge-desk-pending-more")
            }
        }
    }
}

private struct ForgeDeskFactRow: View {
    let fact: DeskFact
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let large = typeSize.isAccessibilitySize
        let layout = large
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        return VStack(spacing: 0) {
            layout {
                Text(large ? fact.label.softWrapped : fact.label)
                    .font(.subheadline)
                    .foregroundStyle(ForgeInk.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !large {
                    Spacer(minLength: 0)
                }
                values(large: large)
            }
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            ForgeRule()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(fact.spoken)
        .accessibilityIdentifier("forge-desk-fact-\(fact.id)")
    }

    @ViewBuilder private func values(large: Bool) -> some View {
        let layout = large
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        layout {
            ForEach(fact.values, id: \.self) { value in
                Text(value)
                    .font(.subheadline.monospaced())
                    .foregroundStyle(Color.primary)
                    .fixedSize()
            }
        }
    }
}

private struct ForgeDeskPendingRow: View {
    let row: CommitRow
    let now: @MainActor () -> Date
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let large = typeSize.isAccessibilitySize
        let age = row.when.map { Age.describe($0, from: now()) }
        let meta = [row.author, age].compactMap { $0 }
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(CommitSubject.shortened(row.subject))
                        .font(.body)
                        .lineLimit(large ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                    if !meta.isEmpty {
                        ForgeMetaLine(facts: meta, scope: "pending-\(row.label)")
                    }
                    if large {
                        sha
                    }
                }
                if !large {
                    Spacer(minLength: 0)
                    sha
                }
            }
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .frame(maxWidth: .infinity, alignment: .leading)
            ForgeRule()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(([CommitSubject.shortened(row.subject)] + meta + [row.label]).joined(separator: ", "))
        .accessibilityIdentifier("forge-desk-pending-\(row.label)")
    }

    private var sha: some View {
        Text(row.label)
            .font(.footnote.monospaced())
            .foregroundStyle(ForgeInk.secondary)
            .fixedSize()
    }
}

private struct ForgeDeskFailure: View {
    let problem: ForgeProblem
    let retry: @MainActor () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(problem.title)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            Text(problem.message)
                .font(.subheadline)
                .foregroundStyle(ForgeInk.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Retry", action: retry)
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .accessibilityIdentifier("forge-desk-retry")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("forge-desk-sheet-problem")
    }
}
