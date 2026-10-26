import AeroKit
import SwiftUI
import UrgitKit

struct ForgeCommitView: View {
    let commit: CommitState
    let now: @MainActor () -> Date
    let openDiff: @MainActor (FilePath) -> Void
    let retry: @MainActor () -> Void
    let openWeb: @MainActor () async -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .footnote) private var pendingWidth = 52.0
    @ScaledMetric(relativeTo: .footnote) private var pendingHeight = 13.0

    var body: some View {
        VStack(spacing: 0) {
            switch commit.detail {
            case .loading:
                placeholder
            case let .failed(problem):
                ScrollView {
                    ForgeProblemView(problem: problem, retry: { retry() }, openWeb: openWeb)
                        .padding(16)
                }
                .scrollBounceBehavior(.basedOnSize)
            case let .loaded(display), let .refreshing(display):
                loaded(display)
            }
        }
        .forgeSheet()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("forge-commit")
    }

    private func loaded(_ display: CommitDisplay) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header(display)
                    .padding(.horizontal, 20)
                    .padding(.top, 18)
                    .padding(.bottom, 14)
                ForgeRule()
                VStack(spacing: 0) {
                    ForEach(display.files) { row in
                        changeRow(row)
                    }
                }
                .padding(.vertical, 6)
                if display.missing > 0 {
                    missing(display.missing)
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func header(_ display: CommitDisplay) -> some View {
        let row = display.row
        let age = row.when.map { Age.describe($0, from: now()) }
        return VStack(alignment: .leading, spacing: 10) {
            Text(row.subject)
                .font(.system(.title3, design: .serif))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("forge-commit-subject")
            if !display.body.isEmpty {
                Text(display.body)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("forge-commit-body")
            }
            VStack(alignment: .leading, spacing: 4) {
                CommitFactStrip(row: row, age: age)
                if let parents = Self.parents(display.parents) {
                    fact(parents.word, parents.labels, kind: "parents", row: row)
                }
                if let mapped = row.mapped {
                    fact("Mapped to", mapped.commit.short, kind: "mapped", row: row)
                }
            }
        }
    }

    private func fact(_ word: String, _ labels: String, kind: String, row: CommitRow) -> some View {
        (Text("\(word) ") + Text(labels).font(.footnote.monospaced()).fontWeight(.medium))
            .font(.footnote)
            .foregroundStyle(Color.primary.opacity(0.8))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("forge-caption-\(kind)-commit-\(row.label)")
    }

    private static func parents(_ parents: [CommitID]) -> (word: String, labels: String)? {
        guard !parents.isEmpty else { return nil }
        return (parents.count == 1 ? "Parent" : "Parents", parents.map(\.label).joined(separator: ", "))
    }

    private func changeRow(_ row: FileChangeRow) -> some View {
        VStack(spacing: 0) {
            Button { openDiff(row.id) } label: {
                changeLabel(row)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(row.spoken)
            .accessibilityHint("Opens the changes")
            .accessibilityIdentifier("forge-change-\(row.slashedPath)")
            ForgeRule().padding(.leading, 20)
        }
    }

    private func changeLabel(_ row: FileChangeRow) -> some View {
        let large = typeSize.isAccessibilitySize
        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(row.slashedPath)
                    .font(.body.monospaced())
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("forge-name-change-\(row.slashedPath)")
                if large {
                    VStack(alignment: .leading, spacing: 2) {
                        kindCaption(row)
                        outcome(row)
                    }
                } else {
                    kindCaption(row)
                }
            }
            Spacer(minLength: 0)
            if !large {
                outcome(row)
                    .padding(.top, 2)
            }
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.primary.opacity(0.4))
                .padding(.top, 4)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private func kindCaption(_ row: FileChangeRow) -> some View {
        Text(row.kind.title)
            .font(.footnote)
            .foregroundStyle(Color.primary.opacity(0.8))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("forge-caption-kind-change-\(row.slashedPath)")
    }

    @ViewBuilder private func outcome(_ row: FileChangeRow) -> some View {
        switch row.diff {
        case .pending:
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(Color.primary.opacity(0.1))
                .frame(width: pendingWidth, height: pendingHeight)
                .padding(.vertical, 3)
                .accessibilityHidden(true)
        case let .patch(patch):
            Text(FileChangeRow.counts(added: patch.added, deleted: patch.deleted))
                .font(.footnote.monospaced())
                .fontWeight(.medium)
                .monospacedDigit()
                .fixedSize()
                .foregroundStyle(Color.primary.opacity(0.8))
                .accessibilityIdentifier("forge-caption-counts-change-\(row.slashedPath)")
        case .identical, .endingsOnly, .binary, .tooLarge, .notLoaded, .exceeded:
            Text(row.diff.word)
                .font(.footnote)
                .fontWeight(.medium)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(Color.primary.opacity(0.8))
                .accessibilityIdentifier("forge-caption-counts-change-\(row.slashedPath)")
        }
    }

    private func missing(_ count: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(count == 1 ? "1 more changed file is not listed." : "\(count) more changed files are not listed.")
                .font(.footnote)
                .foregroundStyle(Color.primary.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("forge-changes-missing-text")
            OpenOnWebButton(openWeb: openWeb)
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .padding(.top, 4)
                .accessibilityIdentifier("forge-changes-missing-web")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("forge-changes-missing")
    }

    private var placeholder: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Commit subject of an average length").font(.system(.title3, design: .serif))
                Text("A paragraph that says why the change was made and what it touches.").font(.body)
                Text("Author · 3 h · 0a1b2c3").font(.footnote)
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 14)
            ForgeRule()
            VStack(spacing: 0) {
                ForEach(0..<4, id: \.self) { _ in
                    HStack(alignment: .top, spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Sources/Kit/File.swift").font(.body.monospaced())
                            Text("modified").font(.footnote)
                        }
                        Spacer(minLength: 0)
                        Text("+00 −00").font(.footnote.monospaced())
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .frame(minHeight: 44)
                }
            }
            .padding(.vertical, 6)
            Spacer(minLength: 0)
        }
        .redacted(reason: .placeholder)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading commit")
    }
}

extension FileChangeRow.Kind {
    var title: String {
        switch self {
        case .added: "added"
        case .modified: "modified"
        case .deleted: "deleted"
        }
    }
}

extension FileChangeRow {
    var slashedPath: String {
        change.path.segments.joined(separator: "/")
    }

    var spokenOutcome: String {
        switch diff {
        case .pending: "comparing"
        case let .patch(patch): "\(patch.added) added, \(patch.deleted) deleted"
        case .identical: "identical"
        case .endingsOnly: "line endings changed"
        case .binary: "binary"
        case .tooLarge: "too large"
        case .notLoaded: "not sent"
        case .exceeded: "not compared"
        }
    }

    var spoken: String {
        [slashedPath, kind.title, spokenOutcome].joined(separator: ", ")
    }

    static func counts(added: Int, deleted: Int) -> String {
        "+\(added) −\(deleted)"
    }
}

extension DiffDisplay {
    var word: String {
        switch self {
        case .pending: "comparing"
        case .patch: "changed"
        case .identical: "identical"
        case .endingsOnly: "line endings"
        case .binary: "binary"
        case .tooLarge: "too large"
        case .notLoaded: "not sent"
        case .exceeded: "not compared"
        }
    }
}
