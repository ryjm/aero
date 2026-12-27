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
    case chats
    case group(GroupFlag)
    case dm(DMID)
    case channel(GroupFlag, ChannelNest)
    case replies(GroupFlag, ChannelNest, PostID)
    case pickChannel

    enum Column: Hashable {
        case rail, middle, detail
    }

    var column: Column {
        switch self {
        case .rail: .rail
        case .home, .chats, .group: .middle
        case .dm, .channel, .replies, .pickChannel: .detail
        }
    }
}

enum GroupsPages {
    static func visible(selection: GroupsSelection, layout: GroupsLayout, sidebarHidden: Bool = false) -> [GroupsPage] {
        let middle: GroupsPage = selection.chats ? .chats : selection.group.map { .group($0) } ?? .home
        let detail: GroupsPage? = selection.dm.map(GroupsPage.dm) ?? selection.group.flatMap { flag in
            selection.channel.map { nest in
                selection.thread.map { GroupsPage.replies(flag, nest, $0) } ?? GroupsPage.channel(flag, nest)
            }
        }
        guard layout == .split, !sidebarHidden else { return [detail ?? middle] }
        return [.rail, middle, detail ?? .pickChannel]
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
    case sidebarToggle
    case appSwitcher
    case shellMenu
    case more
    case nextUnread
    case sortGroups
    case sortChannels
    case newNote
    case openWeb
}

struct GroupsToolbar {
    let visible: [GroupsToolbarItem]
    let overflow: [GroupsToolbarItem]

    init(
        _ place: GroupsPlace, layout: GroupsLayout = .stack, hosted: Bool,
        groupCount: Int = 0, channelCount: Int = 0, writesNotes: Bool = false
    ) {
        var leading: [GroupsToolbarItem] = hosted || place != .home ? [.back] : []
        if layout == .split { leading.append(.sidebarToggle) }
        let newNote = place == .channel && writesNotes
        var actions: [GroupsToolbarItem] = []
        if groupCount > 1, layout == .split || place == .home {
            actions.append(.sortGroups)
        }
        if channelCount > 1, place == .group || (layout == .split && place != .home) {
            actions.append(.sortChannels)
        }
        if hosted {
            if newNote { actions.append(.newNote) }
            visible = leading + [.appSwitcher, .nextUnread, .shellMenu]
            overflow = actions
            return
        }

        let trailing: [GroupsToolbarItem] = newNote ? [.newNote, .nextUnread] : [.nextUnread]
        actions.append(.openWeb)
        if trailing.count + actions.count > 3 {
            visible = leading + trailing + [.more]
            overflow = actions
        } else {
            visible = leading + trailing + actions
            overflow = []
        }
    }

    enum Placement: Equatable {
        case navigation, primaryAction, secondaryAction, topBarLeading, topBarTrailing
    }

