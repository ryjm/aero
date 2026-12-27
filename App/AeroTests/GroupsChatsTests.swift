#if DEBUG
import AeroKit
import Foundation
import Testing
@testable import Aero

private func chatsHome() throws -> GroupsHome {
    GroupsHome(
        list: try GroupsWire.groups(GroupsFixture.groups),
        activity: try GroupsWire.activity(GroupsFixture.activity(.home)),
        heads: try GroupsWire.heads(GroupsFixture.heads),
        dms: GroupsFixture.dms.compactMap { Ship($0.ship) }
    )
}

@Test func chatInboxInterleavesOnlyChatsFromEveryGroupByLastMessage() throws {
    let home = try chatsHome()
    let rows = home.chatInbox
    #expect(Set(rows.map(\.group.flag)) == Set(home.groups.map(\.flag)))
    #expect(rows.map(\.id.wire) == [
        GroupsFixture.workshop,
        "chat/~hastuc-dibtux/general",
        "chat/~master-littel-wolfur/general",
        GroupsThreadFixture.porch,
        "chat/~sampel-palnet/general",
        "chat/~dister-littel-wolfur/garden",
        "chat/~palfun-foslup/general",
        "chat/~ritpub-sipsyl/general",
        "chat/~dister-littel-wolfur/tea",
        "chat/~nocsyx-lassul/keepers",
    ])
    let first = try #require(rows.first)
    #expect(first.group.displayTitle == "Tidepool")
    #expect(first.unread == Unread(count: 9, notify: true))
    let author = try #require(Ship("~sampel-palnet"))
    var names = GroupsNames(contacts: [author: ContactProfile(nickname: "Robin")])
    #expect(first.preview(names: names)?.hasPrefix("Robin: selection lives") == true)
    names.showNicknames = false
    #expect(first.preview(names: names)?.hasPrefix("~sampel-palnet: ") == true)
}

@Test func chatInboxBreaksTiesByTitleThenNestAndLeavesHeadlessChatsLast() throws {
    var home = try chatsHome()
    let empty = try #require(ChannelNest(GroupsFixture.workshop))
    let porch = try #require(ChannelNest(GroupsThreadFixture.porch))
    let head = try #require(home.heads.channels[empty])
    home.heads.channels = home.heads.channels.mapValues { _ in head }
    home.heads.channels[empty] = nil
    home.heads.channels[porch] = nil
    let rows = home.chatInbox
    #expect(rows.map(\.channel.displayTitle) == [
        "Garden", "General", "General", "General", "General",
        "General", "Keepers", "Tea Room", "Front Porch", "Workshop",
    ])
    let general = rows.filter { $0.channel.displayTitle == "General" }.map(\.id.wire)
    #expect(general == general.sorted())
    #expect(rows.last?.recency == nil)
    #expect(rows.last?.unread.count == 9)
    #expect(rows.last?.preview(names: GroupsNames()) == nil)
}

