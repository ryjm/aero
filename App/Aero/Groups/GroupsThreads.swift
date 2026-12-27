import AeroKit
import Foundation
import Observation

enum GroupsLoad<Value: Hashable & Sendable>: Hashable, Sendable {
    case loading
    case loaded(Value)
    case failed

    var value: Value? {
        if case let .loaded(value) = self { return value }
        return nil
    }
}

@MainActor @Observable
final class GroupsStore<Value> {
    var value: Value

    init(_ value: Value) {
        self.value = value
    }
}

/// Posts missing between two loaded stretches: `older` pages into it until it meets `below`, then paging
/// goes on from `resume`.
struct ThreadGap: Hashable, Sendable {
    let below: PostID
    let resume: PostID?
}

struct ChannelThread: Hashable, Sendable {
    var posts: [Post]
    var older: PostID?
    var total: Int
    var loadingOlder = false
    var olderFailed = false
    var seams: Set<PostID> = []
    var gap: ThreadGap?

    init(posts: [Post], older: PostID?, total: Int) {
        self.posts = posts
        self.older = older
        self.total = total
    }

    static func merged(_ page: ThreadPage, previous: ChannelThread?) -> ChannelThread {
        let fresh = ChannelThread(posts: page.posts, older: page.older, total: page.total)
        guard let previous else { return fresh }
        guard let oldestNew = page.posts.first?.id else {
            guard page.older != nil else { return fresh }
            var kept = previous
            for id in page.deleted { kept.apply(.deletePost(id)) }
            kept.total = max(page.total, kept.posts.count)
            return kept
        }
        var kept = previous.posts.prefix(previous.posts.lowerBound(oldestNew)).filter { !page.deleted.contains($0.id) }
        let opensGap = page.older.map { cursor in kept.last.map { $0.id < cursor } ?? false } ?? false
        if opensGap, let earlier = previous.gap { kept.removeAll { $0.id <= earlier.below } }
        var merged = ChannelThread(posts: kept + page.posts, older: previous.older, total: max(page.total, kept.count + page.posts.count))
        merged.seams = previous.seams.subtracting(page.deleted)
        merged.loadingOlder = previous.loadingOlder
        if let cursor = page.older, kept.last.map({ $0.id < cursor }) ?? true {
            merged.older = cursor
            if let below = kept.last?.id {
                merged.seams.insert(oldestNew)
                merged.gap = ThreadGap(below: below, resume: previous.older)
            }
        } else {
            merged.gap = previous.gap
        }
        return merged
    }

    mutating func prepend(_ page: ThreadPage, cursor: PostID) {
        for id in page.deleted { apply(.deletePost(id)) }
        let fresh = page.posts.filter { posts.index(ofID: $0.id) == nil }
        if let first = fresh.first, let top = posts.first, first.id < top.id { seams.insert(top.id) }
        if let last = fresh.last {
            let index = posts.lowerBound(last.id)
            if index == 0 {
                posts.insert(contentsOf: fresh, at: 0)
            } else {
                for post in fresh { posts.insert(post, at: posts.lowerBound(post.id)) }
            }
        }
        for post in page.posts { apply(.upsertPost(post)) }
        if older == cursor {
            older = page.older.flatMap { $0 < cursor ? $0 : nil }
            if let gap, older.map({ $0 <= gap.below }) ?? true {
                older = gap.resume
                self.gap = nil
            }
        }
        total = max(total, page.total)
        loadingOlder = false
        olderFailed = false
    }
}

struct ThreadKey: Hashable, Sendable {
    let nest: ChannelNest
    let post: PostID
}

enum PendingState: Hashable, Sendable {
    case sending
    case failed
}

struct PendingPost: Hashable, Sendable, Identifiable {
    let id: UUID
    let text: String
    var sent: Date
    var state: PendingState
    var cite: Cite? = nil
    var mayHaveLanded = false
    var acknowledged = false
}

enum ComposePlace: Hashable, Sendable {
    case channel(ChannelNest)
    case replies(ThreadKey)
}

struct ReactTarget: Hashable, Sendable {
    let post: PostID
    let reply: PostID?
}

private struct ReactPlace: Hashable {
    let nest: ChannelNest
    let target: ReactTarget
}

/// Our reactions on one message while any is on its way: what the ship last accepted, and what is shown.
private struct Reacting {
    var settled: Reaction?
    var shown: String?
    var running = 0
    var failed = false
}

