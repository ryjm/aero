import AeroKit
import SwiftUI
import UIKit

struct ThreadView: View {
    let room: RoomChannel
    let threads: GroupsThreads
    let layout: GroupsLayout
    let now: Date
    let visit: ChannelVisit?
    let activity: GroupsStore<RoomActivity>?
    let markRead: @MainActor () async -> Void
    let openWeb: @MainActor () async -> Void
    let newNote: (@MainActor () -> Void)?
    let openReplies: (PostID) -> Void
    @Environment(\.colorScheme) private var colorScheme
    @State private var reaction = false

    private var nest: ChannelNest { room.channel.nest }

    var body: some View {
        Group {
            switch threads.channel(nest) {
            case nil, .loading?:
                GroupsStateView.loading(.posts)
            case .failed?:
                GroupsStateView.failed(.posts) { await threads.refresh(nest) }
            case let .loaded(thread)?:
                loaded(thread)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nest.kind == .chat ? .systemBackground : .systemGroupedBackground))
        .safeAreaInset(edge: .bottom, spacing: nest.kind == .chat ? 0 : nil) {
            if nest.kind == .chat {
                bottomBar.background(.bar)
            } else {
                bottomBar
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityValue(threads.channel(nest)?.value.map { "\($0.posts.count) posts\($0.loadingOlder ? ", loading earlier" : "")" } ?? "")
        .accessibilityIdentifier("groups-thread")
    }

    @ViewBuilder private var bottomBar: some View {
        switch nest.kind {
        case .chat where threads.me != nil:
            GroupsComposer(placeholder: "Message \(room.channel.meta.title)", place: .channel(nest), threads: threads)
        case .diary where threads.me != nil:
            EmptyView()
        default:
            ReadOnlyBar(openWeb: openWeb)
        }
    }

    private var reacting: PostReacting? {
        guard nest.kind == .chat, let me = threads.me else { return nil }
        let store = threads
        let channel = nest
        let quote: @MainActor (Message) -> Void = { (message: Message) in
            store.stageQuote(StagedQuote(nest: channel, message: message), for: .channel(channel))
        }
        return PostReacting(me: me, quote: quote) { (message: Message, emoji: String) in
            reaction.toggle()
            let target = ReactTarget(post: message.id, reply: nil)
            Task { await store.toggleReaction(emoji, on: target, in: channel) }
        }
    }

    private var place: ComposePlace { .channel(nest) }

    @ViewBuilder private func loaded(_ thread: ChannelThread) -> some View {
        if thread.posts.isEmpty && thread.older == nil {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: GroupsStyle.Space.section) {
                    ChannelThreshold(room: room, newNote: newNote)
                    switch EmptyChannel(nest.kind, pending: threads.pending(place)) {
                    case let .notice(title):
                        GroupsStateView.empty(title: title)
                            .frame(maxWidth: .infinity)
                    case let .pending(items):
                        pendingRows(items)
                    }
                }
                .padding(GroupsStyle.Space.inset)
            }
            .refreshable { await threads.refresh(nest) }
        } else {
            switch nest.kind {
            case .chat:
                if let visit, let rows = threads.visiblePosts(nest) {
                    let opening = thread.opening(newSince: visit.channelRead ? nil : visit.newSince)
                    switch opening {
                    case .earlier where thread.olderFailed:
                        GroupsStateView.failed(.posts) { await threads.loadOlder(nest) }
                    case .earlier:
                        GroupsStateView.loading(.posts)
                            .task(id: thread.older) { await threads.loadOlder(nest) }
                    case .latest, .unread:
                        chat(rows, opening: opening)
                    }
                } else {
                    GroupsStateView.loading(.posts)
                }
            case .diary:
                NotesList(
                    room: room,
                    thread: thread,
                    now: now,
                    visit: visit,
                    newNote: newNote,
                    loadOlder: { await threads.loadOlder(nest) },
                    openReplies: openReplies
                )
                .refreshable { await threads.refresh(nest) }
            case .heap:
                GalleryGrid(
                    room: room,
                    thread: thread,
                    layout: layout,
                    now: now,
                    loadOlder: { await threads.loadOlder(nest) },
                    openReplies: openReplies
                )
                .refreshable { await threads.refresh(nest) }
            }
        }
    }

    private func pendingRows(_ items: [PendingPost]) -> some View {
        let store = threads
        let target = place
        return PendingRows(
            items: items,
            retry: { (id: UUID) in Task { await store.retry(id, in: target) } },
            discard: { (id: UUID) in store.discard(id, in: target) }
        )
    }

    private func chat(_ rows: VisiblePosts, opening: ChatOpening) -> some View {
        let store = threads
        let target = place
        let unread: ChatUnread? = if case let .unread(point) = opening { point } else { nil }
        return ChatScroll(
            room: room,
            rows: rows,
            opening: unread,
            now: now,
            openReplies: openReplies,
            reacting: reacting,
            pending: threads.pending(place),
            loadOlder: { await threads.loadOlder(nest) },
            activity: activity,
            markRead: markRead,
            retry: { (id: UUID) in Task { await store.retry(id, in: target) } },
            discard: { (id: UUID) in store.discard(id, in: target) }
        )
        .sensoryFeedback(GroupsStyle.Haptic.reaction, trigger: reaction)
        .toolbarColorScheme(colorScheme, for: .navigationBar)
        .toolbarBackground(.thickMaterial, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .refreshable { await threads.refresh(nest) }
    }
}

enum EmptyChannel: Equatable {
    case notice(String)
    case pending([PendingPost])

    init(_ kind: ChannelKind, pending: [PendingPost]) {
        self = pending.isEmpty ? .notice(kind == .diary ? "No notes yet." : "No posts yet.") : .pending(pending)
    }
}

struct ReplyView: View {
    let room: RoomChannel
    let id: PostID
    let threads: GroupsThreads
    let now: Date
    let openWeb: @MainActor () async -> Void
    let back: (@MainActor () -> Void)?
    let markRead: @MainActor (Ship) async -> Void
    @Environment(\.groupsNames) private var names
    /// The height last scrolled to the end of while a sent reply is kept in view, and nil otherwise.
    @State private var followed: CGFloat?
    private static let floor = "replies-floor"

    private struct Extent: Equatable {
        let height: CGFloat
        let atEnd: Bool
    }

    private var nest: ChannelNest { room.channel.nest }

