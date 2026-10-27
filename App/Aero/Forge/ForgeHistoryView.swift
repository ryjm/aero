import AeroKit
import SwiftUI
import UrgitKit

struct ForgeHistoryView: View {
    let header: AnyView
    let history: HistoryState
    let route: ForgeRoute
    let attempt: Int
    let revision: GitRevision
    let revisionName: String
    let now: @MainActor () -> Date
    let openCommit: @MainActor (CommitID) -> Void
    let loadHistory: @MainActor () async -> Void
    let loadMore: @MainActor () -> Void
    let retry: @MainActor () -> Void
    let openWeb: @MainActor () async -> Void

    static let pageCap = 10_000
    private static let lazyAbove = 1_000
    private static let space = "forge-history-scroll"

    var body: some View {
        VStack(spacing: 0) {
            switch history {
            case .idle, .loading:
                ScrollView {
                    VStack(spacing: 0) {
                        header
                        placeholderRows
                    }
                    .forgeHistoryContent()
                }
                .scrollBounceBehavior(.basedOnSize)
            case .empty:
                ScrollView {
                    VStack(spacing: 0) {
                        header
                        Text("No commits on \(revisionName)")
                            .font(.subheadline)
                            .foregroundStyle(Color.primary.opacity(0.8))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(20)
                            .accessibilityIdentifier("forge-history-empty")
                    }
                    .forgeHistoryContent()
                }
                .scrollBounceBehavior(.basedOnSize)
            case let .failed(problem):
                ScrollView {
                    VStack(spacing: 0) {
                        header
                        ForgeProblemView(problem: problem, retry: { retry() }, openWeb: openWeb)
                            .padding(16)
                    }
                    .forgeHistoryContent()
                }
                .scrollBounceBehavior(.basedOnSize)
            case let .loaded(rows, total, more):
                list(rows, total: total, more: more)
            }
        }
        .task(id: HistoryLoadKey(route: route, revision: revision, attempt: attempt, history: history)) { await loadHistory() }
    }

