import SwiftUI

struct GroupPage: View {
    let group: GroupSummary
    let bands: [RoomBand]
    let sort: GroupsSort?
    let home: GroupsHomeStore
    let selected: ChannelNest?
    let now: Date
    let refresh: @MainActor () async -> Void
    let openWeb: @MainActor () async -> Void
    let open: (ChannelNest) -> Void
    @State private var opening = false
    @State private var titleScrolled = false

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: GroupsStyle.Space.regular) {
                Text(group.meta.title)
                    .font(GroupsStyle.screenTitle.bold())
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, GroupsStyle.Space.inset)
                    .accessibilityAddTraits(.isHeader)
                    .onGeometryChange(for: Bool.self) { proxy in
                        proxy.frame(in: .scrollView).maxY <= 0
                    } action: { scrolled in
                        titleScrolled = scrolled
                    }
                GroupHeader(group: group)
                    .padding(.horizontal, GroupsStyle.Space.inset)
                    .padding(.bottom, GroupsStyle.Space.compact)
                RoomList(bands: bands, sort: sort, home: home, selected: selected, now: now, open: open)
                    .id(group.flag)
                WebButton(opening: $opening)
                    .padding(.horizontal, GroupsStyle.Space.inset)
            }
            .padding(.bottom, GroupsStyle.Space.regular)
        }
        .background(Color(.systemBackground))
        .navigationTitle(selected == nil && titleScrolled ? group.meta.title : "")
        .toolbarBackground(Color(.systemBackground), for: .navigationBar)
        .refreshable { await refresh() }
        .task(id: opening) {
            guard opening else { return }
            await openWeb()
            opening = false
        }
        .accessibilityIdentifier("groups-group-page")
    }
}