extension Message {
    func reacting(_ ship: Ship, emoji: String?, isShortcode: Bool = false) -> Message {
        var list: [Reaction] = []
        for reaction in reactions {
            let others = reaction.ships.filter { $0 != ship }
            if !others.isEmpty {
                list.append(Reaction(emoji: reaction.emoji, isShortcode: reaction.isShortcode, ships: others))
            }
        }
        if let emoji {
            if let index = list.firstIndex(where: { $0.emoji == emoji }) {
                let lit = list[index]
                list[index] = Reaction(emoji: lit.emoji, isShortcode: lit.isShortcode, ships: lit.ships + [ship])
            } else {
                list.append(Reaction(emoji: emoji, isShortcode: isShortcode, ships: [ship]))
            }
        }
        return Message(id: id, author: author, sent: sent, content: content, reactions: list)
    }
}

extension Post {
    func with(message: Message, thread: [Reply]) -> Post {
        Post(message: message, kind: kind, title: title, cover: cover, replies: replies, thread: thread)
    }
}

@MainActor @Observable
final class GroupsThreads {
    private var channels: [ChannelNest: ChannelStore] = [:]
    private var threads: [ThreadKey: GroupsStore<GroupsLoad<Post>>] = [:]
    @ObservationIgnored private var outbox: [ComposePlace: GroupsStore<[PendingPost]>] = [:]
    private(set) var deleted: Set<ThreadKey> = []
    private(set) var quotes: [ComposePlace: StagedQuote] = [:]
    @ObservationIgnored private(set) var drafts: [ComposePlace: String] = [:]
    @ObservationIgnored var channelsLive = false
    @ObservationIgnored let me: Ship?
    @ObservationIgnored private let client: GroupsClient
    @ObservationIgnored private let clock: @MainActor () -> Date
    @ObservationIgnored private var newest: [ChannelNest: Task<Bool, Never>] = [:]
    @ObservationIgnored private var replies: [ThreadKey: Task<Void, Never>] = [:]
    @ObservationIgnored private var refreshDepth: [ChannelNest: Int] = [:]
    @ObservationIgnored private var reacting: [ReactPlace: Reacting] = [:]
    @ObservationIgnored private var heldFacts: [ChannelNest: [ChannelUpdate]] = [:]
    @ObservationIgnored private var stale: Set<ThreadKey> = []
    @ObservationIgnored private var lastShown: ThreadKey?

    init(client: GroupsClient, me: Ship? = nil, clock: @escaping @MainActor () -> Date = { Date() }) {
        self.client = client
        self.me = me
        self.clock = clock
    }

    func pending(_ place: ComposePlace) -> [PendingPost] {
        pendingStore(place).value
    }

    private func pendingStore(_ place: ComposePlace) -> GroupsStore<[PendingPost]> {
        if let store = outbox[place] { return store }
        let store = GroupsStore<[PendingPost]>([])
        outbox[place] = store
        return store
    }

    func draft(_ place: ComposePlace) -> String {
        drafts[place] ?? ""
    }

    func setDraft(_ text: String, for place: ComposePlace) {
        drafts[place] = text.isEmpty ? nil : text
    }

    func quote(_ place: ComposePlace) -> StagedQuote? {
        quotes[place]
    }

    func stageQuote(_ quote: StagedQuote?, for place: ComposePlace) {
        quotes[place] = quote
    }

    func hold(_ text: String, state: PendingState, in place: ComposePlace) {
        pendingStore(place).value.append(PendingPost(id: UUID(), text: text, sent: clock(), state: state))
    }

    func sendDraft(_ place: ComposePlace) async {
        let text = draft(place)
        guard me != nil, GroupsWrites.story(from: text) != nil else { return }
        drafts[place] = nil
        await send(text, to: place)
    }

    func send(_ text: String, to place: ComposePlace, cite: Cite? = nil) async {
        guard me != nil, GroupsWrites.story(from: text) != nil else { return }
        let item = PendingPost(id: UUID(), text: text, sent: clock(), state: .sending, cite: cite)
        pendingStore(place).value.append(item)
        await deliver(item.id, in: place)
    }

    func retry(_ id: UUID, in place: ComposePlace) async {
        guard let item = pending(place).first(where: { $0.id == id }), item.state == .failed else { return }
        if item.mayHaveLanded {
            update(id, in: place) { (item: inout PendingPost) in item.state = .sending }
            do {
                if try await landed(item, in: place) {
                    await refresh(place)
                    discard(id, in: place)
                    return
                }
            } catch {
                update(id, in: place) { (item: inout PendingPost) in item.state = .failed }
                return
            }
            guard pending(place).contains(where: { $0.id == id }) else { return }
        }
        let sent = clock()
        update(id, in: place) { (item: inout PendingPost) in
            item.state = .sending
            item.sent = sent
            item.mayHaveLanded = false
        }
        await deliver(id, in: place)
    }

