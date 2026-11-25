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

struct ChannelThread: Hashable, Sendable {
    var posts: [Post]
    var older: PostID?
    var total: Int
    var loadingOlder = false
    var olderFailed = false
    var seams: Set<PostID> = []

    init(posts: [Post], older: PostID?, total: Int) {
        self.posts = posts
        self.older = older
        self.total = total
    }

    static func merged(_ page: ThreadPage, previous: ChannelThread?) -> ChannelThread {
        let fresh = ChannelThread(posts: page.posts, older: page.older, total: page.total)
        guard let previous, let oldestNew = page.posts.first?.id else { return fresh }
        let kept = previous.posts.filter { $0.id < oldestNew }
        guard let newestKept = kept.last?.id else { return fresh }
        if let pageOlder = page.older, newestKept < pageOlder { return fresh }
        var merged = ChannelThread(posts: kept + page.posts, older: previous.older, total: max(page.total, kept.count + page.posts.count))
        merged.seams = previous.seams
        return merged
    }

    mutating func prepend(_ page: ThreadPage, cursor: PostID) {
        let known = Set(posts.map(\.id))
        let fresh = page.posts.filter { !known.contains($0.id) }
        if !fresh.isEmpty, let top = posts.first?.id { seams.insert(top) }
        posts = (fresh + posts).sorted { $0.id < $1.id }
        older = fresh.isEmpty || page.older == cursor ? nil : page.older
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
}

enum ComposePlace: Hashable, Sendable {
    case channel(ChannelNest)
    case replies(ThreadKey)
}

struct ReactTarget: Hashable, Sendable {
    let post: PostID
    let reply: PostID?
}

extension Message {
    func reacting(_ ship: Ship, emoji: String?) -> Message {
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
                list.append(Reaction(emoji: emoji, isShortcode: false, ships: [ship]))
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
    private(set) var channels: [ChannelNest: GroupsLoad<ChannelThread>] = [:]
    private(set) var threads: [ThreadKey: GroupsLoad<Post>] = [:]
    private(set) var outbox: [ComposePlace: [PendingPost]] = [:]
    private(set) var quotes: [ComposePlace: StagedQuote] = [:]
    @ObservationIgnored private(set) var drafts: [ComposePlace: String] = [:]
    @ObservationIgnored let me: Ship?
    @ObservationIgnored private let client: GroupsClient
    @ObservationIgnored private let clock: @MainActor () -> Date
    @ObservationIgnored private var newest: [ChannelNest: Task<Void, Never>] = [:]
    @ObservationIgnored private var replies: [ThreadKey: Task<Void, Never>] = [:]
    @ObservationIgnored private var refreshDepth: [ChannelNest: Int] = [:]
    @ObservationIgnored private var heldFacts: [ChannelNest: [ChannelFact]] = [:]

    init(client: GroupsClient, me: Ship? = nil, clock: @escaping @MainActor () -> Date = { Date() }) {
        self.client = client
        self.me = me
        self.clock = clock
    }

    func pending(_ place: ComposePlace) -> [PendingPost] {
        outbox[place] ?? []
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
        outbox[place, default: []].append(PendingPost(id: UUID(), text: text, sent: clock(), state: state))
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
        outbox[place, default: []].append(item)
        await deliver(item.id, in: place)
    }

    func retry(_ id: UUID, in place: ComposePlace) async {
        let sent = clock()
        update(id, in: place) { (item: inout PendingPost) in
            item.state = .sending
            item.sent = sent
        }
        await deliver(id, in: place)
    }

    func discard(_ id: UUID, in place: ComposePlace) {
        let left = pending(place).filter { $0.id != id }
        outbox[place] = left.isEmpty ? nil : left
    }

    func toggleReaction(_ emoji: String, on target: ReactTarget, in nest: ChannelNest) async {
        guard let me, let original = message(nest: nest, target: target) else { return }
        let current = original.reactions.first { $0.ships.contains(me) }?.emoji
        let adding = current != emoji
        if adding && Reaction.display(emoji).shortcode { return }
        replace(original.reacting(me, emoji: adding ? emoji : nil), nest: nest, target: target)
        do {
            if adding {
                try await client.react(nest: nest, post: target.post, reply: target.reply, emoji: emoji, ship: me)
            } else {
                try await client.unreact(nest: nest, post: target.post, reply: target.reply, ship: me)
            }
        } catch {
            replace(original, nest: nest, target: target)
        }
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
            update(id, in: place) { (item: inout PendingPost) in item.state = .failed }
            return
        }
        switch place {
        case let .channel(nest):
            await refresh(nest)
        case let .replies(key):
            await refreshReplies(nest: key.nest, id: key.post)
            if channels[key.nest]?.value != nil { await refresh(key.nest) }
        }
    }

