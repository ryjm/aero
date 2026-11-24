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
    #expect(UnreadMark.label(Unread(count: 3, notify: true)) == "3 unread, notifying")
    #expect(UnreadMark.label(Unread(count: 1, notify: false)) == "1 unread")
}

@Test func layoutStacksWhenCompactOrNarrowAndSplitsOtherwise() {
    #expect(GroupsLayout.choose(sizeClass: .compact, width: 466) == .stack)
    #expect(GroupsLayout.choose(sizeClass: .compact, width: 951) == .stack)
    #expect(GroupsLayout.choose(sizeClass: .regular, width: 599) == .stack)
    #expect(GroupsLayout.choose(sizeClass: .regular, width: 600) == .split)
    #expect(GroupsLayout.choose(sizeClass: .regular, width: 669) == .split)
    #expect(GroupsLayout.choose(sizeClass: nil, width: 1024) == .split)
    #expect(GroupsLayout.choose(sizeClass: nil, width: 0) == .stack)
}

@Test func splitColumnsKeepTheirMinimumWidths() {
    for total in [600.0, 669.0, 951.0, 1366.0] {
        let list = GroupsLayout.listWidth(total: total)
        #expect(list >= 300)
        #expect(total - GroupsLayout.railWidth - list >= 180)
    }
}

@Test func foldedScreensShowAtMostThreeToolbarItems() {
    for place in GroupsPlace.allCases {
        for hosted in [true, false] {
            #expect(GroupsToolbar.folded(place, hosted: hosted).count <= 3)
        }
    }
    #expect(GroupsToolbar.folded(.home, hosted: false) == [.openWeb])
    #expect(GroupsToolbar.folded(.group, hosted: false).contains(.openWeb))
}

@Test func selectionDropsTheChannelAndThreadWhenTheGroupChanges() throws {
    var selection = GroupsSelection()
    let first = try #require(GroupFlag("~zod/a"))
    let second = try #require(GroupFlag("~zod/b"))
    selection.open(first)
    selection.channel = ChannelNest("chat/~zod/porch")
    selection.thread = PostID("1")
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
    #expect(home.groups.count == 6)
    #expect(home.dms.count == 3)
    #expect(home.litNow.count == 3)
    #expect(home.groups.first?.meta.title == "Tidepool")
    #expect(home.groups.first?.sections.map(\.meta.title) == ["Entrance", "Commons", "Quiet Rooms"])
    #expect(home.groups.first?.memberCount == 38)
    #expect(home.dms.first?.unread.tone == .notify)
}
#endif

@Test(arguments: [CGFloat(466 - 32), 402])
func litNowUsesARowOfSquaresWhenEachSquareFits(width: CGFloat) {
    #expect(LitNowLayout.choose(width: width, accessibility: false) == .row)
}

@Test func litNowStacksOnNarrowWidths() {
    #expect(LitNowLayout.choose(width: 300, accessibility: false) == .column)
}

@Test(arguments: [CGFloat(466 - 32), 402, 1024])
func litNowStacksAtAccessibilitySizes(width: CGFloat) {
    #expect(LitNowLayout.choose(width: width, accessibility: true) == .column)
}
