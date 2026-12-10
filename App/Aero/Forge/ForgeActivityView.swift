import AeroKit
import SwiftUI
import UrgitKit

struct ForgeActivityView: View {
    let activity: Loadable<ActivityFeed>
    @Binding var repos: ReposState
    let client: UrgitClient
    let now: @MainActor () -> Date
    let calendar: Calendar
    let open: @MainActor (RepoCard) -> Void
    let retry: @MainActor () -> Void
    let openWeb: @MainActor () async -> Void
    @State private var reposAttempt = 0

    var body: some View {
        TimelineView(.everyMinute) { _ in
            sheet(now: now())
        }
        .task { await ForgeReposFlow(client: client, repos: $repos, attempt: $reposAttempt).load() }
    }

    private func sheet(now: Date) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text("Activity")
                    .font(ForgeType.display)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, 20)
                    .padding(.top, 18)
                    .padding(.bottom, 4)
                content(now: now)
                Color.clear.frame(height: 10)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .forgeSheet()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("forge-activity")
    }

    @ViewBuilder private func content(now: Date) -> some View {
        switch activity {
        case .loading:
            placeholder
        case let .failed(problem):
            ForgeProblemView(problem: problem, retry: { retry() }, openWeb: openWeb)
                .padding(16)
        case let .loaded(feed), let .refreshing(feed):
            if feed.events.isEmpty {
                empty
            } else {
                days(feed, now: now)
            }
        }
    }

    @ViewBuilder private func days(_ feed: ActivityFeed, now: Date) -> some View {
        let cardsByName = repos.cardsByName
        ForEach(feed.days) { day in
            ForgeActivityDayHeader(title: ActivityDay.title(for: day.start, now: now, calendar: calendar))
            ForEach(day.events) { event in
                ForgeActivityRow(event: event, card: event.card(in: cardsByName), now: now, open: open)
            }
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("No activity yet", systemImage: "point.3.connected.trianglepath.dotted")
        } description: {
            Text("Forks, pushes and pull requests from other ships will show up here.")
                .foregroundStyle(.primary)
        }
        .padding(.vertical, 12)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("forge-activity-empty")
    }

    private var placeholder: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Today")
                .font(ForgeType.heading)
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 6)
            ForEach(0..<3, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 4) {
                    Text("repository").font(ForgeType.title)
                    Text("Push · ~sampel-palnet").font(.footnote)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                ForgeRule().padding(.leading, 20)
            }
        }
        .redacted(reason: .placeholder)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading activity")
    }
}

private struct ForgeActivityDayHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(ForgeType.heading)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("forge-activity-day-\(title)")
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 4)
    }
}

private struct ForgeActivityRow: View {
    let event: ActivityEvent
    let card: RepoCard?
    let now: Date
    let open: @MainActor (RepoCard) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var symbolWidth = 22.0

