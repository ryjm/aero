import AeroKit
import SwiftUI

struct ChatInbox: View {
    let home: GroupsHomeStore
    let selected: GroupsSelection
    let me: Ship?
    let now: Date
    @Binding var filter: ChatFilter
    let refresh: @MainActor () async -> Void
    let compose: @MainActor () -> Void
    let respond: @MainActor (DMSummary, Bool) async throws -> Void
    let open: @MainActor (GroupsSelection) -> Void
    @State private var held: [ChatDestination]?

    var body: some View {
        let order = held ?? home.inbox(filter)
        let invites = filter == .rooms ? [] : home.invitations
        VStack(spacing: 0) {
            controls
            List {
                ForEach(invites) { invitation in
                    DMInvitation(invitation: invitation, me: me, respond: respond)
                        .listRowInsets(EdgeInsets())
                }
                ForEach(order, id: \.self) { item in
                    let current = item.matches(selected)
                    row(item, current: current)
                        .buttonStyle(GroupPress { down in held = down ? order : nil })
                        .listRowInsets(EdgeInsets())
                        .listRowSeparator(.hidden)
                        .listRowBackground(current ? GroupsStyle.selection : Color.clear)
                }
            }
            .id(filter)
            .listStyle(.plain)
            .overlay {
                if order.isEmpty && invites.isEmpty {
                    GroupsStateView.empty(title: emptyTitle)
                }
            }
            .refreshable { await refresh() }
            .accessibilityIdentifier("groups-chats")
        }
        .onChange(of: filter) { held = nil }
        .sensoryFeedback(.selection, trigger: filter)
    }

    private var emptyTitle: String {
        switch filter {
        case .all: "No chats"
        case .dms: "No DMs"
        case .rooms: "No rooms"
        }
    }

    @ViewBuilder private func row(_ item: ChatDestination, current: Bool) -> some View {
        switch item {
        case let .room(nest):
            ChatInboxButton(home: home, nest: nest, selected: current, now: now) { flag, channel in
                open(GroupsSelection(group: flag, channel: channel, chats: true))
            }
        case let .dm(id):
            if let dm = home.dms.first(where: { $0.id == id }) {
                DMButton(dm: dm, me: me, selected: current, now: now) {
                    open(GroupsSelection(dm: id, chats: true))
                }
            }
        }
    }