    private func landed(_ item: PendingPost, in place: ComposePlace) async throws -> Bool {
        let messages = switch place {
        case let .channel(nest): try await client.posts(nest: nest).posts.map(\.message)
        case let .replies(key): try await client.post(nest: key.nest, id: key.post).thread.map(\.message)
        }
        let sent = GroupsWrites.millis(item.sent)
        return messages.contains { $0.author.ship == me && GroupsWrites.millis($0.sent) == sent }
    }

    private func refresh(_ place: ComposePlace) async {
        switch place {
        case let .channel(nest):
            await refresh(nest)
        case let .replies(key):
            await refreshReplies(nest: key.nest, id: key.post)
            if channel(key.nest)?.value != nil { await refresh(key.nest) }
        }
    }

    func discard(_ id: UUID, in place: ComposePlace) {
        let left = pending(place).filter { $0.id != id }
        pendingStore(place).value = left
    }

    func toggleReaction(_ emoji: String, on target: ReactTarget, in nest: ChannelNest) async {
        guard let me, let original = message(nest: nest, target: target) else { return }
        let mine = original.reactions.first { $0.ships.contains(me) }
        let adding = mine?.emoji != emoji
        if adding && Reaction.display(emoji).shortcode { return }
        let place = ReactPlace(nest: nest, target: target)
        let wanted = adding ? emoji : nil
        var state = reacting[place] ?? Reacting(settled: mine)
        state.running += 1
        state.shown = wanted
        reacting[place] = state
        replaceReactions(original.reacting(me, emoji: wanted).reactions, nest: nest, target: target)
        do {
            if adding {
                try await client.react(nest: nest, post: target.post, reply: target.reply, emoji: emoji, ship: me)
            } else {
                try await client.unreact(nest: nest, post: target.post, reply: target.reply, ship: me)
            }
            reacting[place]?.settled = wanted.map { Reaction(emoji: $0, isShortcode: false, ships: [me]) }
            reacting[place]?.failed = false
        } catch {
            reacting[place]?.failed = true
        }
        finishReacting(place, me: me)
    }

    private func finishReacting(_ place: ReactPlace, me: Ship) {
        guard var state = reacting[place] else { return }
        state.running -= 1
        reacting[place] = state.running > 0 ? state : nil
        guard state.running == 0, state.failed, let message = message(nest: place.nest, target: place.target),
              message.reactions.first(where: { $0.ships.contains(me) })?.emoji == state.shown else { return }
        let settled = message.reacting(me, emoji: state.settled?.emoji, isShortcode: state.settled?.isShortcode ?? false)
        replaceReactions(settled.reactions, nest: place.nest, target: place.target)
    }

    private func deliver(_ id: UUID, in place: ComposePlace) async {
        guard let me, let item = pending(place).first(where: { $0.id == id }) else { return }
        do {
            switch place {
            case let .channel(nest):
                if let cite = item.cite {
                    try await client.quote(nest: nest, cite: cite, text: item.text, author: me, sent: item.sent)
                } else {
                    try await client.send(nest: nest, text: item.text, author: me, sent: item.sent)
                }
            case let .replies(key):
                try await client.reply(nest: key.nest, parent: key.post, text: item.text, author: me, sent: item.sent)
            }
        } catch {
            let unknown = [AeroError.outcomeUnknown, .pokeTimedOut].contains(error as? AeroError)
            update(id, in: place) { (item: inout PendingPost) in
                item.state = .failed
                item.mayHaveLanded = unknown
            }
            return
        }
        update(id, in: place) { (item: inout PendingPost) in item.acknowledged = true }
        guard !channelsLive else { return }
        await refresh(place)
    }

    private func update(_ id: UUID, in place: ComposePlace, _ change: (inout PendingPost) -> Void) {
        guard var items = outbox[place]?.value, let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
        pendingStore(place).value = items
    }

    @discardableResult
    private func reconcile(_ place: ComposePlace, with messages: [Message]) -> Bool {
        guard let me, let items = outbox[place]?.value, !items.isEmpty else { return false }
        let landed = Set(messages.filter { $0.author.ship == me }.map { GroupsWrites.millis($0.sent) })
        let left = items.filter { !landed.contains(GroupsWrites.millis($0.sent)) }
        guard items.count != left.count else { return false }
        pendingStore(place).value = left
        return true
    }

    private func message(nest: ChannelNest, target: ReactTarget) -> Message? {
        if let reply = target.reply {
            guard let items = thread(nest: nest, id: target.post)?.value?.thread,
                  let index = items.index(ofID: reply) else { return nil }
            return items[index].message
        }
        return post(nest: nest, id: target.post)?.message
    }

