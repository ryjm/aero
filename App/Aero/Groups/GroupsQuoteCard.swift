import AeroKit
import SwiftUI

private struct OpenQuoteKey: EnvironmentKey {
    static var defaultValue: (@MainActor (Cite) -> Void)? { nil }
}

extension EnvironmentValues {
    var openQuote: (@MainActor (Cite) -> Void)? {
        get { self[OpenQuoteKey.self] }
        set { self[OpenQuoteKey.self] = newValue }
    }
}

struct CiteView: View {
    let cite: Cite
    @Environment(GroupsHomeStore.self) private var home: GroupsHomeStore?

    static func leading(_ verses: [Verse]) -> [Cite] {
        var cites: [Cite] = []
        for verse in verses {
            guard case let .block(.cite(cite)) = verse else { break }
            cites.append(cite)
        }
        return cites
    }

    var body: some View {
        switch cite {
        case .post:
            QuoteCard(cite: cite)
        case let .group(flag):
            CiteChip(title: "Group", detail: flag.wire, symbol: "person.3", group: home?.groups[flag]?.value)
        case let .desk(flag, path):
            CiteChip(title: "App", detail: flag + path, symbol: "square.grid.2x2")
        case let .other(label):
            CiteChip(title: "Quoted post", detail: label, symbol: "quote.bubble")
        }
    }
}

enum QuoteSpeech {
    static func label(_ state: QuoteState, names: GroupsNames) -> String {
        switch state {
        case .loading: "Quote, loading"
        case let .loaded(quoted): "Quote from \(names.name(quoted.author)): \(quoted.snippet(names: names))"
        case .missing: "Quoted post isn't available"
        case .failed: "Couldn't load quote"
        }
    }
}

enum QuoteAction: Hashable {
    case open(Cite)
    case retry(Cite)

    /// Quotes after a message's first words are drawn inside the element that speaks for the whole message.
    static func all(_ verses: [Verse], state: (Cite) -> QuoteState?) -> [QuoteAction] {
        verses.drop { if case .block(.cite) = $0 { true } else { false } }.flatMap { verse -> [QuoteAction] in
            guard case let .block(.cite(cite)) = verse, case .post = cite else { return [] }
            return state(cite) == .failed ? [.open(cite), .retry(cite)] : [.open(cite)]
        }
    }
}

private struct QuoteCard: View {
    let cite: Cite
    @Environment(GroupsQuotes.self) private var quotes: GroupsQuotes?
    @Environment(\.openQuote) private var openQuote
    @Environment(\.groupsNames) private var names

    private var state: QuoteState {
        quotes?.state(cite) ?? .loading
    }

    private var footer: String {
        if let channel = state.quoted?.channel { return channel }
        return cite.label
    }

    var body: some View {
        QuoteFace(state: state, footer: footer, retry: retry)
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .onTapGesture { openQuote?(cite) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(QuoteSpeech.label(state, names: names))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { openQuote?(cite) }
            .accessibilityActions {
                if state == .failed {
                    Button("Retry") { retry() }
                }
            }
            .accessibilityIdentifier("groups-quote-\(cite.label)")
            .task(id: cite) { await quotes?.load(cite) }
    }

    private func retry() {
        guard let quotes else { return }
        let cite = self.cite
        Task { await quotes.retry(cite) }
    }
}

struct QuoteFace: View {
    let state: QuoteState
    let footer: String
    let retry: @MainActor () -> Void
    @Environment(\.groupsNames) private var names

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(Lantern.color)
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 4) {
                ZStack(alignment: .topLeading) {
                    skeleton
                        .redacted(reason: .placeholder)
                        .opacity(state == .loading ? 1 : 0)
                        .accessibilityHidden(true)
                    content
                }
                Text(state.quoted?.replyMissing == true ? "\(footer), reply not found" : footer)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 8)
        .padding(.leading, 8)
        .padding(.trailing, 12)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(.tertiarySystemFill)))
    }

    private var skeleton: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("sampel-palnet")
                .font(.footnote.weight(.semibold))
            Text("A quoted post is loading here, two lines of placeholder text keep its place.")
                .font(.subheadline)
                .lineLimit(2, reservesSpace: true)
        }
    }

    @ViewBuilder private var content: some View {
        switch state {
        case .loading:
            EmptyView()
        case let .loaded(quoted):
            VStack(alignment: .leading, spacing: 4) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        author(quoted)
                        time(quoted)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        author(quoted)
                        time(quoted)
                    }
                }
                let snippet = quoted.snippet(names: names)
                if !snippet.isEmpty {
                    Text(snippet)
                        .font(.subheadline)
                        .lineLimit(4)
                        .truncationMode(.tail)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        case .missing:
            Text("Quoted post isn't available")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        case .failed:
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Couldn't load quote")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button("Retry") { retry() }
                    .font(.subheadline.weight(.semibold))
                    .buttonStyle(.borderless)
            }
        }
    }

    private func author(_ quoted: QuotedPost) -> some View {
        Text(names.name(quoted.author))
            .font(.footnote.weight(.semibold))
            .lineLimit(1)
            .truncationMode(.middle)
    }

    private func time(_ quoted: QuotedPost) -> some View {
        Text(quoted.sent.formatted(.dateTime.month(.abbreviated).day().hour().minute()))
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }
}

private struct CiteChip: View {
    let title: String
    let detail: String
    let symbol: String
    var group: GroupSummary?

    var body: some View {
        HStack(spacing: 6) {
            if let group {
                GroupsAvatar(subject: .group(group), size: 20)
            } else {
                Image(systemName: symbol)
                    .foregroundStyle(Lantern.color)
            }
            Text(title)
                .font(.footnote.weight(.semibold))
            if !detail.isEmpty {
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Capsule().fill(Color(.tertiarySystemFill)))
        .accessibilityElement(children: .combine)
    }
}
