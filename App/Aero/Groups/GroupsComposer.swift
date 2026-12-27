import AeroKit
import Observation
import SwiftUI

@MainActor @Observable
final class ComposerModel {
    let place: ComposePlace
    @ObservationIgnored let threads: GroupsThreads
    var text: String {
        didSet { threads.setDraft(text, for: place) }
    }

    init(place: ComposePlace, threads: GroupsThreads) {
        self.place = place
        self.threads = threads
        text = threads.draft(place)
    }

    var quote: StagedQuote? { threads.quote(place) }

    var showsSend: Bool {
        let sending = threads.pending(place).contains { $0.state == .sending && !$0.acknowledged }
        return ComposerRules.showsSend(text: text, me: threads.me, sending: sending)
    }

    func clearQuote() {
        threads.stageQuote(nil, for: place)
    }

    @discardableResult
    func submit() -> Task<Void, Never>? {
        guard showsSend else { return nil }
        let message = text
        let cite = quote?.cite
        let store = threads
        let target = place
        text = ""
        clearQuote()
        return Task { await store.send(message, to: target, cite: cite) }
    }
}

struct GroupsComposer: View {
    let placeholder: String
    @State private var model: ComposerModel
    @FocusState private var focused: Bool

    init(placeholder: String, place: ComposePlace, threads: GroupsThreads) {
        self.placeholder = placeholder
        _model = State(initialValue: ComposerModel(place: place, threads: threads))
    }

    var body: some View {
        pill
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .frame(maxWidth: .infinity)
            .background { ComposerFade() }
            .onChange(of: model.quote) { (_: StagedQuote?, value: StagedQuote?) in
                if value != nil { focused = true }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("groups-composer")
    }

    private var pill: some View {
        let shape = RoundedRectangle(cornerRadius: ComposerEntry.channelHeight / 2, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            chip
            ComposerEntry(
                placeholder: placeholder, text: $model.text, focused: $focused,
                shown: model.showsSend, identifier: "groups-composer"
            ) { [model] in _ = model.submit() }
        }
        .background {
            shape.fill(Color(.secondarySystemGroupedBackground))
                .onTapGesture { focused = true }
        }
        .overlay(shape.strokeBorder(Color(.separator), lineWidth: 0.5))
    }

    @ViewBuilder private var chip: some View {
        if let quote = model.quote {
            let clear: @MainActor () -> Void = { [model] in model.clearQuote() }
            ComposerQuoteChip(quote: quote, clear: clear)
                .padding(.leading, 14)
                .padding(.trailing, 4)
                .padding(.top, 4)
            Divider()
                .padding(.horizontal, 14)
        }
    }
}

struct ComposerEntry: View {
    static let channelHeight: CGFloat = 36
    let placeholder: String
    @Binding var text: String
    let focused: FocusState<Bool>.Binding
    let shown: Bool
    let identifier: String
    var height = ComposerEntry.channelHeight
    var sending = false
    let submit: @MainActor () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let animation: Animation = reduceMotion ? .easeOut(duration: 0.15) : .spring(duration: 0.28, bounce: 0.25)
        let transition: AnyTransition = reduceMotion ? .opacity : .scale(scale: 0.4).combined(with: .opacity)
        return HStack(alignment: .bottom, spacing: 4) {
            field(trailing: shown || sending ? 0 : 14)
            if sending {
                ProgressView()
                    .frame(width: height, height: height)
                    .accessibilityLabel("Sending")
            } else if shown {
                send.transition(transition)
            }
        }
        .animation(animation, value: shown || sending)
    }

    private func field(trailing: CGFloat) -> some View {
        TextField(placeholder, text: $text, axis: .vertical)
            .lineLimit(1...ComposerRules.lineCap(typeSize))
            .font(.body)
            .focused(focused)
            .padding(.leading, 14)
            .padding(.trailing, trailing)
            .padding(.vertical, 5)
            .frame(minHeight: height)
            .accessibilityIdentifier("\(identifier)-field")
    }

