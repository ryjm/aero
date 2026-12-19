import AeroKit
import Foundation
import SwiftUI
import Testing
@testable import Aero

private let roomsNow = Date(timeIntervalSince1970: 1_795_545_600)
private let day: TimeInterval = 86_400

private struct Door {
    let nest: String
    var readers: [String] = []
    var daysOld: Double? = 0.01
}

private func roomsGroup(_ sections: [(title: String, doors: [Door])]) throws -> (GroupSummary, GroupsHeads) {
    var channels: [ChannelNest: GroupChannel] = [:]
    var groupSections: [GroupSection] = []
    var heads = GroupsHeads()
    for (index, section) in sections.enumerated() {
        var nests: [ChannelNest] = []
        for door in section.doors {
            let nest = try #require(ChannelNest(door.nest))
            nests.append(nest)
            channels[nest] = GroupChannel(
                nest: nest,
                meta: GroupMeta(title: nest.name.value, description: "", image: nil, cover: nil),
                readers: door.readers
            )
            if let days = door.daysOld {
                heads.channels[nest] = ChannelHead(preview: [.inline([.text("hello")])], author: Ship("~zod"), recency: roomsNow.addingTimeInterval(-days * day))
            }
        }
        groupSections.append(GroupSection(
            id: "s\(index)",
            meta: GroupMeta(title: section.title, description: "", image: nil, cover: nil),
            channels: nests
        ))
    }
    let group = GroupSummary(
        flag: try #require(GroupFlag("~zod/rooms")),
        meta: GroupMeta(title: "Rooms", description: "", image: nil, cover: nil),
        memberCount: 3,
        sections: groupSections,
        channels: channels,
        droppedChannels: 0
    )
    return (group, heads)
}

private func arrange(_ sections: [(title: String, doors: [Door])], activity: GroupsActivity = GroupsActivity()) throws -> [RoomBand] {
    let (group, heads) = try roomsGroup(sections)
    return ChannelRooms.arrange(group: group, activity: activity, heads: heads, now: roomsNow)
}

private func names(_ band: RoomBand?) -> [String] {
    band?.channels.map(\.channel.nest.name.value) ?? []
}

private func band(_ bands: [RoomBand], _ depth: RoomDepth) -> RoomBand? {
    bands.first { $0.depth == depth }
}

private func room(_ name: String, unread: Bool = true) throws -> RoomChannel {
    let nest = try #require(ChannelNest("chat/~zod/\(name)"))
    let meta = GroupMeta(title: name, description: "", image: nil, cover: nil)
    return RoomChannel(
        channel: GroupChannel(nest: nest, meta: meta, readers: []), section: "", depth: .commons,
        unread: unread ? Unread(count: 1, notify: false) : .zero, head: nil, activity: nil
    )
}

@Test func nextUnreadSearchesAfterTheOpenRoomThenWrapsBeforeLeavingTheGroup() throws {
    let group = try #require(GroupFlag("~zod/home"))
    let other = try #require(GroupFlag("~zod/other"))
    let first = try room("porch")
    let open = try room("hall")
    let last = try room("garden")
    let groups = [group, other]
    let channels = [first, open, try room("read", unread: false), last]
    func rooms(_ flag: GroupFlag) -> [RoomChannel] {
        #expect(flag == group)
        return channels
    }
    let thread = GroupsSelection(group: group, channel: open.id, thread: PostID("1"))
    let end = GroupsSelection(group: group, channel: last.id)
    #expect(ChannelRooms.nextUnread(in: groups, from: thread, rooms: rooms) == end)
    #expect(ChannelRooms.nextUnread(in: groups, from: end, rooms: rooms) == GroupsSelection(group: group, channel: first.id))
}

@Test func nextUnreadStartsAfterTheCurrentGroupAndWrapsInListOrder() throws {
    let first = try #require(GroupFlag("~zod/west"))
    let middle = try #require(GroupFlag("~zod/east"))
    let last = try #require(GroupFlag("~zod/south"))
    let west = try room("west")
    let east = try room("east")
    let south = try room("south")
    let groups = [first, middle, last]
    let channels = [first: [west], middle: [east], last: [try room("read", unread: false), south]]
    func rooms(_ flag: GroupFlag) -> [RoomChannel] { channels[flag] ?? [] }
    let start = GroupsSelection(group: first, channel: west.id)
    let end = GroupsSelection(group: last, channel: south.id)
    let current = GroupsSelection(group: middle, channel: east.id)
    #expect(ChannelRooms.nextUnread(in: groups, from: current, rooms: rooms) == end)
    #expect(ChannelRooms.nextUnread(in: groups, from: end, rooms: rooms) == start)
    #expect(ChannelRooms.nextUnread(in: groups, from: GroupsSelection(), rooms: rooms) == start)
}

