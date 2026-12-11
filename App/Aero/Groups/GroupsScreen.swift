import AeroKit
import SwiftUI
import UIKit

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

struct GroupsShow: Hashable {
    let page: GroupsPage
    let latest: Date?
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
    case newNote
    case openWeb
}

enum GroupsToolbar {
    static func folded(_ place: GroupsPlace, hosted: Bool, writesNotes: Bool = false) -> [GroupsToolbarItem] {
        if hosted { return [.back, .appSwitcher, .shellMenu] }
        switch place {
        case .home: return [.openWeb]
        case .channel where writesNotes: return [.back, .newNote, .openWeb]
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

    @MainActor private static let relativeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = .autoupdatingCurrent
        return formatter
    }()

    @MainActor static func spoken(_ date: Date?, now: Date) -> String? {
        guard let date else { return nil }
        return relativeFormatter.localizedString(for: date, relativeTo: now)
    }
}

struct GroupsScreen: View {
    let openWeb: @MainActor () async -> Void
    private let now: @MainActor () -> Date
    @State private var state: GroupsState
    @State private var threads: GroupsThreads
    @State private var quotes: GroupsQuotes
    @State private var notes: GroupsNoteDesk
    @State private var selection: GroupsSelection
    @State private var width: CGFloat = 0
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(AppChrome.self) private var chrome: AppChrome?

    init(
        access: any ShipAccess,
        ship: Ship? = nil,
        openWeb: @escaping @MainActor () async -> Void,
        selection: GroupsSelection = GroupsSelection(),
        now: @escaping @MainActor () -> Date = { Date() },
        seed: @MainActor (GroupsThreads) -> Void = { _ in },
        seedNotes: @MainActor (GroupsNoteDesk) -> Void = { _ in }
    ) {
        self.openWeb = openWeb
        self.now = now
        let client = GroupsClient(access)
        let threads = GroupsThreads(client: client, me: ship)
        seed(threads)
        let notes = GroupsNoteDesk(
            client: client,
            me: ship,
            landed: { nest in await threads.refresh(nest) },
            announce: { text in UIAccessibility.post(notification: .announcement, argument: text) }
        )
        seedNotes(notes)
        let groups = GroupsState(client: client)
        _state = State(initialValue: groups)
        _threads = State(initialValue: threads)
        _notes = State(initialValue: notes)
        _quotes = State(initialValue: GroupsQuotes(client: client, title: { nest in groups.phase.home?.channelTitle(nest) }))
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
            return openChannel?.nest.kind == .diary ? "Note" : "Replies"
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

    private var noteTarget: NoteSheet? {
        guard threads.me != nil, place == .channel, let channel = openChannel, channel.nest.kind == .diary else { return nil }
        return NoteSheet(nest: channel.nest, title: channel.meta.title)
    }

    private var standaloneItems: [GroupsToolbarItem] {
        GroupsToolbar.folded(place, hosted: false, writesNotes: noteTarget != nil)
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
            .toolbar { toolbarItems }
            .onChange(of: GroupsChromeKey(layout: layout, place: place, backTitle: backTitle), initial: true) { _, key in
                let folded = key.layout == .stack && key.place != .home
                chrome?.inner = folded ? InnerBack(title: key.backTitle, action: { back() }) : nil
            }
            .onDisappear { chrome?.inner = nil }
            .onChange(of: current.channel) { old, _ in
                if let old { state.leave(old) }
            }
            .modifier(NoteSheetHost(desk: notes))
            .environment(quotes)
            .environment(\.openQuote, { cite in openQuote(cite) })
            .task { await state.load() }
    }

    @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
        if chrome == nil && standaloneItems.contains(.back) {
            ToolbarItem(placement: .navigation) {
                Button("Back to \(backTitle)", systemImage: "chevron.backward") { back() }
                    .labelStyle(.iconOnly)
                    .accessibilityIdentifier("groups-toolbar-back")
            }
        }
        if chrome == nil && standaloneItems.contains(.newNote), let target = noteTarget {
            ToolbarItem(placement: .primaryAction) {
                NewNoteButton(target: target, desk: notes)
                    .labelStyle(.iconOnly)
            }
        }
        if chrome != nil, let target = noteTarget {
            ToolbarItem(placement: .secondaryAction) {
                NewNoteButton(target: target, desk: notes)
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
                        .task(id: GroupsShow(page: item, latest: Self.latest(item, home: home))) { await threads.show(item, latest: Self.latest(item, home: home)) }
                        .task(id: Self.live(item)) { if let nest = Self.live(item) { await threads.listen(nest) } }
                }
            case .split:
                HStack(spacing: 0) {
                    ForEach(Array(pages.enumerated()), id: \.offset) { index, item in
                        if index > 0 { Divider() }
                        let column = Self.column(item, total: width)
                        page(item, home: home)
                            .frame(minWidth: column.min, maxWidth: column.max, maxHeight: .infinity)
                            .task(id: GroupsShow(page: item, latest: Self.latest(item, home: home))) { await threads.show(item, latest: Self.latest(item, home: home)) }
                            .task(id: Self.live(item)) { if let nest = Self.live(item) { await threads.listen(nest) } }
                    }
                }
            }
        }
    }