    var body: some View {
        VStack(spacing: 0) {
            if let back {
                ColumnBack(title: room.channel.meta.title, action: back)
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(.systemGroupedBackground))
        .safeAreaInset(edge: .bottom) { bottomBar }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("groups-replies")
        .task(id: author) {
            guard let author else { return }
            await markRead(author)
        }
    }

    private var author: Ship? {
        threads.post(nest: nest, id: id)?.author.ship
    }

    private var writable: Bool {
        nest.kind != .heap && threads.me != nil && !threads.deleted.contains(key)
    }

    private var key: ThreadKey { ThreadKey(nest: nest, post: id) }

    @ViewBuilder private var bottomBar: some View {
        if writable {
            GroupsComposer(placeholder: nest.kind == .diary ? "Comment" : replyPrompt, place: .replies(key), threads: threads)
        } else {
            ReadOnlyBar(openWeb: openWeb)
        }
    }

    private var replyPrompt: String {
        guard let author = threads.post(nest: nest, id: id)?.author else { return "Reply" }
        return "Reply to \(names.name(author))"
    }

    private var reacting: PostReacting? {
        guard writable, let me = threads.me else { return nil }
        let store = threads
        let channel = nest
        let parent = id
        return PostReacting(me: me) { (message: Message, emoji: String) in
            let target = ReactTarget(post: parent, reply: message.id == parent ? nil : message.id)
            Task { await store.toggleReaction(emoji, on: target, in: channel) }
        }
    }

    @ViewBuilder private var content: some View {
        let state = threads.thread(nest: nest, id: id)
        if let post = threads.post(nest: nest, id: id) {
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        lead(post)
                        replies(state)
                        pending
                        Color.clear
                            .frame(height: GroupsStyle.Space.hairline)
                            .accessibilityHidden(true)
                            .id(Self.floor)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 12)
                    .onGeometryChange(for: Extent.self) { geometry in
                        let end = geometry.bounds(of: .scrollView).map { $0.height + GroupsStyle.Space.inset }
                        return Extent(
                            height: geometry.size.height,
                            atEnd: end.map { geometry.frame(in: .scrollView).maxY <= $0 } ?? false
                        )
                    } action: { extent in
                        guard let followed else { return }
                        let scrolledAway = !extent.atEnd && extent.height == followed
                        self.followed = scrolledAway ? nil : extent.height
                        if !extent.atEnd && !scrolledAway { proxy.scrollTo(Self.floor, anchor: .bottom) }
                    }
                }
                .refreshable { await threads.refreshReplies(nest: nest, id: id) }
                .modifier(ComposerScrollEdge())
                .onChange(of: threads.pending(.replies(key)).count) { old, new in
                    guard new > old else { return }
                    followed = 0
                    proxy.scrollTo(Self.floor, anchor: .bottom)
                }
            }
        } else if threads.deleted.contains(key) {
            GroupsStateView.empty(title: "Message deleted")
        } else if case .failed? = state {
            failedReplies
        } else {
            GroupsStateView.loading(.replies)
        }
    }

    private var failedReplies: some View {
        GroupsStateView.failed(.replies) { await threads.refreshReplies(nest: nest, id: id) }
    }

    @ViewBuilder private func lead(_ post: Post) -> some View {
        if nest.kind == .diary {
            NoteArticle(title: post.title, cover: post.cover, message: post.message, now: now, reacting: reacting)
                .padding(.horizontal, 6)
                .padding(.top, 6)
                .padding(.bottom, 18)
        } else {
            RunCard(
                run: AuthorRun(author: post.author, messages: [post.message]),
                heading: post.title,
                now: now,
                reacting: reacting
            )
        }
    }

    @ViewBuilder private var pending: some View {
        let store = threads
        let target: ComposePlace = .replies(key)
        PendingRows(
            items: threads.pending(target),
            retry: { (id: UUID) in Task { await store.retry(id, in: target) } },
            discard: { (id: UUID) in store.discard(id, in: target) }
        )
    }

    @ViewBuilder private func replies(_ state: GroupsLoad<Post>?) -> some View {
        switch state {
        case let .loaded(full)? where full.thread.isEmpty:
            GroupsStateView.empty(title: repliesLabel(0))
                .padding(.horizontal, GroupsStyle.Space.compact)
                .padding(.top, GroupsStyle.Space.compact)
        case let .loaded(full)?:
            Text(repliesLabel(full.thread.count))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.top, 6)
                .accessibilityAddTraits(.isHeader)
            ThreadItems(
                items: ThreadLayout.items(full.thread.map(\.message), now: now, calendar: .current),
                now: now,
                reacting: reacting
            )
        case .failed?:
            failedReplies
        case nil, .loading?:
            GroupsStateView.loading(.replies, inline: true)
        }
    }

    private func repliesLabel(_ count: Int) -> String {
        if nest.kind == .diary { return NoteComments.label(count) }
        return count == 0 ? "No replies yet" : ReplySummary(count: count, lastRepliers: [], lastReply: nil).label
    }
}

private struct ColumnBack: View {
    let title: String
    let action: @MainActor () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Button { action() } label: {
                Label(title, systemImage: "chevron.backward")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Lantern.color)
            .padding(.horizontal, 14)
            .accessibilityLabel("Back to \(title)")
            .accessibilityIdentifier("groups-replies-back")
            Divider()
        }
        .background(.bar)
    }
}