@Test func nextUnreadSkipsTheCurrentChannelAndReturnsNilWhenCaughtUp() throws {
    let group = try #require(GroupFlag("~zod/home"))
    let open = try room("hall")
    let read = try room("porch", unread: false)
    let current = GroupsSelection(group: group, channel: open.id)
    #expect(ChannelRooms.nextUnread(in: [group], from: current, rooms: { _ in [open, read] }) == nil)
    #expect(ChannelRooms.nextUnread(in: [group], from: GroupsSelection(), rooms: { _ in [read] }) == nil)
    #expect(ChannelRooms.nextUnread(in: [], from: GroupsSelection(), rooms: { _ in [open] }) == nil)
}

@MainActor @Test func nextUnreadUsesLiveChannelCountsAndTheSelectedSort() throws {
    let (group, heads) = try roomsGroup([("Main", [
        Door(nest: "chat/~zod/porch", daysOld: 2), Door(nest: "chat/~zod/garden", daysOld: 1),
    ])])
    let list = GroupList(groups: [group], skipped: 0)
    let home = GroupsHomeStore(GroupsHome(list: list, activity: nil, heads: heads, dms: []))
    let porch = try #require(ChannelNest("chat/~zod/porch"))
    let garden = try #require(ChannelNest("chat/~zod/garden"))
    let current = GroupsSelection(group: group.flag)
    let unread = ActivityEntry(unread: Unread(count: 1, notify: false), recency: nil)
    #expect(!home.hasUnread(excluding: nil))
    home.apply([.summary(.channel(porch), unread), .summary(.channel(garden), unread)], posts: [:])
    #expect(home.hasUnread(excluding: porch))
    #expect(home.nextUnread(from: current, sort: nil, now: roomsNow)?.channel == porch)
    #expect(home.nextUnread(from: current, sort: .name, now: roomsNow)?.channel == garden)
    #expect(home.nextUnread(from: current, sort: .recent, now: roomsNow)?.channel == garden)
    home.apply([.removed(.channel(garden))], posts: [:])
    #expect(!home.hasUnread(excluding: porch))
    #expect(home.nextUnread(from: current, sort: .unread, now: roomsNow)?.channel == porch)
}

@Test func arrivalUsesTheDestinationTintAndFallbackNames() throws {
    let nest = try #require(ChannelNest("chat/~zod/general"))
    let list = try GroupsWire.groups(.object([
        "~zod/market": .object([
            "meta": .object(["title": .string(""), "image": .string("#345678")]),
            "channels": .object([nest.wire: .object(["meta": .object(["title": .string("")])])]),
        ]),
    ]))
    var activity = GroupsActivity()
    activity.channels[nest] = ActivityEntry(unread: Unread(count: 127, notify: false), recency: nil)
    let home = GroupsHome(list: list, activity: activity, heads: nil, dms: [])
    let start = GroupsSelection(group: GroupFlag("~zod/rooms"))
    let end = GroupsSelection(group: GroupFlag("~zod/market"), channel: nest)
    let hop = try #require(ChannelArrival(from: start, to: end, in: home, after: nil))
    let color = try #require(DocketColor(hex: "#345678"))
    #expect(hop.changedGroup)
    #expect(hop.groupImage == .color(color))
    #expect(hop.announcement == "Now in #general, market, 127 new")
}

@Test func arrivalAnnouncementOmitsZeroAndKeepsOneChannelPrefix() {
    let announcement = ChannelArrival.announcement(channel: "#General", group: "Night Market", unreadCount: 0)
    #expect(announcement == "Now in #General, Night Market")
}

#if DEBUG
@MainActor private func arrivalStore() throws -> GroupsHomeStore {
    GroupsHomeStore(GroupsHome(
        list: try GroupsWire.groups(GroupsFixture.groups),
        activity: try GroupsWire.activity(GroupsFixture.activity(.home)),
        heads: try GroupsWire.heads(GroupsFixture.heads), dms: []
    ))
}

