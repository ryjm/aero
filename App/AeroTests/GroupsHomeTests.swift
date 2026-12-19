import AeroKit
import Foundation
import SwiftUI
import Testing
@testable import Aero

private let homeNow = Date(timeIntervalSince1970: 1_795_545_600)

private func summary(_ flag: String, _ title: String, minutes: Double?, unread: Unread = .zero) throws -> GroupSummary {
    var group = GroupSummary(
        flag: try #require(GroupFlag(flag)),
        meta: GroupMeta(title: title, description: "", image: nil, cover: nil),
        memberCount: 1,
        sections: [],
        channels: [:],
        droppedChannels: 0
    )
    group.unread = unread
    group.lastActivity = minutes.map { homeNow.addingTimeInterval(-$0 * 60) }
    return group
}

@Test func groupsAreOrderedMostRecentFirst() throws {
    let groups = [
        try summary("~zod/old", "Old", minutes: 600),
        try summary("~zod/never", "Never", minutes: nil),
        try summary("~zod/fresh", "Fresh", minutes: 1),
        try summary("~zod/mid", "Mid", minutes: 60),
        try summary("~zod/alpha", "Alpha", minutes: nil),
    ]
    #expect(GroupsHome.ordered(groups).map(\.flag.name.value) == ["fresh", "mid", "old", "alpha", "never"])
}

@Test func unreadFirstUsesRecencyNotCountAndNameBreaksTiesByFlag() throws {
    let one = Unread(count: 1, notify: false)
    let many = Unread(count: 20, notify: true)
    let groups = [
        try summary("~zod/zulu", "Room 2", minutes: 20, unread: many),
        try summary("~zod/ten", "Room 10", minutes: 5, unread: one),
        try summary("~zod/alpha", "Room 2", minutes: 20, unread: one),
        try summary("~zod/fresh", "Room 1", minutes: 1),
        try summary("~zod/never", "Room 3", minutes: nil, unread: one),
    ]
    let unread = groups.sorted(by: GroupsSort.unread.precedes)
    let names = groups.sorted(by: GroupsSort.name.precedes)
    #expect(unread.map(\.flag.name.value) == ["ten", "alpha", "zulu", "never", "fresh"])
    #expect(names.map(\.flag.name.value) == ["fresh", "alpha", "zulu", "never", "ten"])
}

@Test func homeOrdersGroupsByActivityAndHeads() throws {
    let list = GroupList(groups: [
        try summary("~zod/quiet", "Quiet", minutes: nil),
        try summary("~zod/busy", "Busy", minutes: nil),
    ], skipped: 0)
    var activity = GroupsActivity()
    let busy = try #require(GroupFlag("~zod/busy"))
    let quiet = try #require(GroupFlag("~zod/quiet"))
    activity.groups[busy] = ActivityEntry(unread: Unread(count: 2, notify: false), recency: homeNow)
    activity.groups[quiet] = ActivityEntry(unread: .zero, recency: homeNow.addingTimeInterval(-3600))
    let home = GroupsHome(list: list, activity: activity, heads: nil, dms: [])
    #expect(home.groups.map(\.flag) == [busy, quiet])
    #expect(home.groups.first?.unread.count == 2)
}

@Test func litNowNeedsAtLeastFourGroupsAndPicksTheThreeMostRecent() throws {
    let three = [
        try summary("~zod/a", "A", minutes: 5),
        try summary("~zod/b", "B", minutes: 1),
        try summary("~zod/c", "C", minutes: 10),
    ]
    #expect(GroupsHome.litNow(three).isEmpty)
    let four = three + [try summary("~zod/d", "D", minutes: 2)]
    #expect(GroupsHome.litNow(four).map(\.flag.name.value) == ["b", "d", "a"])
    let six = four + [try summary("~zod/e", "E", minutes: 600), try summary("~zod/f", "F", minutes: nil)]
    #expect(GroupsHome.litNow(six).map(\.flag.name.value) == ["b", "d", "a"])
    #expect(GroupsHome.litNow([]).isEmpty)
}

@Test func unreadsAreNotifyingQuietOrUnlit() {
    #expect(Unread(count: 3, notify: true).tone == .notify)
    #expect(Unread(count: 3, notify: false).tone == .quiet)
    #expect(Unread(count: 0, notify: true).tone == .unlit)
    #expect(Unread.zero.tone == .unlit)
    #expect(Unread(count: 3, notify: true).spoken == "3 unread, notifying")
    #expect(Unread(count: 1, notify: false).spoken == "1 unread")
    #expect(Unread.zero.spoken.isEmpty)
}

@Test func layoutStacksWhenCompactOrNarrowAndSplitsOtherwise() {
    #expect(GroupsLayout.choose(sizeClass: .compact, width: 466) == .stack)
    #expect(GroupsLayout.choose(sizeClass: .compact, width: 951) == .stack)
    #expect(GroupsLayout.choose(sizeClass: .regular, width: 600) == .stack)
    #expect(GroupsLayout.choose(sizeClass: .regular, width: 669) == .split)
    #expect(GroupsLayout.choose(sizeClass: nil, width: 1024) == .split)
    #expect(GroupsLayout.choose(sizeClass: nil, width: 0) == .stack)
}

@Test func splitColumnsKeepTheirMinimumWidths() {
    for total in [GroupsLayout.splitWidth, 669.0, 951.0, 1366.0] {
        let list = GroupsLayout.groupWidth(total: total)
        #expect(list >= 300)
        #expect(total - GroupsLayout.railWidth - GroupsLayout.dividers - list >= 260)
    }
}

