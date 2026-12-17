import AeroKit
import SwiftUI

struct GroupsHomeView: View {
    let home: GroupsHomeStore
    let now: Date
    let refresh: @MainActor () async -> Void
    let open: (GroupFlag) -> Void
    @Environment(\.groupsNames) private var names

    var body: some View {
        List {
            if !home.lit.isEmpty {
                LitNow(home: home, now: now, open: open)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden, edges: .top)
            }
            GroupRows(home: home, flags: home.order) { group in
                Button { open(group.flag) } label: {
                    GroupsRow(
                        title: group.meta.title, preview: group.meta.description,
                        unread: group.unread, lastActivity: group.lastActivity, now: now
                    ) {
                        GroupsAvatar(subject: .group(group))
                    }
                }
                .buttonStyle(GroupPress { down in home.setPressed(group.flag, down) })
                .listRowInsets(EdgeInsets())
                .accessibilityLabel(group.spoken(now: now))
                .accessibilityIdentifier("groups-row-\(group.flag.wire)")
            }
            if !home.dms.isEmpty {
                Section {
                    ForEach(home.dms) { dm in
                        let title = names.name(dm.ship, nickname: dm.nickname)
                        let preview = dm.preview.map { Story.plain($0, names: names) }
                        GroupsRow(
                            title: title, preview: preview,
                            unread: dm.unread, lastActivity: dm.lastActivity, now: now
                        ) {
                            GroupsAvatar(subject: .author(Author(ship: dm.ship)))
                        }
                        .listRowInsets(EdgeInsets())
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(dm.spoken(title: title, preview: preview))
                        .accessibilityIdentifier("groups-dm-\(dm.ship.name)")
                        .modifier(MessageMenu(verses: dm.preview ?? []))
                    }
                } header: {
                    GroupsSectionHeader(title: "Messages")
                        .foregroundStyle(Color(.label))
                }
            }
        }
        .listStyle(.plain)
        .modifier(GroupOrderMotion(home: home))
        .refreshable { await refresh() }
        .accessibilityIdentifier("groups-home")
    }
}

struct ChatInbox: View {
    let home: GroupsHomeStore
    let selected: ChannelNest?
    let now: Date
    let refresh: @MainActor () async -> Void
    let open: @MainActor (GroupFlag, ChannelNest) -> Void
    @State private var held: [ChannelNest]?

    var body: some View {
        let order = held ?? home.chatOrder
        List(order, id: \.self) { nest in
            ChatInboxButton(home: home, nest: nest, selected: selected == nest, now: now, open: open)
                .buttonStyle(GroupPress { down in held = down ? order : nil })
                .listRowInsets(EdgeInsets())
                .listRowBackground(selected == nest ? GroupsStyle.selection : Color.clear)
        }
        .listStyle(.plain)
        .overlay {
            if order.isEmpty { GroupsStateView.empty(title: "No chats") }
        }
        .refreshable { await refresh() }
        .accessibilityIdentifier("groups-chats")
    }
}

private struct ChatInboxButton: View {
    let home: GroupsHomeStore
    let nest: ChannelNest
    let selected: Bool
    let now: Date
    let open: @MainActor (GroupFlag, ChannelNest) -> Void
    @Environment(\.groupsNames) private var names

    var body: some View {
        if let row = home.chatRow(nest) {
            let preview = row.preview(names: names)
            Button { open(row.group.flag, nest) } label: {
                GroupsRow(
                    title: row.channel.displayTitle, preview: preview, unread: row.unread,
                    lastActivity: row.recency, now: now, restricted: !row.channel.readers.isEmpty,
                    groupName: row.group.displayTitle
                ) {
                    GroupsAvatar(subject: .group(row.group))
                }
            }
            .accessibilityLabel(row.spoken(preview: preview, now: now))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("groups-chat-\(nest.wire)")
        }
    }
}

private extension ChatInboxRow {
    @MainActor func spoken(preview: String?, now: Date) -> String {
        var parts = [channel.displayTitle, group.displayTitle]
        if !channel.readers.isEmpty { parts.append("restricted") }
        if !unread.spoken.isEmpty { parts.append(unread.spoken) }
        if let preview, !preview.isEmpty { parts.append(preview) }
        if let when = GroupsTime.spoken(recency, now: now) { parts.append(when) }
        return parts.joined(separator: ", ")
    }
}