    private var controls: some View {
        HStack(spacing: GroupsStyle.Space.compact) {
            ViewThatFits(in: .horizontal) {
                pills
                ScrollView(.horizontal) { pills }
                    .scrollIndicators(.hidden)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if me != nil {
                Button(action: compose) {
                    Image(systemName: "square.and.pencil")
                        .font(.body.weight(.medium))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("New message")
                .accessibilityIdentifier("groups-new-message")
            }
        }
        .padding(.leading, GroupsStyle.Space.inset)
        .padding(.trailing, GroupsStyle.Space.tight)
        .padding(.bottom, GroupsStyle.Space.tight)
    }

    private var pills: some View {
        HStack(spacing: GroupsStyle.Space.compact) {
            ForEach(ChatFilter.allCases, id: \.self) { option in
                let selected = filter == option
                let unread = option == .dms ? home.unreadDMs : 0
                Button {
                    filter = option
                } label: {
                    HStack(spacing: GroupsStyle.Space.tight) {
                        Text(option.rawValue).font(.subheadline.weight(.medium))
                        if unread > 0 {
                            Text(unread > 99 ? "99+" : unread.formatted())
                                .font(GroupsStyle.stamp.weight(.bold))
                                .opacity(0.8)
                        }
                    }
                    .padding(.horizontal, GroupsStyle.Space.regular)
                    .padding(.vertical, GroupsStyle.Space.tight)
                    .frame(minWidth: 44, minHeight: 32)
                    .foregroundStyle(selected ? Color(.systemBackground) : Color.primary)
                    .background(selected ? Color.primary : Color(.tertiarySystemFill), in: Capsule())
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.rawValue)
                .accessibilityValue(unread == 0 ? "" : "\(unread.formatted()) unread")
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("groups-filter-\(option.rawValue.lowercased())")
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

struct DMButton: View {
    let dm: DMSummary
    let me: Ship?
    let selected: Bool
    let now: Date
    let open: @MainActor () -> Void
    @Environment(\.groupsNames) private var names

    var body: some View {
        let title = dm.title(names: names, me: me)
        let preview = dm.preview(names: names, me: me)
        let context = dm.club.map { club in
            let count = club.team.union(club.hive).count
            return count > 0 ? "Group DM · \(count.formatted())" : "Group DM"
        }
        let parts = [title, context, preview, dm.unread.spoken, GroupsTime.spoken(dm.lastActivity, now: now)]
        Button(action: open) {
            GroupsRow(
                title: title, preview: preview, unread: dm.unread, lastActivity: dm.lastActivity,
                now: now, previewLines: 1, groupName: context
            ) {
                DMAvatar(summary: dm, me: me, size: GroupsStyle.avatarSize)
            }
        }
        .accessibilityLabel(parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("groups-dm-\(dm.id.whom)")
        .modifier(MessageMenu(verses: dm.head?.preview ?? []))
    }
}

struct DMInvitation: View {
    let invitation: DMSummary
    let me: Ship?
    let respond: @MainActor (DMSummary, Bool) async throws -> Void
    @State private var busy = false
    @State private var failed = false
    @Environment(\.groupsNames) private var names

    var body: some View {
        VStack(alignment: .leading, spacing: GroupsStyle.Space.tight) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: GroupsStyle.Space.compact) {
                    identity.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: 0)
                    actions
                }
                VStack(alignment: .leading, spacing: GroupsStyle.Space.tight) {
                    identity
                    ViewThatFits(in: .horizontal) {
                        actions
                        VStack(alignment: .leading, spacing: 0) {
                            answer(true)
                            answer(false)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            if failed {
                Text("Couldn’t respond. Try again.")
                    .font(GroupsStyle.meta)
                    .foregroundStyle(.red)
            }
        }
        .disabled(busy || me == nil)
        .padding(.horizontal, GroupsStyle.Space.inset)
        .padding(.vertical, GroupsStyle.Space.compact)
        .sensoryFeedback(.error, trigger: failed) { _, value in value }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("groups-invite-\(invitation.id.whom)")
    }

    private var subtitle: String {
        switch invitation.id {
        case let .ship(ship):
            return names.name(ship) == ship.name ? "DM invite" : ship.name
        case .club:
            return "Group DM invite"
        }
    }

    private var identity: some View {
        HStack(spacing: GroupsStyle.Space.compact) {
            DMAvatar(summary: invitation, me: me, size: 40)
            VStack(alignment: .leading, spacing: GroupsStyle.Space.hairline) {
                Text(invitation.title(names: names, me: me))
                    .font(GroupsStyle.preview.weight(.semibold))
                Text(subtitle)
                    .font(GroupsStyle.meta)
                    .foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var actions: some View {
        HStack(spacing: GroupsStyle.Space.compact) {
            answer(false)
            answer(true)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func answer(_ accept: Bool) -> some View {
        Button {
            guard !busy else { return }
            busy = true
            failed = false
            Task {
                do { try await respond(invitation, accept) }
                catch { failed = true }
                busy = false
            }
        } label: {
            Text(accept ? "Accept" : "Decline")
                .font(GroupsStyle.preview.weight(.semibold))
                .foregroundStyle(accept ? Color(.darkText) : Lantern.letterInk)
                .padding(.horizontal, accept ? GroupsStyle.Space.regular : GroupsStyle.Space.tight)
                .padding(.vertical, 6)
                .background(accept ? Lantern.color : Color.clear, in: Capsule())
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("groups-\(accept ? "accept" : "decline")-\(invitation.id.whom)")
    }
}
