import AeroKit
import Foundation
import Observation

@MainActor @Observable
final class DMConversation {
    let id: DMID
    let me: Ship?
    private let client: GroupsClient
    private let state: GroupsState
    private let clock: @MainActor () -> Date
    @ObservationIgnored private var thread: DMThread
    @ObservationIgnored private var opening: ActivityEntry?
    @ObservationIgnored private var visiting = false
    @ObservationIgnored private var reading = false
    @ObservationIgnored private var revision = 0
    private var drafts: [WritID?: String] = [:]
    private(set) var letters: [DMLetter] = []
    private(set) var unread: ChatUnread?
    private(set) var loaded = false
    private(set) var loading = false
    private(set) var hasOlder = false
    private(set) var sending = false
    var error: String?

    init(id: DMID, me: Ship?, client: GroupsClient, state: GroupsState, clock: @escaping @MainActor () -> Date) {
        self.id = id
        self.me = me
        self.client = client
        self.state = state
        self.clock = clock
        thread = DMThread(id: id)
    }

    func enter() async {
        if visiting && loaded { return }
        visiting = true
        opening = state.phase.home?.activity.dms[id]
        unread = thread.divider(for: opening, in: letters)
        if case .ship = id, state.phase.home?.summary(id) == nil {
            loaded = true
        } else {
            await refresh()
        }
    }

    func leave() {
        visiting = false
        opening = nil
        unread = nil
    }

    func activityChanged() {
        guard visiting, unread == nil, let entry = state.phase.home?.activity.dms[id], entry.unread.count > 0 else { return }
        opening = entry
        unread = thread.divider(for: entry, in: letters)
    }

    func refresh(changed: Set<WritID> = []) async {
        revision += 1
        let mine = revision
        loading = true
        defer { if mine == revision { loading = false } }
        do {
            let page = try await client.writs(id)
            guard mine == revision, !Task.isCancelled else { return }
            thread.merge(page, request: .newest)
            publish()
            loaded = true
            error = nil
            let outside = changed.subtracting(page.writs.map(\.id))
            for letter in letters where outside.contains(letter.id) {
                let request = DMPageRequest.aroundID(letter.id)
                let update = try await client.writs(id, request, count: 1)
                guard mine == revision, !Task.isCancelled else { return }
                thread.merge(update, request: request)
            }
            if !outside.isEmpty { publish() }
            if let latest = letters.last { state.updateDM(.head(id, latest.head)) }
        } catch {
            if mine == revision, !Task.isCancelled { self.error = "Couldn’t load messages." }
        }
    }

    func older() async {
        guard !loading, let cursor = thread.older else { return }
        loading = true
        let mine = revision
        defer { if mine == revision { loading = false } }
        do {
            let page = try await client.writs(id, .older(cursor))
            guard !Task.isCancelled else { return }
            thread.merge(page, request: .older(cursor))
            publish()
            error = nil
        } catch {
            if !Task.isCancelled { self.error = "Couldn’t load earlier messages." }
        }
    }

    private func publish() {
        let ordered = thread.ordered
        if letters != ordered { letters = ordered }
        hasOlder = thread.older != nil
        if unread == nil { unread = thread.divider(for: opening, in: letters) }
    }

    func markRead() async {
        guard loaded, !reading, let last = letters.last,
              let entry = state.phase.home?.activity.dms[id], entry.unread.count > 0,
              entry.oldestUnread.map({ $0 <= last.key }) ?? true else { return }
        reading = true
        defer { reading = false }
        do {
            try await client.write(.read(id))
            guard state.phase.home?.activity.dms[id] == entry else { return }
            var batch = GroupsBatch()
            batch.append(.activity([.summary(.dm(id), ActivityEntry(unread: .zero, recency: entry.recency))]))
            state.apply(batch)
        } catch {}
    }

    func draft(_ parent: WritID?) -> String { drafts[parent] ?? "" }

    func setDraft(_ text: String, parent: WritID?) {
        drafts[parent] = text.isEmpty ? nil : text
    }

    func send(_ text: String, parent: WritID?) async -> Bool {
        guard let me, !sending, let content = GroupsWrites.story(from: text) else { return false }
        let sent = clock()
        let action = DMWrite.send(id, id: .generate(author: me, sent: sent), content: content, sent: sent, parent: parent)
        sending = true
        defer { sending = false }
        do {
            try await client.write(action)
        } catch {
            self.error = "Couldn’t send. Try again."
            return false
        }
        if draft(parent) == text { setDraft("", parent: parent) }
        if case let .ship(ship) = id, state.phase.home?.summary(id) == nil {
            state.updateDM(.upsert(DMSummary(peer: .ship(ship))))
        }
        await refresh(changed: parent.map { [$0] } ?? [])
        return true
    }

    func react(_ emoji: String?, to letter: DMLetter) async {
        guard let me, letter.message != nil, !letter.notice else { return }
        let root = letter.parent ?? letter.id
        let reply = letter.parent == nil ? nil : letter.id
        let action: DMWrite
        if let emoji {
            guard let write = DMWrite.react(id, post: root, reply: reply, emoji: emoji, ship: me) else { return }
            action = write
        } else {
            action = .unreact(id, post: root, reply: reply, ship: me)
        }
        await change(action, root: root, failure: "Couldn’t update reaction.")
    }

    func delete(_ letter: DMLetter) async {
        guard let me, letter.id.author == me, letter.message != nil, !letter.notice else { return }
        let root = letter.parent ?? letter.id
        let action = DMWrite.delete(id, post: root, reply: letter.parent == nil ? nil : letter.id)
        await change(action, root: root, failure: "Couldn’t delete message.")
    }

    private func change(_ action: DMWrite, root: WritID, failure: String) async {
        do {
            try await client.write(action)
            await refresh(changed: [root])
        } catch {
            self.error = failure
        }
    }
}
