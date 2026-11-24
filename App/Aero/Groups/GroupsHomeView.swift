import AeroKit
import SwiftUI

struct GroupsHomeView: View {
    let home: GroupsHome
    let now: Date
    let refresh: @MainActor () async -> Void
    let open: (GroupFlag) -> Void

    var body: some View {
        List {
            let lit = home.litNow
            if !lit.isEmpty {
                Section {
                    LitNow(groups: lit, now: now, open: open)
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                }
            }
            if !home.groups.isEmpty {
                Section("Groups") {
                    ForEach(home.groups) { group in
                        Button { open(group.flag) } label: {
                            GroupRow(group: group, now: now)
                        }
                        .buttonStyle(.plain)
                        .listRowBackground(LanternPool(strength: group.unread.tone == .unlit ? 0 : Lantern.warmth(of: group.lastActivity, now: now)))
                        .accessibilityIdentifier("groups-row-\(group.flag.wire)")
                    }
                }
            }
            if !home.dms.isEmpty {
                Section("Messages") {
                    ForEach(home.dms) { dm in
                        DMRow(dm: dm, now: now)
                            .listRowBackground(LanternPool(strength: dm.unread.tone == .unlit ? 0 : Lantern.warmth(of: dm.lastActivity, now: now)))
                            .accessibilityIdentifier("groups-dm-\(dm.ship.name)")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable { await refresh() }
        .accessibilityIdentifier("groups-home")
    }
}

private struct LitNow: View {
    let groups: [GroupSummary]
    let now: Date
    let open: (GroupFlag) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(spacing: 10) { tiles }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { tiles }
                VStack(spacing: 10) { tiles }
            }
        }
    }

    private var tiles: some View {
        ForEach(groups) { group in
            Button { open(group.flag) } label: {
                LitSquare(group: group, now: now)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("groups-lit-\(group.flag.wire)")
        }
    }
}

private struct LitSquare: View {
    let group: GroupSummary
    let now: Date

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                GroupGlyph(seed: group.flag.wire, size: 40)
                Spacer(minLength: 4)
                UnreadMark(unread: group.unread)
            }
            Spacer(minLength: 8)
            Text(group.meta.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .truncationMode(.tail)
                .multilineTextAlignment(.leading)
            if let time = GroupsTime.short(group.lastActivity, now: now) {
                Text(time)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(minWidth: 132, maxWidth: .infinity, minHeight: 132, alignment: .leading)
        .background {
            shape
                .fill(Color(.secondarySystemGroupedBackground))
                .overlay {
                    shape.fill(RadialGradient(
                        colors: [Lantern.wash.opacity(0.34 * Lantern.warmth(of: group.lastActivity, now: now)), .clear],
                        center: .topLeading,
                        startRadius: 0,
                        endRadius: 150
                    ))
                }
        }
        .contentShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(GroupRow.spoken(group, now: now))
        .accessibilityAddTraits(.isButton)
    }
}

struct GroupRow: View {
    let group: GroupSummary
    let now: Date
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        layout {
            GroupGlyph(seed: group.flag.wire, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline) {
                        title
                        Spacer(minLength: 8)
                        time
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        title
                        time
                    }
                }
                HStack(alignment: .firstTextBaseline) {
                    if !group.meta.description.isEmpty {
                        Text(group.meta.description)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .truncationMode(.tail)
                    }
                    Spacer(minLength: 8)
                    UnreadMark(unread: group.unread)
                }
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(group, now: now))
        .accessibilityAddTraits(.isButton)
    }

    private var title: some View {
        Text(group.meta.title)
            .font(.body.weight(group.unread.tone == .unlit ? .regular : .semibold))
            .foregroundStyle(.primary)
            .lineLimit(2)
            .truncationMode(.tail)
    }

    @ViewBuilder private var time: some View {
        if let short = GroupsTime.short(group.lastActivity, now: now) {
            Text(short)
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .fixedSize()
        }
    }

    static func spoken(_ group: GroupSummary, now: Date) -> String {
        var parts = [group.meta.title]
        let unread = UnreadMark.label(group.unread)
        if !unread.isEmpty { parts.append(unread) }
        if let when = GroupsTime.spoken(group.lastActivity, now: now) { parts.append("active \(when)") }
        return parts.joined(separator: ", ")
    }
}