struct ChannelThreshold: View {
    let room: RoomChannel
    var newNote: (@MainActor () -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    static func offersNewNote(_ kind: ChannelKind, signedIn: Bool) -> Bool {
        kind == .diary && signedIn
    }

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 10) {
                    mark
                    words
                    newNoteButton
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    mark
                    words
                    Spacer(minLength: 0)
                    newNoteButton
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LitPanel(strength: 0.2, radius: 20))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("groups-channel-threshold")
    }

    private var mark: some View {
        KindMark(kind: room.channel.nest.kind, lit: room.unread.tone != .unlit, size: 40)
            .accessibilityHidden(true)
    }

    private var words: some View {
        let large = typeSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: 4) {
            Text(room.channel.meta.title)
                .font(.headline)
                .lineLimit(large ? nil : 2)
                .truncationMode(.tail)
                .accessibilityAddTraits(.isHeader)
            if !room.channel.meta.description.isEmpty {
                Text(room.channel.meta.description)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(large ? nil : 3)
                    .truncationMode(.tail)
            }
            if room.restricted {
                Label("Only some roles can read", systemImage: "lock")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var newNoteButton: some View {
        if let newNote {
            Button { newNote() } label: {
                ViewThatFits(in: .horizontal) {
                    if !typeSize.isAccessibilitySize {
                        Label("New note", systemImage: "square.and.pencil")
                            .labelStyle(.titleAndIcon)
                    }
                    Image(systemName: "square.and.pencil")
                }
                .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .tint(Lantern.color)
            .fixedSize()
            .accessibilityLabel("New note")
            .accessibilityIdentifier("groups-new-note")
        }
    }
}

enum ReadOnlyBarLayout: Equatable {
    case full
    case compact

    static let noteLabel = "Read-only for now"
    static let webLabel = "Open in Groups web"

    static func choose(_ size: DynamicTypeSize) -> ReadOnlyBarLayout {
        size.isAccessibilitySize ? .compact : .full
    }
}

struct ReadOnlyBar: View {
    let openWeb: @MainActor () async -> Void
    @State private var opening = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        layout
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
            .task(id: opening) {
                guard opening else { return }
                await openWeb()
                opening = false
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("groups-read-only")
    }

    @ViewBuilder private var layout: some View {
        switch ReadOnlyBarLayout.choose(dynamicTypeSize) {
        case .full:
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    note
                    Spacer(minLength: 8)
                    button
                }
                VStack(alignment: .leading, spacing: 8) {
                    note
                    button
                }
            }
        case .compact:
            HStack(spacing: 12) {
                Image(systemName: "lock")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(ReadOnlyBarLayout.noteLabel)
                Spacer(minLength: 8)
                iconButton
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
    }

    private var note: some View {
        Text(ReadOnlyBarLayout.noteLabel)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var button: some View {
        Button {
            opening = true
        } label: {
            Text(ReadOnlyBarLayout.webLabel)
                .font(.footnote.weight(.semibold))
                .frame(minHeight: 32)
        }
        .buttonStyle(.bordered)
        .disabled(opening)
        .accessibilityIdentifier("groups-read-only-web")
    }

    private var iconButton: some View {
        Button {
            opening = true
        } label: {
            Image(systemName: "safari")
                .font(.body.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(opening)
        .accessibilityLabel(ReadOnlyBarLayout.webLabel)
        .accessibilityIdentifier("groups-read-only-web")
    }
}

private struct ChatScroll: View {
    private static let floor = "chat-floor"

    let room: RoomChannel
    let rows: VisiblePosts
    let opening: ChatUnread?
    let now: Date
    let openReplies: (PostID) -> Void
    let reacting: PostReacting?
    let pending: [PendingPost]
    let loadOlder: @MainActor () async -> Void
    let activity: GroupsStore<RoomActivity>?
    let markRead: @MainActor () async -> Void
    let retry: @MainActor (UUID) -> Void
    let discard: @MainActor (UUID) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var held: Content?
    @State private var read = ChatRead.opening
    @State private var following = false
    @State private var anchor: String?
    @State private var position = ChatPosition()
    @State private var atBottom = false
    @State private var divider: DividerPosition?

    private var content: Content { held ?? Content(rows: rows, pending: pending) }
    private var thread: ChannelThread { content.rows.thread }
    private var settled: Bool { held == nil && position.settled }

    private var visibility: ChatRead.Visibility {
        guard scenePhase == .active else { return .inactive }
        guard atBottom, settled else { return .away }
        return divider == .visible && !thread.loadingOlder ? .allUnread : .bottom
    }

    private var unread: ChatUnread? {
        guard read != .opening else { return opening }
        guard let arrivals = read.arrivals else { return nil }
        let start = thread.posts.lowerBound(arrivals.first)
        guard start < thread.posts.count else { return nil }
        return ChatUnread(lastRead: thread.posts[..<start].last?.id, first: thread.posts[start].id, count: arrivals.count)
    }

    var body: some View {
        let unread = unread
        let content = content
        let pendingRead = read.pendingRead(in: visibility, entry: activity?.value.entry, through: thread.posts.last?.id)
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: GroupsStyle.Space.inset) {
                    ChatTop(thread: thread, loadOlder: loadOlder) {
                        ChannelThreshold(room: room)
                    }
                    ForEach(thread.posts, id: \.id.digits) { post in
                        let heading = content.rows.heading(post, firstUnread: unread?.first, now: now, calendar: .current)
                        VStack(alignment: .leading, spacing: GroupsStyle.Space.inset) {
                            if let day = heading.day { DayDivider(day: day) }
                            if let unread, post.id == unread.first {
                                NewDivider(unread: unread, position: $divider)
                            }
                            ChatPost(
                                post: post, showsAuthor: heading.author,
                                unread: unread.map { post.id >= $0.first } ?? false,
                                now: now, openReplies: openReplies, reacting: reacting
                            )
                        }
                        .onGeometryChange(for: CGFloat?.self) { proxy in
                            guard let viewport = proxy.bounds(of: .scrollView) else { return nil }
                            return ChatAnchor.fraction(
                                frame: proxy.frame(in: .scrollView), viewport: viewport.height, spacing: GroupsStyle.Space.inset
                            )
                        } action: { fraction in
                            if let fraction { position.row = (post.id, fraction) }
                        }
                    }
                    PendingRows(items: content.pending, retry: retry, discard: discard)
                    Color.clear
                        .frame(height: GroupsStyle.Space.hairline)
                        .accessibilityHidden(true)
                        .id(Self.floor)
                }
                .scrollTargetLayout()
                .background {
                    ChatScrollProbe(position: position) {
                        held = content
                        following = false
                    } ended: { forward in
                        held = nil
                        recordBottom()
                        read.scroll(forward: forward)
                    }
                }
                .onGeometryChange(for: Bool.self) { geometry in
                    guard let viewport = geometry.bounds(of: .scrollView) else { return false }
                    return geometry.frame(in: .scrollView).maxY <= viewport.height + GroupsStyle.Space.inset
                } action: { reached in
                    position.reachedBottom = reached
                    if settled { recordBottom() }
                }
            }
            .contentMargins(.horizontal, GroupsStyle.Space.inset, for: .scrollContent)
            .contentMargins(.top, GroupsStyle.Space.compact, for: .scrollContent)
            .scrollPosition(id: $anchor, anchor: .top)
            .accessibilityIdentifier("groups-chat")
            .onChange(of: divider) { old, _ in
                guard settled, old == nil, opening != nil, let unread else { return }
                proxy.scrollTo(unread.first.digits, anchor: readingPosition)
            }
            .modifier(ComposerScrollEdge())
            .background {
                OlderProbe(
                    anchor: $anchor,
                    ids: content.rows.prefetch,
                    rows: content.rows.prefetchRows,
                    open: thread.older != nil && !thread.loadingOlder && !thread.olderFailed,
                    loadOlder: loadOlder
                )
            }
            .overlay(alignment: .top) {
                if rows.thread.loadingOlder {
                    OlderLoading()
                } else if let unread, let divider, divider != .visible {
                    jump("Jump to first unread", icon: divider == .above ? "arrow.up" : "arrow.down", id: "groups-jump-unread") {
                        guard settled else { return }
                        read.scroll(forward: false)
                        move { proxy.scrollTo(unread.first.digits, anchor: readingPosition) }
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if !atBottom && !following {
                    jump("Jump to latest", icon: "arrow.down", id: "groups-jump-latest", count: read.arrivals.map { "\($0.count.formatted()) new" }) {
                        guard settled else { return }
                        read.scroll(forward: true)
                        follow()
                    }
                }
            }
            .onGeometryChange(for: Viewport.self) { geometry in
                Viewport(size: geometry.size, bottom: geometry.safeAreaInsets.bottom)
            } action: { _ in
                guard settled else { return }
                if read == .opening {
                    if let unread {
                        read = .unread(ChatArrivals(first: unread.first, count: unread.count))
                        proxy.scrollTo(unread.first.digits, anchor: readingPosition)
                    } else {
                        read = .latest
                        anchor = Self.floor
                    }
                } else if atBottom {
                    anchor = Self.floor
                }
            }
            .onAppear { updateRead() }
            .onChange(of: visibility) { _, _ in updateRead() }
            .onChange(of: read) { _, _ in updateRead() }
            .task(id: read.deadline) {
                guard let deadline = read.deadline else { return }
                do {
                    try await Task.sleep(until: deadline, clock: .continuous)
                } catch {
                    return
                }
                guard !Task.isCancelled, read.deadline == deadline else { return }
                updateRead()
            }
            .onDisappear {
                held = nil
                read.scroll(forward: false)
            }
            .onChange(of: pendingRead) { _, entry in
                if entry != nil { Task { await markRead() } }
            }
            .onChange(of: content) { old, next in
                guard settled, old.pending.count != next.pending.count ||
                    ChatAnchor.layoutChanged(from: old.rows.thread, to: next.rows.thread) else { return }
                let sending = next.pending.count > old.pending.count
                let batch = ChatArrivals.batch(after: old.rows.thread.posts.last?.id, posts: thread.posts, me: reacting?.me)
                let choice = ChatAnchor.choose(
                    atBottom: following || (atBottom && read == .latest), sending: sending, first: anchor, posts: thread.posts
                )
                switch choice {
                case .latest:
                    if sending { read.scroll(forward: true) }
                    if batch != nil || sending {
                        follow()
                    } else {
                        anchor = Self.floor
                    }
                case .keep, .replace:
                    if case let .replace(id) = choice {
                        anchor = id.digits
                    } else if !thread.loadingOlder, !next.rows.thread.olderFailed,
                              let (id, fraction) = position.row, thread.posts.index(ofID: id) != nil,
                              batch == nil || old.rows.thread.posts.first?.id != thread.posts.first?.id {
                        proxy.scrollTo(id.digits, anchor: UnitPoint(x: UnitPoint.center.x, y: fraction))
                    }
                    if let batch {
                        if read == .latest { divider = .below }
                        read.receive(batch)
                    }
                }
            }
        }
    }

    private func recordBottom() {
        atBottom = position.reachedBottom
        if atBottom {
            following = false
            if anchor == Self.floor { anchor = nil }
        }
    }

    private func follow() {
        following = true
        move { anchor = Self.floor }
    }

    private func updateRead() {
        let next = read.updated(in: visibility, at: .now)
        guard next != read else { return }
        read = next
        guard next == .latest else { return }
        divider = nil
    }

    private func move(_ action: () -> Void) {
        withAnimation(reduceMotion ? nil : GroupsStyle.Motion.smooth.animation(reduceMotion: reduceMotion), action)
    }

    private func jump(
        _ label: String, icon: String, id: String, count: String? = nil, action: @escaping @MainActor () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: GroupsStyle.Space.compact) {
                Image(systemName: icon)
                Text(label)
                if let count {
                    NewCount(label: count)
                }
            }
            .font(GroupsStyle.meta.weight(.semibold))
            .padding(.horizontal, GroupsStyle.Space.inset)
            .padding(.vertical, GroupsStyle.Space.compact)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(Color(.separator)))
            .frame(minHeight: GroupsStyle.avatarSize)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityLabel([label, count].compactMap { $0 }.joined(separator: ", "))
        .accessibilityIdentifier(id)
        .padding(GroupsStyle.Space.compact)
        .transition(.opacity)
    }

    private struct Content: Equatable {
        let rows: VisiblePosts
        let pending: [PendingPost]
    }

    private struct Viewport: Equatable {
        let size: CGSize
        let bottom: CGFloat
    }

    private var readingPosition: UnitPoint {
        guard let previous = unread?.lastRead, let index = thread.posts.index(ofID: previous) else { return .top }
        let hasReplies = thread.posts[index].replies.count > 0
        let context: CGFloat = typeSize.isAccessibilitySize ? 1 / 5 : 1 / 6
        return UnitPoint(x: UnitPoint.top.x, y: hasReplies ? context + 1 / 16 : context)
    }
}

private struct OlderProbe: View {
    @Binding var anchor: String?
    let ids: [String]
    let rows: Int
    let open: Bool
    let loadOlder: @MainActor () async -> Void

    var body: some View {
        let due = open && OlderPrefetch.due(first: anchor, ids: ids, within: rows)
        Color.clear
            .accessibilityHidden(true)
            .onChange(of: due, initial: true) { _, isDue in
                guard isDue else { return }
                Task { await loadOlder() }
            }
    }
}

private struct OlderLoading: View {
    var body: some View {
        ProgressView()
            .controlSize(.small)
            .padding(GroupsStyle.Space.compact)
            .background(.regularMaterial, in: Capsule())
            .padding(.top, GroupsStyle.Space.compact)
            .accessibilityLabel("Loading earlier posts")
            .accessibilityIdentifier("groups-loading-older")
    }
}

private struct ChatTop<Start: View>: View {
    let thread: ChannelThread
    let loadOlder: @MainActor () async -> Void
    @ViewBuilder let start: Start

    var body: some View {
        if thread.older == nil {
            start
        } else if thread.olderFailed {
            Button("Couldn't load earlier posts. Try again.") {
                Task { await loadOlder() }
            }
            .font(.footnote)
            .frame(maxWidth: .infinity, minHeight: 44)
        } else {
            Color.clear
                .frame(height: 44)
                .accessibilityHidden(true)
        }
    }
}

private struct OlderEdge<Start: View>: View {
    let thread: ChannelThread
    let loadOlder: @MainActor () async -> Void
    @ViewBuilder let start: Start

    var body: some View {
        if thread.older == nil {
            start
        } else if thread.olderFailed {
            Button("Couldn't load earlier posts. Try again.") {
                Task { await loadOlder() }
            }
            .font(.footnote)
            .frame(maxWidth: .infinity, minHeight: 44)
        } else {
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityLabel("Loading earlier posts")
                .task(id: thread.older) { await loadOlder() }
        }
    }
}

private struct ThreadItems: View {
    let items: [ThreadItem]
    let now: Date
    var reacting: PostReacting?

    var body: some View {
        ForEach(items) { item in
            switch item {
            case let .day(day):
                DayDivider(day: day)
            case .unread:
                EmptyView()
            case let .run(run):
                RunCard(run: run, heading: nil, now: now, reacting: reacting)
            }
        }
    }
}

private enum DividerPosition {
    case above, visible, below
}

private struct NewCount: View {
    let label: String

    var body: some View {
        Text(label)
            .font(GroupsStyle.stamp.bold())
            .foregroundStyle(Color(.darkText))
            .padding(.horizontal, GroupsStyle.Space.compact)
            .padding(.vertical, GroupsStyle.Space.hairline)
            .background(Lantern.color, in: Capsule())
            .fixedSize()
    }
}

private struct NewDivider: View {
    let unread: ChatUnread
    @Binding var position: DividerPosition?

    var body: some View {
        HStack(spacing: GroupsStyle.Space.compact) {
            rule
            NewCount(label: unread.label)
            rule
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(unread.label)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("groups-new")
        .onGeometryChange(for: DividerPosition.self) { geometry in
            let rect = geometry.frame(in: .scrollView)
            if rect.maxY <= 0 { return .above }
            if rect.minY >= (geometry.bounds(of: .scrollView)?.height ?? 0) { return .below }
            return .visible
        } action: { position = $0 }
    }

    private var rule: some View {
        Capsule()
            .fill(Lantern.color)
            .frame(height: GroupsStyle.Space.hairline)
    }
}

private struct ChatPost: View {
    let post: Post
    let showsAuthor: Bool
    let unread: Bool
    let now: Date
    let openReplies: (PostID) -> Void
    let reacting: PostReacting?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: GroupsStyle.Space.compact) {
                    if showsAuthor {
                        HStack(spacing: GroupsStyle.Space.regular) {
                            avatar
                            author
                        }
                    }
                    message
                }
            } else {
                HStack(alignment: .top, spacing: GroupsStyle.Space.regular) {
                    if showsAuthor { avatar }
                    VStack(alignment: .leading, spacing: GroupsStyle.Space.tight) {
                        if showsAuthor { author }
                        message
                    }
                    .padding(.leading, showsAuthor ? 0 : GroupsStyle.chatAvatarSize + GroupsStyle.Space.regular)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .leading) {
            Capsule()
                .fill(Lantern.color.secondary)
                .frame(width: GroupsStyle.Space.hairline)
                .offset(x: -GroupsStyle.Space.compact)
                .opacity(unread ? 1 : 0)
                .animation(GroupsStyle.Motion.snappy.animation(reduceMotion: reduceMotion), value: unread)
        }
        .environment(\.chatReader, reacting?.me)
    }

    private var avatar: some View {
        GroupsAvatar(subject: .author(post.author), size: GroupsStyle.chatAvatarSize)
    }

    private var author: some View {
        AuthorLine(author: post.author, sent: post.sent, glyph: false)
    }

    private var message: some View {
        MessageBody(
            message: post.message, replies: post.replies, now: now,
            openReplies: { openReplies($0) }, reacting: reacting
        )
    }
}

private extension EnvironmentValues {
    @Entry var chatReader: Ship?
}

private struct DayDivider: View {
    let day: ThreadDay

    var body: some View {
        HStack(spacing: GroupsStyle.Space.regular) {
            rule
            Text(day.label)
                .font(GroupsStyle.meta.weight(.semibold))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            rule
        }
        .padding(.vertical, GroupsStyle.Space.tight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(day.label)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("groups-day-\(day.key)")
    }

    private var rule: some View {
        VStack { Divider() }
    }
}

struct RunCard: View {
    let run: AuthorRun
    let heading: String?
    let now: Date
    var reacting: PostReacting?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if !typeSize.isAccessibilitySize {
                ShipAvatar(author: run.author, size: 32)
            }
            VStack(alignment: .leading, spacing: 10) {
                if let heading {
                    Text(heading)
                        .font(.title3.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                }
                AuthorLine(author: run.author, sent: run.messages.first?.sent, glyph: typeSize.isAccessibilitySize)
                ForEach(run.messages) { message in
                    MessageBody(message: message, replies: nil, now: now, openReplies: nil, reacting: reacting)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(LitPanel(strength: Lantern.warmth(of: run.messages.last?.sent, now: now), radius: 20))
    }
}

private struct AuthorLine: View {
    let author: Author
    let sent: Date?
    let glyph: Bool
    @Environment(\.groupsNames) private var names

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: GroupsStyle.Space.compact) {
                name
                time
            }
            VStack(alignment: .leading, spacing: GroupsStyle.Space.hairline) {
                name
                time
            }
        }
        .accessibilityHidden(true)
    }

    private var name: some View {
        HStack(spacing: GroupsStyle.Space.tight) {
            if glyph {
                ShipAvatar(author: author, size: 24)
            }
            Text(names.name(author))
                .font(GroupsStyle.meta.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            if author.bot {
                Text("Bot")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, GroupsStyle.Space.tight)
                    .padding(.vertical, GroupsStyle.Space.hairline)
                    .background(Capsule().fill(Color(.tertiarySystemFill)))
            }
        }
    }

    @ViewBuilder private var time: some View {
        if let sent {
            Text(sent.formatted(date: .omitted, time: .shortened))
                .font(GroupsStyle.stamp)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
        }
    }
}

struct MessageBody: View {
    let message: Message
    let replies: ReplySummary?
    let now: Date
    let openReplies: (@MainActor (PostID) -> Void)?
    let reacting: PostReacting?
    var identifier: String?
    var delete: (@MainActor () -> Void)?
    @Environment(\.openURL) private var openURL
    @Environment(\.groupsNames) private var names
    @Environment(GroupsQuotes.self) private var quotes: GroupsQuotes?
    @Environment(\.openQuote) private var openQuote

    private var toggle: (@MainActor (String) -> Void)? {
        guard let reacting else { return nil }
        let shown = self.message
        return { (emoji: String) in reacting.toggle(shown, emoji) }
    }

    private var quote: (@MainActor () -> Void)? {
        guard let quote = reacting?.quote else { return nil }
        let shown = self.message
        return { quote(shown) }
    }

    private var reply: (@MainActor () -> Void)? {
        guard reacting != nil, let openReplies else { return nil }
        let id = message.id
        return { openReplies(id) }
    }

    var body: some View {
        let lead = CiteView.leading(message.content)
        let horizontal = replies == nil ? 0 : GroupsStyle.Space.regular
        let vertical = replies == nil ? 0 : GroupsStyle.Space.tight
        VStack(alignment: .leading, spacing: GroupsStyle.Space.compact) {
            ForEach(Array(lead.enumerated()), id: \.offset) { _, cite in
                CiteView(cite: cite)
            }
            VStack(alignment: .leading, spacing: GroupsStyle.Space.compact) {
                ForEach(Array(message.content.dropFirst(lead.count).enumerated()), id: \.offset) { _, verse in
                    VerseView(verse: verse)
                }
                if !message.reactions.isEmpty {
                    ReactionPills(reactions: message.reactions, me: reacting?.me, toggle: toggle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, horizontal)
            .padding(.vertical, vertical)
            .background(replies == nil ? Color.clear : Color(.systemBackground))
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(PostSpeech.label(message, replies: replies, now: now, names: names))
            .accessibilityActions {
                ForEach(RichInline.links(message.content), id: \.self) { url in
                    Button("Open \(url.host() ?? "link")") { openURL(url) }
                }
                ForEach(QuoteAction.all(message.content) { quotes?.state($0) }, id: \.self) { action in
                    switch action {
                    case let .open(cite):
                        Button("Open quoted post") { openQuote?(cite) }
                    case let .retry(cite):
                        Button("Retry quoted post") { Task { await quotes?.retry(cite) } }
                    }
                }
                if let toggle {
                    if let me = reacting?.me, let mine = message.reactions.first(where: { $0.ships.contains(me) }) {
                        Button("Remove \(mine.emoji) reaction") { toggle(mine.emoji) }
                    }
                    ForEach(QuickReaction.all) { quick in
                        Button("React with \(quick.name)") { toggle(quick.emoji) }
                    }
                }
                if let quote {
                    Button("Quote", action: quote)
                }
                if let reply {
                    Button("Reply", action: reply)
                }
            }
            .accessibilityIdentifier(identifier ?? "groups-post-\(message.id.digits)")
            .modifier(MessageMenu(
                verses: message.content, sent: openReplies == nil ? nil : message.sent,
                toggle: toggle, quote: quote, reply: reply, delete: delete
            ))
            .padding(.horizontal, -horizontal)
            .padding(.vertical, -vertical)
            if let replies, replies.count > 0, let openReplies {
                ReplySummaryRow(summary: replies, now: now) {
                    openReplies(message.id)
                }
                .accessibilityIdentifier("groups-reply-summary-\(message.id.digits)")
            }
        }
    }
}

private struct ReplySummaryRow: View {
    let summary: ReplySummary
    let now: Date
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: GroupsStyle.Space.compact) {
                HStack(spacing: -6) {
                    ForEach(Array(summary.lastRepliers.prefix(3).enumerated()), id: \.offset) { _, author in
                        ShipAvatar(author: author, size: 22)
                            .overlay {
                                RoundedRectangle(cornerRadius: 22 * 0.26, style: .continuous)
                                    .strokeBorder(Color(.secondarySystemGroupedBackground), lineWidth: 2)
                            }
                    }
                }
                Text(summary.caption(now: now))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Lantern.color)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(summary.caption(now: now))
        .accessibilityHint("Opens the replies")
        .accessibilityAddTraits(.isButton)
    }
}

struct MessageMenu: ViewModifier {
    let verses: [Verse]
    var sent: Date?
    var toggle: (@MainActor (String) -> Void)?
    var quote: (@MainActor () -> Void)?
    var reply: (@MainActor () -> Void)?
    var delete: (@MainActor () -> Void)?
    @Environment(\.groupsNames) private var names
    @State private var copied = false
    @State private var selection: Selection?
    @State private var confirmingDelete = false

    func body(content: Content) -> some View {
        content
            .contextMenu {
                if let sent {
                    Section {
                        actions
                    } header: {
                        Text(sent.formatted(date: .omitted, time: .shortened))
                            .font(GroupsStyle.stamp)
                    }
                } else {
                    actions
                }
            }
            .accessibilityActions { textActions }
            .sensoryFeedback(.impact(weight: .light), trigger: copied)
            .confirmationDialog("Delete this message?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                if let delete {
                    Button("Delete", role: .destructive, action: delete)
                }
            }
            .sheet(item: $selection) { item in
                NavigationStack {
                    SelectableMessage(text: item.text)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Done") { selection = nil }
                            }
                        }
                }
                .presentationDetents([.medium, .large])
            }
    }

    @ViewBuilder private var actions: some View {
        if let toggle {
            ForEach(QuickReaction.all) { quick in
                Button { toggle(quick.emoji) } label: { Text(quick.emoji) }
                    .accessibilityLabel("React with \(quick.name)")
            }
            Divider()
        }
        if let reply {
            Button(action: reply) { Label("Reply", systemImage: "arrowshape.turn.up.left") }
        }
        if let quote {
            Button(action: quote) { Label("Quote", systemImage: "quote.opening") }
        }
        textActions
    }

    @ViewBuilder private var textActions: some View {
        let text = Story.plain(verses, names: names)
        if !text.isEmpty {
            Button("Copy", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = text
                copied.toggle()
            }
            Button("Select Text", systemImage: "text.cursor") {
                selection = Selection(text: Story.selectionText(verses, names: names))
            }
        }
        if delete != nil {
            Button("Delete", systemImage: "trash", role: .destructive) { confirmingDelete = true }
        }
    }

    private struct Selection: Identifiable {
        let id = UUID()
        let text: String
    }
}

