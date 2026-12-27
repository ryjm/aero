#if DEBUG
import AeroKit
import Foundation
import Testing
@testable import Aero

@MainActor
struct DMTests {
    let access: GroupsStageAccess
    let state: GroupsState
    let messages: DMMessages
    let me: Ship
    let robin: DMID
    let sailing: DMID

    init() async throws {
        let access = GroupsStageAccess(scene: .dms)
        self.access = access
        let client = GroupsClient(access)
        let state = GroupsState(client: client)
        self.state = state
        me = try #require(Ship(DMFixture.me))
        robin = try #require(DMID(whom: DMFixture.robin))
        sailing = try #require(DMID(whom: DMFixture.sailing))
        messages = DMMessages(client: client, state: state, me: me, clock: { GroupsFixture.now })
        await state.load()
    }

    @Test func allChatsInterleaveDMsAndRoomsWithoutInvites() throws {
        let home = try #require(state.phase.store)
        let workshop = try #require(ChannelNest(GroupsFixture.workshop))
        let market = try #require(ChannelNest("chat/~hastuc-dibtux/general"))
        let hester = try #require(DMID(whom: DMFixture.hester))
        #expect(Array(home.inbox(.all).prefix(4)) == [.dm(robin), .room(workshop), .dm(sailing), .room(market)])
        #expect(home.inbox(.rooms) == home.snapshot.chatInbox.map { .room($0.id) })
        #expect(home.inbox(.dms) == [.dm(robin), .dm(sailing), .dm(hester)])
        #expect(home.unreadDMs == 3)
        #expect(home.invitations.count == 2)
        let recent = ActivityEntry(unread: Unread(count: 2, notify: false), recency: GroupsFixture.now)
        home.apply([.summary(.dm(sailing), recent)], posts: [:])
        #expect(home.inbox(.all).first == .dm(sailing))
        #expect(home.unreadDMs == 4)
    }

    @Test func unreadWalkUsesInboxOrderAndReturnsToChats() throws {
        let home = try #require(state.phase.store)
        let start = GroupsSelection(chats: true)
        let first = try #require(home.nextUnread(from: start, sort: .name, now: GroupsFixture.now))
        #expect(first.selection == GroupsSelection(dm: robin, chats: true))
        #expect(first.unreadCount == 2)
        let second = try #require(home.nextUnread(from: first.selection, sort: .name, now: GroupsFixture.now, after: first))
        #expect(second.channel?.wire == GroupsFixture.workshop)
        let third = try #require(home.nextUnread(from: second.selection, sort: nil, now: GroupsFixture.now, after: second))
        #expect(third.selection.dm == sailing)
        #expect(third.announcement == "Now in Saturday sail, 1 new")
        #expect(third.id == 3)
        var back = third.selection
        back.back()
        #expect(back == start)
        let caughtUp = home.channels.keys.map { ActivityChange.removed(.channel($0)) }
        home.apply(caughtUp + [.removed(.dm(sailing))], posts: [:])
        #expect(home.nextUnread(from: third.selection, sort: nil, now: GroupsFixture.now)?.selection.dm == robin)
        #expect(home.nextUnread(from: first.selection, sort: nil, now: GroupsFixture.now) == nil)
        #expect(!home.hasUnread(excluding: nil, dm: robin))
    }

    @Test func openingALetterClearsRoomStateAcrossBothLayouts() throws {
        let home = try #require(state.phase.home)
        for chats in [false, true] {
            var selection = GroupsSelection(
                group: GroupFlag(GroupsFixture.tidepool), channel: ChannelNest(GroupsFixture.workshop),
                thread: PostID("1"), chats: chats
            )
            selection.openDM(sailing)
            #expect(selection == GroupsSelection(dm: sailing, chats: chats))
            #expect(GroupsScreen.resolved(selection, in: home) == selection)
            #expect(GroupsPages.visible(selection: selection, layout: .stack) == [.dm(sailing)])
            #expect(GroupsPages.visible(selection: selection, layout: .split) == [.rail, chats ? .chats : .home, .dm(sailing)])
            #expect(GroupsPages.visible(selection: selection, layout: .split, sidebarHidden: true) == [.dm(sailing)])
            selection.back()
            #expect(selection == GroupsSelection(chats: chats))
            selection.openDM(robin)
            selection.open(nil)
            #expect(selection == GroupsSelection())
        }
    }