private struct GroupHeader: View {
    let group: GroupSummary
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = GroupHeaderLayout.choose(accessibility: typeSize.isAccessibilitySize)
        let detail = description.lineLimit(layout.descriptionLines)
        if layout.axis == .vertical {
            VStack(alignment: .leading, spacing: GroupsStyle.Space.compact) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: GroupsStyle.Space.regular) {
                        GroupsAvatar(subject: .group(group))
                        members
                    }
                    VStack(alignment: .leading, spacing: GroupsStyle.Space.compact) {
                        GroupsAvatar(subject: .group(group))
                        members
                    }
                }
                detail
            }
        } else {
            HStack(alignment: group.meta.description.isEmpty ? .center : .top, spacing: GroupsStyle.Space.regular) {
                GroupsAvatar(subject: .group(group))
                VStack(alignment: .leading, spacing: GroupsStyle.Space.tight) {
                    members
                    detail
                }
            }
        }
    }

    private var members: some View {
        Text(group.memberCount == 1 ? "1 member" : "\(group.memberCount.formatted()) members")
            .font(GroupsStyle.meta.weight(.medium))
    }

    @ViewBuilder private var description: some View {
        if !group.meta.description.isEmpty {
            Text(group.meta.description)
                .font(GroupsStyle.preview)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct LitPanel: View {
    let strength: Double
    let radius: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape
            .fill(Color(.secondarySystemGroupedBackground))
            .overlay {
                shape.fill(RadialGradient(
                    colors: [Lantern.wash.opacity(0.30 * strength), .clear],
                    center: .topLeading,
                    startRadius: 0,
                    endRadius: 260
                ))
            }
    }
}

private struct WebButton: View {
    @Binding var opening: Bool

    var body: some View {
        Button {
            opening = true
        } label: {
            Text("Open in Groups web")
                .font(GroupsStyle.preview.weight(.medium))
                .padding(.vertical, GroupsStyle.Space.regular)
                .frame(maxWidth: .infinity)
                .background {
                    RoundedRectangle(cornerRadius: GroupsStyle.Radius.surface, style: .continuous)
                        .fill(Color(.tertiarySystemFill))
                }
        }
        .buttonStyle(.plain)
        .disabled(opening)
        .accessibilityIdentifier("groups-open-web")
    }
}

struct KindMark: View {
    let kind: ChannelKind
    let lit: Bool
    var size: CGFloat = 44

    var body: some View {
        Image(systemName: kind.symbol)
            .font(size > 48 ? .title2 : .title3)
            .foregroundStyle(Lantern.color)
            .frame(width: size, height: size)
            .background {
                RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                    .fill(Lantern.wash.opacity(lit ? 0.32 : 0.12))
            }
            .accessibilityHidden(true)
    }
}

private struct RoomList: View {
    let bands: [RoomBand]
    let sort: GroupsSort?
    let home: GroupsHomeStore
    let selected: ChannelNest?
    let now: Date
    let open: (ChannelNest) -> Void
    @State private var held: [RoomChannel]?
    @Namespace private var highlight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var iconSize = GroupsStyle.avatarSize
    @Environment(\.dynamicTypeSize) private var typeSize

    private var side: CGFloat { min(iconSize, GroupsStyle.maximumAvatarSize) }

    var body: some View {
        if let sort {
            let channels = held ?? ChannelRooms.ordered(bands, by: sort, home: home)
            rows(channels, title: nil)
                .buttonStyle(GroupPress { down in held = down ? channels : nil })
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("groups-band-sorted")
                .animation(reduceMotion ? nil : GroupsStyle.Motion.smooth.animation(reduceMotion: reduceMotion), value: channels.map(\.id))
        } else {
            ForEach(bands) { band in
                VStack(alignment: .leading, spacing: GroupsStyle.Space.regular) {
                    if band.showsSectionTitles {
                        ForEach(band.sections) { section in
                            rows(section.channels, title: section.title.isEmpty ? band.title : section.title)
                        }
                    } else {
                        rows(band.channels, title: band.title)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(band.depth.identifier)
            }
        }
    }

    private func rows(_ channels: [RoomChannel], title: String?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                GroupsSectionHeader(title: title)
                    .padding(.horizontal, GroupsStyle.Space.inset)
            }
            ForEach(channels) { room in
                if room.id != channels.first?.id {
                    Divider()
                        .padding(.leading, typeSize.isAccessibilitySize ? 0 : side + GroupsStyle.Space.regular)
                        .padding(.horizontal, GroupsStyle.Space.inset)
                }
                RoomButton(
                    initial: room, store: home.channels[room.id], isSelected: selected == room.id,
                    now: now, side: side, open: open
                )
                .background {
                    if selected == room.id {
                        RoundedRectangle(cornerRadius: GroupsStyle.Radius.surface, style: .continuous)
                            .fill(GroupsStyle.selection)
                            .padding(.horizontal, GroupsStyle.Space.compact)
                            .matchedGeometryEffect(id: "channel", in: highlight, properties: reduceMotion ? [] : .frame)
                            .transition(reduceMotion ? .opacity : .identity)
                    }
                }
            }
        }
        .animation(GroupsStyle.Motion.smooth.animation(reduceMotion: reduceMotion), value: selected)
    }
}

private struct RoomButton: View {
    let initial: RoomChannel
    let store: GroupsStore<RoomActivity>?
    let isSelected: Bool
    let now: Date
    let side: CGFloat
    let open: (ChannelNest) -> Void
    @Environment(\.groupsNames) private var names

    var body: some View {
        let room = store.map { initial.showing($0.value) } ?? initial
        let preview = self.preview(room)
        let quiet = room.depth == .quiet && room.unread.tone == .unlit && !isSelected
        return Button { open(room.id) } label: {
            GroupsRow(
                title: room.channel.meta.title, preview: preview, unread: room.unread,
                lastActivity: room.recency, now: now, previewLines: 1, restricted: room.restricted
            ) {
                Image(systemName: room.id.kind.symbol)
                    .font(GroupsStyle.rowTitle)
                    .imageScale(.large)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .foregroundStyle(quiet ? .secondary : .primary)
                    .frame(width: side, height: side)
                    .background {
                        RoundedRectangle(cornerRadius: GroupsStyle.Radius.avatar, style: .continuous)
                            .fill(Color(.tertiarySystemFill))
                    }
                    .accessibilityHidden(true)
            }
        }
        .accessibilityLabel(ChannelRooms.spoken(room, now: now))
        .accessibilityValue(preview ?? "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("groups-channel-\(room.id.wire)")
    }

    private func preview(_ room: RoomChannel) -> String? {
        guard room.depth == .commons else { return nil }
        if let content = room.head?.preview {
            let text = Story.plain(content, names: names)
            if !text.isEmpty { return text }
        }
        return room.channel.meta.description
    }
}