private struct SelectableMessage: UIViewRepresentable {
    let text: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.font = .preferredFont(forTextStyle: .body)
        view.adjustsFontForContentSizeCategory = true
        view.textContainerInset = UIEdgeInsets(top: 8, left: 12, bottom: 16, right: 12)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if view.text != text { view.text = text }
    }
}

private struct ReactionPills: View {
    let reactions: [Reaction]
    let me: Ship?
    let toggle: (@MainActor (String) -> Void)?

    var body: some View {
        PillFlow(spacing: GroupsStyle.Space.compact) {
            ForEach(reactions) { reaction in
                ReactionPill(reaction: reaction, lit: lit(reaction), toggle: toggle)
            }
        }
    }

    private func lit(_ reaction: Reaction) -> Bool {
        guard let me else { return false }
        return reaction.ships.contains(me)
    }
}

private struct ReactionPill: View {
    let reaction: Reaction
    let lit: Bool
    let toggle: (@MainActor (String) -> Void)?

    var body: some View {
        if let toggle, lit || !reaction.isShortcode {
            Button { toggle(reaction.emoji) } label: {
                face
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            face
        }
    }

    private var face: some View {
        HStack(spacing: GroupsStyle.Space.tight) {
            Text(reaction.emoji)
                .font(reaction.isShortcode ? .caption : .callout)
                .lineLimit(1)
            Text(reaction.count, format: .number)
                .font(GroupsStyle.stamp.weight(.medium))
                .foregroundStyle(lit ? Lantern.color : Color.secondary)
        }
        .padding(.horizontal, GroupsStyle.Space.compact)
        .padding(.vertical, GroupsStyle.Space.tight)
        .background(Capsule().fill(lit ? Lantern.color.opacity(0.2) : Color(.tertiarySystemFill)))
        .overlay(Capsule().strokeBorder(lit ? Lantern.color : Color.clear, lineWidth: 1))
        .contentShape(Capsule())
    }
}

struct PillFlow: Layout {
    var spacing: CGFloat = 6