    @Test func readKeepsVisitDividerAndDoesNotClearOnFailure() async throws {
        let dm = messages.conversation(robin)
        await dm.enter()
        #expect(dm.loaded)
        #expect(dm.letters.map(\.key.digits) == ["101", "102", "103", "104"])
        #expect(dm.letters.first?.message?.reactions.first?.count == 2)
        let parent = try #require(dm.letters.first { !$0.replies.isEmpty })
        #expect(parent.key == PostID("102"))
        #expect(parent.id.wire == DMFixture.robin + "/152")
        #expect(parent.replies.map(\.parent) == [parent.id, parent.id])
        #expect(dm.unread?.first == PostID("103"))
        await access.direct.rejectNext()
        await dm.markRead()
        #expect(state.phase.home?.summary(robin)?.unread.count == 2)
        await dm.markRead()
        #expect(state.phase.home?.summary(robin)?.unread.count == 0)
        #expect(dm.unread?.count == 2)
        await dm.enter()
        #expect(dm.unread?.first == PostID("103"))
        messages.leave(robin)
        await dm.enter()
        #expect(dm.unread == nil)
        await dm.markRead()
        #expect(await access.direct.writes == ["activity-action-2", "activity-action-2"])
        var batch = GroupsBatch()
        let entry = ActivityEntry(unread: Unread(count: 1, notify: true), recency: GroupsFixture.now, oldestUnread: PostID("104"))
        batch.append(.activity([.summary(.dm(robin), entry)]))
        state.apply(batch)
        messages.receive(batch)
        #expect(dm.unread?.first == PostID("104"))
    }

    @Test func firstSendCreatesTheConversationAndKeepsFailedDrafts() async throws {
        let ship = try #require(Ship("~bud"))
        let id = try await messages.start([ship])
        #expect(id == .ship(ship))
        let dm = messages.conversation(id)
        await dm.enter()
        #expect(dm.loaded && dm.letters.isEmpty)
        #expect(state.phase.home?.summary(id) == nil)
        #expect(await access.direct.writes.isEmpty)
        dm.setDraft("Hello", parent: nil)
        await access.direct.rejectNext()
        let failed = await dm.send("Hello", parent: nil)
        #expect(!failed)
        #expect(dm.draft(nil) == "Hello")
        #expect(state.phase.home?.summary(id) == nil)
        let sent = await dm.send("Hello", parent: nil)
        #expect(sent)
        #expect(dm.draft(nil).isEmpty)
        #expect(dm.letters.first?.message?.author.ship == me)
        #expect(state.phase.home?.summary(id)?.preview(names: GroupsNames(), me: me) == "You: Hello")
        #expect(await access.direct.writes == ["chat-dm-action-2", "chat-dm-action-2"])
    }

    @Test func resendingAMessageWhoseAckWasLostDoesNotRepeatIt() async throws {
        let dm = messages.conversation(robin)
        await dm.enter()
        let before = dm.letters.count
        dm.setDraft("Hello", parent: nil)
        await access.direct.loseNextAck()
        #expect(!(await dm.send("Hello", parent: nil)))
        #expect(dm.draft(nil) == "Hello")
        #expect(await dm.send("Hello", parent: nil))
        #expect(dm.draft(nil).isEmpty)
        #expect(dm.letters.count == before + 1)

        dm.setDraft("Again", parent: nil)
        await access.direct.loseNextAck()
        #expect(!(await dm.send("Again", parent: nil)))
        await dm.refresh()
        #expect(dm.letters.count == before + 2)
        let writes = await access.direct.writes.count
        #expect(await dm.send("Again", parent: nil))
        #expect(await access.direct.writes.count == writes)
        #expect(dm.draft(nil).isEmpty)
        #expect(dm.error == nil)

        #expect(await dm.send("Again", parent: nil))
        #expect(dm.letters.count == before + 3)
    }

    @Test func startingAChatWhoseAckWasLostOpensTheSameChat() async throws {
        let contacts = [DMFixture.robin, DMFixture.hester].compactMap(Ship.init)
        let before = try await GroupsClient(access).clubs().count
        await access.direct.loseNextAck()
        await #expect(throws: AeroError.outcomeUnknown) { try await messages.start(contacts) }
        _ = try await messages.start(contacts)
        #expect(try await GroupsClient(access).clubs().count == before + 1)
        #expect(await access.direct.writes == ["chat-club-create"])
        _ = try await messages.start(contacts)
        #expect(try await GroupsClient(access).clubs().count == before + 2)
    }