struct GroupPress: ButtonStyle {
    let changed: @MainActor (Bool) -> Void

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.5 : 1)
            .onChange(of: configuration.isPressed) { _, down in changed(down) }
            .onDisappear {
                if configuration.isPressed { changed(false) }
            }
    }
}

private struct GroupOrderMotion: ViewModifier {
    let home: GroupsHomeStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : GroupsStyle.Motion.smooth.animation(reduceMotion: reduceMotion), value: home.order)
    }
}

private extension GroupSummary {
    @MainActor func spoken(now: Date) -> String {
        var parts = [meta.title]
        if !unread.spoken.isEmpty { parts.append(unread.spoken) }
        if let when = GroupsTime.spoken(lastActivity, now: now) { parts.append("active \(when)") }
        return parts.joined(separator: ", ")
    }
}

private extension DMSummary {
    func spoken(title: String, preview: String?) -> String {
        var parts = [title]
        if let preview, !preview.isEmpty { parts.append(preview) }
        if !unread.spoken.isEmpty { parts.append(unread.spoken) }
        return parts.joined(separator: ", ")
    }
}

private struct GroupRows<Row: View>: View {
    let home: GroupsHomeStore
    let flags: [GroupFlag]
    @ViewBuilder let row: (GroupSummary) -> Row

    var body: some View {
        ForEach(flags, id: \.self) { flag in
            if let store = home.groups[flag] {
                GroupRow(store: store, row: row)
            }
        }
    }
}

private struct GroupRow<Row: View>: View {
    let store: GroupsStore<GroupSummary>
    let row: (GroupSummary) -> Row

    var body: some View { row(store.value) }
}

private struct LitNow: View {
    let home: GroupsHomeStore
    let now: Date
    let open: (GroupFlag) -> Void
    @ScaledMetric(relativeTo: .footnote) private var minimumWidth: CGFloat = 110

