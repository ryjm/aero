import AeroKit
import SwiftUI
import UrgitKit

struct ForgeReposView: View {
    @Binding var repos: ReposState
    let ticker: ActivityTicker
    let client: UrgitClient
    let ship: Ship
    let now: @MainActor () -> Date
    let open: @MainActor (RepoCard) -> Void
    let openActivity: @MainActor () -> Void
    let openWeb: @MainActor () async -> Void
    @State private var attempt = 0

    var body: some View {
        VStack(spacing: 0) {
            TimelineView(.everyMinute) { _ in
                ForgeTicker(event: ticker.shown, arrivals: ticker.arrivals, now: now(), open: openActivity)
            }
            sheet
        }
        .task(id: attempt) { await flow.resume() }
    }

    private var sheet: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    switch repos {
                    case .loading:
                        placeholders
                    case .empty:
                        ForgeEmptyView(openWeb: openWeb)
                            .padding(12)
                    case let .failed(problem):
                        ForgeProblemView(problem: problem, retry: {
                            repos = .loading
                            attempt += 1
                        }, openWeb: openWeb)
                        .padding(16)
                    case let .loaded(cards), let .refreshing(cards):
                        Color.clear.frame(height: 6)
                        ForEach(cards) { card in
                            ForgeRepoRow(card: card, ship: ship, now: now(), open: { open(card) })
                        }
                        Color.clear.frame(height: 10)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .refreshable { @MainActor in await flow.refresh() }
            .accessibilityAction(named: "Refresh") { Task { await flow.refresh() } }
            .accessibilityIdentifier("forge-refresh")
        }
        .forgeSheet()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("forge-repos")
    }

    private var flow: ForgeReposFlow {
        ForgeReposFlow(client: client, repos: $repos, attempt: $attempt)
    }

    private var placeholders: some View {
        VStack(spacing: 0) {
            ForEach(0..<3, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 4) {
                    Text("Repository name").font(ForgeType.title)
                    Text("What the repository is for").font(.subheadline)
                    Text("Public · main").font(.footnote)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                ForgeRule().padding(.leading, 20)
            }
        }
        .padding(.top, 6)
        .redacted(reason: .placeholder)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading repositories")
    }
}

@MainActor struct ForgeReposFlow {
    let client: UrgitClient
    @Binding var repos: ReposState
    @Binding var attempt: Int

    func load() async {
        guard case .loading = repos else { return }
        let loaded = await ForgeLoader.repos(client: client)
        guard !Task.isCancelled else { return }
        repos = loaded
    }

    func resume() async {
        switch repos {
        case .loading:
            await load()
            guard !Task.isCancelled, let cards = repos.cards else { return }
            await upgrade(cards)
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
    func meta(ship: Ship) -> [String] {
        var parts = [visibility == .private ? "Private" : "Public", head.short]
        if owner != ship { parts.append(owner.name) }
        return parts
    }

    func spoken(ship: Ship, now: Date) -> String {
        var parts = [name.value]
        if !description.isEmpty { parts.append(description) }
        parts += meta(ship: ship)
        if let lastSubject { parts.append(lastSubject) }
        if let lastWhen { parts.append(Age.describe(lastWhen, from: now)) }
        return parts.joined(separator: ", ")
    }

    var origin: (title: String, text: String)? {
        if let github = repository.githubOrigin { return ("Copy GitHub path", "\(github.owner)/\(github.repository)") }
        if let peer = repository.peerOrigin { return ("Copy origin", "\(peer.ship.name)/\(peer.repository.value)") }
        return nil
    }
}

private struct ForgeRepoRow: View {
    let card: RepoCard
    let ship: Ship
    let now: Date
    let open: @MainActor () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: 0) {
            Button(action: open) {
                label
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button("Copy name", systemImage: "doc.on.doc") { ForgeClipboard.copy(card.name.value) }
                if let origin = card.origin {
                    Button(origin.title, systemImage: "link") { ForgeClipboard.copy(origin.text) }
                }
            }
            .accessibilityLabel(card.spoken(ship: ship, now: now))
            .accessibilityHint("Opens the repository")
            .accessibilityAction(named: "Copy name") { ForgeClipboard.copy(card.name.value) }
            .accessibilityIdentifier("forge-card-\(card.name.value)")
            ForgeRule().padding(.leading, 20)
        }
    }

    private var label: some View {
        let large = typeSize.isAccessibilitySize
        let age = card.lastWhen.map { Age.describe($0, from: now) }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(large ? card.name.value.softWrapped : card.name.value)
                    .font(ForgeType.title)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(card.name.value)
                    .accessibilityIdentifier("forge-name-card-\(card.name.value)")
                Spacer(minLength: 0)
                if let age, !large {
                    ageCaption(age)
                }
                ForgeChevron()
            }
            if !card.description.isEmpty {
                Text(card.description)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let subject = card.lastSubject {
                Text(subject)
                    .font(.footnote)
                    .foregroundStyle(ForgeInk.secondary)
                    .lineLimit(large ? nil : 1)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("forge-caption-subject-card-\(card.name.value)")
            }
            if let age, large {
                ageCaption(age)
            }
            ForgeMetaLine(facts: card.meta(ship: ship), scope: "card-\(card.name.value)")
                .padding(.top, 2)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func ageCaption(_ age: String) -> some View {
        Text(age)
            .font(.footnote)
            .fontWeight(.medium)
            .monospacedDigit()
            .fixedSize()
            .foregroundStyle(ForgeInk.secondary)
            .accessibilityIdentifier("forge-caption-age-card-\(card.name.value)")
    }
}

struct ForgeEmptyView: View {
    let openWeb: @MainActor () async -> Void

    var body: some View {
        ContentUnavailableView {
            Label("No repositories", systemImage: "books.vertical")
        } description: {
            Text("Create one in urgit on the web, then pull to refresh.")
                .foregroundStyle(.primary)
        } actions: {
            OpenOnWebButton(openWeb: openWeb)
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
        }
        .padding(.vertical, 12)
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
                .foregroundStyle(ForgeInk.secondary)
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
        .padding(4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("forge-problem")
    }
}
