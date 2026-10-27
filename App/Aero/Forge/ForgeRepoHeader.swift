import AeroKit
import SwiftUI
import UrgitKit

struct ForgeRepoHeader: View {
    let repo: RepoState
    let revisionName: String
    let selectTab: @MainActor (ForgeTab) -> Void
    let openRefs: @MainActor () -> Void
    let openBranches: @MainActor () -> Void
    let openCompare: @MainActor () -> Void
    let openDesk: @MainActor () -> Void
    let retrySync: @MainActor () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(typeSize.isAccessibilitySize ? repo.repository.name.value.softWrapped : repo.repository.name.value)
                .font(ForgeType.display)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(repo.repository.name.value)
                .accessibilityAddTraits(.isHeader)
            if typeSize.isAccessibilitySize {
                controls
                    .padding(.vertical, 6)
            }
            if !repo.repository.description.isEmpty {
                Text(repo.repository.description)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForgeMetaLine(facts: facts, scope: "repo")
            if let desk {
                Text("%\(desk)")
                    .font(.footnote.monospaced())
                    .foregroundStyle(ForgeInk.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Desk \(desk)")
                    .accessibilityIdentifier("forge-desk")
            }
            if !typeSize.isAccessibilitySize {
                controls
                    .padding(.top, 6)
            }
            if repo.tab == .code, !repo.directory.isRoot {
                Text(repo.directory.segments.joined(separator: " / "))
                    .font(.footnote.monospaced())
                    .foregroundStyle(ForgeInk.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Folder \(repo.directory.segments.joined(separator: ", "))")
            }
        }
    }

    private var facts: [String] {
        let repository = repo.repository
        var facts = [repository.visibility == .private ? "Private" : "Public"]
        switch repository.branches.count {
        case 0: facts.append("no branches")
        case 1: facts.append("1 branch")
        case let count: facts.append("\(count) branches")
        }
        switch repository.tags.count {
        case 0: break
        case 1: facts.append("1 tag")
        case let count: facts.append("\(count) tags")
        }
        facts.append("default \(repository.head.short)")
        return facts
    }

    private var desk: String? {
        if case let .bound(desk, _, _, _) = repo.repository.binding { return desk.value }
        return nil
    }

    private var controls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 16) {
                ForgeTabSwitcher(selected: repo.tab, select: selectTab)
                Spacer(minLength: 0)
                refControls
            }
            VStack(alignment: .leading, spacing: 10) {
                refControls
                ForgeTabSwitcher(selected: repo.tab, select: selectTab)
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 4) {
                    refAndDesk
                    branchList
                }
                compareLink
                ForgeTabSwitcher(selected: repo.tab, select: selectTab)
            }
            VStack(alignment: .leading, spacing: 10) {
                refAndDesk
                HStack(alignment: .center, spacing: 4) {
                    branchList
                    compareLink
                }
                ForgeTabSwitcher(selected: repo.tab, select: selectTab)
            }
            VStack(alignment: .leading, spacing: 10) {
                branch
                sync
                branchList
                compareLink
                ForgeTabSwitcher(selected: repo.tab, select: selectTab)
            }
        }
    }

    private var refControls: some View {
        HStack(alignment: .center, spacing: 4) {
            refAndDesk
            branchList
            compareLink
        }
    }

    private var hasBranchList: Bool {
        repo.repository.branches.count > 1
    }

    @ViewBuilder private var branchList: some View {
        if hasBranchList {
            Button(action: openBranches) {
                Text("Branches")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.tide)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Compares each branch with \(repo.repository.head.short)")
            .accessibilityIdentifier("forge-branch-list-open")
        }
    }

    @ViewBuilder private var compareLink: some View {
        if repo.compared != nil {
            Button(action: openCompare) {
                Text("Compare")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.tide)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Compares two branches or tags")
            .accessibilityIdentifier("forge-compare-open")
        }
    }

    @ViewBuilder private var refAndDesk: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 10) {
                branch
                sync
            }
        } else {
            HStack(alignment: .center, spacing: 8) {
                branch
                sync
            }
        }
    }

    private var sync: some View {
        ForgeSyncBadge(
            badge: DeskBadge(repo.sync, repository: repo.repository.name),
            openDesk: openDesk,
            retry: retrySync
        )
    }

    private var revisionKind: (noun: String, symbol: String) {
        switch repo.revision {
        case let .ref(name) where name.kind == .tag: ("Tag", "tag")
        case .ref: ("Branch", "arrow.triangle.branch")
        case .commit: ("Commit", "number")
        }
    }

    private var branch: some View {
        let kind = revisionKind
        return Button(action: openRefs) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: kind.symbol)
                    .font(.subheadline)
                    .accessibilityHidden(true)
                Text(typeSize.isAccessibilitySize ? revisionName.softWrapped : revisionName)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minWidth: 44, minHeight: 44)
            .background(ForgeInk.wash, in: Capsule())
            .contentShape(Rectangle())
        }
        .buttonStyle(TactilePress())
        .contentShape(Rectangle())
        .disabled(repo.refs.isEmpty)
        .accessibilityLabel("\(kind.noun) \(revisionName)")
        .accessibilityHint("Chooses a branch or tag")
        .accessibilityIdentifier("forge-branch")
    }
}

struct ForgeSyncBadge: View {
    let badge: DeskBadge
    let openDesk: @MainActor () -> Void
    let retry: @MainActor () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: act) {
            HStack(alignment: .center, spacing: 6) {
                mark
                Text(badge.word)
                    .font(.subheadline.weight(.medium))
                    .monospacedDigit()
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
            }
            .font(.subheadline)
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minWidth: 44, minHeight: 44)
            .overlay(Capsule().strokeBorder(ForgeInk.hairline, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(TactilePress())
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
        .disabled(badge.action == .wait)
        .accessibilityLabel(badge.spoken)
        .accessibilityHint(badge.hint ?? "")
        .accessibilityShowsLargeContentViewer {
            Text(badge.word)
        }
        .accessibilityIdentifier("forge-sync")
    }

    @ViewBuilder private var mark: some View {
        if let symbol = badge.symbol {
            Image(systemName: symbol)
                .foregroundStyle(Color.tide)
                .accessibilityHidden(true)
        } else {
            ProgressView()
                .controlSize(.small)
                .accessibilityHidden(true)
        }
    }

    private func act() {
        switch badge.action {
        case .details: openDesk()
        case .retry: retry()
        case .wait: break
        }
    }
}

struct ForgeTabSwitcher: View {
    let selected: ForgeTab
    let select: @MainActor (ForgeTab) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .bottom, spacing: 24) {
                tabs
            }
            HStack(alignment: .bottom, spacing: 14) {
                tabs
            }
            VStack(alignment: .leading, spacing: 4) {
                tabs
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: selected)
    }

    @ViewBuilder private var tabs: some View {
        tabButton(.code)
        tabButton(.history)
    }

    @ViewBuilder private func tabButton(_ tab: ForgeTab) -> some View {
        let isSelected = tab == selected
        Button {
            select(tab)
        } label: {
            Text(tab.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isSelected ? Color.primary : ForgeInk.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 10)
                .frame(minHeight: 44, alignment: .leading)
                .overlay(alignment: .bottom) {
                    Capsule()
                        .fill(isSelected ? Color.tide : Color.clear)
                        .frame(height: 3)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityShowsLargeContentViewer {
            Text(tab.title)
        }
        .accessibilityLabel(tab.title)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("forge-tab-\(tab.rawValue)")
    }
}