    private var send: some View {
        let diameter = height - 8
        return Button(action: submit) {
            Image(systemName: "arrow.up.circle.fill")
                .resizable()
                .scaledToFit()
                .symbolRenderingMode(.palette)
                .foregroundStyle(Color(.systemBackground), Lantern.color)
                .frame(width: diameter, height: diameter)
                .hitTarget(diameter)
        }
        .buttonStyle(.plain)
        .padding(4)
        .accessibilityLabel("Send")
        .accessibilityIdentifier("\(identifier)-send")
    }
}

private struct ComposerQuoteChip: View {
    let quote: StagedQuote
    let clear: @MainActor () -> Void
    @Environment(\.groupsNames) private var names

    var body: some View {
        HStack(spacing: 6) {
            summary
            Button(action: clear) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .hitTarget(24)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove quote")
            .accessibilityIdentifier("groups-composer-quote-clear")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("groups-composer-quote")
    }

    private var summary: some View {
        let text = quote.summary(names: names)
        return HStack(spacing: 6) {
            Image(systemName: "quote.opening")
                .font(.footnote)
                .foregroundStyle(Lantern.color)
            Text(text.author)
                .font(.footnote.weight(.semibold))
                .lineLimit(1)
                .truncationMode(.middle)
            Text(text.snippet)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(-1)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text.label)
    }
}

private struct ComposerFade: View {
    var body: some View {
        if #available(iOS 26, *) {
            Color.clear
        } else {
            Rectangle()
                .fill(.bar)
                .mask(
                    LinearGradient(
                        stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.45)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .ignoresSafeArea(edges: .bottom)
        }
    }
}

struct ComposerScrollEdge: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.scrollEdgeEffectStyle(.soft, for: .bottom)
        } else {
            content
        }
    }
}

private extension View {
    func hitTarget(_ visual: CGFloat) -> some View {
        let inset: CGFloat = max(0, (44 - visual) / 2)
        return padding(inset)
            .contentShape(Rectangle())
            .padding(-inset)
    }
}

struct PendingRows: View {
    let items: [PendingPost]
    let retry: @MainActor (UUID) -> Void
    let discard: @MainActor (UUID) -> Void

    var body: some View {
        ForEach(items) { item in
            PendingRow(item: item, retry: retry, discard: discard)
        }
    }
}

private struct PendingRow: View {
    let item: PendingPost
    let retry: @MainActor (UUID) -> Void
    let discard: @MainActor (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(item.text)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            status
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color(.secondarySystemGroupedBackground))
        )
        .opacity(item.state == .sending ? 0.6 : 1)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("groups-pending")
    }

    @ViewBuilder private var status: some View {
        switch item.state {
        case .sending:
            Text("Sending…")
                .font(.footnote)
                .foregroundStyle(.secondary)
        case .failed:
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    failedNote
                    Spacer(minLength: 4)
                    actions
                }
                VStack(alignment: .leading, spacing: 8) {
                    failedNote
                    actions
                }
            }
        }
    }

    private var failedNote: some View {
        Label("Couldn't send", systemImage: "exclamationmark.circle")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.red)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var actions: some View {
        let id: UUID = item.id
        return HStack(spacing: 8) {
            Button("Retry") { retry(id) }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("groups-pending-retry")
            Button("Delete draft", role: .destructive) { discard(id) }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("groups-pending-delete")
        }
        .font(.footnote.weight(.semibold))
        .fixedSize()
    }
}

struct QuickReaction: Hashable, Identifiable {
    let emoji: String
    let name: String
    var id: String { emoji }

    static let all: [QuickReaction] = [
        QuickReaction(emoji: "👍", name: "thumbs up"),
        QuickReaction(emoji: "❤️", name: "heart"),
        QuickReaction(emoji: "😂", name: "laughing"),
        QuickReaction(emoji: "🔥", name: "fire"),
        QuickReaction(emoji: "👀", name: "eyes"),
        QuickReaction(emoji: "🙏", name: "thanks"),
    ]
}

struct PostReacting {
    let me: Ship
    let quote: (@MainActor (Message) -> Void)?
    let toggle: @MainActor (Message, String) -> Void

    init(me: Ship, quote: (@MainActor (Message) -> Void)? = nil, toggle: @escaping @MainActor (Message, String) -> Void) {
        self.me = me
        self.quote = quote
        self.toggle = toggle
    }
}