    @Test(arguments: [
        ("Hello", "Hello are you there", "are you there"),
        ("Hello", "Hello", ""),
        ("Hello", "", ""),
        ("Hello", "Well, Hello", "Well, Hello"),
    ])
    func sendingLeavesOnlyWhatWasTypedAfterIt(_ sent: String, _ typed: String, _ left: String) async throws {
        let dm = messages.conversation(robin)
        await dm.enter()
        dm.setDraft(sent, parent: nil)
        await access.direct.onNextWrite { await dm.setDraft(typed, parent: nil) }
        #expect(await dm.send(sent, parent: nil))
        #expect(dm.draft(nil) == left)
    }

    @Test func clubsOpenWithMembershipAndPreserveNoticesAndDeletions() async throws {
        let dm = messages.conversation(sailing)
        await dm.enter()
        #expect(dm.letters.first?.notice == true)
        let tombstone = try #require(dm.letters.first { $0.key == PostID("203") })
        #expect(tombstone.message == nil)
        #expect(dm.unread?.first == PostID("205"))
        let contacts = [DMFixture.robin, DMFixture.hester].compactMap(Ship.init)
        let created = try await messages.start(contacts)
        let summary = try #require(state.phase.home?.summary(created))
        #expect(summary.members(excluding: me) == Array(contacts.reversed()))
        #expect(summary.club?.team == [me])
        #expect(await access.direct.writes == ["chat-club-create"])
    }

    @Test func invitationsRemainUntilTheShipAcceptsAnAnswer() async throws {
        let invites = try #require(state.phase.store?.invitations)
        let ship = try #require(invites.first { $0.club == nil })
        let club = try #require(invites.first { $0.club != nil })
        await access.direct.rejectNext()
        await #expect(throws: AeroError.self) { try await messages.respond(ship, accept: true) }
        #expect(state.phase.store?.invitations.count == 2)
        try await messages.respond(ship, accept: true)
        try await messages.respond(club, accept: false)
        #expect(state.phase.home?.summary(ship.id)?.status == .active)
        #expect(state.phase.home?.summary(club.id) == nil)
        #expect(state.phase.store?.invitations.isEmpty == true)
    }

    @Test func coalescesWritChangesAndTracksOutgoingStatusUntilRemoval() async throws {
        let dm = messages.conversation(robin)
        await dm.enter()
        let ship = try #require(Ship(DMFixture.robin))
        let id = try #require(WritID(DMFixture.robin + "/154"))
        var batch = GroupsBatch()
        batch.append(.chat(.status(ship, .outgoingPending)))
        for _ in 1...40 { batch.append(.chat(.writ(robin, id))) }
        #expect(batch.writs[robin]?.count == 1)
        state.apply(batch)
        messages.receive(batch)
        await messages.syncing?.value
        #expect(state.phase.home?.summary(robin)?.status == .outgoingPending)
        var removal = GroupsBatch()
        removal.append(.chat(.status(ship, nil)))
        state.apply(removal)
        messages.receive(removal)
        #expect(state.phase.home?.summary(robin) == nil)
        #expect(state.phase.home?.activity.dms[robin] == nil)
    }

    @Test func repliesAndReactionsRoundTripThroughBothChatMarks() async throws {
        for id in [robin, sailing] {
            let dm = messages.conversation(id)
            await dm.enter()
            let last = try #require(dm.letters.last)
            await dm.react(":heart:", to: last)
            #expect(dm.letters.last?.message?.reactions.isEmpty == true)
            await dm.react("🔥", to: last)
            #expect(dm.letters.last?.message?.reactions.first?.emoji == "🔥")
            await dm.react(nil, to: last)
            #expect(dm.letters.last?.message?.reactions.isEmpty == true)
            dm.setDraft("Main", parent: nil)
            dm.setDraft("See you there", parent: last.id)
            let sent = await dm.send("See you there", parent: last.id)
            #expect(sent)
            #expect(dm.draft(nil) == "Main")
            #expect(dm.draft(last.id).isEmpty)
            let reply = try #require(dm.letters.last?.replies.last)
            #expect(reply.parent == last.id)
            #expect(reply.id.author == me)
            await dm.react("♥", to: reply)
            #expect(dm.letters.last?.replies.last?.message?.reactions.first?.emoji == "♥")
            await dm.delete(reply)
            let deleted = try #require(dm.letters.last?.replies.last)
            #expect(deleted.id == reply.id)
            #expect(deleted.message == nil)
            await dm.delete(last)
            #expect(dm.letters.last?.message != nil)
        }
        let writes = await access.direct.writes
        #expect(writes == Array(repeating: "chat-dm-action-2", count: 5) + Array(repeating: "chat-club-action-2", count: 5))
    }

