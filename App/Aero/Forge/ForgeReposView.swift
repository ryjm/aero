import AeroKit
import SwiftUI
import UrgitKit

struct ForgeReposView: View {
    @Binding var repos: ReposState
    let client: UrgitClient
    let ship: Ship
    let now: @MainActor () -> Date
    let open: @MainActor (RepoCard) -> Void
    let openWeb: @MainActor () async -> Void
    @State private var attempt = 0

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch repos {
                    case .loading:
                        placeholders
                    case .empty:
                        ForgeEmptyView(openWeb: openWeb)
                    case let .failed(problem):
                        ForgeProblemView(problem: problem, retry: {
                            repos = .loading
                            attempt += 1
                        }, openWeb: openWeb)
                    case let .loaded(cards), let .refreshing(cards):
                        ForEach(cards) { card in
                            Button { open(card) } label: {
                                ForgeRepoCard(card: card, ship: ship, now: now())
                            }
                            .buttonStyle(TactilePress())
                            .accessibilityLabel(card.spoken(ship: ship, now: now()))
                            .accessibilityHint("Opens the repository")
                            .accessibilityIdentifier("forge-card-\(card.name.value)")
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
            .scrollBounceBehavior(.basedOnSize)
            .refreshable { @MainActor in await flow.refresh() }
            .accessibilityAction(named: "Refresh") { Task { await flow.refresh() } }
            .accessibilityIdentifier("forge-refresh")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("forge-repos")
        .task(id: attempt) { await flow.resume() }
    }

    private var flow: ForgeReposFlow {
        ForgeReposFlow(client: client, repos: $repos, attempt: $attempt)
    }

    private var placeholders: some View {
        VStack(spacing: 14) {
            ForEach(0..<3, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 8) {
                    Text("Repository name").font(.system(.title3, design: .serif))
                    Text("What the repository is for").font(.subheadline)
                    Text("main · 2 branches").font(.footnote)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
                .background { HomeSurface(shape: RoundedRectangle(cornerRadius: HomeStyle.panelRadius, style: .continuous)) }
            }
        }
        .redacted(reason: .placeholder)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading repositories")
    }

}

@MainActor struct ForgeReposFlow {
    let client: UrgitClient
    @Binding var repos: ReposState
    @Binding var attempt: Int

    func resume() async {
        switch repos {
        case .loading:
            let loaded = await ForgeLoader.repos(client: client)
            guard !Task.isCancelled else { return }
            repos = loaded
            if let cards = loaded.cards { await upgrade(cards) }
        case let .refreshing(cards):
            repos = .loaded(cards)
            await upgrade(cards)
        case let .loaded(cards):
            await upgrade(cards)
        case .empty, .failed:
            return
        }
    }

    func refresh() async {
        if let cards = repos.cards { repos = .refreshing(cards) }
        let loaded = await ForgeLoader.repos(client: client)
        guard !Task.isCancelled else {
            if case let .refreshing(cards) = repos { repos = .loaded(cards) }
            return
        }
        repos = loaded
        attempt += 1
    }

    private func upgrade(_ cards: [RepoCard]) async {
        guard cards.contains(where: { $0.listing == .pending }) else { return }
        let token = attempt
        await ForgeLoader.upgrade(cards, client: client) { upgraded in
            guard token == attempt, case .loaded = repos else { return }
            repos = .loaded(upgraded)
        }
    }
}

extension RepoCard {
    func facts(ship: Ship) -> String {
        var parts = [head.short]
        switch branchCount {
        case 0: parts.append("no branches")
        case 1: parts.append("1 branch")
        default: parts.append("\(branchCount) branches")
        }
        if let desk { parts.append("desk \(desk.value)") }
        if repository.owner != ship { parts.append(repository.owner.name) }
        return parts.joined(separator: " · ")
    }

    func spoken(ship: Ship, now: Date) -> String {
        var parts = [name.value, visibility == .private ? "private" : "public"]
        if !description.isEmpty { parts.append(description) }
        parts.append(facts(ship: ship))
        if let lastSubject { parts.append(lastSubject) }
        if let lastWhen { parts.append(Age.describe(lastWhen, from: now)) }
        return parts.joined(separator: ", ")
    }
}

private struct ForgeRepoCard: View {
    let card: RepoCard
    let ship: Ship
    let now: Date
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: HomeStyle.panelRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(card.name.value)
                    .font(.system(.title3, design: .serif))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Label(card.visibility == .private ? "Private" : "Public", systemImage: card.visibility == .private ? "lock.fill" : "globe")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .fixedSize()
            }
            if !card.description.isEmpty {
                Text(card.description)
                    .font(.subheadline)
                    .foregroundStyle(Color.primary.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(card.facts(ship: ship))
                .font(.footnote)
                .foregroundStyle(Color.primary.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
            if let subject = card.lastSubject {
                let large = typeSize.isAccessibilitySize
                let layout = large
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
                layout {
                    Text(subject)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(large ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                    if !large { Spacer(minLength: 0) }
                    if let when = card.lastWhen {
                        Text(Age.describe(when, from: now))
                            .font(.footnote)
                            .fontWeight(.medium)
                            .monospacedDigit()
                            .fixedSize()
                            .foregroundStyle(Color.primary.opacity(0.8))
                            .accessibilityIdentifier("forge-caption-age-card-\(card.name.value)")
                    }
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background { HomeSurface(shape: shape) }
        .contentShape(shape)
    }
}

struct ForgeEmptyView: View {
    let openWeb: @MainActor () async -> Void

    var body: some View {
        ContentUnavailableView {
            Label("No repositories", systemImage: "books.vertical")
        } description: {
            Text("Create one in urgit on the web.")
                .foregroundStyle(.primary)
        } actions: {
            OpenOnWebButton(openWeb: openWeb)
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
        }
        .padding(.vertical, 12)
        .background { HomeSurface(shape: RoundedRectangle(cornerRadius: HomeStyle.panelRadius, style: .continuous)) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("forge-empty")
    }
}

struct ForgeProblemView: View {
    let problem: ForgeProblem
    let retry: @MainActor () async -> Void
    let openWeb: @MainActor () async -> Void
    @State private var retrying = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(problem.title, systemImage: "exclamationmark.circle.fill")
                .symbolRenderingMode(.multicolor)
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            Text(problem.message)
                .font(.subheadline)
                .foregroundStyle(Color.primary.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button { retrying = true } label: {
                    Text("Retry")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color(uiColor: .systemBackground))
                        .frame(minHeight: 32)
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .disabled(retrying)
                .accessibilityIdentifier("forge-retry")
                .task(id: retrying) {
                    guard retrying else { return }
                    await retry()
                    retrying = false
                }
                if problem.offersWeb {
                    OpenOnWebButton(openWeb: openWeb)
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                }
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .background { HomeSurface(shape: RoundedRectangle(cornerRadius: HomeStyle.panelRadius, style: .continuous)) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("forge-problem")
    }
}