@Test func chatInboxUsesSentTimeAndOnlyFallsBackToRecencyForAMessage() throws {
    var home = try chatsHome()
    let json = #"""
    {"channels":[
      {"nest":"chat/~dister-littel-wolfur/workshop","recency":3000,
       "latest":{"essay":{"sent":1000,"author":{"ship":"~zod","nickname":"Beacon"},
       "content":[{"block":{"image":{"alt":"sunrise"}}}]}}},
      {"nest":"chat/~dister-littel-wolfur/porch","recency":2000,
       "latest":{"essay":{"author":"~nec","content":[{"inline":["Hi"]}]}}},
      {"nest":"chat/~dister-littel-wolfur/garden","recency":4000,"latest":null}
    ]}
    """#
    home.heads = try GroupsWire.heads(JSONValue.parse(Data(json.utf8)))
    let rows = home.chatInbox
    #expect(rows.prefix(2).map(\.id.wire) == [GroupsThreadFixture.porch, GroupsFixture.workshop])
    #expect(rows.dropFirst(2).allSatisfy { $0.recency == nil })
    let workshop = try #require(rows.first { $0.id.wire == GroupsFixture.workshop })
    #expect(workshop.preview(names: GroupsNames()) == "Beacon: Image: sunrise")
}

@MainActor @Test func chatInboxMovesOnANewPostAndUpdatesUnreadInPlace() throws {
    let home = try chatsHome()
    let store = GroupsHomeStore(home, sort: .name)
    let nest = try #require(ChannelNest("chat/~nocsyx-lassul/keepers"))
    let order = GroupsChanges { _ = store.inboxOrder }
    let other = try #require(ChannelNest(GroupsFixture.workshop))
    let untouched = GroupsChanges { _ = store.chatRow(other) }
    let changed = GroupsChanges { _ = store.chatRow(nest) }
    let entry = ActivityEntry(unread: Unread(count: 1, notify: false), recency: GroupsFixture.now)
    store.apply([.summary(.channel(nest), entry)], posts: [:])
    #expect(store.chatRow(nest)?.unread == entry.unread)
    #expect(order.count == 0)

    let line = GroupsThreadFixture.Line(minutes: 0, author: GroupsThreadFixture.nocsyx, content: [GroupsThreadFixture.text("Hello")])
    let page = try GroupsPostsWire.page(GroupsThreadFixture.page([line], kind: "/chat", older: nil))
    let post = try #require(page.posts.first)
    store.apply([], posts: [nest: [.upsertPost(post)]])
    #expect(store.inboxOrder.first == .room(nest))
    #expect(store.chatRow(nest)?.preview(names: GroupsNames()) == "~nocsyx-lassul: Hello")
    #expect(store.chatRow(nest)?.recency == GroupsFixture.now)
    #expect(order.count == 1)
    #expect(changed.count == 2)
    #expect(untouched.count == 0)

    store.apply([], posts: [nest: [.deletePost(post.id)]])
    #expect(store.inboxOrder.last == .room(nest))
    #expect(store.chatRow(nest)?.recency == nil)
}

@MainActor @Test func anAcceptedInvitationOpensOnlyWhereItWasAnswered() throws {
    let invited = try #require(DMID(whom: "~bud"))
    let other = try #require(DMID(whom: "~sampel-palnet"))
    let chats = GroupsSelection(chats: true)
    let opened = GroupsSelection(dm: invited, chats: true)
    #expect(GroupsScreen.accepted(invited, from: chats, now: chats) == opened)
    #expect(GroupsScreen.accepted(invited, from: chats, now: GroupsSelection(dm: invited, chats: true)) == opened)
    let elsewhere = GroupsSelection(dm: other, chats: true)
    #expect(GroupsScreen.accepted(invited, from: chats, now: elsewhere) == elsewhere)
}

@MainActor @Test func oneBackLeavesTheGroupWhoseOpenRoomWasDeleted() throws {
    let home = try chatsHome()
    let flag = try #require(GroupFlag(GroupsFixture.tidepool))
    let deleted = try #require(ChannelNest("chat/~zod/deleted"))
    let open = try #require(ChannelNest(GroupsFixture.workshop))
    let thread = try #require(PostID("1"))
    let gone = GroupsSelection(group: flag, channel: deleted, thread: thread)
    #expect(GroupsScreen.resolved(gone, in: home) == GroupsSelection(group: flag))
    #expect(GroupsScreen.stepBack(from: gone, in: home) == GroupsSelection())
    #expect(GroupsScreen.stepBack(from: GroupsSelection(group: flag, channel: open, thread: thread), in: home)
        == GroupsSelection(group: flag, channel: open))
}

@MainActor @Test func chatsStayInTheMiddleAndBackReturnsToChatsInOneColumn() throws {
    let home = try chatsHome()
    let flag = try #require(GroupFlag(GroupsFixture.tidepool))
    let nest = try #require(ChannelNest(GroupsFixture.workshop))
    var selection = GroupsSelection(group: flag, channel: nest, chats: true)
    #expect(GroupsPages.visible(selection: selection, layout: .split) == [.rail, .chats, .channel(flag, nest)])
    #expect(GroupsPages.visible(selection: selection, layout: .stack) == [.channel(flag, nest)])
    #expect(GroupsPages.visible(selection: selection, layout: .split, sidebarHidden: true) == [.channel(flag, nest)])
    let store = GroupsHomeStore(home)
    let next = try #require(store.nextUnread(from: selection, sort: nil, now: GroupsFixture.now))
    var afterNext = next.selection
    let dm = try #require(DMID(whom: "~sampel-palnet"))
    #expect(afterNext == GroupsSelection(dm: dm, chats: true))
    afterNext.back()
    #expect(afterNext == GroupsSelection(chats: true))
    var rail = selection
    rail.open(flag)
    #expect(rail == GroupsSelection(group: flag))
    selection.openThread(PostID("1"))
    selection.back()
    #expect(selection.channel == nest)
    selection.back()
    #expect(GroupsScreen.resolved(selection, in: home) == GroupsSelection(chats: true))
    #expect(GroupsPages.visible(selection: selection, layout: .stack) == [.chats])
    #expect(GroupsPages.visible(selection: selection, layout: .split, sidebarHidden: true) == [.chats])
    #expect(GroupsPages.visible(selection: selection, layout: .split) == [.rail, .chats, .pickChannel])
    selection.open(flag)
    #expect(selection == GroupsSelection(group: flag))
}
#endif
