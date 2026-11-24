import AeroKit
import SwiftUI

struct GroupsComposer: View {
    let placeholder: String
    let place: ComposePlace
    let threads: GroupsThreads
    @State private var text: String

    init(placeholder: String, place: ComposePlace, threads: GroupsThreads) {
        self.placeholder = placeholder
        self.place = place
        self.threads = threads
        _text = State(initialValue: threads.draft(place))
    }

    private var ready: Bool {
        guard threads.me != nil, GroupsWrites.story(from: text) != nil else { return false }
        return !threads.pending(place).contains { $0.state == .sending }
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            field
            send
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .onChange(of: text) { _, value in
            threads.setDraft(value, for: place)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("groups-composer")
    }

    private var field: some View {
        TextField(placeholder, text: $text, axis: .vertical)
            .lineLimit(1...5)
            .font(.body)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 44)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground))
            )
            .accessibilityIdentifier("groups-composer-field")
    }

    private var send: some View {
        let enabled: Bool = ready
        return Button {
            submit()
        } label: {
            Image(systemName: "arrow.up.circle.fill")
                .font(.title)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? Lantern.color : Color(.tertiaryLabel))
        .disabled(!enabled)
        .accessibilityLabel("Send")
        .accessibilityIdentifier("groups-composer-send")
    }

    private func submit() {
        guard ready else { return }
        let message = text
        let store = threads
        let target = place
        text = ""
        Task { await store.send(message, to: target) }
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
    let toggle: @MainActor (Message, String) -> Void
}
