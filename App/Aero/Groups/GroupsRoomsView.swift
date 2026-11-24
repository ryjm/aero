import AeroKit
import SwiftUI

struct GroupPage: View {
    let group: GroupSummary
    let bands: [RoomBand]
    let selected: ChannelNest?
    let now: Date
    let refresh: @MainActor () async -> Void
    let openWeb: @MainActor () async -> Void
    let open: (ChannelNest) -> Void
    @State private var opening = false

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 28) {
                GroupHeader(group: group, now: now)
                ForEach(bands) { band in
                    switch band.depth {
                    case .entrance:
                        EntranceBand(band: band, selected: selected, now: now, open: open)
                    case .commons:
                        CommonsBand(band: band, selected: selected, now: now, open: open)
                    case .quiet:
                        QuietBand(band: band, selected: selected, now: now, open: open)
                    }
                }
                WebButton(opening: $opening)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Color(.systemGroupedBackground))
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
    let now: Date
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = GroupHeaderLayout.choose(accessibility: typeSize.isAccessibilitySize)
        let row = layout.axis == .horizontal
            ? AnyLayout(HStackLayout(alignment: .center, spacing: 12))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        VStack(alignment: .leading, spacing: 10) {
            row {
                GroupGlyph(seed: group.flag.wire, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.meta.title)
                        .font(.title3.weight(.semibold))
                        .lineLimit(2)
                        .truncationMode(.tail)
                        .minimumScaleFactor(0.85)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Label(memberText, systemImage: "person.2")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            if !group.meta.description.isEmpty {
                Text(group.meta.description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(layout.descriptionLines)
                    .truncationMode(.tail)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LitPanel(strength: Lantern.warmth(of: group.lastActivity, now: now), radius: 18))
    }

    private var memberText: String {
        group.memberCount == 1 ? "1 member" : "\(group.memberCount.formatted()) members"
    }
}

private struct LitPanel: View {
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
            Label("Open in Groups web", systemImage: "safari")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .disabled(opening)
        .accessibilityIdentifier("groups-open-web")
    }
}

private struct BandTitle: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.leading, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

private struct RoomTitle: View {
    let text: String
    let font: Font

    var body: some View {
        Text(text)
            .font(font)
            .foregroundStyle(.primary)
            .lineLimit(2)
            .truncationMode(.tail)
            .minimumScaleFactor(0.85)
            .allowsTightening(true)
            .multilineTextAlignment(.leading)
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

private struct RoomTime: View {
    let date: Date?
    let now: Date
    var font: Font = .footnote

    var body: some View {
        if let short = GroupsTime.short(date, now: now) {
            Text(short)
                .font(font)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
        }
    }
}

private struct RoomButton<Content: View>: View {
    let room: RoomChannel
    let selected: Bool
    let now: Date
    let open: (ChannelNest) -> Void
    @ViewBuilder let label: Content

    var body: some View {
        Button { open(room.channel.nest) } label: {
            label
                .contentShape(Rectangle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(ChannelRooms.spoken(room, now: now))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("groups-channel-\(room.channel.nest.wire)")
    }
}

private struct EntranceBand: View {
    let band: RoomBand
    let selected: ChannelNest?
    let now: Date
    let open: (ChannelNest) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title = band.title {
                BandTitle(title: title)
            }
            if typeSize.isAccessibilitySize {
                VStack(spacing: 8) { doors }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { doors }
                    VStack(spacing: 8) { doors }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(band.depth.identifier)
    }

    private var doors: some View {
        ForEach(band.channels) { room in
            let isSelected = selected == room.channel.nest
            RoomButton(room: room, selected: isSelected, now: now, open: open) {
                HStack(spacing: 8) {
                    Image(systemName: room.channel.nest.kind.symbol)
                        .font(.subheadline)
                        .foregroundStyle(Lantern.color)
                    RoomTitle(text: room.channel.meta.title, font: .subheadline.weight(.medium))
                    Spacer(minLength: 4)
                    UnreadMark(unread: room.unread)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                .background {
                    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                    shape
                        .fill(isSelected ? Lantern.wash.opacity(0.22) : Color(.secondarySystemGroupedBackground).opacity(0.7))
                        .overlay {
                            shape.strokeBorder(Lantern.color.opacity(isSelected ? 0.8 : 0.18), lineWidth: 1)
                        }
                }
            }
        }
    }
}

private struct CommonsBand: View {
    let band: RoomBand
    let selected: ChannelNest?
    let now: Date
    let open: (ChannelNest) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title = band.title {
                BandTitle(title: title)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(band.sections.enumerated()), id: \.element.id) { index, section in
                    if band.showsSectionTitles && !section.title.isEmpty {
                        Text(section.title)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 16)
                            .padding(.top, index == 0 ? 12 : 18)
                            .padding(.bottom, 2)
                            .accessibilityAddTraits(.isHeader)
                    } else if index > 0 {
                        Divider().padding(.leading, 72)
                    }
                    ForEach(Array(section.channels.enumerated()), id: \.element.id) { offset, room in
                        if offset > 0 {
                            Divider().padding(.leading, 72)
                        }
                        CommonsRow(room: room, selected: selected == room.channel.nest, now: now, open: open)
                    }
                }
            }
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(band.depth.identifier)
    }
}

private struct CommonsRow: View {
    let room: RoomChannel
    let selected: Bool
    let now: Date
    let open: (ChannelNest) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let lit = room.unread.tone != .unlit
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 14))
        RoomButton(room: room, selected: selected, now: now, open: open) {
            layout {
                KindMark(kind: room.channel.nest.kind, lit: lit)
                VStack(alignment: .leading, spacing: 4) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline) {
                            title
                            Spacer(minLength: 8)
                            RoomTime(date: room.recency, now: now)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            title
                            RoomTime(date: room.recency, now: now)
                        }
                    }
                    HStack(alignment: .firstTextBaseline) {
                        if let preview {
                            Text(preview)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                        Spacer(minLength: 8)
                        UnreadMark(unread: room.unread)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
            .background {
                ZStack(alignment: .leading) {
                    LinearGradient(
                        colors: [Lantern.wash.opacity((selected ? 0.36 : 0.30) * (lit || selected ? max(0.5, Lantern.warmth(of: room.recency, now: now)) : 0)), .clear],
                        startPoint: .leading,
                        endPoint: UnitPoint(x: 0.7, y: 0.5)
                    )
                    if selected {
                        Lantern.color.frame(width: 3)
                    }
                }
            }
        }
    }

