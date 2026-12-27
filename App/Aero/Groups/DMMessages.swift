import AeroKit
import Foundation

enum DMUpdate: Sendable {
    case upsert(DMSummary)
    case remove(DMID)
    case head(DMID, ChannelHead)
}

@MainActor
final class DMMessages {
    private let client: GroupsClient
    private let state: GroupsState
    private let me: Ship?
    private let clock: @MainActor () -> Date
    private var conversations: [DMID: DMConversation] = [:]
    private var pending: [DMID: Set<WritID>] = [:]
    private var clubs: Set<ClubID> = []
    private var unread: (previews: Set<DMID>, clubs: Set<ClubID>) = ([], [])
    private(set) var syncing: Task<Void, Never>?
    private var unconfirmedClub: (id: ClubID, members: Set<Ship>)?

    init(client: GroupsClient, state: GroupsState, me: Ship?, clock: @escaping @MainActor () -> Date) {
        self.client = client
        self.state = state
        self.me = me
        self.clock = clock
    }

    func conversation(_ id: DMID) -> DMConversation {
        if let cached = conversations[id] { return cached }
        let next = DMConversation(id: id, me: me, client: client, state: state, clock: clock)
        conversations[id] = next
        return next
    }

    func leave(_ id: DMID) {
        conversations[id]?.leave()
    }

    func start(_ recipients: [Ship]) async throws -> DMID {
        guard let me, let first = recipients.first else { throw GroupsWriteError.empty }
        let members = Set(recipients)
        if members.count == 1 { return .ship(first) }
        guard !members.contains(me) else { throw GroupsWriteError.empty }
        let earlier = unconfirmedClub.flatMap { $0.members == members ? $0.id : nil }
        let id = earlier ?? ClubID.random()
        unconfirmedClub = (id, members)
        let created = earlier == nil ? false : try await client.clubs()[id] != nil
        if !created { try await client.write(.create(id, hive: members)) }
        unconfirmedClub = nil
        if state.phase.home?.summary(.club(id)) == nil {
            let club = ClubMetadata(team: [me], hive: members)
            state.updateDM(.upsert(DMSummary(peer: .club(id, club))))
        }
        return .club(id)
    }

    func respond(_ invitation: DMSummary, accept: Bool) async throws {
        guard let me, invitation.status == .incomingInvite else { throw GroupsWriteError.empty }
        try await client.write(.rsvp(invitation.id, ok: accept, ship: me))
        if accept {
            let accepted = state.phase.home?.summary(invitation.id) ?? invitation
            switch accepted.peer {
            case .ship: state.updateDM(.upsert(DMSummary(peer: accepted.peer)))
            case let .club(id, club):
                let joined = ClubMetadata(
                    title: club.title, description: club.description, image: club.image, cover: club.cover,
                    team: club.team.union([me]), hive: club.hive.subtracting([me])
                )
                state.updateDM(.upsert(DMSummary(peer: .club(id, joined))))
            }
        } else {
            state.updateDM(.remove(invitation.id))
        }
    }

    func receive(_ batch: GroupsBatch) {
        for change in batch.activity {
            if case let .dm(id) = change.source { conversations[id]?.activityChanged() }
        }
        for update in batch.direct {
            if case let .remove(id) = update { conversations[id] = nil }
        }
        clubs.formUnion(batch.clubs)
        for (id, changes) in batch.writs {
            pending[id, default: []].formUnion(changes)
        }
        guard syncing == nil else { return }
        for id in unread.previews { pending[id, default: []].formUnion([]) }
        clubs.formUnion(unread.clubs)
        unread = ([], [])
        guard !pending.isEmpty || !clubs.isEmpty else { return }
        syncing = Task {
            while !pending.isEmpty || !clubs.isEmpty {
                guard !Task.isCancelled else { return }
                let changes = pending
                let changedClubs = clubs
                clubs.removeAll()
                pending.removeAll()
                let roster = changedClubs.isEmpty ? nil : try? await client.clubs()
                if roster == nil { unread.clubs.formUnion(changedClubs) }
                if let roster, !Task.isCancelled {
                    for id in changedClubs {
                        if let club = roster[id], club.status != .archived {
                            state.updateDM(.upsert(DMSummary(peer: .club(id, club.metadata), status: club.status)))
                        } else {
                            conversations[.club(id)] = nil
                            state.updateDM(.remove(.club(id)))
                        }
                    }
                }
                for (id, targets) in changes {
                    guard !Task.isCancelled else { return }
                    if let store = conversations[id] {
                        await store.refresh(changed: targets)
                    } else if let page = try? await client.writs(id, count: 1, mode: .light) {
                        if let last = page.writs.last, !Task.isCancelled { state.updateDM(.head(id, DMLetter(last).head)) }
                    } else {
                        unread.previews.insert(id)
                    }
                }
            }
            syncing = nil
        }
    }

    func stop() {
        for (id, changes) in pending { conversations[id]?.expect(changes) }
        syncing?.cancel()
        syncing = nil
        pending.removeAll()
        clubs.removeAll()
    }

    @discardableResult
    func resync() async -> Bool {
        var complete = true
        for (id, store) in conversations where state.phase.home?.summary(id)?.visible == true {
            guard !Task.isCancelled else { return true }
            if await !store.refresh() { complete = false }
        }
        return complete
    }
}