    var body: some View {
        VStack(spacing: 0) {
            if let card {
                Button { open(card) } label: {
                    label(opens: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(event.spoken(now: now))
                .accessibilityHint("Opens the repository")
                .accessibilityIdentifier("forge-activity-row-\(event.id)")
            } else {
                label(opens: false)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(event.spoken(now: now))
                    .accessibilityIdentifier("forge-activity-row-\(event.id)")
            }
            ForgeRule().padding(.leading, typeSize.isAccessibilitySize ? 20 : 32 + symbolWidth)
        }
    }

    private func label(opens: Bool) -> some View {
        let large = typeSize.isAccessibilitySize
        let age = Age.describe(event.when, from: now)
        return HStack(alignment: .firstTextBaseline, spacing: 12) {
            if !large {
                symbol
                    .frame(width: symbolWidth)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(large ? event.repository.softWrapped : event.repository)
                        .font(ForgeType.title)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(event.repository)
                    Spacer(minLength: 0)
                    if !large {
                        ageCaption(age)
                    }
                    if opens {
                        ForgeChevron()
                    }
                }
                facts(large: large)
                if !event.message.isEmpty {
                    Text(event.message)
                        .font(.footnote)
                        .foregroundStyle(ForgeInk.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel(event.message)
                }
                if large {
                    ageCaption(age)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var symbol: some View {
        Image(systemName: event.symbol)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(ForgeInk.secondary)
            .accessibilityHidden(true)
    }

    @ViewBuilder private func facts(large: Bool) -> some View {
        if large {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    symbol
                    kind
                }
                ship
                status
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                kind
                separator
                ship
                if event.statusWord != nil {
                    separator
                    status
                }
            }
        }
    }

    private var kind: some View {
        Text(event.word)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(ForgeInk.secondary)
            .fixedSize()
            .accessibilityIdentifier("forge-activity-kind-\(event.id)")
    }

    private var ship: some View {
        Text(event.ship.name)
            .font(.footnote.monospaced())
            .foregroundStyle(ForgeInk.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(event.ship.name)
            .accessibilityIdentifier("forge-activity-ship-\(event.id)")
    }

    @ViewBuilder private var status: some View {
        if let word = event.statusWord {
            Text(verbatim: word.prefix(1).uppercased() + String(word.dropFirst()))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(ForgeInk.secondary)
                .fixedSize()
        }
    }

    private var separator: some View {
        Text("·")
            .font(.footnote)
            .foregroundStyle(ForgeInk.secondary)
            .accessibilityHidden(true)
    }

    private func ageCaption(_ age: String) -> some View {
        Text(age)
            .font(.footnote)
            .fontWeight(.medium)
            .monospacedDigit()
            .fixedSize()
            .foregroundStyle(ForgeInk.secondary)
            .accessibilityIdentifier("forge-activity-age-\(event.id)")
    }
}

struct ForgeTicker: View {
    let event: ActivityEvent?
    let arrivals: Int
    let now: Date
    let open: @MainActor () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: open) {
            ZStack(alignment: .leading) {
                if let event {
                    line(event)
                        .id(event.id)
                        .transition(arrival)
                } else {
                    idle
                }
            }
            .padding(.horizontal, 32)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .clipped()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .padding(.top, 2)
        .sensoryFeedback(.impact(weight: .light), trigger: arrivals)
        .accessibilityLabel(event.map { $0.spoken(now: now) } ?? "Activity")
        .accessibilityHint("Opens activity")
        .accessibilityIdentifier("forge-ticker")
    }

    private var arrival: AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(insertion: .move(edge: .leading).combined(with: .opacity), removal: .opacity)
    }

    private var idle: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("Activity")
                .font(.subheadline.weight(.semibold))
            Spacer(minLength: 0)
            chevron
        }
    }

    private func line(_ event: ActivityEvent) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if !typeSize.isAccessibilitySize {
                symbol(event)
            }
            sentence(event)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            ageCaption(Age.describe(event.when, from: now))
            chevron
        }
        .padding(.vertical, 8)
    }

    private func symbol(_ event: ActivityEvent) -> some View {
        Image(systemName: event.symbol)
            .font(.subheadline.weight(.semibold))
            .accessibilityHidden(true)
    }

    private func sentence(_ event: ActivityEvent) -> some View {
        event.parts.reduce(Text(verbatim: "")) { (text: Text, part: ActivityEvent.Part) -> Text in
            switch part {
            case let .words(words):
                text + Text(verbatim: words)
            case let .ship(name):
                text + Text(verbatim: name).font(.subheadline.monospaced()).fontWeight(.semibold)
            case let .repository(name):
                text + Text(verbatim: name).fontWeight(.semibold)
            }
        }
        .font(.subheadline)
        .accessibilityLabel(event.sentence)
        .accessibilityIdentifier("forge-ticker-sentence")
    }

    private func ageCaption(_ age: String) -> some View {
        Text(age)
            .font(.footnote.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(.white.opacity(0.85))
            .fixedSize()
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.white.opacity(0.7))
            .accessibilityHidden(true)
    }
}