    private func replaceReactions(_ reactions: [Reaction], nest: ChannelNest, target: ReactTarget) {
        let update: ChannelUpdate = if let reply = target.reply {
            .setReplyReacts(parent: target.post, reply, reactions)
        } else {
            .setReacts(target.post, reactions)
        }
        apply([update], to: nest)
    }

    func show(_ page: GroupsPage, latest: Date? = nil) async {
        switch page {
        case let .channel(_, nest):
            if !channelsLive, let latest, let tail = channel(nest)?.value?.posts.last?.message.sent, latest > tail {
                await refresh(nest)
            } else {
                await load(nest)
            }
        case let .replies(_, nest, id):
            lastShown = ThreadKey(nest: nest, post: id)
            await loadReplies(nest: nest, id: id)
        case .rail, .home, .chats, .dm, .group, .pickChannel:
            break
        }
    }

    func channel(_ nest: ChannelNest) -> GroupsLoad<ChannelThread>? {
        channels[nest]?.value
    }

    func visiblePosts(_ nest: ChannelNest) -> VisiblePosts? {
        channels[nest]?.visiblePosts
    }

    func thread(nest: ChannelNest, id: PostID) -> GroupsLoad<Post>? {
        threads[ThreadKey(nest: nest, post: id)]?.value
    }

    func post(nest: ChannelNest, id: PostID) -> Post? {
        if let post = thread(nest: nest, id: id)?.value { return post }
        guard let posts = channel(nest)?.value?.posts, let index = posts.index(ofID: id) else { return nil }
        return posts[index]
    }

    func load(_ nest: ChannelNest) async {
        if channel(nest)?.value != nil { return }
        await fetchNewest(nest)
    }

    @discardableResult
    func refresh(_ nest: ChannelNest) async -> Bool {
        await fetchNewest(nest)
    }

    /// Reads the newest page of each loaded channel, then the reply threads no page covered: at once for
    /// the one on screen and those with a reply on its way, and when next opened for the rest.
    /// False when a page could not be read now but may be shortly.
    @discardableResult
    func resync() async -> Bool {
        stale = Set(threads.filter { $0.value.value.value != nil }.keys)
        let loaded = channels.keys.filter { channel($0)?.value != nil || newest[$0] != nil }
        let complete = await withTaskGroup(of: Bool.self) { group in
            var complete = true
            for (index, nest) in loaded.enumerated() {
                if index >= 4, await group.next() == false { complete = false }
                guard !Task.isCancelled else { break }
                group.addTask { await self.refreshAfterGap(nest) }
            }
            for await done in group where !done { complete = false }
            return complete
        }
        for key in stale where key == lastShown || !pending(.replies(key)).isEmpty {
            guard !Task.isCancelled else { return true }
            await replies[key]?.value
            await fetchReplies(key)
        }
        return complete
    }

    private func refreshAfterGap(_ nest: ChannelNest) async -> Bool {
        _ = await newest[nest]?.value
        guard !Task.isCancelled else { return true }
        return await refresh(nest)
    }

    @discardableResult
    func apply(_ updates: [ChannelUpdate], to nest: ChannelNest) -> Int {
        if refreshDepth[nest] != nil {
            heldFacts[nest, default: []].append(contentsOf: updates)
        }
        var channel = self.channel(nest)?.value
        var channelChanged = false
        var landed: [ComposePlace: [Message]] = [:]
        var changed: [ThreadKey: GroupsLoad<Post>] = [:]
        for update in updates {
            if channel?.apply(update) == true { channelChanged = true }
            let key = ThreadKey(nest: nest, post: update.post)
            if let full = (changed[key] ?? threads[key]?.value)?.value {
                if case .deletePost = update {
                    changed[key] = .failed
                } else {
                    let next = full.applying(update)
                    if next != full { changed[key] = .loaded(next) }
                }
            }
            switch update {
            case let .upsertPost(post):
                if outbox[.channel(nest)]?.value.isEmpty == false, post.author.ship == me {
                    landed[.channel(nest), default: []].append(post.message)
                }
                if !post.thread.isEmpty, outbox[.replies(key)]?.value.isEmpty == false {
                    landed[.replies(key), default: []].append(contentsOf: post.thread.map(\.message))
                }
            case let .upsertReply(_, reply, _) where outbox[.replies(key)]?.value.isEmpty == false:
                landed[.replies(key), default: []].append(reply.message)
            default:
                break
            }
        }
        if channelChanged, let channel { channels[nest]?.value = .loaded(channel) }
        for (key, load) in changed {
            threads[key]?.value = load
            if case .failed = load { deleted.insert(key) }
        }
        var stores = changed.count + (channelChanged ? 1 : 0)
        for (place, messages) in landed {
            if reconcile(place, with: messages) { stores += 1 }
        }
        return stores
    }