    private struct Row {
        var indices: [Int] = []
        var offsets: [CGFloat] = []
        var top: CGFloat = 0
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.last.map { $0.top + $0.height } ?? 0
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in arrange(width: bounds.width, subviews: subviews) {
            for (index, offset) in zip(row.indices, row.offsets) {
                subviews[index].place(
                    at: CGPoint(x: bounds.minX + offset, y: bounds.minY + row.top),
                    proposal: .unspecified
                )
            }
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if !row.indices.isEmpty && row.width + spacing + size.width > width {
                let top = row.top + row.height + spacing
                rows.append(row)
                row = Row()
                row.top = top
            }
            let offset = row.indices.isEmpty ? 0 : row.width + spacing
            row.indices.append(index)
            row.offsets.append(offset)
            row.width = offset + size.width
            row.height = max(row.height, size.height)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}

struct VerseView: View {
    let verse: Verse

    var body: some View {
        switch verse {
        case let .inline(inlines):
            InlineFlow(inlines: inlines)
        case let .block(block):
            BlockView(block: block)
        }
    }
}

private struct InlineFlow: View {
    let inlines: [Inline]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(InlineSegment.split(inlines).enumerated()), id: \.offset) { _, segment in
                switch segment {
                case let .text(content):
                    RichText(content: content)
                case let .quote(content):
                    QuoteView(content: content)
                case let .unsupported(kind):
                    UnsupportedChip(kind: kind)
                }
            }
        }
    }
}