@MainActor @Test func arrivalKeepsTheGroupAndCapturesUnreadBeforeEntry() throws {
    let store = try arrivalStore()
    let start = GroupsSelection(group: GroupFlag(GroupsFixture.tidepool), channel: ChannelNest(GroupsThreadFixture.notices))
    let hop = try #require(store.nextUnread(from: start, sort: nil, now: roomsNow))
    #expect(!hop.changedGroup)
    #expect(hop.group == start.group)
    #expect(hop.groupTitle == "Tidepool")
    #expect(hop.channel == ChannelNest(GroupsFixture.workshop))
    #expect(hop.channelTitle == "Workshop")
    let channel = try #require(hop.channel)
    store.apply([.removed(.channel(channel))], posts: [:])
    #expect(hop.unreadCount == 9)
    #expect(hop.announcement == "Now in #Workshop, Tidepool, 9 new")
    #expect(ChannelArrival(from: start, to: hop.selection, in: store.snapshot, after: hop) == nil)
}

@MainActor @Test func arrivalDistinguishesIdenticallyNamedChannelsAcrossGroups() throws {
    let store = try arrivalStore()
    let start = GroupsSelection(
        group: GroupFlag("~hastuc-dibtux/night-market"),
        channel: ChannelNest("chat/~hastuc-dibtux/general"), thread: PostID("1")
    )
    let hop = try #require(store.nextUnread(from: start, sort: nil, now: roomsNow))
    #expect(hop.changedGroup)
    #expect(hop.group == GroupFlag("~master-littel-wolfur/patterns"))
    #expect(hop.groupTitle == "Pattern Language Circle")
    #expect(hop.channel == ChannelNest("chat/~master-littel-wolfur/general"))
    #expect(hop.channelTitle == "General")
    #expect(hop.unreadCount == 3)
    #expect(hop.announcement == "Now in #General, Pattern Language Circle, 3 new")
    #expect(hop.selection.thread == nil)
    let mismatch = GroupsSelection(group: start.group, channel: hop.channel)
    #expect(ChannelArrival(from: start, to: mismatch, in: store.snapshot, after: nil) == nil)
}

@MainActor @Test func successiveArrivalsIncreaseEvenWhenWrappingToTheSameChannel() throws {
    let store = try arrivalStore()
    var hops: [ChannelArrival] = []
    for _ in 0..<4 {
        let current = hops.last?.selection ?? GroupsSelection()
        let next = try #require(store.nextUnread(from: current, sort: nil, now: roomsNow, after: hops.last))
        hops.append(next)
    }
    #expect(hops.map(\.id) == [1, 2, 3, 4])
    #expect(hops.map(\.channelTitle) == ["Notices", "Workshop", "Screens", "Notices"])
}
#endif

@MainActor @Test func channelSortsSpanRoomsAndUseLiveHeadsAndUnreadChanges() throws {
    let (group, heads) = try roomsGroup([
        ("Welcome", [Door(nest: "chat/~zod/porch", daysOld: 2)]),
        ("Work", [
            Door(nest: "chat/~zod/workshop", daysOld: 1),
            Door(nest: "chat/~zod/archive", readers: ["admin"], daysOld: nil),
        ]),
    ])
    let archive = try #require(ChannelNest("chat/~zod/archive"))
    let porch = try #require(ChannelNest("chat/~zod/porch"))
    var activity = GroupsActivity()
    let unread = ActivityEntry(unread: Unread(count: 2, notify: false), recency: nil)
    activity.channels[archive] = unread
    let bands = ChannelRooms.arrange(group: group, activity: activity, heads: heads, now: roomsNow)
    let home = GroupsHomeStore(GroupsHome(list: GroupList(groups: [group], skipped: 0), activity: activity, heads: heads, dms: []))
    func order(_ sort: GroupsSort) -> [String] {
        let rows = ChannelRooms.ordered(bands, by: sort, home: home)
        let restricted = rows.first { $0.id == archive }
        #expect(restricted?.depth == .quiet)
        #expect(restricted?.preview == nil)
        #expect(rows.first { $0.id == porch }?.depth == .entrance)
        #expect(rows.first { $0.id.name.value == "workshop" }?.preview == "hello")
        return rows.map(\.id.name.value)
    }
    #expect(order(.recent) == ["workshop", "porch", "archive"])
    #expect(order(.unread) == ["archive", "workshop", "porch"])
    #expect(order(.name) == ["archive", "porch", "workshop"])
    home.apply([.added(.channel(porch), roomsNow)], posts: [:])
    #expect(order(.recent) == ["porch", "workshop", "archive"])
    #expect(order(.unread) == ["archive", "porch", "workshop"])
    home.apply([.removed(.channel(archive))], posts: [:])
    #expect(order(.unread) == ["porch", "workshop", "archive"])
    #expect(order(.name) == ["archive", "porch", "workshop"])
    let message = Message(
        id: try #require(PostID("1")), author: Author(ship: try #require(Ship("~zod"))),
        sent: roomsNow.addingTimeInterval(1), content: [.inline([.text("Update")])], reactions: []
    )
    let post = Post(message: message, kind: .chat, title: nil, cover: nil, replies: .empty, thread: [])
    home.apply([], posts: [archive: [.upsertPost(post)]])
    #expect(order(.recent) == ["archive", "porch", "workshop"])
    #expect(order(.unread) == ["archive", "porch", "workshop"])
}

