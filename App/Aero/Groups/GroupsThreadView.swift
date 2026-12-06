import AeroKit
import SwiftUI

struct ThreadView: View {
    let room: RoomChannel
    let threads: GroupsThreads
    let layout: GroupsLayout
    let now: Date
    let visit: ChannelVisit?
    let openWeb: @MainActor () async -> Void
    let newNote: (@MainActor () -> Void)?
    let openReplies: (PostID) -> Void

    private var nest: ChannelNest { room.channel.nest }

    var body: some View {
        Group {
            switch threads.channel(nest) {
            case nil, .loading?:
                ProgressView("Loading posts")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed?:
                ContentUnavailableView {
                    Label("Couldn't load posts", systemImage: "wifi.exclamationmark")
                } description: {
                    Text("Your ship didn't answer. Check the connection and try again.")
                } actions: {
                    Button("Try Again") { Task { await threads.refresh(nest) } }
                        .buttonStyle(.borderedProminent)
                }
            case let .loaded(thread)?:
                loaded(thread)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground))
        .safeAreaInset(edge: .bottom) { bottomBar }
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
            let target = ReactTarget(post: message.id, reply: nil)
            Task { await store.toggleReaction(emoji, on: target, in: channel) }
        }
    }

    private var place: ComposePlace { .channel(nest) }

    @ViewBuilder private func loaded(_ thread: ChannelThread) -> some View {
        if thread.posts.isEmpty && thread.older == nil {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 20) {
                    ChannelThreshold(room: room, newNote: newNote)
                    Text(nest.kind == .diary ? "No notes yet." : "No posts yet.")
                        .font(.body)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
                .padding(16)
            }
            .refreshable { await threads.refresh(nest) }
        } else {
            switch nest.kind {
            case .chat:
                let store = threads
                let target = place
                ChatScroll(
                    room: room,
                    thread: thread,
                    now: now,
                    pending: threads.pending(place),
                    reacting: reacting,
                    loadOlder: { await threads.loadOlder(nest) },
                    openReplies: openReplies,
                    retry: { (id: UUID) in Task { await store.retry(id, in: target) } },
                    discard: { (id: UUID) in store.discard(id, in: target) }
                )
                .refreshable { await threads.refresh(nest) }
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
}

struct ReplyView: View {
    let room: RoomChannel
    let id: PostID
    let threads: GroupsThreads
    let now: Date
    let openWeb: @MainActor () async -> Void
    let back: (@MainActor () -> Void)?
    let markRead: @MainActor (Ship) async -> Void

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
        nest.kind != .heap && threads.me != nil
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
        return "Reply to \(author.ship.name)"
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
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 14) {
                    lead(post)
                    replies(state)
                    pending
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
            }
            .refreshable { await threads.refreshReplies(nest: nest, id: id) }
            .modifier(ComposerScrollEdge())
        } else if case .failed? = state {
            ContentUnavailableView {
                Label("Couldn't load replies", systemImage: "wifi.exclamationmark")
            } description: {
                Text("Your ship didn't answer. Check the connection and try again.")
            } actions: {
                Button("Try Again") { Task { await threads.refreshReplies(nest: nest, id: id) } }
                    .buttonStyle(.borderedProminent)
            }
        } else {
            ProgressView("Loading replies")
        }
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
                summaries: [:],
                now: now,
                openReplies: nil,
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
        case let .loaded(full)?:
            Text(repliesLabel(full.thread.count))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.top, 6)
                .accessibilityAddTraits(.isHeader)
            ThreadItems(
                items: ThreadLayout.items(full.thread.map(\.message), now: now, calendar: .current),
                summaries: [:],
                now: now,
                openReplies: nil,
                reacting: reacting
            )
        case .failed?:
            Button("Couldn't load replies. Try again.") {
                Task { await threads.refreshReplies(nest: nest, id: id) }
            }
            .font(.footnote)
            .frame(maxWidth: .infinity, minHeight: 44)
        case nil, .loading?:
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityLabel("Loading replies")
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
    let room: RoomChannel
    let thread: ChannelThread
    let now: Date
    let pending: [PendingPost]
    let reacting: PostReacting?
    let loadOlder: @MainActor () async -> Void
    let openReplies: (PostID) -> Void
    let retry: @MainActor (UUID) -> Void
    let discard: @MainActor (UUID) -> Void
    @State private var anchor: String?
    @State private var atBottom = true

    var body: some View {
        let items = ThreadLayout.items(thread: thread, now: now, calendar: .current)
        let summaries = Dictionary(thread.posts.map { ($0.id, $0.replies) }, uniquingKeysWith: { first, _ in first })
        let tail = ChatTail.target(items: items, pending: pending)
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ChatTop(thread: thread, loadOlder: loadOlder) {
                        ChannelThreshold(room: room)
                    }
                    ThreadItems(items: items, summaries: summaries, now: now, openReplies: openReplies, reacting: reacting)
                    PendingRows(items: pending, retry: retry, discard: discard)
                    ChatFloor(atBottom: $atBottom)
                }
                .scrollTargetLayout()
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
            }
            .scrollPosition(id: $anchor, anchor: .top)
            .accessibilityIdentifier("groups-chat")
            .modifier(InitialBottom())
            .modifier(ComposerScrollEdge())
            .background {
                OlderProbe(
                    anchor: $anchor,
                    ids: items.map(\.id),
                    open: thread.older != nil && !thread.loadingOlder && !thread.olderFailed,
                    loadOlder: loadOlder
                )
            }
            .overlay(alignment: .top) {
                if thread.loadingOlder {
                    OlderLoading()
                }
            }
            .onAppear {
                Self.scroll(proxy, to: tail)
            }
            .onGeometryChange(for: Viewport.self) { geometry in
                Viewport(size: geometry.size, bottom: geometry.safeAreaInsets.bottom)
            } action: { _ in
                guard atBottom else { return }
                Self.scroll(proxy, to: tail)
            }
            .onChange(of: pending.count) { old, new in
                guard new > old else { return }
                withAnimation { Self.scroll(proxy, to: tail) }
            }
        }
    }

    private struct Viewport: Equatable {
        let size: CGSize
        let bottom: CGFloat
    }

    private static func scroll(_ proxy: ScrollViewProxy, to tail: ChatTail?) {
        switch tail {
        case let .pending(id)?:
            proxy.scrollTo(id, anchor: .bottom)
        case let .item(id)?:
            proxy.scrollTo(id, anchor: .bottom)
        case nil:
            break
        }
    }
}

