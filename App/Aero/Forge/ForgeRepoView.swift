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
    let retryReadme: @MainActor () -> Void
    let chooseRef: @MainActor (RefName) -> Void
    let setChoosingRef: @MainActor (Bool) -> Void
    let openBranches: @MainActor () -> Void
    let openCompare: @MainActor () -> Void
    let setShowingDesk: @MainActor (Bool) -> Void
    let retrySync: @MainActor () -> Void
    let openWeb: @MainActor () async -> Void
    let slide: AnyTransition
    @ScaledMetric(relativeTo: .body) private var scaledIcon = 24.0

    private static let lazyAbove = 1_000

    var body: some View {
        ZStack {
            content
        }
        .sheet(isPresented: Binding(get: { repo.showingDesk }, set: { setShowingDesk($0) })) {
            ForgeDeskSheet(
                sync: repo.sync, repository: repo.repository.name, now: now, retry: retrySync, close: { setShowingDesk(false) }
            )
        }
        .clipped()
        .forgeSheet()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("forge-repo")
        .sheet(isPresented: Binding(get: { repo.choosingRef }, set: { setChoosingRef($0) })) {
            ForgeRefSheet(refs: repo.refs, choose: chooseRef, close: { setChoosingRef(false) })
        }
    }

    private var revisionName: String {
        switch repo.revision {
        case let .ref(name): name.short
        case let .commit(oid): oid.short
        }
    }

    private var iconWidth: CGFloat { min(scaledIcon, 36) }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForgeRepoHeader(
                repo: repo, revisionName: revisionName, selectTab: selectTab, openRefs: { setChoosingRef(true) }, openBranches: openBranches,
                openCompare: openCompare, openDesk: { setShowingDesk(true) }, retrySync: retrySync
            )
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 10)
            ForgeRule()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var content: some View {
        switch repo.tab {
        case .code:
            tree
        case .history:
            ForgeHistoryView(
                header: AnyView(header), history: repo.history, repository: repo.repository, route: .repo(repo.repository.name),
                attempt: attempt, revision: repo.revision, revisionName: revisionName, now: now,
                openCommit: openCommit, loadHistory: loadHistory, loadMore: loadMore, retry: retry, openWeb: openWeb
            )
        }
    }

    @ViewBuilder private var tree: some View {
        switch repo.tree {
        case .loading:
            ScrollView {
                VStack(spacing: 0) {
                    header
                    placeholderRows
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        case let .failed(problem):
            ScrollView {
                VStack(spacing: 0) {
                    header
                    ForgeProblemView(problem: problem, retry: { retry() }, openWeb: openWeb)
                        .padding(16)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        case let .loaded(tree), let .refreshing(tree):
            let nodes = tree.children(at: repo.directory) ?? []
            ScrollView {
                if nodes.count > Self.lazyAbove {
                    LazyVStack(spacing: 0) {
                        header
                        treeRows(nodes)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("forge-tree")
                } else {
                    VStack(spacing: 0) {
                        header
                        treeRows(nodes)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("forge-tree")
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .id(repo.directory)
            .transition(slide)
        }
    }

    @ViewBuilder private func treeRows(_ nodes: [FileTree.Node]) -> some View {
        if nodes.isEmpty {
            Text("No files on \(revisionName)")
                .font(.subheadline)
                .foregroundStyle(ForgeInk.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
        } else {
            Color.clear.frame(height: 4)
            ForEach(nodes, id: \.rowKey) { node in
                row(node)
            }
        }
        if repo.readme != .none {
            ForgeReadmeView(readme: repo.readme, openFile: openFile, retry: retryReadme)
        } else {
            Color.clear.frame(height: 12)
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
                .padding(.vertical, 8)
                .frame(minHeight: 44)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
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
                ForgeTreeRowLabel(node: node, isDirectory: isDirectory, age: age, iconWidth: iconWidth)
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button("Copy path", systemImage: "doc.on.doc") { ForgeClipboard.copy(path) }
            }
            .accessibilityLabel(
                ["\(isDirectory ? "Folder" : "File") \(node.name)", node.lastCommit.map { CommitSubject.shortened($0.subject) }, age]
                    .compactMap { $0 }
                    .joined(separator: ", ")
            )
            .accessibilityHint(isDirectory ? "Opens the folder" : "Opens the file")
            .accessibilityAction(named: "Copy path") { ForgeClipboard.copy(path) }
            .accessibilityIdentifier("forge-node-\(path)")
            ForgeRule().padding(.leading, 20)
        }
    }
}

private struct ForgeTreeRowLabel: View {
    let node: FileTree.Node
    let isDirectory: Bool
    let age: String?
    let iconWidth: CGFloat
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let large = typeSize.isAccessibilitySize
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: isDirectory ? "folder.fill" : "doc.text")
                .foregroundStyle(isDirectory ? Color.tide : ForgeInk.secondary)
                .frame(width: iconWidth)
                .padding(.top, 3)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(large ? node.name.softWrapped : node.name)
                        .font(.body.monospaced())
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(node.name)
                        .accessibilityIdentifier("forge-name-node-\(node.name)")
                    Spacer(minLength: 0)
                    if let age, !large {
                        ageCaption(age)
                    }
                    if isDirectory {
                        ForgeChevron()
                    }
                }
                if let age, large {
                    ageCaption(age)
                }
                if let subject = node.lastCommit.map({ CommitSubject.shortened($0.subject) }) {
                    Text(subject)
                        .font(.footnote)
                        .foregroundStyle(ForgeInk.secondary)
                        .lineLimit(large ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(subject)
                        .accessibilityIdentifier("forge-caption-subject-node-\(node.name)")
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private func ageCaption(_ age: String) -> some View {
        Text(age)
            .font(.footnote)
            .fontWeight(.medium)
            .monospacedDigit()
            .fixedSize()
            .foregroundStyle(ForgeInk.secondary)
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
