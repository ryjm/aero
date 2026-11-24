import AeroKit
import SwiftUI

enum GroupsLayout: Equatable {
    case stack
    case split

    static let railWidth: CGFloat = 72
    static let groupMin: CGFloat = 300
    static let groupMax: CGFloat = 380
    static let detailMin: CGFloat = 260
    static let dividers: CGFloat = 2
    static let splitWidth: CGFloat = railWidth + groupMin + detailMin + dividers

    static func choose(sizeClass: UserInterfaceSizeClass?, width: CGFloat) -> GroupsLayout {
        if sizeClass == .compact || width < splitWidth { return .stack }
        return .split
    }

    static func groupWidth(total: CGFloat) -> CGFloat {
        let room = total - railWidth - dividers
        return min(groupMax, max(groupMin, min(room * 0.5, room - detailMin)))
    }

    static func detailWidth(total: CGFloat) -> CGFloat {
        total - railWidth - dividers - groupWidth(total: total)
    }
}

enum GroupsPage: Hashable {
    case rail
    case home
    case group(GroupFlag)
    case channel(GroupFlag, ChannelNest)
    case replies(GroupFlag, ChannelNest, PostID)
    case pickChannel
}

enum GroupsPages {
    static func visible(selection: GroupsSelection, layout: GroupsLayout) -> [GroupsPage] {
        let middle: GroupsPage = selection.group.map { .group($0) } ?? .home
        let detail: GroupsPage? = selection.group.flatMap { flag in
            selection.channel.map { nest in
                selection.thread.map { GroupsPage.replies(flag, nest, $0) } ?? GroupsPage.channel(flag, nest)
            }
        }
        switch layout {
        case .stack:
            return [detail ?? middle]
        case .split:
            return [.rail, middle, detail ?? .pickChannel]
        }
    }
}

enum GroupsPlace: Equatable, CaseIterable {
    case home
    case group
    case channel
    case thread
}

enum GroupsToolbarItem: Equatable {
    case back
    case appSwitcher
    case shellMenu
    case openWeb
}

enum GroupsToolbar {
    static func folded(_ place: GroupsPlace, hosted: Bool) -> [GroupsToolbarItem] {
        if hosted { return [.back, .appSwitcher, .shellMenu] }
        switch place {
        case .home: return [.openWeb]
        case .group, .channel, .thread: return [.back, .openWeb]
        }
    }
}

enum GroupsTime {
    static func short(_ date: Date?, now: Date) -> String? {
        guard let date else { return nil }
        let minutes = Int(max(0, now.timeIntervalSince(date)) / 60)
        if minutes < 1 { return "now" }
        if minutes < 60 { return "\(minutes)m" }
        if minutes < 60 * 24 { return "\(minutes / 60)h" }
        if minutes < 60 * 48 { return "Yesterday" }
        if minutes < 60 * 24 * 7 { return "\(minutes / (60 * 24))d" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    static func spoken(_ date: Date?, now: Date) -> String? {
        guard let date else { return nil }
        return RelativeDateTimeFormatter().localizedString(for: date, relativeTo: now)
    }
}

struct GroupsScreen: View {
    let openWeb: @MainActor () async -> Void
    private let now: @MainActor () -> Date
    @State private var state: GroupsState
    @State private var threads: GroupsThreads
    @State private var selection: GroupsSelection
    @State private var width: CGFloat = 0
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(AppChrome.self) private var chrome: AppChrome?

    init(
        access: any ShipAccess,
        openWeb: @escaping @MainActor () async -> Void,
        selection: GroupsSelection = GroupsSelection(),
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.openWeb = openWeb
        self.now = now
        let client = GroupsClient(access)
        _state = State(initialValue: GroupsState(client: client))
        _threads = State(initialValue: GroupsThreads(client: client))
        _selection = State(initialValue: selection)
    }

    private var layout: GroupsLayout {
        GroupsLayout.choose(sizeClass: sizeClass, width: width)
    }

    private var current: GroupsSelection {
        guard let home = state.phase.home else { return GroupsSelection() }
        return Self.resolved(selection, in: home)
    }

    private var place: GroupsPlace {
        let resolved = current
        if resolved.thread != nil { return .thread }
        if resolved.channel != nil { return .channel }
        return resolved.group == nil ? .home : .group
    }

    private var openChannel: GroupChannel? {
        guard let nest = current.channel else { return nil }
        return openGroup?.channels[nest]
    }

    private var openGroup: GroupSummary? {
        guard let flag = current.group else { return nil }
        return state.phase.home?.group(flag)
    }

    private var title: String {
        if layout == .stack, place == .thread {
            return "Replies"
        }
        if layout == .stack, let channel = openChannel {
            return channel.meta.title
        }
        return openGroup?.meta.title ?? "Groups"
    }

    private var backTitle: String {
        switch place {
        case .thread: openChannel?.meta.title ?? "Channel"
        case .channel: openGroup?.meta.title ?? "Groups"
        case .home, .group: "Groups"
        }
    }

    private var standaloneItems: [GroupsToolbarItem] {
        GroupsToolbar.folded(place, hosted: false)
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { value in
                width = value
            }
            .background(Color(.systemGroupedBackground))
            .tint(Lantern.color)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(place == .home ? .large : .inline)
            .navigationBarBackButtonHidden(chrome != nil || place != .home)
            .toolbar {
                if chrome == nil && standaloneItems.contains(.back) {
                    ToolbarItem(placement: .navigation) {
                        Button("Back to \(backTitle)", systemImage: "chevron.backward") { back() }
                            .labelStyle(.iconOnly)
                            .accessibilityIdentifier("groups-toolbar-back")
                    }
                }
                if chrome == nil && standaloneItems.contains(.openWeb) {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Open on web", systemImage: "safari") {
                            Task { await openWeb() }
                        }
                        .labelStyle(.iconOnly)
                        .accessibilityIdentifier("groups-toolbar-web")
                    }
                }
            }
            .onChange(of: GroupsChromeKey(layout: layout, place: place, backTitle: backTitle), initial: true) { _, key in
                let folded = key.layout == .stack && key.place != .home
                chrome?.inner = folded ? InnerBack(title: key.backTitle, action: { back() }) : nil
            }
            .onDisappear { chrome?.inner = nil }
            .task { await state.load() }
    }