    private var title: some View {
        RoomTitle(text: room.channel.meta.title, font: .headline.weight(room.unread.tone == .unlit ? .regular : .semibold))
    }

    private var preview: String? {
        if let text = room.head?.preview, !text.isEmpty { return text }
        return room.channel.meta.description.isEmpty ? nil : room.channel.meta.description
    }
}

private struct QuietBand: View {
    let band: RoomBand
    let selected: ChannelNest?
    let now: Date
    let open: (ChannelNest) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title = band.title {
                BandTitle(title: title)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(band.channels) { room in
                    row(room)
                }
            }
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(.secondarySystemGroupedBackground).opacity(0.55)))
        }
        .padding(.leading, typeSize.isAccessibilitySize ? 0 : 24)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(band.depth.identifier)
    }

    private func row(_ room: RoomChannel) -> some View {
        let isSelected = selected == room.channel.nest
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 10))
        return RoomButton(room: room, selected: isSelected, now: now, open: open) {
            layout {
                HStack(spacing: 10) {
                    Image(systemName: room.channel.nest.kind.symbol)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(width: 22)
                    Text(room.channel.meta.title)
                        .font(.subheadline)
                        .foregroundStyle(isSelected ? AnyShapeStyle(Lantern.color) : AnyShapeStyle(.secondary))
                        .lineLimit(2)
                        .truncationMode(.tail)
                        .minimumScaleFactor(0.85)
                        .allowsTightening(true)
                    if room.restricted {
                        Image(systemName: "lock.fill")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                Spacer(minLength: 8)
                HStack(spacing: 8) {
                    RoomTime(date: room.recency, now: now, font: .caption)
                    UnreadMark(unread: room.unread)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(isSelected ? Lantern.wash.opacity(0.16) : Color.clear)
        }
    }
}

struct ChannelPage: View {
    let group: GroupSummary
    let room: RoomChannel
    let now: Date
    let openWeb: @MainActor () async -> Void
    @State private var opening = false

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 20) {
                header
                if let head = room.head, !head.preview.isEmpty {
                    latest(head)
                }
                WebButton(opening: $opening)
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .task(id: opening) {
            guard opening else { return }
            await openWeb()
            opening = false
        }
        .accessibilityIdentifier("groups-channel-page")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            KindMark(kind: room.channel.nest.kind, lit: room.unread.tone != .unlit, size: 56)
            Text(room.channel.meta.title)
                .font(.title2.weight(.semibold))
                .lineLimit(3)
                .truncationMode(.tail)
                .minimumScaleFactor(0.85)
                .accessibilityAddTraits(.isHeader)
            if !room.channel.meta.description.isEmpty {
                Text(room.channel.meta.description)
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            Label(placeText, systemImage: room.channel.nest.kind.symbol)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if room.restricted {
                Label("Only some roles can read", systemImage: "lock")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if room.unread.tone != .unlit {
                Label(room.unread.spoken, systemImage: "circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(room.unread.tone == .notify ? Color.red : Lantern.color)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LitPanel(strength: room.unread.tone == .unlit ? 0.15 : Lantern.warmth(of: room.recency, now: now), radius: 22))
    }

    private func latest(_ head: ChannelHead) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 8) {
                if let author = head.author {
                    GroupGlyph(seed: author.name, size: 24)
                    Text(author.name)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                RoomTime(date: head.recency, now: now)
            }
            Text(head.preview)
                .font(.body)
                .foregroundStyle(.primary)
                .lineLimit(6)
                .truncationMode(.tail)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(.secondarySystemGroupedBackground)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(latestSpoken(head))
    }

    private var placeText: String {
        room.section.isEmpty ? "\(room.channel.nest.kind.name) in \(group.meta.title)" : "\(room.channel.nest.kind.name) in \(room.section)"
    }

    private func latestSpoken(_ head: ChannelHead) -> String {
        var parts = ["Latest post"]
        if let author = head.author { parts.append("by \(author.name)") }
        if let time = GroupsTime.spoken(head.recency, now: now) { parts.append(time) }
        parts.append(head.preview)
        return parts.joined(separator: ", ")
    }
}