@Test func stackedSortMenusFollowTheVisibleList() {
    for hosted in [true, false] {
        let home = GroupsToolbar(.home, layout: .stack, hosted: hosted, groupCount: 2, channelCount: 0)
        let group = GroupsToolbar(.group, layout: .stack, hosted: hosted, groupCount: 2, channelCount: 2)
        #expect(home.placement(for: .sortGroups) == (hosted ? .secondaryAction : .primaryAction))
        #expect(home.placement(for: .sortChannels) == nil)
        #expect(group.placement(for: .sortChannels) == (hosted ? .secondaryAction : .primaryAction))
        #expect(group.placement(for: .sortGroups) == nil)
        for place in [GroupsPlace.channel, .thread] {
            let detail = GroupsToolbar(place, layout: .stack, hosted: hosted, groupCount: 2, channelCount: 2)
            #expect(detail.placement(for: .sortGroups) == nil)
            #expect(detail.placement(for: .sortChannels) == nil)
        }
    }
}

@Test func splitSortMenusFollowEachListIndependently() {
    for hosted in [true, false] {
        for place in [GroupsPlace.group, .channel, .thread] {
            let both = GroupsToolbar(place, layout: .split, hosted: hosted, groupCount: 2, channelCount: 2)
            #expect(both.placement(for: .sortGroups) == .secondaryAction)
            #expect(both.placement(for: .sortChannels) == .secondaryAction)
            let single = GroupsToolbar(place, layout: .split, hosted: hosted, groupCount: 2, channelCount: 1)
            #expect(single.placement(for: .sortGroups) != nil)
            #expect(single.placement(for: .sortChannels) == nil)
            let only = GroupsToolbar(place, layout: .split, hosted: hosted, groupCount: 1, channelCount: 2)
            #expect(only.placement(for: .sortGroups) == nil)
            #expect(only.placement(for: .sortChannels) != nil)
        }
    }
}

@Test func sortsShareOverflowWithoutDisplacingNavigationOrNewNote() {
    for layout in [GroupsLayout.stack, .split] {
        let leading: [GroupsToolbarItem] = layout == .split ? [.back, .sidebarToggle] : [.back]
        for place in GroupsPlace.allCases {
            let hosted = GroupsToolbar(place, layout: layout, hosted: true, groupCount: 2, channelCount: 2, writesNotes: true)
            #expect(hosted.visible == leading + [.appSwitcher, .nextUnread, .shellMenu])
            #expect(hosted.placement(for: .back) == nil)
            #expect(hosted.placement(for: .openWeb) == nil)
            let standalone = GroupsToolbar(place, layout: layout, hosted: false, groupCount: 2, channelCount: 2, writesNotes: true)
            #expect(standalone.placement(for: .back) == (place == .home ? nil : .navigation))
            for toolbar in [hosted, standalone] {
                #expect(toolbar.visible.filter { !leading.contains($0) }.count <= 3)
                #expect(toolbar.placement(for: .sidebarToggle) == (layout == .split ? .topBarLeading : nil))
                #expect(toolbar.placement(for: .nextUnread) == .topBarTrailing)
            }
            let overflows = layout == .split && place != .home
            #expect(standalone.placement(for: .openWeb) == (overflows ? .secondaryAction : .primaryAction))
            #expect(standalone.visible.contains(.more) == !standalone.overflow.isEmpty)
            if layout == .stack, place == .home || place == .group {
                let sort: GroupsToolbarItem = place == .home ? .sortGroups : .sortChannels
                #expect(hosted.placement(for: sort) == .secondaryAction)
                #expect(standalone.placement(for: sort) == .primaryAction)
            }
            if place == .channel {
                #expect(hosted.placement(for: .newNote) == .secondaryAction)
                #expect(standalone.placement(for: .newNote) == .primaryAction)
            }
        }
    }
}

@Test func selectionDropsTheChannelAndThreadWhenTheGroupChanges() throws {
    var selection = GroupsSelection()
    let first = try #require(GroupFlag("~zod/a"))
    let second = try #require(GroupFlag("~zod/b"))
    selection.open(first)
    selection.select(ChannelNest("chat/~zod/porch"))
    selection.openThread(PostID("1"))
    selection.open(first)
    #expect(selection.channel != nil)
    selection.open(second)
    #expect(selection == GroupsSelection(group: second, channel: nil, thread: nil))
    selection.open(nil)
    #expect(selection == GroupsSelection())
}

@Test func shortTimesStayCompact() {
    #expect(GroupsTime.short(nil, now: homeNow) == nil)
    #expect(GroupsTime.short(homeNow, now: homeNow) == "now")
    #expect(GroupsTime.short(homeNow.addingTimeInterval(-9 * 60), now: homeNow) == "9m")
    #expect(GroupsTime.short(homeNow.addingTimeInterval(-3 * 3600), now: homeNow) == "3h")
    #expect(GroupsTime.short(homeNow.addingTimeInterval(-30 * 3600), now: homeNow) == "Yesterday")
    #expect(GroupsTime.short(homeNow.addingTimeInterval(-3 * 86400), now: homeNow) == "3d")
}

#if DEBUG
@MainActor
@Test func stageFixtureParsesIntoARichHome() async throws {
    let home = try await GroupsClient(GroupsStageAccess(scene: .home)).home()
    #expect(home.groups.count == 7)
    #expect(home.dms.count == 3)
    #expect(home.litNow.count == 3)
    #expect(home.groups.first?.meta.title == "Tidepool")
    #expect(home.groups.first?.sections.map(\.meta.title) == ["Welcome", "Making", "Back Rooms"])
    #expect(home.groups.first?.memberCount == 38)
    #expect(home.dms.first?.unread.tone == .notify)
}
#endif