private struct InitialBottom: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.defaultScrollAnchor(.bottom, for: .initialOffset)
        } else {
            content
        }
    }
}

private struct ChatFloor: View {
    @Binding var atBottom: Bool

    var body: some View {
        Color.clear
            .frame(height: 1)
            .accessibilityHidden(true)
            .onGeometryChange(for: Bool.self) { geometry in
                let visible = geometry.bounds(of: .scrollView)?.height ?? 0
                return geometry.frame(in: .scrollView).minY <= visible + 48
            } action: { near in
                if atBottom != near { atBottom = near }
            }
            .onDisappear {
                if atBottom { atBottom = false }
            }
    }
}

private struct OlderProbe: View {
    @Binding var anchor: String?
    let ids: [String]
    let open: Bool
    let loadOlder: @MainActor () async -> Void

    var body: some View {
        let due = open && OlderPrefetch.due(first: anchor, ids: ids)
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
            .padding(10)
            .background(.regularMaterial, in: Capsule())
            .padding(.top, 8)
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
    let summaries: [PostID: ReplySummary]
    let now: Date
    let openReplies: ((PostID) -> Void)?
    var reacting: PostReacting?

    var body: some View {
        ForEach(items) { item in
            switch item {
            case let .day(day):
                DayDivider(day: day)
            case let .run(run):
                RunCard(run: run, heading: nil, summaries: summaries, now: now, openReplies: openReplies, reacting: reacting)
            }
        }
    }
}

private struct DayDivider: View {
    let day: ThreadDay

    var body: some View {
        HStack(spacing: 10) {
            rule
            Text(day.label)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
            rule
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(day.label)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("groups-day-\(day.key)")
    }

    private var rule: some View {
        Capsule()
            .fill(Lantern.color.opacity(0.22))
            .frame(height: 1)
    }
}

struct RunCard: View {
    let run: AuthorRun
    let heading: String?
    let summaries: [PostID: ReplySummary]
    let now: Date
    let openReplies: ((PostID) -> Void)?
    var reacting: PostReacting?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if !typeSize.isAccessibilitySize {
                GroupGlyph(seed: run.author.ship.name, size: 32)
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
                    MessageBody(
                        message: message,
                        replies: summaries[message.id],
                        now: now,
                        openReplies: openReplies,
                        reacting: reacting
                    )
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

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                name
                time
            }
            VStack(alignment: .leading, spacing: 2) {
                name
                time
            }
        }
        .accessibilityHidden(true)
    }

    private var name: some View {
        HStack(spacing: 6) {
            if glyph {
                GroupGlyph(seed: author.ship.name, size: 24)
            }
            Text(author.name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .truncationMode(.middle)
            if author.bot {
                Text("Bot")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(Color(.tertiarySystemFill)))
            }
        }
    }

