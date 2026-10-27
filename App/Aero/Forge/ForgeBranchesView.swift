import AeroKit
import SwiftUI
import UrgitKit

struct ForgeBranchesView: View {
    let branches: BranchesState
    let now: @MainActor () -> Date
    let openCompare: @MainActor (RefName) -> Void
    let loadCounts: @MainActor (RefName) async -> Void
    let retry: @MainActor () -> Void
    let openWeb: @MainActor () async -> Void

    private var defaultName: String { branches.repository.head.short }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                header
                content
                Color.clear.frame(height: 12)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .forgeSheet()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("forge-branch-list")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Branches")
                    .font(ForgeType.display)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text("Compared with \(defaultName)")
                    .font(.footnote)
                    .foregroundStyle(ForgeInk.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("forge-branch-list-base")
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 12)
            ForgeRule()
        }
    }

    @ViewBuilder private var content: some View {
        switch branches.rows {
        case .loading:
            placeholderRows
        case let .failed(problem):
            ForgeProblemView(problem: problem, retry: { retry() }, openWeb: openWeb)
                .padding(16)
        case let .loaded(rows), let .refreshing(rows):
            if rows.isEmpty {
                Text("No branches yet")
                    .font(.subheadline)
                    .foregroundStyle(ForgeInk.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
                    .accessibilityIdentifier("forge-branch-list-empty")
            } else {
                ForEach(rows) { row in
                    ForgeBranchRow(
                        row: row, defaultName: defaultName, age: row.when.map { Age.describe($0, from: now()) }, open: openCompare
                    )
                    .task(id: row.name) {
                        guard branches.needsCounts(for: row.name) else { return }
                        await loadCounts(row.name)
                    }
                }
            }
        }
    }

    private var placeholderRows: some View {
        VStack(spacing: 0) {
            ForEach(0..<4, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 4) {
                    Text("feature/branch-name").font(.body.monospaced())
                    Text("Last commit subject of a branch").font(.footnote)
                    Text("3 h · 2 ahead").font(.footnote)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .frame(minHeight: 44)
            }
        }
        .padding(.vertical, 4)
        .redacted(reason: .placeholder)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading branches")
    }
}

private struct ForgeBranchRow: View {
    let row: BranchRow
    let defaultName: String
    let age: String?
    let open: @MainActor (RefName) -> Void

    private var short: String { row.name.short }

    var body: some View {
        VStack(spacing: 0) {
            if row.isDefault {
                ForgeBranchRowLabel(row: row, age: age, showsChevron: false)
                    .contextMenu { copyButton }
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(row.spoken(age: age))
                    .accessibilityAction(named: "Copy branch name") { ForgeClipboard.copy(short) }
                    .accessibilityIdentifier("forge-branch-row-\(short)")
            } else {
                Button { open(row.name) } label: {
                    ForgeBranchRowLabel(row: row, age: age, showsChevron: true)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    copyButton
                    Button("Compare with \(defaultName)", systemImage: "arrow.left.arrow.right") { open(row.name) }
                }
                .accessibilityLabel(row.spoken(age: age))
                .accessibilityHint("Compares with \(defaultName)")
                .accessibilityAction(named: "Copy branch name") { ForgeClipboard.copy(short) }
                .accessibilityIdentifier("forge-branch-row-\(short)")
            }
            ForgeRule().padding(.leading, 20)
        }
    }

    private var copyButton: some View {
        Button("Copy branch name", systemImage: "doc.on.doc") { ForgeClipboard.copy(short) }
    }
}

private struct ForgeBranchRowLabel: View {
    let row: BranchRow
    let age: String?
    let showsChevron: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    private var short: String { row.name.short }

    var body: some View {
        let large = typeSize.isAccessibilitySize
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                naming(large: large)
                if let subject = row.subject {
                    Text(subject)
                        .font(.footnote)
                        .foregroundStyle(ForgeInk.secondary)
                        .lineLimit(large ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("forge-branch-subject-\(short)")
                }
                facts(large: large)
            }
            Spacer(minLength: 0)
            if showsChevron {
                ForgeChevron()
                    .padding(.top, 4)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private func naming(large: Bool) -> some View {
        let layout = large
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        return layout {
            Text(large ? short.softWrapped : short)
                .font(.body.monospaced().weight(row.isDefault ? .semibold : .regular))
                .foregroundStyle(Color.primary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(short)
                .accessibilityIdentifier("forge-branch-name-\(short)")
            if row.isDefault {
                Text("default")
                    .font(.footnote)
                    .foregroundStyle(ForgeInk.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("forge-branch-default")
            }
        }
    }

    @ViewBuilder private func facts(large: Bool) -> some View {
        let counts = row.countsText
        if age != nil || counts != nil {
            let layout = large
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 6))
            layout {
                if let age {
                    caption(age)
                        .accessibilityIdentifier("forge-branch-age-\(short)")
                }
                if age != nil, counts != nil, !large {
                    Text("·")
                        .font(.footnote)
                        .foregroundStyle(ForgeInk.secondary)
                        .accessibilityHidden(true)
                }
                if let counts {
                    caption(counts)
                        .accessibilityIdentifier("forge-branch-counts-\(short)")
                        .transition(.opacity)
                }
            }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.footnote)
            .fontWeight(.medium)
            .monospacedDigit()
            .foregroundStyle(ForgeInk.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}