    private func update(_ id: UUID, in place: ComposePlace, _ change: (inout PendingPost) -> Void) {
        guard var items = outbox[place], let index = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[index])
        outbox[place] = items
    }

    private func reconcile(_ place: ComposePlace, with messages: [Message]) {
        guard let me, let items = outbox[place], !items.isEmpty else { return }
        let landed = Set(messages.filter { $0.author.ship == me }.map { GroupsWrites.millis($0.sent) })
        let left = items.filter { !landed.contains(GroupsWrites.millis($0.sent)) }
        outbox[place] = left.isEmpty ? nil : left
    }

    private func message(nest: ChannelNest, target: ReactTarget) -> Message? {
        if let reply = target.reply {
            return threads[ThreadKey(nest: nest, post: target.post)]?.value?.thread.first { $0.id == reply }?.message
        }
        return post(nest: nest, id: target.post)?.message
    }

    private func replace(_ message: Message, nest: ChannelNest, target: ReactTarget) {
        let key = ThreadKey(nest: nest, post: target.post)
        if let reply = target.reply {
            guard let full = threads[key]?.value else { return }
            let thread: [Reply] = full.thread.map { (item: Reply) -> Reply in
                item.id == reply ? Reply(message: message, parent: item.parent) : item
            }
            threads[key] = .loaded(full.with(message: full.message, thread: thread))
            return
        }
        if let full = threads[key]?.value {
            threads[key] = .loaded(full.with(message: message, thread: full.thread))
        }
        if var channel = channels[nest]?.value, let index = channel.posts.firstIndex(where: { $0.id == target.post }) {
            let old = channel.posts[index]
            channel.posts[index] = old.with(message: message, thread: old.thread)
            channels[nest] = .loaded(channel)
        }
    }

    func show(_ page: GroupsPage, latest: Date? = nil) async {
        switch page {
        case let .channel(_, nest):
            if let latest, let tail = channels[nest]?.value?.posts.last?.message.sent, latest > tail {
                await refresh(nest)
            } else {
                await load(nest)
            }
        case let .replies(_, nest, id):
            await loadReplies(nest: nest, id: id)
        case .rail, .home, .group, .pickChannel:
            break
        }
    }

    func channel(_ nest: ChannelNest) -> GroupsLoad<ChannelThread>? {
        channels[nest]
    }

    func thread(nest: ChannelNest, id: PostID) -> GroupsLoad<Post>? {
        threads[ThreadKey(nest: nest, post: id)]
    }

    func post(nest: ChannelNest, id: PostID) -> Post? {
        if let post = threads[ThreadKey(nest: nest, post: id)]?.value { return post }
        return channels[nest]?.value?.posts.first { $0.id == id }
    }

    func load(_ nest: ChannelNest) async {
        if channels[nest]?.value != nil { return }
        await fetchNewest(nest)
    }

    func refresh(_ nest: ChannelNest) async {
        await fetchNewest(nest)
    }