    private func beginRefresh(_ nest: ChannelNest) {
        refreshDepth[nest, default: 0] += 1
    }

    private func endRefresh(_ nest: ChannelNest) {
        let depth = (refreshDepth[nest] ?? 1) - 1
        if depth > 0 {
            refreshDepth[nest] = depth
            return
        }
        refreshDepth[nest] = nil
        if let held = heldFacts.removeValue(forKey: nest) { apply(held, to: nest) }
    }

    func loadOlder(_ nest: ChannelNest) async {
        guard var thread = channel(nest)?.value, let cursor = thread.older, !thread.loadingOlder else { return }
        thread.loadingOlder = true
        thread.olderFailed = false
        channels[nest]?.value = .loaded(thread)
        beginRefresh(nest)
        defer { endRefresh(nest) }
        do {
            let page = try await client.older(nest: nest, cursor: cursor)
            guard var current = channel(nest)?.value else { return }
            current.prepend(page, cursor: cursor)
            channels[nest]?.value = .loaded(current)
        } catch {
            guard var current = channel(nest)?.value else { return }
            current.loadingOlder = false
            current.olderFailed = !(error is CancellationError) && !Task.isCancelled
            channels[nest]?.value = .loaded(current)
        }
    }

    func loadReplies(nest: ChannelNest, id: PostID) async {
        if thread(nest: nest, id: id)?.value != nil, !stale.contains(ThreadKey(nest: nest, post: id)) { return }
        await fetchReplies(ThreadKey(nest: nest, post: id))
    }

    func refreshReplies(nest: ChannelNest, id: PostID) async {
        await fetchReplies(ThreadKey(nest: nest, post: id))
    }

    @discardableResult
    private func fetchNewest(_ nest: ChannelNest) async -> Bool {
        if let running = newest[nest] { return await running.value }
        let task = Task { [weak self] in
            guard let self else { return true }
            let complete = await self.applyNewest(nest)
            self.newest[nest] = nil
            return complete
        }
        newest[nest] = task
        return await task.value
    }

    private func applyNewest(_ nest: ChannelNest) async -> Bool {
        let previous = channel(nest)?.value
        if channels[nest] == nil { channels[nest] = ChannelStore() }
        else if previous == nil { channels[nest]?.value = .loading }
        beginRefresh(nest)
        defer { endRefresh(nest) }
        do {
            let page = try await client.posts(nest: nest)
            let current = channel(nest)?.value ?? previous
            channels[nest]?.value = .loaded(ChannelThread.merged(page, previous: current))
            for id in page.deleted {
                let key = ThreadKey(nest: nest, post: id)
                guard let store = threads[key] else { continue }
                store.value = .failed
                deleted.insert(key)
            }
            for post in page.posts {
                let key = ThreadKey(nest: nest, post: post.id)
                guard let previous = thread(nest: nest, id: post.id)?.value else { continue }
                threads[key]?.value = .loaded(previous.applying(.upsertPost(post)))
                if post.replies.count == 0 || !post.thread.isEmpty { stale.remove(key) }
                reconcile(.replies(key), with: post.thread.map(\.message))
            }
            reconcile(.channel(nest), with: page.posts.map(\.message))
            return true
        } catch {
            if previous == nil { channels[nest]?.value = .failed }
            return !error.isTransientRead
        }
    }

    private func fetchReplies(_ key: ThreadKey) async {
        if let running = replies[key] {
            await running.value
            return
        }
        let task = Task { [weak self] in
            guard let self else { return }
            await self.applyReplies(key)
            self.replies[key] = nil
        }
        replies[key] = task
        await task.value
    }

    private func applyReplies(_ key: ThreadKey) async {
        let previous = thread(nest: key.nest, id: key.post)?.value
        if threads[key] == nil { threads[key] = GroupsStore(.loading) }
        else if previous == nil { threads[key]?.value = .loading }
        beginRefresh(key.nest)
        defer { endRefresh(key.nest) }
        do {
            let full = try await client.post(nest: key.nest, id: key.post)
            threads[key]?.value = .loaded(full)
            stale.remove(key)
            reconcile(.replies(key), with: full.thread.map(\.message))
        } catch {
            if previous == nil { threads[key]?.value = .failed }
        }
    }
}