private struct RichText: View {
    let content: [Inline]
    var font: Font = GroupsStyle.postBody
    @Environment(\.chatReader) private var reader
    @Environment(\.groupsNames) private var names

    var body: some View {
        Text(RichInline.attributed(content, reader: reader, names: names))
            .font(font)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct QuoteView: View {
    let content: [Inline]

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                .fill(Lantern.color.opacity(0.7))
                .frame(width: 3)
            RichText(content: content)
                .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

enum RichInline {
    static func attributed(_ inlines: [Inline], reader: Ship? = nil, names: GroupsNames = GroupsNames()) -> AttributedString {
        var out = AttributedString()
        append(inlines, reader: reader, names: names, intent: [], into: &out)
        return out
    }

    static func links(_ verses: [Verse]) -> [URL] {
        var urls: [URL] = []
        for verse in verses {
            switch verse {
            case let .inline(inlines):
                collect(inlines, into: &urls)
            case let .block(.link(preview)):
                if let url = preview.url { urls.append(url) }
            case .block:
                continue
            }
        }
        var seen: Set<URL> = []
        return urls.filter { seen.insert($0).inserted }
    }

    static func url(_ href: String) -> URL? {
        guard href.hasPrefix("https://") || href.hasPrefix("http://") else { return nil }
        return URL(string: href)
    }

    private static func collect(_ inlines: [Inline], into urls: inout [URL]) {
        for inline in inlines {
            switch inline {
            case let .link(href, _):
                if let url = url(href) { urls.append(url) }
            case let .bold(content), let .italic(content), let .strike(content), let .blockquote(content):
                collect(content, into: &urls)
            case let .task(_, content):
                collect(content, into: &urls)
            default:
                continue
            }
        }
    }

    private static func append(_ inlines: [Inline], reader: Ship?, names: GroupsNames, intent: InlinePresentationIntent, into out: inout AttributedString) {
        for inline in inlines {
            switch inline {
            case let .text(text):
                out += piece(text, intent)
            case let .bold(content):
                append(content, reader: reader, names: names, intent: intent.union(.stronglyEmphasized), into: &out)
            case let .italic(content):
                append(content, reader: reader, names: names, intent: intent.union(.emphasized), into: &out)
            case let .strike(content):
                append(content, reader: reader, names: names, intent: intent.union(.strikethrough), into: &out)
            case let .blockquote(content):
                append(content, reader: reader, names: names, intent: intent, into: &out)
            case let .mention(ship):
                var mention = tinted(names.name(ship), intent)
                if ship == reader {
                    mention.backgroundColor = GroupsStyle.highlight
                    mention.foregroundColor = .primary
                }
                out += mention
            case let .role(role):
                out += tinted("@" + (role ?? "all"), intent)
            case .lineBreak:
                out += AttributedString("\n")
            case let .code(code):
                var part = piece(code, intent.union(.code))
                part.backgroundColor = Color(.tertiarySystemFill)
                out += part
            case let .blockReference(_, text):
                out += piece(text, intent)
            case let .tag(tag):
                out += tinted("#" + tag, intent)
            case let .link(href, content):
                let label = content.isEmpty || content == href ? LinkText.short(href) : content
                var part = piece(label, intent)
                part.foregroundColor = Lantern.color
                if let url = url(href) { part.link = url }
                out += part
            case let .task(checked, content):
                out += piece(checked ? "☑ " : "☐ ", intent)
                append(content, reader: reader, names: names, intent: intent, into: &out)
            case .unsupported:
                continue
            }
        }
    }

    private static func piece(_ text: String, _ intent: InlinePresentationIntent) -> AttributedString {
        var part = AttributedString(text)
        if !intent.isEmpty { part.inlinePresentationIntent = intent }
        return part
    }

    private static func tinted(_ text: String, _ intent: InlinePresentationIntent) -> AttributedString {
        var part = piece(text, intent.union(.stronglyEmphasized))
        part.foregroundColor = Lantern.color
        return part
    }
}

private struct BlockView: View {
    let block: Block

    var body: some View {
        switch block {
        case let .image(src, width, height, alt):
            ImageBlock(src: src, ratio: ImageBlock.ratio(width: width, height: height), alt: alt)
        case let .cite(cite):
            CiteView(cite: cite)
        case let .listing(listing):
            ListingView(rows: listing.rows)
        case let .header(level, content):
            RichText(content: content, font: Self.font(level))
                .accessibilityAddTraits(.isHeader)
        case .rule:
            Capsule()
                .fill(Lantern.color.opacity(0.4))
                .frame(width: 48, height: 3)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .accessibilityHidden(true)
        case let .code(code, language):
            CodeBlock(code: code, language: language)
        case let .link(preview):
            LinkCard(preview: preview)
        case let .unsupported(kind):
            UnsupportedChip(kind: kind)
        }
    }

    static func font(_ level: Int) -> Font {
        switch level {
        case 1: .title2.weight(.bold)
        case 2: .title3.weight(.semibold)
        case 3: .headline
        default: .subheadline.weight(.semibold)
        }
    }
}

struct ImageBlock: View {
    let src: URL?
    let ratio: CGFloat
    let alt: String

    static func ratio(width: Double, height: Double) -> CGFloat {
        guard width > 0, height > 0 else { return 4.0 / 3.0 }
        return CGFloat(min(3, max(0.4, width / height)))
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: GroupsStyle.Radius.avatar, style: .continuous)
        Color(.tertiarySystemFill)
            .aspectRatio(ratio, contentMode: .fit)
            .frame(maxWidth: min(420, 360 * ratio))
            .overlay {
                if let src {
                    AsyncImage(url: src) { phase in
                        switch phase {
                        case let .success(image):
                            image
                                .resizable()
                                .scaledToFill()
                        case .failure:
                            placeholder
                        default:
                            Color(.tertiarySystemFill)
                                .modifier(LanternShimmer(repeating: true))
                        }
                    }
                } else {
                    placeholder
                }
            }
            .clipShape(shape)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(alt.isEmpty ? "Image" : alt)
            .accessibilityAddTraits(.isImage)
    }

    private var placeholder: some View {
        Image(systemName: "photo")
            .font(.title2)
            .foregroundStyle(.tertiary)
    }
}

private struct CodeBlock: View {
    let code: String
    let language: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !language.isEmpty {
                Text(language)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            ScrollView(.horizontal) {
                Text(code)
                    .font(.system(.footnote, design: .monospaced))
                    .fixedSize(horizontal: true, vertical: true)
            }
            .scrollIndicators(.hidden)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(.tertiarySystemFill)))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(language.isEmpty ? "Code" : "Code, \(language)")
        .accessibilityValue(code)
    }
}