private struct DMRow: View {
    let dm: DMSummary
    let now: Date
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        layout {
            GroupGlyph(seed: dm.ship.name, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline) {
                        name
                        Spacer(minLength: 8)
                        time
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        name
                        time
                    }
                }
                HStack(alignment: .firstTextBaseline) {
                    if let preview = dm.preview, !preview.isEmpty {
                        Text(preview)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .truncationMode(.tail)
                    }
                    Spacer(minLength: 8)
                    UnreadMark(unread: dm.unread)
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var name: some View {
        Text(dm.nickname ?? dm.ship.name)
            .font(.body.weight(dm.unread.tone == .unlit ? .regular : .semibold))
            .lineLimit(1)
            .truncationMode(.middle)
    }

    @ViewBuilder private var time: some View {
        if let short = GroupsTime.short(dm.lastActivity, now: now) {
            Text(short)
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .fixedSize()
        }
    }

    private var spoken: String {
        var parts = [dm.nickname ?? dm.ship.name]
        if let preview = dm.preview, !preview.isEmpty { parts.append(preview) }
        let unread = UnreadMark.label(dm.unread)
        if !unread.isEmpty { parts.append(unread) }
        return parts.joined(separator: ", ")
    }
}

struct GroupRail: View {
    let home: GroupsHome
    let selected: GroupFlag?
    let now: Date
    let select: (GroupFlag?) -> Void

    var body: some View {
        ScrollView(.vertical) {
            VStack(spacing: 12) {
                Button { select(nil) } label: {
                    RailTile(selected: selected == nil) {
                        Image(systemName: "house")
                            .font(.title3)
                            .foregroundStyle(selected == nil ? Lantern.color : .secondary)
                            .frame(width: 44, height: 44)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Home")
                .accessibilityAddTraits(selected == nil ? .isSelected : [])
                .accessibilityIdentifier("groups-rail-home")
                Divider()
                    .frame(width: 32)
                ForEach(home.groups) { group in
                    Button { select(group.flag) } label: {
                        RailTile(selected: selected == group.flag) {
                            GroupGlyph(seed: group.flag.wire, size: 44)
                                .background {
                                    if group.unread.tone != .unlit {
                                        Circle()
                                            .fill(RadialGradient(
                                                colors: [Lantern.wash.opacity(0.55 * Lantern.warmth(of: group.lastActivity, now: now)), .clear],
                                                center: .center,
                                                startRadius: 0,
                                                endRadius: 32
                                            ))
                                            .frame(width: 64, height: 64)
                                    }
                                }
                                .overlay(alignment: .topTrailing) {
                                    if group.unread.tone != .unlit {
                                        Circle()
                                            .fill(group.unread.tone == .notify ? Color.red : Lantern.color)
                                            .frame(width: 10, height: 10)
                                            .overlay(Circle().stroke(Color(.systemGroupedBackground), lineWidth: 2))
                                            .offset(x: 3, y: -3)
                                    }
                                }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(GroupRow.spoken(group, now: now))
                    .accessibilityAddTraits(selected == group.flag ? .isSelected : [])
                    .accessibilityIdentifier("groups-rail-\(group.flag.wire)")
                }
            }
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .background(Color(.secondarySystemGroupedBackground))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Groups")
        .accessibilityIdentifier("groups-rail")
    }
}

private struct RailTile<Content: View>: View {
    let selected: Bool
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(4)
            .background {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(selected ? Lantern.color : .clear, lineWidth: 2)
            }
            .contentShape(Rectangle())
    }
}

struct GroupPage: View {
    let group: GroupSummary
    let now: Date
    let openWeb: @MainActor () async -> Void
    @State private var opening = false

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 12) {
                    GroupGlyph(seed: group.flag.wire, size: 64)
                    Text(group.meta.title)
                        .font(.title2.weight(.semibold))
                        .lineLimit(3)
                        .truncationMode(.tail)
                        .accessibilityAddTraits(.isHeader)
                    if !group.meta.description.isEmpty {
                        Text(group.meta.description)
                            .font(.body)
                            .foregroundStyle(.secondary)
                    }
                    Label(memberText, systemImage: "person.2")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
                .listRowBackground(LanternPool(strength: Lantern.warmth(of: group.lastActivity, now: now)))
            }
            Section {
                Button {
                    opening = true
                } label: {
                    Label("Open in Groups web", systemImage: "safari")
                }
                .disabled(opening)
                .accessibilityIdentifier("groups-open-web")
            }
        }
        .listStyle(.insetGrouped)
        .task(id: opening) {
            guard opening else { return }
            await openWeb()
            opening = false
        }
        .accessibilityIdentifier("groups-group-page")
    }

    private var memberText: String {
        group.memberCount == 1 ? "1 member" : "\(group.memberCount.formatted()) members"
    }
}
