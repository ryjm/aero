import AeroKit
import SwiftUI
import UrgitKit

struct ForgeRepoView: View {
    let repo: RepoState
    let attempt: Int
    let now: @MainActor () -> Date
    let selectTab: @MainActor (ForgeTab) -> Void
    let enter: @MainActor (DirectoryPath) -> Void
    let openFile: @MainActor (FilePath) -> Void
    let openCommit: @MainActor (CommitID) -> Void
    let loadHistory: @MainActor () async -> Void
    let loadMore: @MainActor () -> Void
    let retry: @MainActor () -> Void
    let openWeb: @MainActor () async -> Void
    let slide: AnyTransition
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var iconWidth = 24.0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 14)
            ForgeRule()
            ZStack {
                content
            }
            .clipped()
        }
        .forgeSheet()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("forge-repo")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(repo.repository.name.value)
                .font(.system(.title2, design: .serif))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if !repo.repository.description.isEmpty {
                Text(repo.repository.description)
                    .font(.subheadline)
                    .foregroundStyle(Color.primary.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
            }
            let strip = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                : AnyLayout(HStackLayout(spacing: 10))
            strip {
                branch
                tabs
            }
            if repo.tab == .code, !repo.directory.isRoot {
                Text(repo.directory.segments.joined(separator: " / "))
                    .font(.footnote.monospaced())
                    .foregroundStyle(Color.primary.opacity(0.8))
                    .lineLimit(2)
                    .truncationMode(.head)
                    .accessibilityLabel("Folder \(repo.directory.segments.joined(separator: ", "))")
            }
        }
    }

    private var revisionName: String {
        switch repo.revision {
        case let .ref(name): name.short
        case let .commit(oid): oid.short
        }
    }

    private var branch: some View {
        Label(revisionName, systemImage: "arrow.triangle.branch")
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(.tertiarySystemFill), in: Capsule())
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Branch \(revisionName)")
            .accessibilityIdentifier("forge-branch")
    }

    private var tabs: some View {
        let large = typeSize.isAccessibilitySize
        let layout = large
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 0))
        return layout {
            ForEach(ForgeTab.allCases, id: \.self) { tab in
                let selected = tab == repo.tab
                Text(tab.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(selected ? Color.shore : Color.primary.opacity(0.8))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .frame(maxWidth: large ? CGFloat.infinity : nil, minHeight: 44, alignment: .leading)
                    .background {
                        if selected {
                            Capsule().fill(Color.tide)
                        } else if large {
                            Capsule().fill(Color.primary.opacity(0.07))
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { selectTab(tab) }
                    .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                    .accessibilityLabel(tab.title)
                    .accessibilityIdentifier("forge-tab-\(tab.rawValue)")
            }
        }
        .padding(large ? 0 : 3)
        .background {
            if !large { Capsule().fill(Color.primary.opacity(0.07)) }
        }
    }

    @ViewBuilder private var content: some View {
        switch repo.tab {
        case .code:
            tree
        case .history:
            ForgeHistoryView(
                history: repo.history, repository: repo.repository, route: .repo(repo.repository.name), attempt: attempt, revisionName: revisionName, now: now,
                openCommit: openCommit, loadHistory: loadHistory, loadMore: loadMore, retry: retry, openWeb: openWeb
            )
        }
    }

    @ViewBuilder private var tree: some View {
        switch repo.tree {
        case .loading:
            placeholderRows
        case let .failed(problem):
            ScrollView {
                ForgeProblemView(problem: problem, retry: { retry() }, openWeb: openWeb)
                    .padding(16)
            }
            .scrollBounceBehavior(.basedOnSize)
        case let .loaded(tree), let .refreshing(tree):
            let nodes = tree.children(at: repo.directory) ?? []
            ScrollView {
                if nodes.isEmpty {
                    Text("No files on \(revisionName)")
                        .font(.subheadline)
                        .foregroundStyle(Color.primary.opacity(0.8))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(20)
                } else {
                    VStack(spacing: 0) {
                        ForEach(nodes, id: \.rowKey) { node in
                            row(node)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .id(repo.directory)
            .transition(slide)
        }
    }

    private var placeholderRows: some View {
        VStack(spacing: 0) {
            ForEach(0..<6, id: \.self) { _ in
                HStack(spacing: 12) {
                    Image(systemName: "doc.text").frame(width: iconWidth)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Filename.swift").font(.body.monospaced())
                        Text("Last commit subject").font(.footnote)
                    }
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .frame(minHeight: 44)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .redacted(reason: .placeholder)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading files")
    }

    private func row(_ node: FileTree.Node) -> some View {
        let path = (repo.directory.segments + [node.name]).joined(separator: "/")
        let isDirectory: Bool
        if case .directory = node { isDirectory = true } else { isDirectory = false }
        let when = node.lastCommit.flatMap { $0.committer?.when?.instant ?? $0.author?.when?.instant }
        let age = when.map { Age.describe($0, from: now()) }
        return VStack(spacing: 0) {
            Button {
                switch node {
                case let .directory(directory): enter(directory.path)
                case let .file(file): openFile(file.path)
                }
            } label: {
                rowLabel(node, isDirectory: isDirectory, age: age)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                ["\(isDirectory ? "Folder" : "File") \(node.name)", node.lastCommit?.subject, age]
                    .compactMap { $0 }
                    .joined(separator: ", ")
            )
            .accessibilityHint(isDirectory ? "Opens the folder" : "Opens the file")
            .accessibilityIdentifier("forge-node-\(path)")
            ForgeRule().padding(.leading, 20)
        }
    }

    private func rowLabel(_ node: FileTree.Node, isDirectory: Bool, age: String?) -> some View {
        let large = typeSize.isAccessibilitySize
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: isDirectory ? "folder.fill" : "doc.text")
                .foregroundStyle(isDirectory ? Color.tide : Color.primary.opacity(0.8))
                .frame(width: iconWidth)
                .padding(.top, 2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(node.name)
                        .font(.body.monospaced())
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("forge-name-node-\(node.name)")
                    Spacer(minLength: 0)
                    if let age, !large {
                        ageCaption(age, node: node)
                    }
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.primary.opacity(0.4))
                        .accessibilityHidden(true)
                }
                if let age, large {
                    ageCaption(age, node: node)
                }
                if let subject = node.lastCommit?.subject {
                    Text(subject)
                        .font(.footnote)
                        .foregroundStyle(Color.primary.opacity(0.8))
                        .lineLimit(large ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("forge-caption-subject-node-\(node.name)")
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private func ageCaption(_ age: String, node: FileTree.Node) -> some View {
        Text(age)
            .font(.footnote)
            .fontWeight(.medium)
            .monospacedDigit()
            .fixedSize()
            .foregroundStyle(Color.primary.opacity(0.8))
            .accessibilityIdentifier("forge-caption-age-node-\(node.name)")
    }
}

private struct ForgeRowKey: Hashable {
    let isDirectory: Bool
    let name: String
}

private extension FileTree.Node {
    var rowKey: ForgeRowKey {
        switch self {
        case .directory: ForgeRowKey(isDirectory: true, name: name)
        case .file: ForgeRowKey(isDirectory: false, name: name)
        }
    }
}

struct ForgeRule: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.1))
            .frame(height: 1)
            .accessibilityHidden(true)
    }
}

extension View {
    func forgeSheet() -> some View {
        let shape = RoundedRectangle(cornerRadius: 32, style: .continuous)
        return background(Color.shore)
            .clipShape(shape)
            .overlay(shape.stroke(Color.primary.opacity(0.12), lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 14, y: 5)
            .padding(.horizontal, 12)
            .padding(.top, 4)
            .padding(.bottom, 8)
    }
}