    @ViewBuilder private var content: some View {
        switch state.phase {
        case .idle, .loading:
            ProgressView("Loading groups")
                .accessibilityIdentifier("groups-loading")
        case .empty:
            ContentUnavailableView {
                Label("No groups yet", systemImage: "person.3")
            } description: {
                Text("Groups and messages you join will show up here.")
            } actions: {
                Button("Open Groups on web") { Task { await openWeb() } }
            }
            .accessibilityIdentifier("groups-empty")
        case .failed:
            ContentUnavailableView {
                Label("Couldn't load groups", systemImage: "wifi.exclamationmark")
            } description: {
                Text("Your ship didn't answer. Check the connection and try again.")
            } actions: {
                Button("Try Again") { Task { await state.retry() } }
                    .buttonStyle(.borderedProminent)
            }
            .accessibilityIdentifier("groups-failed")
        case let .loaded(home):
            let pages = GroupsPages.visible(selection: Self.resolved(selection, in: home), layout: layout)
            switch layout {
            case .stack:
                ForEach(pages, id: \.self) { item in
                    page(item, home: home)
                        .task(id: item) { await threads.show(item) }
                }
            case .split:
                HStack(spacing: 0) {
                    ForEach(Array(pages.enumerated()), id: \.offset) { index, item in
                        if index > 0 { Divider() }
                        let column = Self.column(item, total: width)
                        page(item, home: home)
                            .frame(minWidth: column.min, maxWidth: column.max, maxHeight: .infinity)
                            .task(id: item) { await threads.show(item) }
                    }
                }
            }
        }
    }

    @ViewBuilder private func page(_ item: GroupsPage, home: GroupsHome) -> some View {
        switch item {
        case .rail:
            GroupRail(home: home, selected: current.group, now: now()) { flag in
                selection.open(flag)
            }
        case .home:
            GroupsHomeView(home: home, now: now(), refresh: { await state.load() }) { flag in
                selection.open(flag)
            }
        case let .group(flag):
            if let group = home.group(flag) {
                GroupPage(
                    group: group,
                    bands: ChannelRooms.arrange(group: group, activity: home.activity, heads: home.heads, now: now()),
                    selected: layout == .split ? current.channel : nil,
                    now: now(),
                    refresh: { await state.load() },
                    openWeb: openWeb
                ) { nest in
                    selection.select(nest)
                }
            }
        case let .channel(flag, nest):
            if let group = home.group(flag), let room = Self.room(nest, in: group, home: home, now: now()) {
                ThreadView(
                    room: room,
                    threads: threads,
                    layout: layout,
                    now: now(),
                    openWeb: openWeb
                ) { id in
                    selection.openThread(id)
                }
                .id(nest)
            }
        case let .replies(flag, nest, id):
            if let group = home.group(flag), let room = Self.room(nest, in: group, home: home, now: now()) {
                ReplyView(
                    room: room,
                    id: id,
                    threads: threads,
                    now: now(),
                    openWeb: openWeb,
                    back: layout == .split ? { selection.openThread(nil) } : nil
                )
                .id(GroupsPage.replies(flag, nest, id))
            }
        case .pickChannel:
            ContentUnavailableView {
                Label("Pick a channel", systemImage: "bubble.left.and.bubble.right")
            } description: {
                Text(current.group == nil ? "Choose a group, then a channel to read." : "Choose a channel to read.")
            }
            .accessibilityIdentifier("groups-detail")
        }
    }

    private func back() {
        selection.back()
    }

    static func resolved(_ selection: GroupsSelection, in home: GroupsHome) -> GroupsSelection {
        guard let flag = selection.group, let group = home.group(flag) else { return GroupsSelection() }
        var current = selection
        if let nest = current.channel, group.channels[nest] == nil {
            current.select(nil)
        }
        return current
    }

    static func room(_ nest: ChannelNest, in group: GroupSummary, home: GroupsHome, now: Date) -> RoomChannel? {
        ChannelRooms.arrange(group: group, activity: home.activity, heads: home.heads, now: now)
            .flatMap(\.channels)
            .first { $0.id == nest }
    }

    static func column(_ item: GroupsPage, total: CGFloat) -> (min: CGFloat, max: CGFloat) {
        switch item {
        case .rail:
            return (GroupsLayout.railWidth, GroupsLayout.railWidth)
        case .home, .group:
            let width = GroupsLayout.groupWidth(total: total)
            return (width, width)
        case .channel, .replies, .pickChannel:
            return (GroupsLayout.detailMin, .infinity)
        }
    }
}

private struct GroupsChromeKey: Equatable {
    let layout: GroupsLayout
    let place: GroupsPlace
    let backTitle: String
}