    private func list(_ rows: [CommitRow], total: HistoryCount, more: HistoryState.More) -> some View {
        GeometryReader { viewport in
            ScrollView {
                if rows.count > Self.lazyAbove {
                    LazyVStack(spacing: 0) {
                        header
                        listRows(rows, total: total, more: more, viewportHeight: viewport.size.height)
                    }
                    .forgeHistoryContent()
                } else {
                    VStack(spacing: 0) {
                        header
                        listRows(rows, total: total, more: more, viewportHeight: viewport.size.height)
                    }
                    .forgeHistoryContent()
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .coordinateSpace(.named(Self.space))
        }
    }

    @ViewBuilder private func listRows(_ rows: [CommitRow], total: HistoryCount, more: HistoryState.More, viewportHeight: CGFloat) -> some View {
        Color.clear.frame(height: 6)
        ForEach(rows) { row in
            commitRow(row)
        }
        footer(more, total: total, viewportHeight: viewportHeight)
        Color.clear.frame(height: 6)
    }

    private func commitRow(_ row: CommitRow) -> some View {
        let age = row.when.map { Age.describe($0, from: now()) }
        return VStack(spacing: 0) {
            Button { openCommit(row.id) } label: {
                rowLabel(row, age: age)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(row.spoken(age: age))
            .accessibilityHint("Opens the commit")
            .accessibilityIdentifier("forge-commit-row-\(row.label)")
            ForgeRule().padding(.leading, 20)
        }
    }

    private func rowLabel(_ row: CommitRow, age: String?) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(row.subject)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("forge-subject-commit-\(row.label)")
                CommitFactStrip(row: row, age: age)
            }
            Spacer(minLength: 0)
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

    @ViewBuilder private func footer(_ more: HistoryState.More, total: HistoryCount, viewportHeight: CGFloat) -> some View {
        switch more {
        case let .available(cursor):
            loadingRow
                .onGeometryChange(for: Bool.self) { proxy in
                    proxy.frame(in: .named(Self.space)).minY < viewportHeight
                } action: { visible in
                    if visible { loadMore() }
                }
                .id(cursor)
        case .loading:
            loadingRow
        case let .failed(_, problem):
            VStack(spacing: 0) {
                ForgeProblemView(problem: problem, retry: { loadMore() }, openWeb: openWeb)
            }
            .padding(16)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("forge-history-more-failed")
        case .end:
            Text(Self.describe(total))
                .font(.footnote)
                .fontWeight(.medium)
                .monospacedDigit()
                .foregroundStyle(Color.primary.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .accessibilityIdentifier("forge-history-end")
        case let .capped(beyond):
            VStack(alignment: .leading, spacing: 6) {
                Text(Self.describe(total, shown: beyond))
                    .font(.footnote)
                    .fontWeight(.medium)
                    .monospacedDigit()
                    .foregroundStyle(Color.primary.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
                Text("The ship pages \(Self.grouped(Self.pageCap)) commits; open on web for the rest.")
                    .font(.footnote)
                    .foregroundStyle(Color.primary.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
                OpenOnWebButton(openWeb: openWeb)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .padding(.top, 4)
                    .accessibilityIdentifier("forge-history-capped-web")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("forge-history-capped")
        }
    }

    private var loadingRow: some View {
        placeholderRow
            .redacted(reason: .placeholder)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Loading more commits")
            .accessibilityIdentifier("forge-history-more")
    }

    private var placeholderRows: some View {
        VStack(spacing: 0) {
            ForEach(0..<6, id: \.self) { _ in
                placeholderRow
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .redacted(reason: .placeholder)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading history")
    }

    private var placeholderRow: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Commit subject of an average length").font(.body)
            Text("Author · 3 h · 0a1b2c3").font(.footnote)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
    }

    static func describe(_ total: HistoryCount) -> String {
        switch total {
        case let .exact(count): count == 1 ? "1 commit" : "\(grouped(count)) commits"
        case let .atLeast(count): "At least \(grouped(count)) commits"
        }
    }

    static func describe(_ total: HistoryCount, shown: Int) -> String {
        switch total {
        case let .exact(count): "\(grouped(shown)) of \(grouped(count)) commits"
        case let .atLeast(count): "\(grouped(shown)) of at least \(grouped(count)) commits"
        }
    }

    static func grouped(_ count: Int) -> String {
        let digits = Array(String(count))
        var text = ""
        for (index, digit) in digits.enumerated() {
            if index > 0, (digits.count - index).isMultiple(of: 3) {
                text.append("\u{202F}")
            }
            text.append(digit)
        }
        return text
    }
}

struct CommitFactStrip: View {
    let facts: [CommitFact]
    let scope: String
    @Environment(\.dynamicTypeSize) private var typeSize

    init(row: CommitRow, age: String?) {
        self.init(facts: row.facts(age: age), scope: "commit-\(row.label)")
    }

    init(facts: [CommitFact], scope: String) {
        self.facts = facts
        self.scope = scope
    }

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(facts) { fact in
                    caption(fact)
                }
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                ForEach(facts.indices, id: \.self) { index in
                    if index > 0 {
                        Text("·")
                            .font(.footnote)
                            .foregroundStyle(Color.primary.opacity(0.8))
                            .accessibilityHidden(true)
                    }
                    caption(facts[index])
                }
            }
        }
    }

    private func caption(_ fact: CommitFact) -> some View {
        Text(fact.text)
            .font(fact.kind.isMonospaced ? .footnote.monospaced() : .footnote)
            .fontWeight(fact.kind.isEmphasised ? .medium : .regular)
            .monospacedDigit()
            .fixedSize(horizontal: fact.kind != .author, vertical: true)
            .foregroundStyle(Color.primary.opacity(0.8))
            .accessibilityLabel(fact.spoken)
            .accessibilityIdentifier("forge-caption-\(fact.kind.rawValue)-\(scope)")
    }
}

struct CommitFact: Identifiable {
    enum Kind: String {
        case author
        case age
        case label
        case merge
        case change
        case counts

        var isMonospaced: Bool {
            switch self {
            case .label, .counts: true
            case .author, .age, .merge, .change: false
            }
        }

        var isEmphasised: Bool {
            switch self {
            case .age, .label, .counts: true
            case .author, .merge, .change: false
            }
        }
    }

    let kind: Kind
    let text: String
    let spoken: String

    init(kind: Kind, text: String, spoken: String? = nil) {
        self.kind = kind
        self.text = text
        self.spoken = spoken ?? text
    }

    var id: Kind { kind }
}

extension CommitRow {
    func facts(age: String?) -> [CommitFact] {
        var facts: [CommitFact] = []
        if let author { facts.append(CommitFact(kind: .author, text: author)) }
        if let age { facts.append(CommitFact(kind: .age, text: age)) }
        facts.append(CommitFact(kind: .label, text: label))
        if isMerge { facts.append(CommitFact(kind: .merge, text: "merge")) }
        return facts
    }

    func spoken(age: String?) -> String {
        ([subject] + facts(age: age).map(\.text)).joined(separator: ", ")
    }
}

private extension View {
    func forgeHistoryContent() -> some View {
        accessibilityElement(children: .contain)
            .accessibilityIdentifier("forge-history")
    }
}