    private static func latest(_ item: GroupsPage, home: GroupsHome) -> Date? {
        guard case let .channel(_, nest) = item else { return nil }
        return home.heads.channels[nest]?.recency
    }

    private static func live(_ item: GroupsPage) -> ChannelNest? {
        switch item {
        case let .channel(_, nest), let .replies(_, nest, _): nest
        case .rail, .home, .group, .pickChannel: nil
        }
    }

    @ViewBuilder private func page(_ item: GroupsPage, home: GroupsHome) -> some View {
        switch item {
        case .rail:
            railPage(home: home)
        case .home:
            homePage(home: home)
        case let .group(flag):
            groupPage(flag: flag, home: home)
        case let .channel(flag, nest):
            threadPage(flag: flag, nest: nest, home: home)
        case let .replies(flag, nest, id):
            repliesPage(flag: flag, nest: nest, id: id, home: home)
        case .pickChannel:
            pickChannelPage()
        }
    }

    @ViewBuilder private func railPage(home: GroupsHome) -> some View {
        let date: Date = now()
        let open: (GroupFlag?) -> Void = { flag in selection.open(flag) }
        GroupRail(home: home, selected: current.group, now: date, select: open)
    }

    @ViewBuilder private func homePage(home: GroupsHome) -> some View {
        let date: Date = now()
        let refresh: @MainActor () async -> Void = { await state.load() }
        let open: (GroupFlag) -> Void = { flag in selection.open(flag) }
        GroupsHomeView(home: home, now: date, refresh: refresh, open: open)
    }

    @ViewBuilder private func groupPage(flag: GroupFlag, home: GroupsHome) -> some View {
        if let group = home.group(flag) {
            let date: Date = now()
            let bands: [RoomBand] = ChannelRooms.arrange(group: group, activity: home.activity, heads: home.heads, now: date)
            let selected: ChannelNest? = layout == .split ? current.channel : nil
            let refresh: @MainActor () async -> Void = { await state.load() }
            let open: (ChannelNest) -> Void = { nest in selection.select(nest) }
            GroupPage(
                group: group,
                bands: bands,
                selected: selected,
                now: date,
                refresh: refresh,
                openWeb: openWeb,
                open: open
            )
        }
    }

    @ViewBuilder private func threadPage(flag: GroupFlag, nest: ChannelNest, home: GroupsHome) -> some View {
        let date: Date = now()
        if let group = home.group(flag), let room = Self.room(nest, in: group, home: home, now: date) {
            let openReplies: (PostID) -> Void = { id in selection.openThread(id) }
            let visit: ChannelVisit? = state.visit?.nest == nest ? state.visit : nil
            let newNote: (@MainActor () -> Void)? = newNoteAction(nest, title: room.channel.meta.title)
            ThreadView(
                room: room,
                threads: threads,
                layout: layout,
                now: date,
                visit: visit,
                openWeb: openWeb,
                newNote: newNote,
                openReplies: openReplies
            )
            .id(nest)
            .task(id: nest) { await state.enter(nest, group: flag) }
        }
    }

    private func newNoteAction(_ nest: ChannelNest, title: String) -> (@MainActor () -> Void)? {
        guard ChannelThreshold.offersNewNote(nest.kind, signedIn: threads.me != nil) else { return nil }
        let desk = notes
        return { desk.open(nest, title: title) }
    }

    @ViewBuilder private func repliesPage(flag: GroupFlag, nest: ChannelNest, id: PostID, home: GroupsHome) -> some View {
        let date: Date = now()
        if let group = home.group(flag), let room = Self.room(nest, in: group, home: home, now: date) {
            let back: (@MainActor () -> Void)? = replyBack()
            let key: GroupsPage = .replies(flag, nest, id)
            let markRead: @MainActor (Ship) async -> Void = { author in
                await state.markThreadRead(nest, group: flag, post: id, author: author)
            }
            ReplyView(
                room: room,
                id: id,
                threads: threads,
                now: date,
                openWeb: openWeb,
                back: back,
                markRead: markRead
            )
            .id(key)
        }
    }

    private func replyBack() -> (@MainActor () -> Void)? {
        guard layout == .split else { return nil }
        return { selection.openThread(nil) }
    }

    @ViewBuilder private func pickChannelPage() -> some View {
        let message: String = current.group == nil ? "Choose a group, then a channel to read." : "Choose a channel to read."
        ContentUnavailableView {
            Label("Pick a channel", systemImage: "bubble.left.and.bubble.right")
        } description: {
            Text(message)
        }
        .accessibilityIdentifier("groups-detail")
    }

    private func openQuote(_ cite: Cite) {
        switch QuoteRoute.tap(cite, selection: current, home: state.phase.home) {
        case let .open(next):
            selection = next
        case .web:
            Task { await openWeb() }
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