    func listen(_ nest: ChannelNest) async {
        guard let subscription = try? await client.subscribe(nest: nest) else { return }
        var established = false
        var interrupted = false
        do {
            for try await event in subscription.events {
                switch event {
                case .watchAck(_, .ok):
                    if interrupted { await refresh(nest) }
                    established = true
                    interrupted = false
                case .interrupted:
                    interrupted = established
                case let .fact(_, json, _):
                    if let fact = GroupsChannelWire.fact(json), fact.nest == nest { apply(fact) }
                case .pokeAck, .watchAck, .kick:
                    break
                }
            }
        } catch {}
        let client = client
        await Task { try? await client.unsubscribe(subscription) }.value
    }

    func apply(_ fact: ChannelFact) {
        let nest = fact.nest
        let update = fact.update
        if let thread = channels[nest]?.value {
            channels[nest] = .loaded(thread.applying(update))
        }
        let key = ThreadKey(nest: nest, post: update.post)
        if let full = threads[key]?.value {
            threads[key] = .loaded(full.applying(update))
        }
        switch update {
        case let .upsertPost(post):
            reconcile(.channel(nest), with: [post.message])
        case let .upsertReply(_, reply, _):
            reconcile(.replies(key), with: [reply.message])
        case .deletePost, .setReacts, .setEssay, .deleteReply, .setReplyReacts:
            break
        }
        if refreshDepth[nest] != nil {
            heldFacts[nest, default: []].append(fact)
        }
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
        let held = heldFacts.removeValue(forKey: nest) ?? []
        for fact in held { apply(fact) }
    }

    func loadOlder(_ nest: ChannelNest) async {
        guard var thread = channels[nest]?.value, let cursor = thread.older, !thread.loadingOlder else { return }
        thread.loadingOlder = true
        thread.olderFailed = false
        channels[nest] = .loaded(thread)
        do {
            let page = try await client.older(nest: nest, cursor: cursor)
            guard var current = channels[nest]?.value else { return }
            current.prepend(page, cursor: cursor)
            channels[nest] = .loaded(current)
        } catch {
            guard var current = channels[nest]?.value else { return }
            current.loadingOlder = false
            current.olderFailed = !(error is CancellationError) && !Task.isCancelled
            channels[nest] = .loaded(current)
        }
    }

    func loadReplies(nest: ChannelNest, id: PostID) async {
        if threads[ThreadKey(nest: nest, post: id)]?.value != nil { return }
        await fetchReplies(ThreadKey(nest: nest, post: id))
    }

    func refreshReplies(nest: ChannelNest, id: PostID) async {
        await fetchReplies(ThreadKey(nest: nest, post: id))
    }

    private func fetchNewest(_ nest: ChannelNest) async {
        if let running = newest[nest] {
            await running.value
            return
        }
        let task = Task { [weak self] in
            guard let self else { return }
            await self.applyNewest(nest)
        }
        newest[nest] = task
        await task.value
        newest[nest] = nil
    }

    private func applyNewest(_ nest: ChannelNest) async {
        let previous = channels[nest]?.value
        if previous == nil { channels[nest] = .loading }
        beginRefresh(nest)
        do {
            let page = try await client.posts(nest: nest)
            let current = channels[nest]?.value ?? previous
            channels[nest] = .loaded(ChannelThread.merged(page, previous: current))
            reconcile(.channel(nest), with: page.posts.map(\.message))
            endRefresh(nest)
        } catch {
            endRefresh(nest)
            if previous == nil { channels[nest] = .failed }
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
        }
        replies[key] = task
        await task.value
        replies[key] = nil
    }

    private func applyReplies(_ key: ThreadKey) async {
        let previous = threads[key]?.value
        if previous == nil { threads[key] = .loading }
        beginRefresh(key.nest)
        do {
            let full = try await client.post(nest: key.nest, id: key.post)
            threads[key] = .loaded(full)
            reconcile(.replies(key), with: full.thread.map(\.message))
            endRefresh(key.nest)
        } catch {
            endRefresh(key.nest)
            if previous == nil { threads[key] = .failed }
        }
    }
}
