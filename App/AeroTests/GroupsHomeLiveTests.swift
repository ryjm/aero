import AeroKit
import Foundation
import Observation
import Testing
@testable import Aero

@MainActor
final class GroupsChanges {
    private(set) var count = 0
    private let observe: @MainActor () -> Void

    init(_ observe: @escaping @MainActor () -> Void) {
        self.observe = observe
        track()
    }

    private func track() {
        withObservationTracking {
            observe()
        } onChange: { [weak self] in
            MainActor.assumeIsolated {
                self?.count += 1
                self?.track()
            }
        }
    }
}

#if DEBUG
@MainActor @Test func liveActivityTouchesOnlyItsChannelAndParent() throws {
    let home = GroupsHome(
        list: try GroupsWire.groups(GroupsFixture.groups),
        activity: try GroupsWire.activity(GroupsFixture.activity(.home)),
        heads: try GroupsWire.heads(GroupsFixture.heads), dms: []
    )
    let store = GroupsHomeStore(home)
    let flag = try #require(GroupFlag(GroupsFixture.tidepool))
    let nest = try #require(ChannelNest(GroupsFixture.workshop))
    let other = try #require(ChannelNest(GroupsThreadFixture.notices))
    let row = GroupsChanges { _ = store.channels[nest]?.value }
    let untouched = GroupsChanges { _ = store.channels[other]?.value }
    let group = GroupsChanges { _ = store.groups[flag]?.value }
    let order = GroupsChanges { _ = store.order }
    let point = try #require(PostID("123"))
    let entry = ActivityEntry(unread: Unread(count: 10, notify: true), recency: GroupsFixture.now, oldestUnread: point)
    let summary = ActivityChange.summary(.channel(nest), entry)
    store.apply([.added(.channel(nest), GroupsFixture.now), summary, summary], posts: [:])
    store.apply([summary], posts: [:])
    #expect(store.snapshot.activity.channels[nest] == entry)
    #expect(store.channels[nest]?.value.entry?.oldestUnread == point)
    #expect(store.snapshot.group(flag)?.unread.count == 13)
    #expect(store.snapshot.group(flag)?.lastActivity == GroupsFixture.now)
    #expect(row.count == 1)
    #expect(group.count == 1)
    #expect(order.count == 0)
    #expect(untouched.count == 0)

    let read = ActivityEntry(unread: .zero, recency: GroupsFixture.now)
    let later = GroupsFixture.now.addingTimeInterval(1)
    store.apply([.summary(.group(flag), read), .summary(.channel(nest), read), .added(.group(flag), later)], posts: [:])
    #expect(store.snapshot.group(flag)?.lastActivity == later)
    #expect(store.snapshot.group(flag)?.unread == .zero)
    #expect(store.snapshot.activity.channels[nest]?.oldestUnread == nil)
    store.apply([.removed(.channel(nest))], posts: [:])
    #expect(store.channels[nest]?.value.entry == nil)
    #expect(untouched.count == 0)
}

@MainActor @Test func newActivityReordersHomeWithoutFetchingTheChannel() throws {
    let home = GroupsHome(
        list: try GroupsWire.groups(GroupsFixture.groups),
        activity: try GroupsWire.activity(GroupsFixture.activity(.home)),
        heads: try GroupsWire.heads(GroupsFixture.heads), dms: []
    )
    let store = GroupsHomeStore(home)
    let group = try #require(home.groups.last { !$0.channels.isEmpty })
    let nest = try #require(group.channels.keys.first)
    let order = GroupsChanges { _ = store.order }
    let count = store.snapshot.activity.channels[nest]?.unread.count ?? 0
    store.apply([.added(.channel(nest), GroupsFixture.now)], posts: [:])
    #expect(store.snapshot.activity.channels[nest]?.unread.count == count)
    #expect(store.order.first == group.flag)
    #expect(store.lit.first == group.flag)
    #expect(order.count == 1)
}

@MainActor @Test func clearingUnreadMovesTheGroupAfterReleaseWithoutChangingRecentShortcuts() async throws {
    let state = GroupsState(client: GroupsClient(GroupsStageAccess(scene: .home)))
    state.groupSort = .unread
    await state.load()
    let home = try #require(state.phase.store)
    let tidepool = try #require(GroupFlag(GroupsFixture.tidepool))
    let recent = home.lit
    #expect(home.order.first == tidepool)
    home.setPressed(tidepool, true)
    let read = ActivityEntry(unread: .zero, recency: home.snapshot.group(tidepool)?.lastActivity)
    home.apply([.summary(.group(tidepool), read)], posts: [:])
    #expect(home.groups[tidepool]?.value.unread == .zero)
    #expect(home.order.first == tidepool)
    home.setPressed(tidepool, false)
    #expect(home.order.prefix(4).map(\.name.value) == ["night-market", "patterns", "sailing", "tidepool"])
    #expect(home.lit == recent)

    state.groupSort = .name
    let names = home.order
    #expect(names.first?.name.value == "hoon-school")
    let lighthouse = try #require(GroupFlag(GroupsFixture.lighthouse))
    home.apply([.added(.group(lighthouse), GroupsFixture.now)], posts: [:])
    #expect(home.order == names)
    #expect(home.lit.first == lighthouse)
    try await state.reloadGroups()
    #expect(state.phase.store?.order == names)
    state.groupSort = .recent
    #expect(state.phase.store?.order.first == lighthouse)
}

@MainActor @Test func aPressHoldsHomeOrderWhileTheOtherChannelUpdates() throws {
    let home = GroupsHome(
        list: try GroupsWire.groups(GroupsFixture.groups),
        activity: try GroupsWire.activity(GroupsFixture.activity(.home)),
        heads: try GroupsWire.heads(GroupsFixture.heads), dms: []
    )
    let store = GroupsHomeStore(home)
    let pressed = try #require(store.order.first)
    let group = try #require(home.groups.last)
    let nest = try #require(group.channels.keys.first)
    let workshop = try #require(ChannelNest(GroupsFixture.workshop))
    let untouched = GroupsChanges { _ = store.channels[workshop]?.value }
    let changes = GroupsChanges { _ = store.channels[nest]?.value }
    let moved = GroupsChanges { _ = store.order }
    let line = GroupsThreadFixture.Line(minutes: 0, author: GroupsThreadFixture.nocsyx, content: [GroupsThreadFixture.text("new preview")])
    let page = try GroupsPostsWire.page(GroupsThreadFixture.page([line], kind: "/chat", older: nil))
    let post = try #require(page.posts.first)
    let entry = ActivityEntry(unread: Unread(count: 7, notify: true), recency: GroupsFixture.now)
    store.setPressed(pressed, true)
    store.apply([.summary(.channel(nest), entry)], posts: [nest: [.upsertPost(post)]])
    let preview = try #require(store.channels[nest]?.value.head?.preview)
    #expect(Story.plain(preview) == "new preview")
    #expect(store.channels[nest]?.value.entry == entry)
    #expect(changes.count == 1)
    #expect(store.order.first == pressed)
    #expect(store.lit.first == pressed)
    #expect(moved.count == 0)
    store.setPressed(pressed, false)
    #expect(store.order.first == group.flag)
    #expect(store.lit.first == group.flag)
    #expect(moved.count == 1)
    #expect(untouched.count == 0)
}
#endif
