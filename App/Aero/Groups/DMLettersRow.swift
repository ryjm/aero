import AeroKit
import SwiftUI

struct DMLetterRow: View {
    let store: DMConversation
    let letter: DMLetter
    let now: Date
    var previous: DMLetter?
    var unread: ChatUnread?
    var reply: (@MainActor (DMLetter) -> Void)?
    var original = false
    @Environment(\.groupsNames) private var names
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.calendar) private var calendar
    @State private var reacted = false

    private var beginsDay: Bool {
        guard let previous else { return true }
        return !calendar.isDate(previous.sent, inSameDayAs: letter.sent)
    }

    private var beginsRun: Bool {
        guard let previous, !previous.notice, let last = previous.message else { return true }
        return beginsDay || unread != nil || last.author.ship != letter.message?.author.ship
            || letter.sent.timeIntervalSince(last.sent) > ThreadLayout.runWindow
    }

    private var identifier: String {
        if original { return "groups-dm-original" }
        let kind = letter.parent == nil ? "post" : "reply"
        return "groups-dm-\(kind)-\(letter.key.digits)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if beginsDay && !original {
                Text(ThreadLayout.dayLabel(letter.sent, now: now, calendar: calendar))
                    .font(GroupsStyle.stamp.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, GroupsStyle.Space.inset)
                    .accessibilityAddTraits(.isHeader)
            }
            if let unread {
                DMUnreadDivider(label: unread.label)
                    .padding(.top, GroupsStyle.Space.inset)
            }
            if let message = letter.message, !letter.notice {
                writing(message)
                    .padding(.top, beginsRun ? GroupsStyle.Space.inset : GroupsStyle.Space.compact)
            } else {
                Text(letter.message.map { Story.plain($0.content, names: names) } ?? "Message deleted")
                    .font(GroupsStyle.meta)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.top, GroupsStyle.Space.inset)
                    .accessibilityIdentifier(identifier)
            }
        }
        .sensoryFeedback(GroupsStyle.Haptic.reaction, trigger: reacted)
    }

    private func writing(_ message: Message) -> some View {
        let mine = message.author.ship == store.me
        let stacked = typeSize.isAccessibilitySize
        let inset = GroupsStyle.chatAvatarSize + GroupsStyle.Space.regular
        return HStack(alignment: .top, spacing: GroupsStyle.Space.regular) {
            if beginsRun && !stacked { avatar(message.author) }
            VStack(alignment: .leading, spacing: GroupsStyle.Space.tight) {
                if beginsRun {
                    HStack(spacing: GroupsStyle.Space.compact) {
                        if stacked { avatar(message.author) }
                        byline(message, mine: mine)
                    }
                    .accessibilityHidden(true)
                }
                MessageBody(
                    message: message, replies: nil, now: now,
                    openReplies: openReplies, reacting: reacting, identifier: identifier,
                    delete: letter.id.author == store.me ? remove : nil
                )
                .lineSpacing(GroupsStyle.Space.hairline)
                if let reply, !letter.replies.isEmpty {
                    DMReplyPreview(replies: letter.replies) { reply(letter) }
                        .accessibilityIdentifier("groups-dm-reply-summary-\(letter.key.digits)")
                }
            }
            .foregroundStyle(mine ? Lantern.letterInk : Color.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, !beginsRun && !stacked ? inset : 0)
        }
    }

    private func avatar(_ author: Author) -> some View {
        ShipAvatar(author: author, size: GroupsStyle.chatAvatarSize)
    }

    private func byline(_ message: Message, mine: Bool) -> some View {
        let name = Text(mine ? "You" : names.name(message.author))
            .font(GroupsStyle.meta.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
        let time = Text(message.sent.formatted(date: .omitted, time: .shortened))
            .font(GroupsStyle.stamp)
            .foregroundStyle(.secondary)
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: GroupsStyle.Space.compact) {
                name
                time
            }
            VStack(alignment: .leading, spacing: GroupsStyle.Space.hairline) {
                name
                time
            }
        }
    }

    private var openReplies: (@MainActor (PostID) -> Void)? {
        guard let reply else { return nil }
        return { _ in reply(letter) }
    }

    private var reacting: PostReacting? {
        guard let me = store.me else { return nil }
        return PostReacting(me: me) { message, emoji in
            let selected = message.reactions.contains { $0.emoji == emoji && $0.ships.contains(me) }
            reacted.toggle()
            Task { await store.react(selected ? nil : emoji, to: letter) }
        }
    }

    private var remove: @MainActor () -> Void {
        { Task { await store.delete(letter) } }
    }
}

private struct DMUnreadDivider: View {
    let label: String
    @Environment(\.displayScale) private var scale

    var body: some View {
        HStack(spacing: GroupsStyle.Space.compact) {
            rule
            Text(label)
                .font(GroupsStyle.stamp.weight(.semibold))
                .foregroundStyle(Lantern.letterInk)
                .layoutPriority(1)
            rule
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("groups-dm-new")
    }

    private var rule: some View {
        Rectangle().fill(Lantern.color.opacity(0.65)).frame(height: 1 / scale)
    }
}

private struct DMReplyPreview: View {
    let replies: [DMLetter]
    let open: @MainActor () -> Void
    @Environment(\.groupsNames) private var names
    @Environment(\.dynamicTypeSize) private var typeSize

    private var repliers: [Author] {
        var authors: [Author] = []
        for reply in replies.reversed() {
            guard let writer = reply.message?.author, !authors.contains(where: { $0.ship == writer.ship }) else { continue }
            authors.append(writer)
            if authors.count == 3 { break }
        }
        return authors
    }

    private var summary: String {
        let count = replies.count == 1 ? "1 reply" : "\(replies.count.formatted()) replies"
        guard let message = replies.last?.message else { return count }
        let text = Story.plain(message.content, names: names)
        let snippet = text.count > 120 ? String(text.prefix(119)) + "…" : text
        return snippet.isEmpty ? count : "\(count) · “\(snippet)”"
    }

    var body: some View {
        Button(action: open) {
            HStack(spacing: GroupsStyle.Space.compact) {
                if !typeSize.isAccessibilitySize {
                    HStack(spacing: -5) {
                        ForEach(repliers, id: \.ship) { author in
                            ShipAvatar(author: author, size: 20)
                                .overlay {
                                    RoundedRectangle(cornerRadius: 5)
                                        .strokeBorder(Color(.systemBackground), lineWidth: 1)
                                }
                        }
                    }
                }
                Text(summary)
                    .font(GroupsStyle.meta.weight(.medium))
                    .foregroundStyle(Lantern.letterInk)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(summary)
        .accessibilityHint("Opens the replies")
    }
}