    @ViewBuilder private var time: some View {
        if let sent {
            Text(sent.formatted(date: .omitted, time: .shortened))
                .font(.caption)
                .monospacedDigit()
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
    let openReplies: ((PostID) -> Void)?
    let reacting: PostReacting?
    @Environment(\.openURL) private var openURL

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
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(lead.enumerated()), id: \.offset) { _, cite in
                CiteView(cite: cite)
            }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(message.content.dropFirst(lead.count).enumerated()), id: \.offset) { _, verse in
                    VerseView(verse: verse)
                }
                if !message.reactions.isEmpty {
                    ReactionPills(reactions: message.reactions, me: reacting?.me, toggle: toggle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .contextMenu { ReactMenu(toggle: toggle, quote: quote, reply: reply) }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(PostSpeech.label(message, replies: replies, now: now))
            .accessibilityActions {
                ForEach(RichInline.links(message.content), id: \.self) { url in
                    Button("Open \(url.host() ?? "link")") { openURL(url) }
                }
                if let toggle {
                    ForEach(QuickReaction.all) { quick in
                        Button("React with \(quick.name)") { toggle(quick.emoji) }
                    }
                }
                if let quote {
                    Button("Quote", action: quote)
                }
            }
            .accessibilityIdentifier("groups-post-\(message.id.digits)")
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
            HStack(spacing: 8) {
                HStack(spacing: -6) {
                    ForEach(Array(summary.lastRepliers.prefix(3).enumerated()), id: \.offset) { _, author in
                        GroupGlyph(seed: author.ship.name, size: 22)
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

private struct ReactMenu: View {
    let toggle: (@MainActor (String) -> Void)?
    let quote: (@MainActor () -> Void)?
    let reply: (@MainActor () -> Void)?

    var body: some View {
        if let toggle {
            ForEach(QuickReaction.all) { quick in
                Button { toggle(quick.emoji) } label: { Text(quick.emoji) }
                    .accessibilityLabel("React with \(quick.name)")
            }
        }
        if quote != nil || reply != nil {
            Divider()
        }
        if let reply {
            Button(action: reply) { Label("Reply", systemImage: "arrowshape.turn.up.left") }
        }
        if let quote {
            Button(action: quote) { Label("Quote", systemImage: "quote.opening") }
        }
    }
}

private struct ReactionPills: View {
    let reactions: [Reaction]
    let me: Ship?
    let toggle: (@MainActor (String) -> Void)?

    var body: some View {
        PillFlow(spacing: 6) {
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
            Button { toggle(reaction.emoji) } label: { face }
                .buttonStyle(.plain)
        } else {
            face
        }
    }

    private var face: some View {
        HStack(spacing: 4) {
            Text(reaction.emoji)
                .font(reaction.isShortcode ? .caption : .callout)
                .lineLimit(1)
            Text(reaction.count, format: .number)
                .font(.footnote.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(lit ? Lantern.color : Color.secondary)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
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
    var font: Font = .body

    var body: some View {
        Text(RichInline.attributed(content))
            .font(font)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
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
    static func attributed(_ inlines: [Inline]) -> AttributedString {
        var out = AttributedString()
        append(inlines, intent: [], into: &out)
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

    private static func append(_ inlines: [Inline], intent: InlinePresentationIntent, into out: inout AttributedString) {
        for inline in inlines {
            switch inline {
            case let .text(text):
                out += piece(text, intent)
            case let .bold(content):
                append(content, intent: intent.union(.stronglyEmphasized), into: &out)
            case let .italic(content):
                append(content, intent: intent.union(.emphasized), into: &out)
            case let .strike(content):
                append(content, intent: intent.union(.strikethrough), into: &out)
            case let .blockquote(content):
                append(content, intent: intent, into: &out)
            case let .mention(ship):
                out += tinted(ship.name, intent)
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
                append(content, intent: intent, into: &out)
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
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        Color(.tertiarySystemFill)
            .aspectRatio(ratio, contentMode: .fit)
            .frame(maxWidth: 420, maxHeight: 360)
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
                            Color.clear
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
                    .textSelection(.enabled)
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

    private var paragraph: String { Story.firstParagraph(post.content) }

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
        var parts = [post.author.name, post.sent.formatted(date: .abbreviated, time: .omitted)]
        if post.replies.count > 0 { parts.append(NoteComments.label(post.replies.count)) }
        return parts.joined(separator: " · ")
    }

    private var spoken: String {
        var parts = ["Note", title]
        if let label = mark.label { parts.append(label) }
        parts.append("by \(post.author.name)")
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
            VStack(alignment: .leading, spacing: 14) {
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
            Text(Story.firstParagraph(post.content))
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
        var parts = [post.author.name]
        if let time = GroupsTime.short(post.sent, now: now) { parts.append(time) }
        if post.replies.count > 0 { parts.append(post.replies.label) }
        return parts.joined(separator: " · ")
    }

    private var spoken: String {
        var parts = [post.title ?? "Gallery item", "by \(post.author.name)"]
        if let time = GroupsTime.spoken(post.sent, now: now) { parts.append(time) }
        let text = Story.plain(post.content)
        if !text.isEmpty { parts.append(text) }
        if post.replies.count > 0 { parts.append(post.replies.label) }
        return parts.joined(separator: ", ")
    }
}