private struct LinkCard: View {
    let preview: LinkPreview

    var body: some View {
        if let url = preview.url {
            Link(destination: url) { card }
                .buttonStyle(.plain)
        } else {
            card
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let site = preview.site {
                Text(site)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(preview.title ?? LinkText.short(preview.raw))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Lantern.color)
                .lineLimit(2)
                .truncationMode(.tail)
            if let description = preview.description {
                Text(description)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.tail)
            }
            if preview.title != nil {
                Text(LinkText.short(preview.raw))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
            shape
                .fill(Color(.tertiarySystemGroupedBackground))
                .overlay { shape.strokeBorder(Lantern.color.opacity(0.2), lineWidth: 1) }
        }
    }
}

private struct UnsupportedChip: View {
    let kind: String

    var body: some View {
        Label("Can't show this yet", systemImage: "square.dashed")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().strokeBorder(Color(.separator), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
            .accessibilityLabel("Can't show this \(kind) yet")
    }
}

private struct ListingView: View {
    let rows: [ListRow]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(row.marker)
                        .font(.body)
                        .monospacedDigit()
                        .foregroundStyle(Lantern.color)
                    RichText(content: row.content)
                }
                .padding(.leading, CGFloat(row.depth) * 18)
            }
        }
    }
}

private struct NotesList: View {
    let room: RoomChannel
    let thread: ChannelThread
    let now: Date
    let visit: ChannelVisit?
    let newNote: (@MainActor () -> Void)?
    let loadOlder: @MainActor () async -> Void
    let openReplies: (PostID) -> Void