@Test func restrictedChannelsAreQuietRooms() throws {
    let bands = try arrange([("Main", [Door(nest: "chat/~zod/open"), Door(nest: "chat/~zod/council", readers: ["admin"])])])
    #expect(names(band(bands, .quiet)) == ["council"])
    #expect(names(band(bands, .commons)) == ["open"])
    #expect(band(bands, .quiet)?.channels.first?.restricted == true)
}

@Test func channelsSilentForMoreThirtyDaysAreQuietRooms() throws {
    let bands = try arrange([("Main", [
        Door(nest: "chat/~zod/fresh", daysOld: 29),
        Door(nest: "chat/~zod/stale", daysOld: 31),
    ])])
    #expect(names(band(bands, .commons)) == ["fresh"])
    #expect(names(band(bands, .quiet)) == ["stale"])
}

@Test func headlessChannelsAreQuietOnlyWhenOthersHaveHeads() throws {
    let mixed = try arrange([("Main", [Door(nest: "chat/~zod/lively"), Door(nest: "chat/~zod/empty", daysOld: nil)])])
    #expect(names(band(mixed, .quiet)) == ["empty"])
    let silent = try arrange([("Main", [Door(nest: "chat/~zod/a", daysOld: nil), Door(nest: "chat/~zod/b", daysOld: nil)])])
    #expect(silent.map(\.depth) == [.commons])
    #expect(names(silent.first) == ["a", "b"])
}

@Test func theFirstSectionWithChannelsIsTheEntrance() throws {
    let bands = try arrange([
        ("Empty", []),
        ("Welcome", [Door(nest: "diary/~zod/notices"), Door(nest: "chat/~zod/porch")]),
        ("Making", [Door(nest: "chat/~zod/workshop"), Door(nest: "heap/~zod/screens")]),
        ("Back", [Door(nest: "chat/~zod/tea"), Door(nest: "chat/~zod/garden", readers: ["admin"])]),
    ])
    #expect(bands.map(\.depth) == [.entrance, .commons, .quiet])
    #expect(names(band(bands, .entrance)) == ["notices", "porch"])
    #expect(names(band(bands, .commons)) == ["workshop", "screens", "tea"])
    #expect(band(bands, .commons)?.channels.map(\.section) == ["Making", "Making", "Back"])
    #expect(band(bands, .commons)?.sections.map(\.title) == ["Making", "Back"])
    #expect(band(bands, .commons)?.showsSectionTitles == true)
    #expect(names(band(bands, .quiet)) == ["garden"])
    #expect(bands.map(\.title) == ["Entrance", "Commons", "Quiet Rooms"])
}

@Test func oneSectionPutsItsNotebooksAtTheEntranceBesideOtherKinds() throws {
    let bands = try arrange([("Sectionless", [
        Door(nest: "chat/~zod/general"),
        Door(nest: "diary/~zod/notices"),
        Door(nest: "heap/~zod/pictures"),
    ])])
    #expect(bands.map(\.depth) == [.entrance, .commons])
    #expect(names(band(bands, .entrance)) == ["notices"])
    #expect(names(band(bands, .commons)) == ["general", "pictures"])
    #expect(band(bands, .commons)?.showsSectionTitles == false)
}

@Test func oneSectionOfOnlyNotebooksIsTheCommons() throws {
    let bands = try arrange([("Sectionless", [Door(nest: "diary/~zod/one"), Door(nest: "diary/~zod/two")])])
    #expect(bands.map(\.depth) == [.commons])
    #expect(bands.first?.title == nil)
}