    func placement(for item: GroupsToolbarItem) -> Placement? {
        if overflow.contains(item) { return .secondaryAction }
        guard visible.contains(item) else { return nil }
        if item == .sidebarToggle { return .topBarLeading }
        if item == .nextUnread { return .topBarTrailing }
        if item == .more || visible.contains(.shellMenu) { return nil }
        return item == .back ? .navigation : .primaryAction
    }
}

private extension GroupsToolbar.Placement {
    var value: ToolbarItemPlacement {
        switch self {
        case .navigation: .navigation
        case .primaryAction: .primaryAction
        case .secondaryAction: .secondaryAction
        case .topBarLeading: .topBarLeading
        case .topBarTrailing: .topBarTrailing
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

extension EnvironmentValues {
    @Entry var groupsNames: GroupsNames = GroupsNames()
}

struct GroupsScreen: View {
    let openWeb: @MainActor () async -> Void
    private let client: GroupsClient
    @AppStorage("ryjm.aero.groups.show-nicknames") private var showNicknames = true
    @Environment(\.shipProfiles) private var ownProfiles
    @State private var contacts: [Ship: ContactProfile]?
    private let now: @MainActor () -> Date
    @State private var live: GroupsLive
    private var state: GroupsState { live.state }
    private var threads: GroupsThreads { live.threads }
    @State private var quotes: GroupsQuotes
    @State private var notes: GroupsNoteDesk
    @State private var selection: GroupsSelection
    @State private var arrival: ChannelArrival?
    @State private var showingCount = false
    @State private var filter = ChatFilter.all
    @State private var composing = false
    @AppStorage("ryjm.aero.groups.group-sort") private var groupSort = GroupsSort.recent
    @AppStorage("ryjm.aero.groups.channel-sort") private var channelSort: GroupsSort?
    @State private var width: CGFloat = 0
    @State private var sidebarHidden = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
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
        self.client = client
        let live = GroupsLive(client: client, me: ship)
        let threads = live.threads
        seed(threads)
        let notes = GroupsNoteDesk(
            client: client,
            me: ship,
            landed: { nest in if !threads.channelsLive { await threads.refresh(nest) } },
            announce: { text in UIAccessibility.post(notification: .announcement, argument: text) }
        )
        seedNotes(notes)
        _live = State(initialValue: live)
        _notes = State(initialValue: notes)
        _quotes = State(initialValue: GroupsQuotes(client: client, title: { nest in live.state.phase.home?.channelTitle(nest) }))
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
        if resolved.channel != nil || resolved.dm != nil { return .channel }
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

    private var names: GroupsNames {
        GroupsNames(showNicknames: showNicknames, contacts: contacts ?? [:])
    }

    private var title: String {
        if let id = current.dm {
            return state.phase.store?.dms.first(where: { $0.id == id })?.title(names: names, me: threads.me) ?? id.whom
        }
        if place == .channel { return "" }
        if layout == .stack, place == .thread {
            return openChannel?.nest.kind == .diary ? "Note" : "Replies"
        }
        return openGroup?.meta.title ?? "Groups"
    }

    private var backTitle: String {
        switch place {
        case .thread: openChannel?.meta.title ?? "Channel"
        case .channel: current.chats ? "Chats" : openGroup?.meta.title ?? "Groups"
        case .home, .group: "Groups"
        }
    }

    private var innerBackTitle: String? {
        guard place != .home, layout == .stack || sidebarHidden || current.chats || current.dm != nil else { return nil }
        return backTitle
    }

    private var noteTarget: NoteSheet? {
        guard threads.me != nil, place == .channel, let channel = openChannel, channel.nest.kind == .diary else { return nil }
        return NoteSheet(nest: channel.nest, title: channel.meta.title)
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { value in
                width = value
            }
            .background(Color(place == .home || place == .group ? .systemBackground : .systemGroupedBackground))
            .tint(Lantern.color)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(place == .home ? .large : .inline)
            .navigationBarBackButtonHidden(chrome != nil || place != .home)
            .toolbar {
                if place == .channel, let group = openGroup, let channel = openChannel {
                    ToolbarItem(placement: .principal) {
                        ChannelArrivalTitle(
                            group: group, channel: channel,
                            arrival: arrival?.selection == current ? arrival : nil,
                            showingCount: showingCount
                        )
                    }
                }
                toolbarItems
                ToolbarItem(placement: .secondaryAction) {
                    Toggle("Show nicknames", isOn: $showNicknames)
                        .accessibilityIdentifier("groups-show-nicknames")
                }
            }
            .onChange(of: innerBackTitle, initial: true) { _, title in
                chrome?.inner = title.map { InnerBack(title: $0, action: { back() }) }
            }
            .onDisappear { chrome?.inner = nil }
            .sensoryFeedback(trigger: arrival) { _, next in
                guard let next else { return nil }
                return .impact(weight: next.changedGroup ? .medium : .light)
            }
            .onChange(of: arrival) { _, next in
                guard let next else { return }
                AccessibilityNotification.Announcement(next.announcement).post()
            }
            .task(id: arrival?.id) { [id = arrival?.id] in
                guard let id else { return }
                do {
                    try await Task.sleep(for: .milliseconds(1600))
                } catch {
                    return
                }
                guard !Task.isCancelled, arrival?.id == id else { return }
                showingCount = false
            }
            .onChange(of: groupSort, initial: true) { _, sort in state.groupSort = sort }
            .onChange(of: current) { old, new in
                if let channel = old.channel, channel != new.channel { state.leave(channel) }
                if let dm = old.dm, dm != new.dm { live.messages.leave(dm) }
                if let arrival, arrival.selection != new {
                    self.arrival = nil
                    showingCount = false
                }
            }
            .modifier(NoteSheetHost(desk: notes))
            .environment(quotes)
            .environment(\.openQuote, { cite in openQuote(cite) })
            .environment(state.phase.store)
            .sheet(isPresented: $composing) {
                if let me = threads.me {
                    NewMessageSheet(names: names, me: me) { recipients in
                        let id = try await live.messages.start(recipients)
                        selection = GroupsSelection(dm: id, chats: true)
                    }
                }
            }
            .environment(\.groupsNames, names)
            .environment(\.shipProfiles, contacts ?? [:])
            .task { await loadContacts() }
            .task { await live.run() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { live.background() }
                if phase == .active { live.activate() }
            }
    }

    @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
        let target = noteTarget
        let showsGroups = !current.chats || (layout == .split && !sidebarHidden)
        let toolbar = GroupsToolbar(
            place, layout: layout, hosted: chrome != nil,
            groupCount: showsGroups ? state.phase.store?.groups.count ?? 0 : 0,
            channelCount: current.chats ? 0 : openGroup?.channels.count ?? 0,
            writesNotes: target != nil
        )
        if let placement = toolbar.placement(for: .back) {
            ToolbarItem(placement: placement.value) {
                Button("Back to \(backTitle)", systemImage: "chevron.backward") { back() }
                    .labelStyle(.iconOnly)
                    .accessibilityIdentifier("groups-toolbar-back")
            }
        }
        if let placement = toolbar.placement(for: .sidebarToggle) {
            ToolbarItem(placement: placement.value) {
                Button(sidebarHidden ? "Show sidebar" : "Hide sidebar", systemImage: "sidebar.left") {
                    sidebarHidden.toggle()
                }
                .labelStyle(.iconOnly)
                .tint(.primary)
                .accessibilityIdentifier("groups-sidebar-toggle")
            }
        }
        if let placement = toolbar.placement(for: .nextUnread), let home = state.phase.store {
            ToolbarItem(placement: placement.value) {
                NextUnreadButton(home: home, current: current) {
                    if let next = home.nextUnread(from: current, sort: channelSort, now: now(), after: arrival, names: names, me: threads.me) {
                        showingCount = true
                        selection = next.selection
                        arrival = next
                    }
                }
            }
        }
        if let placement = toolbar.placement(for: .sortGroups) {
            ToolbarItem(placement: placement.value) {
                Menu("Sort groups", systemImage: "arrow.up.arrow.down") {
                    Picker("Sort groups", selection: $groupSort) {
                        ForEach(GroupsSort.allCases, id: \.self) { sort in
                            Text(sort.title).tag(sort)
                        }
                    }
                }
                .accessibilityIdentifier("groups-sort-groups")
            }
        }
        if let placement = toolbar.placement(for: .sortChannels) {
            ToolbarItem(placement: placement.value) {
                Menu("Sort channels", systemImage: "arrow.up.arrow.down") {
                    Picker("Sort channels", selection: $channelSort) {
                        Text("Rooms").tag(GroupsSort?.none)
                        ForEach(GroupsSort.allCases, id: \.self) { sort in
                            Text(sort.title).tag(Optional(sort))
                        }
                    }
                }
                .accessibilityIdentifier("groups-sort-channels")
            }
        }
        if let placement = toolbar.placement(for: .newNote), let target {
            ToolbarItem(placement: placement.value) {
                if placement == .primaryAction {
                    NewNoteButton(target: target, desk: notes).labelStyle(.iconOnly)
                } else {
                    NewNoteButton(target: target, desk: notes)
                }
            }
        }
        if let placement = toolbar.placement(for: .openWeb) {
            ToolbarItem(placement: placement.value) {
                let button = Button("Open on web", systemImage: "safari") {
                    Task { await openWeb() }
                }
                .accessibilityIdentifier("groups-toolbar-web")
                if placement == .primaryAction {
                    button.labelStyle(.iconOnly)
                } else {
                    button
                }
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch state.phase {
        case .idle, .loading:
            GroupsStateView.loading(.groups)
                .accessibilityIdentifier("groups-loading")
        case .failed:
            GroupsStateView.failed(.groups) {
                await state.retry()
                await loadContacts()
            }
                .accessibilityIdentifier("groups-failed")
        case let .loaded(store), let .empty(store):
            let home = store.snapshot
            let pages = GroupsPages.visible(
                selection: Self.resolved(selection, in: home), layout: layout, sidebarHidden: sidebarHidden
            )
            switch layout {
            case .stack:
                if let item = pages.first {
                    pageSlot(item, store: store)
                }
            case .split:
                HStack(spacing: 0) {
                    ForEach(pages, id: \.column) { item in
                        if item != pages.first { Divider() }
                        let column = Self.column(item, total: width)
                        pageSlot(item, store: store)
                            .frame(
                                minWidth: column.min, maxWidth: sidebarHidden ? .infinity : column.max,
                                maxHeight: .infinity
                            )
                    }
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: sidebarHidden)
            }
        }
    }

    private func pageSlot(_ item: GroupsPage, store: GroupsHomeStore) -> some View {
        ZStack {
            page(item, store: store)
                .id(item)
                .transition(.opacity)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: arrival?.id)
        .task(id: item) { await threads.show(item, latest: Self.latest(item, home: store.snapshot)) }
    }

    private static func latest(_ item: GroupsPage, home: GroupsHome) -> Date? {
        guard case let .channel(_, nest) = item else { return nil }
        return home.heads.channels[nest]?.recency
    }

    @ViewBuilder private func page(_ item: GroupsPage, store: GroupsHomeStore) -> some View {
        switch item {
        case .rail:
            railPage(home: store)
        case .home, .chats:
            homePage(home: store, chats: item == .chats)
        case let .group(flag):
            groupPage(flag: flag, store: store)
        case let .dm(id):
            directPage(id, store: store)
        case let .channel(flag, nest):
            threadPage(flag: flag, nest: nest, store: store)
        case let .replies(flag, nest, id):
            repliesPage(flag: flag, nest: nest, id: id, home: store.snapshot)
        case .pickChannel:
            if current.chats {
                if !store.inbox(filter).isEmpty {
                    GroupsStateView.empty(title: "Pick a chat")
                        .accessibilityIdentifier("groups-detail")
                }
            } else {
                pickChannelPage()
            }
        }
    }

    @ViewBuilder private func railPage(home: GroupsHomeStore) -> some View {
        let date: Date = now()
        let open: (GroupFlag?) -> Void = { flag in selection.open(flag) }
        GroupRail(home: home, selected: current.chats ? nil : current.group, now: date, select: open)
    }

    @ViewBuilder private func homePage(home: GroupsHomeStore, chats: Bool) -> some View {
        let date: Date = now()
        let refresh: @MainActor () async -> Void = { await state.load() }
        let mode = Binding(get: { selection.chats }, set: { selection = GroupsSelection(chats: $0) })
        VStack(spacing: 0) {
            Picker("View", selection: mode) {
                Text("Groups").tag(false)
                Text("Chats").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, GroupsStyle.Space.inset)
            .padding(.vertical, GroupsStyle.Space.compact)
            .accessibilityIdentifier("groups-home-mode")

            if chats {
                ChatInbox(
                    home: home, selected: current, me: threads.me, now: date, filter: $filter,
                    refresh: refresh, compose: { composing = true },
                    respond: { invite, accept in try await respond(invite, accept: accept) },
                    open: { selection = $0 }
                )
            } else if home.groups.isEmpty && home.messages.isEmpty {
                GroupsStateView.empty(title: "No groups yet", action: .init(title: "Open Groups on web", perform: openWeb))
                    .accessibilityIdentifier("groups-empty")
            } else {
                GroupsHomeView(
                    home: home, now: date, refresh: refresh, me: threads.me, selected: current.dm,
                    openDM: { selection.openDM($0) }, open: { selection.open($0) }
                )
            }
        }
        .background(Color(.systemBackground))
    }

    static func accepted(_ id: DMID, from start: GroupsSelection, now current: GroupsSelection) -> GroupsSelection {
        current == start || current.dm == id ? GroupsSelection(dm: id, chats: true) : current
    }

    private func respond(_ invitation: DMSummary, accept: Bool) async throws {
        let start = selection
        try await live.messages.respond(invitation, accept: accept)
        if accept {
            selection = Self.accepted(invitation.id, from: start, now: selection)
        } else if selection.dm == invitation.id {
            selection.back()
        }
    }

    @ViewBuilder private func directPage(_ id: DMID, store: GroupsHomeStore) -> some View {
        let known = store.dms.first { $0.id == id }
        if let known, known.status == .incomingInvite {
            DMInvitation(invitation: known, me: threads.me) { invitation, accept in
                try await respond(invitation, accept: accept)
            }
        } else if let summary = known ?? draftRecipient(id, in: store.snapshot) {
            let conversation = live.messages.conversation(id)
            DMLetters(store: conversation, summary: summary, now: now())
                .task(id: id) { await conversation.enter() }
                .onChange(of: known != nil) { wasKnown, exists in
                    if wasKnown && !exists && selection.dm == id { selection.back() }
                }
        } else {
            GroupsStateView.empty(title: "Conversation unavailable")
        }
    }

    private func draftRecipient(_ id: DMID, in home: GroupsHome) -> DMSummary? {
        guard case let .ship(ship) = id else { return nil }
        return home.populated(DMSummary(peer: .ship(ship)))
    }

    @ViewBuilder private func groupPage(flag: GroupFlag, store: GroupsHomeStore) -> some View {
        let home = store.snapshot
        if let group = home.group(flag) {
            let date: Date = now()
            let bands: [RoomBand] = ChannelRooms.arrange(group: group, activity: home.activity, heads: home.heads, now: date)
            let selected: ChannelNest? = layout == .split ? current.channel : nil
            let refresh: @MainActor () async -> Void = { await state.load() }
            let open: (ChannelNest) -> Void = { nest in selection.select(nest) }
            GroupPage(
                group: group,
                bands: bands,
                sort: channelSort,
                home: store,
                selected: selected,
                now: date,
                refresh: refresh,
                openWeb: openWeb,
                open: open
            )
        }
    }

    @ViewBuilder private func threadPage(flag: GroupFlag, nest: ChannelNest, store: GroupsHomeStore) -> some View {
        let home = store.snapshot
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
                activity: store.channels[nest],
                markRead: {
                    guard state.visit?.nest == nest else { return }
                    await state.markRead(nest, group: flag)
                },
                openWeb: openWeb,
                newNote: newNote,
                openReplies: openReplies
            )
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
        }
    }

    private func replyBack() -> (@MainActor () -> Void)? {
        guard layout == .split else { return nil }
        return { selection.openThread(nil) }
    }

    @ViewBuilder private func pickChannelPage() -> some View {
        let message: String = current.group == nil ? "Choose a group, then a channel to read." : "Choose a channel to read."
        GroupsStateView.empty(title: "Pick a channel", message: message)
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

    private func loadContacts() async {
        guard contacts == nil, var profiles = await client.contacts() else { return }
        if let me = threads.me, profiles[me] == nil { profiles[me] = ownProfiles[me] }
        if !Task.isCancelled { contacts = profiles }
    }

    private func back() {
        selection = Self.stepBack(from: selection, in: state.phase.home)
    }

    static func stepBack(from selection: GroupsSelection, in home: GroupsHome?) -> GroupsSelection {
        var next = home.map { resolved(selection, in: $0) } ?? selection
        next.back()
        return next
    }

    static func resolved(_ selection: GroupsSelection, in home: GroupsHome) -> GroupsSelection {
        if let id = selection.dm {
            if case .club = id, home.summary(id) == nil { return GroupsSelection(chats: selection.chats) }
            return GroupsSelection(dm: id, chats: selection.chats)
        }
        guard let flag = selection.group, let group = home.group(flag) else { return GroupsSelection(chats: selection.chats) }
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
        switch item.column {
        case .rail:
            return (GroupsLayout.railWidth, GroupsLayout.railWidth)
        case .middle:
            let width = GroupsLayout.groupWidth(total: total)
            return (width, width)
        case .detail:
            return (GroupsLayout.detailMin, .infinity)
        }
    }
}

private struct NextUnreadButton: View {
    let home: GroupsHomeStore
    let current: GroupsSelection
    let action: @MainActor () -> Void

    var body: some View {
        Button(current.chats || current.dm != nil ? "Next unread chat" : "Next unread channel", systemImage: "arrow.down.to.line", action: action)
            .labelStyle(.iconOnly)
            .tint(.primary)
            .disabled(!home.hasUnread(excluding: current.channel, dm: current.dm))
            .accessibilityIdentifier("groups-next-unread")
    }
}