    var body: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 14) {
                ChannelThreshold(room: room, newNote: newNote)
                ForEach(Array(thread.posts.reversed())) { post in
                    NoteCard(post: post, now: now, mark: visit?.mark(post.id) ?? NoteMark.none) { openReplies(post.id) }
                }
                if thread.older != nil {
                    OlderEdge(thread: thread, loadOlder: loadOlder) { EmptyView() }
                }
            }
            .padding(16)
        }
    }
}

private struct NoteCard: View {
    let post: Post
    let now: Date
    let mark: NoteMark
    let open: () -> Void
    @Environment(\.groupsNames) private var names

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 10) {
                if let cover = post.cover {
                    ImageBlock(src: cover, ratio: 16.0 / 9.0, alt: "")
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(NoteType.title)
                    .foregroundStyle(.primary)
                    .lineLimit(3)
                    .truncationMode(.tail)
                    .multilineTextAlignment(.leading)
                if post.title != nil, !paragraph.isEmpty {
                    Text(paragraph)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(4)
                        .truncationMode(.tail)
                        .multilineTextAlignment(.leading)
                }
                bylineText
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(LitPanel(strength: warmth, radius: 20))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityHint("Opens the note")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("groups-post-\(post.id.digits)")
    }

    private var paragraph: String { Story.firstParagraph(post.content, names: names) }

    private var title: String {
        post.title ?? (paragraph.isEmpty ? "Untitled note" : paragraph)
    }

    private var warmth: Double {
        let base = Lantern.warmth(of: post.sent, now: now)
        return mark == .none ? base : max(base, 0.55)
    }

    private var bylineText: Text {
        let rest = Text(byline)
        guard let label = mark.label else { return rest }
        let lit = Text(label).fontWeight(.semibold).foregroundStyle(Lantern.color)
        return Text("\(lit) · \(rest)")
    }

    private var byline: String {
        var parts = [names.name(post.author), post.sent.formatted(date: .abbreviated, time: .omitted)]
        if post.replies.count > 0 { parts.append(NoteComments.label(post.replies.count)) }
        return parts.joined(separator: " · ")
    }

    private var spoken: String {
        var parts = ["Note", title]
        if let label = mark.label { parts.append(label) }
        parts.append("by \(names.name(post.author))")
        if let time = GroupsTime.spoken(post.sent, now: now) { parts.append(time) }
        if post.title != nil, !paragraph.isEmpty { parts.append(paragraph) }
        if post.replies.count > 0 { parts.append(NoteComments.label(post.replies.count)) }
        return parts.joined(separator: ", ")
    }
}

enum GalleryColumns {
    static func count(layout: GroupsLayout, accessibility: Bool) -> Int {
        accessibility || layout == .stack ? 1 : 2
    }
}

private struct GalleryGrid: View {
    let room: RoomChannel
    let thread: ChannelThread
    let layout: GroupsLayout
    let now: Date
    let loadOlder: @MainActor () async -> Void
    let openReplies: (PostID) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let count = GalleryColumns.count(layout: layout, accessibility: typeSize.isAccessibilitySize)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: count)
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 14) {
                ChannelThreshold(room: room)
                LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                    ForEach(Array(thread.posts.reversed())) { post in
                        GalleryTile(post: post, now: now) { openReplies(post.id) }
                    }
                }
                if thread.older != nil {
                    OlderEdge(thread: thread, loadOlder: loadOlder) { EmptyView() }
                }
            }
            .padding(16)
        }
    }
}

private struct GalleryTile: View {
    let post: Post
    let now: Date
    let open: () -> Void
    @Environment(\.groupsNames) private var names

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 8) {
                face
                if let title = post.title {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .truncationMode(.tail)
                        .multilineTextAlignment(.leading)
                }
                Text(byline)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("groups-post-\(post.id.digits)")
    }

    @ViewBuilder private var face: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        if let image = Story.firstImage(post.content) {
            Color(.tertiarySystemFill)
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    AsyncImage(url: image.url) { phase in
                        if case let .success(loaded) = phase {
                            loaded.resizable().scaledToFill()
                        } else {
                            Image(systemName: "photo")
                                .font(.title2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
                .clipShape(shape)
        } else if let link = Story.firstLink(post.content) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: "link")
                    .font(.title3)
                    .foregroundStyle(Lantern.color)
                Spacer(minLength: 0)
                Text(link.title ?? LinkText.short(link.raw))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                Text(LinkText.short(link.raw, limit: 28))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 140, alignment: .topLeading)
            .background(LitPanel(strength: 0.25, radius: 16))
        } else {
            Text(Story.firstParagraph(post.content, names: names))
                .font(.body)
                .foregroundStyle(.primary)
                .lineLimit(6)
                .truncationMode(.tail)
                .multilineTextAlignment(.leading)
                .padding(14)
                .frame(maxWidth: .infinity, minHeight: 140, alignment: .topLeading)
                .background(LitPanel(strength: 0.18, radius: 16))
        }
    }

    private var byline: String {
        var parts = [names.name(post.author)]
        if let time = GroupsTime.short(post.sent, now: now) { parts.append(time) }
        if post.replies.count > 0 { parts.append(post.replies.label) }
        return parts.joined(separator: " · ")
    }

    private var spoken: String {
        var parts = [post.title ?? "Gallery item", "by \(names.name(post.author))"]
        if let time = GroupsTime.spoken(post.sent, now: now) { parts.append(time) }
        let text = Story.plain(post.content, names: names)
        if !text.isEmpty { parts.append(text) }
        if post.replies.count > 0 { parts.append(post.replies.label) }
        return parts.joined(separator: ", ")
    }
}