@Test func aSingleBandIsUntitledAndEmptyBandsAreOmitted() throws {
    let quiet = try arrange([("Old", [
        Door(nest: "chat/~zod/locked", readers: ["admin"]),
        Door(nest: "diary/~zod/archive", daysOld: 60),
    ])])
    #expect(quiet.map(\.depth) == [.quiet])
    #expect(quiet.first?.title == nil)
    #expect(names(quiet.first) == ["locked", "archive"])
}

@Test func roomsCarryUnreadsAndHeads() throws {
    let nest = try #require(ChannelNest("chat/~zod/busy"))
    var activity = GroupsActivity()
    activity.channels[nest] = ActivityEntry(unread: Unread(count: 4, notify: true), recency: roomsNow)
    let bands = try arrange([("Main", [Door(nest: "chat/~zod/busy"), Door(nest: "chat/~zod/calm")])], activity: activity)
    let busy = try #require(bands.first?.channels.first)
    #expect(busy.unread == Unread(count: 4, notify: true))
    let preview = try #require(busy.head?.preview)
    #expect(Story.plain(preview) == "hello")
    #expect(bands.first?.channels.last?.unread == .zero)
}

@MainActor
@Test func roomsReadTitleKindUnreadAndTime() throws {
    let nest = try #require(ChannelNest("diary/~zod/notices"))
    var activity = GroupsActivity()
    activity.channels[nest] = ActivityEntry(unread: Unread(count: 2, notify: false), recency: nil)
    let bands = try arrange([("Main", [Door(nest: "diary/~zod/notices", readers: ["admin"], daysOld: 2)])], activity: activity)
    let room = try #require(bands.first?.channels.first)
    let spoken = ChannelRooms.spoken(room, now: roomsNow)
    #expect(spoken.hasPrefix("notices, Notebook, 2 unread"))
    #expect(spoken.contains("restricted"))
    #expect(spoken.contains(try #require(GroupsTime.spoken(room.recency, now: roomsNow))))
}

private func capturedGroups() throws -> JSONValue {
    let data = try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures/Groups/groups-master.json"))
    return try JSONValue.parse(data)
}

@Test func theCapturedShipIsOneCommons() throws {
    let group = try #require(try GroupsWire.groups(try capturedGroups()).groups.first)
    let bands = ChannelRooms.arrange(group: group, activity: GroupsActivity(), heads: GroupsHeads(), now: roomsNow)
    #expect(bands.map(\.depth) == [.commons])
    #expect(bands.first?.title == nil)
    #expect(bands.first?.channels.map(\.channel.meta.title) == ["General"])
    #expect(bands.first?.showsSectionTitles == false)
}

#if DEBUG
@MainActor
@Test func tidepoolHasAllThreeBands() async throws {
    let home = try await GroupsClient(GroupsStageAccess(scene: .group)).home()
    let tidepool = try #require(home.groups.first { $0.meta.title == "Tidepool" })
    let bands = ChannelRooms.arrange(group: tidepool, activity: home.activity, heads: home.heads, now: GroupsFixture.now)
    #expect(bands.map(\.depth) == [.entrance, .commons, .quiet])
    #expect(bands.flatMap(\.channels).contains { $0.restricted })
    #expect(bands.flatMap(\.channels).contains { $0.unread.tone == .notify })
}

@MainActor
@Test func theQuietSceneShowsOnlyQuietRooms() async throws {
    let home = try await GroupsClient(GroupsStageAccess(scene: .quiet)).home()
    let flag = try #require(GroupsStage.selection(.quiet).group)
    let group = try #require(home.group(flag))
    let bands = ChannelRooms.arrange(group: group, activity: home.activity, heads: home.heads, now: GroupsFixture.now)
    #expect(bands.map(\.depth) == [.quiet])
}

@MainActor
@Test func theChannelSceneSelectsTidepoolsBusiestCommonsChannel() async throws {
    let home = try await GroupsClient(GroupsStageAccess(scene: .channel)).home()
    let selection = GroupsStage.selection(.channel)
    let flag = try #require(selection.group)
    let group = try #require(home.group(flag))
    let commons = ChannelRooms.arrange(group: group, activity: home.activity, heads: home.heads, now: GroupsFixture.now)
        .first { $0.depth == .commons }
    let busiest = commons?.channels.max { $0.unread.count < $1.unread.count }
    #expect(selection.channel == busiest?.channel.nest)
    #expect(selection.channel != nil)
}
#endif