    @Test func v4ChangeReloadsAnOlderReplyAndTheInboxHead() async throws {
        let dm = messages.conversation(robin)
        await dm.enter()
        let parent = try #require(dm.letters.first { !$0.replies.isEmpty })
        let target = try #require(parent.replies.last)
        let action = try #require(DMWrite.react(robin, post: parent.id, reply: target.id, emoji: "👍", ship: me))
        try await access.direct.record(action.mark, action.json)
        let raw = """
        {"whom":"\(robin.whom)","id":"\(parent.id.wire)","response":{
            "reply":{"id":"\(target.id.wire)","delta":{"add-react":{"author":"~zod","react":"👍"}}}}}
        """
        let event = try #require(GroupsFeed.chat.event(try JSONValue.parse(Data(raw.utf8))))
        var batch = GroupsBatch()
        batch.append(event)
        messages.receive(batch)
        await messages.syncing?.value
        let updated = try #require(dm.letters.first { $0.id == parent.id })
        #expect(updated.replies.last?.message?.reactions.first?.emoji == "👍")
        #expect(state.phase.home?.summary(robin)?.head?.id == PostID("104"))
    }

    @Test(arguments: [false, true])
    func aChangeToAnEarlierMessageSurvivesAnInterruptedRefresh(failed: Bool) async throws {
        await access.direct.limitPages(to: 2)
        let dm = messages.conversation(robin)
        await dm.enter()
        await dm.older()
        #expect(dm.letters.map(\.key.digits) == ["101", "102", "103", "104"])
        let early = try #require(dm.letters.first { $0.key == PostID("102") })
        let action = try #require(DMWrite.react(robin, post: early.id, reply: nil, emoji: "👍", ship: me))
        try await access.direct.record(action.mark, action.json)
        await access.direct.onNextRead {
            if failed { throw AeroError.http(status: 503, body: "") }
            await dm.refresh()
        }
        var batch = GroupsBatch()
        batch.append(.chat(.writ(robin, early.id)))
        messages.receive(batch)
        await messages.syncing?.value
        await dm.refresh()
        let updated = try #require(dm.letters.first { $0.id == early.id })
        #expect(updated.message?.reactions.first?.emoji == "👍")
    }

    @Test func aPreviewThatCouldNotBeReadIsReadWithTheNextEvents() async throws {
        let sent = GroupsFixture.now
        let id = WritID.generate(author: me, sent: sent)
        let content = try #require(GroupsWrites.story(from: "Fresh"))
        let write = DMWrite.send(robin, id: id, content: content, sent: sent, parent: nil)
        try await access.direct.record(write.mark, write.json)
        await access.direct.onNextRead { throw AeroError.http(status: 503, body: "") }
        var batch = GroupsBatch()
        batch.append(.chat(.writ(robin, id)))
        messages.receive(batch)
        await messages.syncing?.value
        #expect(state.phase.home?.summary(robin)?.preview(names: GroupsNames(), me: me) != "You: Fresh")
        messages.receive(GroupsBatch())
        await messages.syncing?.value
        #expect(state.phase.home?.summary(robin)?.preview(names: GroupsNames(), me: me) == "You: Fresh")
    }

    @Test func pagedHistoryUsesLocalKeysAndKeepsEarlierMessagesOnRefresh() throws {
        func page(_ time: String, older: String? = nil) throws -> DMPage {
            let json = """
            {"writs":{"\(time)":{"seal":{"id":"~nec/1.\(time)","time":"\(time)"},
              "essay":{"author":"~nec","sent":2000,"content":[{"inline":["OK"]}]}}},
              "older":\(older.map { "\"\($0)\"" } ?? "null")}
            """
            return try DMWire.page(JSONValue.parse(Data(json.utf8)))
        }
        let latest = try page("200", older: "100")
        var thread = DMThread(id: robin)
        thread.merge(latest, request: .newest)
        let older = try #require(thread.older)
        thread.merge(try page("100"), request: .older(older))
        thread.merge(latest, request: .newest)
        #expect(thread.older == nil)
        #expect(thread.ordered.map(\.id.wire) == ["~nec/1.100", "~nec/1.200"])
    }
}
#endif
