import AeroKit
import SwiftUI
import UrgitKit

struct ForgeCompareView: View {
    let compare: CompareState
    let now: @MainActor () -> Date
    let pick: @MainActor (CompareSide?) -> Void
    let choose: @MainActor (RefName, CompareSide) -> Void
    let swap: @MainActor () -> Void
    let openCommit: @MainActor (CommitID) -> Void
    let retry: @MainActor () -> Void
    let openWeb: @MainActor () async -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private var large: Bool { typeSize.isAccessibilitySize }

    var body: some View {
        screen
            .sheet(item: Binding(get: { compare.picking }, set: { pick($0) })) { side in
                ForgeRefSheet(refs: compare.refs(for: side), title: side.title, choose: { choose($0, side) }, close: { pick(nil) })
            }
    }

    @ViewBuilder private var screen: some View {
        if let display = compare.load.display, !display.isEven {
            ForgeDiffView(
                opened: nil, rows: display.files, openWeb: openWeb, header: large ? nil : AnyView(pinnedPickers),
                lead: AnyView(ForgeCompareLead(display: display, repository: compare.repository, pickers: large ? AnyView(pickers) : nil,
                                               now: now, openCommit: openCommit, openWeb: openWeb)),
                identifier: "forge-compare"
            )
            .id(ForgeCompareKey(base: display.base, head: display.head))
        } else {
            VStack(alignment: .leading, spacing: 0) {
                if !large {
                    pinnedPickers
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if large {
                            pickers
                            ForgeRule()
                        }
                        status
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .forgeSheet()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("forge-compare")
        }
    }

    private var pinnedPickers: some View {
        VStack(alignment: .leading, spacing: 0) {
            pickers
            ForgeRule()
        }
    }

    private var pickers: some View {
        ForgeComparePickers(base: compare.base, head: compare.head, pick: { pick($0) }, swap: swap)
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)
    }

    @ViewBuilder private var status: some View {
        switch compare.load {
        case .same, .loaded:
            Text(compare.sameMessage)
                .font(ForgeType.title)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
                .accessibilityIdentifier("forge-compare-same")
        case .loading:
            placeholder
        case let .failed(problem):
            ForgeProblemView(problem: problem, retry: { retry() }, openWeb: openWeb)
                .padding(16)
        }
    }

    private var placeholder: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("3 commits, 4 files changed")
                .font(.subheadline)
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            ForEach(0..<3, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 3) {
                    Text("Commit subject of an average length").font(.body)
                    Text("Author · 3 h · 0a1b2c3").font(.footnote)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .frame(minHeight: 44)
            }
        }
        .redacted(reason: .placeholder)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Comparing")
        .accessibilityIdentifier("forge-compare-loading")
    }
}

private struct ForgeCompareKey: Hashable {
    let base: RefName
    let head: RefName
}

private struct ForgeComparePickers: View {
    let base: RefName
    let head: RefName
    let pick: @MainActor (CompareSide) -> Void
    let swap: @MainActor () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            stacked
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 4) {
                    picker(.base, ref: base)
                    swapButton(symbol: "arrow.left.arrow.right")
                    picker(.head, ref: head)
                }
                stacked
            }
        }
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 4) {
            picker(.base, ref: base)
            swapButton(symbol: "arrow.up.arrow.down")
            picker(.head, ref: head)
        }
    }

    private func picker(_ side: CompareSide, ref: RefName) -> some View {
        let large = typeSize.isAccessibilitySize
        return Button { pick(side) } label: {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(side.title)
                        .font(.caption)
                        .foregroundStyle(ForgeInk.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(large ? ref.short.softWrapped : ref.short)
                        .font(.subheadline.monospaced().weight(.semibold))
                        .foregroundStyle(Color.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption)
                    .foregroundStyle(ForgeInk.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(ForgeInk.wash, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(TactilePress())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(side.title) \(ref.short)")
        .accessibilityHint("Chooses a branch or tag")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("forge-compare-\(side.rawValue)")
    }

    private func swapButton(symbol: String) -> some View {
        Button(action: swap) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.tide)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Swap base and head")
        .accessibilityIdentifier("forge-compare-swap")
    }
}

private struct ForgeCompareLead: View {
    let display: CompareDisplay
    let repository: Repository
    let pickers: AnyView?
    let now: @MainActor () -> Date
    let openCommit: @MainActor (CommitID) -> Void
    let openWeb: @MainActor () async -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let pickers {
                pickers
                ForgeRule()
            }
            Text(display.summary)
                .font(.subheadline.weight(.medium))
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .accessibilityIdentifier("forge-compare-summary")
            if !display.commits.isEmpty {
                ForgeRule()
                commits
            }
            if !waiting.isEmpty || !withheld.isEmpty || display.missing > 0 {
                ForgeRule()
                files
            }
        }
    }

    private var commits: some View {
        let refs = CommitRef.byCommit(in: repository)
        return VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 6)
            ForEach(display.commits) { row in
                ForgeCommitRowView(
                    row: row, header: nil, refs: refs[row.id] ?? [], age: row.when.map { Age.describe($0, from: now()) }, open: openCommit
                )
            }
            Color.clear.frame(height: 6)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("forge-compare-commits")
    }

    private var waiting: [FileChangeRow] {
        display.files.filter { $0.diff == .pending }
    }

    private var withheld: [FileChangeRow] {
        display.files.filter { row in
            switch row.diff {
            case .pending, .patch: false
            case .identical, .endingsOnly, .binary, .tooLarge, .notLoaded, .exceeded: true
            }
        }
    }

    private var files: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(withheld) { row in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(row.slashedPath)
                        .font(.footnote.monospaced())
                        .foregroundStyle(Color.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Text(row.diff.word)
                        .font(.footnote)
                        .fontWeight(.medium)
                        .foregroundStyle(ForgeInk.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .frame(minHeight: 44)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(row.slashedPath), \(row.kind.title), \(row.diff.word)")
                .accessibilityIdentifier("forge-compare-file-\(row.slashedPath)")
            }
            if !waiting.isEmpty {
                Text(waiting.count == 1 ? "Comparing 1 file" : "Comparing \(waiting.count) files")
                    .font(.footnote)
                    .foregroundStyle(ForgeInk.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .accessibilityIdentifier("forge-compare-pending")
            }
            if display.missing > 0 {
                VStack(alignment: .leading, spacing: 6) {
                    Text(display.missing == 1 ? "1 more changed file is not listed." : "\(display.missing) more changed files are not listed.")
                        .font(.footnote)
                        .foregroundStyle(ForgeInk.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    OpenOnWebButton(openWeb: openWeb)
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("forge-compare-missing")
            }
        }
    }
}