@Test func layoutFitsRailGroupAndDetailOrStacks() {
    #expect(GroupsLayout.choose(sizeClass: .regular, width: 669) == .split)
    #expect(GroupsLayout.choose(sizeClass: .regular, width: 744) == .split)
    #expect(GroupsLayout.choose(sizeClass: .regular, width: 600) == .stack)
    #expect(GroupsLayout.choose(sizeClass: .compact, width: 466) == .stack)
    #expect(GroupsLayout.choose(sizeClass: .regular, width: 466) == .stack)
    for total in [669.0, 744.0, 1024.0, 1366.0] {
        let group = GroupsLayout.groupWidth(total: total)
        #expect(group >= GroupsLayout.groupMin)
        #expect(group <= GroupsLayout.groupMax)
        #expect(GroupsLayout.detailWidth(total: total) >= GroupsLayout.detailMin)
    }
    #expect(GroupsLayout.groupWidth(total: 669) == 300)
    #expect(GroupsLayout.railWidth == 72)
}

@Test func selectionMapsToVisiblePagesInBothLayouts() throws {
    let flag = try #require(GroupFlag("~zod/rooms"))
    let nest = try #require(ChannelNest("chat/~zod/porch"))
    var selection = GroupsSelection()
    #expect(GroupsPages.visible(selection: selection, layout: .stack) == [.home])
    #expect(GroupsPages.visible(selection: selection, layout: .split) == [.rail, .home, .pickChannel])
    #expect(GroupsPages.visible(selection: selection, layout: .split, sidebarHidden: true) == [.home])
    selection.open(flag)
    #expect(GroupsPages.visible(selection: selection, layout: .stack) == [.group(flag)])
    #expect(GroupsPages.visible(selection: selection, layout: .split) == [.rail, .group(flag), .pickChannel])
    #expect(GroupsPages.visible(selection: selection, layout: .split, sidebarHidden: true) == [.group(flag)])
    selection.select(nest)
    #expect(GroupsPages.visible(selection: selection, layout: .stack) == [.channel(flag, nest)])
    #expect(GroupsPages.visible(selection: selection, layout: .split) == [.rail, .group(flag), .channel(flag, nest)])
    #expect(GroupsPages.visible(selection: selection, layout: .split, sidebarHidden: true) == [.channel(flag, nest)])
    let id = try #require(PostID("1"))
    selection.openThread(id)
    for layout in [GroupsLayout.stack, .split] {
        #expect(GroupsPages.visible(selection: selection, layout: layout, sidebarHidden: true) == [.replies(flag, nest, id)])
    }
    #expect(GroupsPages.visible(selection: GroupsSelection(group: nil, channel: nest, thread: nil), layout: .stack) == [.home])
}

@Test func backLeavesTheChannelThenTheGroup() throws {
    let flag = try #require(GroupFlag("~zod/rooms"))
    let nest = try #require(ChannelNest("chat/~zod/porch"))
    var selection = GroupsSelection()
    selection.open(flag)
    selection.select(nest)
    selection.back()
    #expect(selection == GroupsSelection(group: flag, channel: nil, thread: nil))
    selection.back()
    #expect(selection == GroupsSelection())
}

@Test func channelPagesFoldWithBackAndNextUnread() {
    #expect(GroupsToolbar(.channel, hosted: false).visible == [.back, .nextUnread, .openWeb])
    #expect(GroupsToolbar(.channel, hosted: true).visible == [.back, .appSwitcher, .nextUnread, .shellMenu])
}

@Test func groupHeaderIsOneRowAtDefaultSizes() {
    let layout = GroupHeaderLayout.choose(accessibility: false)
    #expect(layout.axis == .horizontal)
    #expect(layout.descriptionLines == 2)
}

@Test func groupHeaderStacksAndShowsTheFullDescriptionAtEveryAccessibilitySize() {
    let sizes = DynamicTypeSize.allCases.filter(\.isAccessibilitySize)
    #expect(sizes.count == 5)
    for size in sizes {
        let layout = GroupHeaderLayout.choose(accessibility: size.isAccessibilitySize)
        #expect(layout.axis == .vertical)
        #expect(layout.descriptionLines == nil)
    }
}