    var body: some View {
        let gap = GroupsStyle.Space.compact
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: gap) {
                GroupRows(home: home, flags: home.lit) { group in
                    Button { open(group.flag) } label: {
                        VStack(spacing: GroupsStyle.Space.compact) {
                            GroupsAvatar(subject: .group(group), size: 56)
                            Text(group.meta.title)
                                .font(GroupsStyle.meta.weight(.medium))
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                                .allowsTightening(true)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .containerRelativeFrame(.horizontal) { width, _ in
                            max(minimumWidth, (width - 2 * gap) / 3)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(GroupPress { down in home.setPressed(group.flag, down) })
                    .accessibilityLabel(group.spoken(now: now))
                    .accessibilityIdentifier("groups-lit-\(group.flag.wire)")
                }
            }
            .scrollTargetLayout()
        }
        .contentMargins(.horizontal, GroupsStyle.Space.compact, for: .scrollContent)
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .scrollTargetBehavior(.viewAligned)
        .padding(.vertical, GroupsStyle.Space.regular)
    }
}

struct GroupsRow<Icon: View>: View {
    let title: String
    let preview: String?
    let unread: Unread
    let lastActivity: Date?
    let now: Date
    var previewLines = 2
    var restricted = false
    var groupName: String?
    @ViewBuilder let icon: Icon
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: GroupsStyle.Space.compact) {
            if typeSize.isAccessibilitySize {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: GroupsStyle.Space.regular) {
                        avatar
                        name
                        Spacer(minLength: 0)
                        activity
                    }
                    VStack(alignment: .leading, spacing: GroupsStyle.Space.compact) {
                        HStack {
                            avatar
                            Spacer()
                            activity
                        }
                        name
                    }
                }
                detail
            } else {
                let hasPreview = groupName != nil || preview?.isEmpty == false
                HStack(alignment: hasPreview ? .top : .center, spacing: GroupsStyle.Space.regular) {
                    avatar
                    HStack(alignment: hasPreview ? .firstTextBaseline : .center, spacing: GroupsStyle.Space.compact) {
                        VStack(alignment: .leading, spacing: GroupsStyle.Space.tight) {
                            name
                            detail
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        activity
                    }
                }
            }
        }
        .padding(.horizontal, GroupsStyle.Space.inset)
        .padding(.vertical, GroupsStyle.Space.regular)
        .contentShape(Rectangle())
    }

    private var avatar: some View {
        icon.modifier(UnreadDot(unread: unread))
    }

    private var name: some View {
        HStack(alignment: .firstTextBaseline, spacing: GroupsStyle.Space.tight) {
            Text(title)
                .font(unread.tone == .unlit ? GroupsStyle.rowTitle : GroupsStyle.rowTitleUnread)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)
            if restricted {
                Image(systemName: "lock.fill")
                    .font(GroupsStyle.stamp)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder private var detail: some View {
        if let groupName {
            Text(groupName)
                .font(GroupsStyle.meta)
                .foregroundStyle(.secondary)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)
        }
        if let preview, !preview.isEmpty {
            Text(preview)
                .font(GroupsStyle.preview)
                .foregroundStyle(.secondary)
                .lineLimit(typeSize.isAccessibilitySize ? nil : previewLines)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var activity: some View {
        VStack(alignment: .trailing, spacing: GroupsStyle.Space.tight) {
            if let stamp = GroupsTime.short(lastActivity, now: now) {
                Text(stamp)
                    .font(GroupsStyle.stamp)
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            GroupsCountBadge(unread)
        }
    }
}

private struct UnreadDot: ViewModifier {
    let unread: Unread
    @ScaledMetric(relativeTo: .body) private var dotSize = GroupsStyle.Space.compact

    func body(content: Content) -> some View {
        let side = min(dotSize, GroupsStyle.Space.regular)
        content
            .overlay(alignment: .topTrailing) {
                if unread.tone != .unlit {
                    Circle()
                        .fill(Lantern.color)
                        .frame(width: side, height: side)
                        .background(Circle().stroke(Color(.systemBackground), lineWidth: GroupsStyle.Space.tight))
                        .accessibilityHidden(true)
                }
            }
    }
}

struct GroupRail: View {
    let home: GroupsHomeStore
    let selected: GroupFlag?
    let now: Date
    let select: (GroupFlag?) -> Void
    @Namespace private var highlight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollView(.vertical) {
            VStack(spacing: GroupsStyle.Space.regular) {
                homeButton
                Divider()
                    .frame(width: GroupsStyle.Space.screen)
                GroupRows(home: home, flags: home.order) { group in
                    groupButton(group)
                }
            }
            .padding(.vertical, GroupsStyle.Space.regular)
            .frame(maxWidth: .infinity)
            .animation(GroupsStyle.Motion.smooth.animation(reduceMotion: reduceMotion), value: selected)
        }
        .modifier(GroupOrderMotion(home: home))
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .scrollIndicators(.hidden)
        .background(Color(.secondarySystemGroupedBackground))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Groups")
        .accessibilityIdentifier("groups-rail")
    }

    private var homeButton: some View {
        Button { select(nil) } label: {
            RailTile(selected: selected == nil, highlight: highlight) {
                Image(systemName: "house")
                    .font(.title3)
                    .foregroundStyle(selected == nil ? Lantern.color : .secondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Home")
        .accessibilityAddTraits(selected == nil ? .isSelected : [])
        .accessibilityIdentifier("groups-rail-home")
    }

    private func groupButton(_ group: GroupSummary) -> some View {
        Button { select(group.flag) } label: {
            RailTile(selected: selected == group.flag, highlight: highlight) {
                GroupsAvatar(subject: .group(group))
                    .modifier(UnreadDot(unread: group.unread))
            }
        }
        .buttonStyle(GroupPress { down in home.setPressed(group.flag, down) })
        .accessibilityLabel(group.spoken(now: now))
        .accessibilityAddTraits(selected == group.flag ? .isSelected : [])
        .accessibilityIdentifier("groups-rail-\(group.flag.wire)")
    }
}

private struct RailTile<Content: View>: View {
    let selected: Bool
    let highlight: Namespace.ID
    @ViewBuilder let content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var side = GroupsStyle.avatarSize

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: GroupsStyle.Radius.surface, style: .continuous)
        content
            .frame(width: side, height: side)
            .padding(GroupsStyle.Space.tight)
            .background {
                if selected {
                    shape.fill(GroupsStyle.selection)
                        .overlay { shape.strokeBorder(Lantern.color, lineWidth: GroupsStyle.Space.hairline) }
                        .matchedGeometryEffect(id: "group", in: highlight, properties: reduceMotion ? [] : .frame)
                        .transition(reduceMotion ? .opacity : .identity)
                }
            }
            .contentShape(Rectangle())
    }
}
