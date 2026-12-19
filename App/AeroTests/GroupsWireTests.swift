import AeroKit
import Foundation
import Testing
@testable import Aero

private func groupsFixture(_ name: String) throws -> JSONValue {
    let data = try Data(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .appendingPathComponent("Fixtures/Groups/\(name)"))
    return try JSONValue.parse(data)
}

private func json(_ text: String) throws -> JSONValue {
    try JSONValue.parse(Data(text.utf8))
}

@Test func groupsListParsesTheCapturedShip() throws {
    let list = try GroupsWire.groups(try groupsFixture("groups-master.json"))
    #expect(list.skipped == 0)
    #expect(list.groups.count == 1)
    let group = try #require(list.groups.first)
    #expect(group.flag.wire == "~master-littel-wolfur/v2h4ggls")
    #expect(group.meta.title == "~master-littel-wolfur")
    #expect(group.meta.description == "")
    #expect(group.meta.image == nil)
    #expect(group.memberCount == 1)
    #expect(group.droppedChannels == 0)
    #expect(group.sections.map(\.id) == ["default"])
    #expect(group.sections.first?.meta.title == "Sectionless")
    #expect(group.sections.first?.channels.map(\.wire) == ["chat/~master-littel-wolfur/v2im5thv"])
    let nest = try #require(ChannelNest("chat/~master-littel-wolfur/v2im5thv"))
    #expect(group.channels[nest]?.meta.title == "General")
    #expect(group.channels[nest]?.readers == [])
}

@Test func groupImagesDistinguishWebURLsColorsAndFallbacks() throws {
    func image(_ raw: String) -> GroupImage? {
        GroupsWire.meta(.object(["title": .string("Plaza"), "image": .string(raw)]))?.image
    }

    let url = try #require(URL(string: "https://example.com/group.png"))
    let color = try #require(DocketColor("0xaa.bbcc"))
    #expect(image(url.absoluteString) == .url(url))
    #expect(image(" #aAbBcC ") == .color(color))
    #expect(image("#abc") == .color(color))
    #expect(image("0xaa.bbcc") == .color(color))
    #expect(image("aa.bbcc") == .color(color))
    #expect(image("aa..bbcc") == nil)
    #expect(image("") == nil)
    #expect(image("#invalid") == nil)
    #expect(image("file:///group.png") == nil)
}

@Test func groupsListFollowsSectionOrderAndDropsUnknownKinds() throws {
    let raw = #"""
    {"~zod/plaza":{
      "meta":{"title":"  Plaza\u2060 ","description":"Town square","image":"","cover":""},
      "seats":{"~zod":{"roles":[],"joined":1},"~nec":{"roles":[],"joined":2}},
      "channels":{
        "chat/~zod/porch":{"meta":{"title":"Porch","description":"","image":"","cover":""},"section":"entrance","readers":[]},
        "diary/~zod/notes":{"meta":{"title":"Notes","description":"","image":"","cover":""},"section":"commons","readers":["admin"]},
        "heap/~zod/shots":{"meta":{"title":"Shots","description":"","image":"","cover":""},"section":"commons","readers":[]},
        "notes/~zod/ledger":{"meta":{"title":"Ledger","description":"","image":"","cover":""},"section":"commons","readers":[]},
        "chat/~zod/loose":{"meta":{"title":"Loose","description":"","image":"","cover":""},"section":"gone","readers":[]}
      },
      "sections":{
        "commons":{"meta":{"title":"Commons","description":"","image":"","cover":""},"order":["heap/~zod/shots","notes/~zod/ledger","diary/~zod/notes"]},
        "entrance":{"meta":{"title":"Entrance","description":"","image":"","cover":""},"order":["chat/~zod/porch"]}
      },
      "section-order":["entrance","commons"]
    }}
    """#
    let list = try GroupsWire.groups(try json(raw))
    let group = try #require(list.groups.first)
    #expect(group.meta.title == "Plaza")
    #expect(group.memberCount == 2)
    #expect(group.droppedChannels == 1)
    #expect(group.channels.count == 4)
    #expect(group.sections.map(\.id) == ["entrance", "commons", ""])
    #expect(group.sections[1].channels.map(\.wire) == ["heap/~zod/shots", "diary/~zod/notes"])
    #expect(group.sections[2].channels.map(\.wire) == ["chat/~zod/loose"])
    let notes = try #require(ChannelNest("diary/~zod/notes"))
    #expect(group.channels[notes]?.readers == ["admin"])
}

@Test func malformedGroupEntriesAreSkipped() throws {
    let raw = #"""
    {
      "~zod/good":{"meta":{"title":"Good","description":"","image":"","cover":""},"seats":{},"channels":{},"sections":{},"section-order":[]},
      "~zod/nometa":{"seats":{},"channels":{}},
      "~zod/string":"oops",
      "not a flag":{"meta":{"title":"Bad","description":"","image":"","cover":""}},
      "~zod/Upper":{"meta":{"title":"Bad","description":"","image":"","cover":""}}
    }
    """#
    let list = try GroupsWire.groups(try json(raw))
    #expect(list.groups.map(\.flag.wire) == ["~zod/good"])
    #expect(list.skipped == 4)
    #expect(throws: GroupsWireError.self) { try GroupsWire.groups(.array([])) }
}

@Test func brandedIDsAcceptGoodAndRejectBadText() {
    #expect(GroupFlag("~zod/plaza")?.wire == "~zod/plaza")
    #expect(GroupFlag("~master-littel-wolfur/v2h4ggls")?.host.name == "~master-littel-wolfur")
    #expect(GroupFlag("zod/plaza") == nil)
    #expect(GroupFlag("~zod") == nil)
    #expect(GroupFlag("~zod/plaza/extra") == nil)
    #expect(GroupFlag("~zod/Plaza") == nil)
    #expect(GroupFlag("~zzz/plaza") == nil)

    #expect(ChannelNest("chat/~zod/porch")?.kind == .chat)
    #expect(ChannelNest("diary/~zod/notes")?.kind == .diary)
    #expect(ChannelNest("heap/~zod/shots")?.wire == "heap/~zod/shots")
    #expect(ChannelNest("notes/~zod/ledger") == nil)
    #expect(ChannelNest("chat/~zod") == nil)
    #expect(ChannelNest("chat/zod/porch") == nil)

    #expect(PostID("170141184508151640521238865797726601216")?.digits == "170141184508151640521238865797726601216")
    #expect(PostID("170.141.184.508.151.640.521.238.865.797.726.601.216")?.digits == "170141184508151640521238865797726601216")
    #expect(PostID("0")?.digits == "0")
    #expect(PostID("1.000")?.digits == "1000")
    #expect(PostID("") == nil)
    #expect(PostID("01") == nil)
    #expect(PostID("1..000") == nil)
    #expect(PostID("1.00") == nil)
    #expect(PostID("1.0000") == nil)
    #expect(PostID(".100") == nil)
    #expect(PostID("12a") == nil)
    #expect(PostID("-1") == nil)
    let small = PostID("999")
    let large = PostID("1.000")
    #expect(small != nil && large != nil)
    if let small, let large { #expect(small < large) }

    #expect(Ship("~zod") != nil)
    #expect(Ship("~sampel-palnet") != nil)
    #expect(Ship("~master-littel-wolfur") != nil)
    #expect(Ship("zod") == nil)
    #expect(Ship("~zzzzzz") == nil)
}

@Test func activityGivesUnreadsAndRecencyByKind() throws {
    let activity = try GroupsWire.activity(try groupsFixture("activity-master.json"))
    let flag = try #require(GroupFlag("~master-littel-wolfur/v2h4ggls"))
    let nest = try #require(ChannelNest("chat/~master-littel-wolfur/v2im5thv"))
    let recency = Date(timeIntervalSince1970: 1_788_904_992.224)
    #expect(activity.groups[flag]?.unread == Unread.zero)
    #expect(activity.channels[nest]?.unread == Unread.zero)
    #expect(activity.groups[flag]?.recency == recency)

    let list = try GroupsWire.groups(try groupsFixture("groups-master.json"))
    let home = GroupsHome(list: list, activity: activity, heads: nil, dms: [])
    #expect(home.groups.first?.unread == Unread.zero)
    #expect(home.groups.first?.lastActivity == recency)

    let quiet = try GroupsWire.activity(try groupsFixture("activity-dister.json"))
    #expect(quiet.groups.isEmpty && quiet.channels.isEmpty && quiet.dms.isEmpty)
}

@Test func activityClassifiesNotifyingAndQuietUnreads() throws {
    let raw = #"""
    {
      "group/~zod/loud":{"count":4,"notify-count":2,"notify":true,"recency":1000,"unread":null},
      "group/~zod/soft":{"count":3,"notify-count":0,"notify":false,"recency":2000,"unread":null},
      "ship/~nec":{"count":1,"notify-count":1,"notify":false,"recency":3000,"unread":null},
      "thread/~zod/whatever":{"count":9},
      "club/0v1.abc":{"count":2},
      "base":{"count":0}
    }
    """#
    let activity = try GroupsWire.activity(try json(raw))
    let loud = try #require(GroupFlag("~zod/loud"))
    let soft = try #require(GroupFlag("~zod/soft"))
    let nec = try #require(Ship("~nec"))
    #expect(activity.groups[loud]?.unread.tone == .notify)
    #expect(activity.groups[soft]?.unread.tone == .quiet)
    #expect(activity.groups[soft]?.unread.count == 3)
    #expect(activity.dms[.ship(nec)]?.unread.tone == .notify)
    #expect(activity.groups.count == 2)
}

@Test func headsGiveAPlainTextPreview() throws {
    let heads = try GroupsWire.heads(try groupsFixture("heads-master.json"))
    let nest = try #require(ChannelNest("chat/~master-littel-wolfur/v2im5thv"))
    let preview = try #require(heads.channels[nest]?.preview)
    #expect(Story.plain(preview) == "yo")
    #expect(heads.channels[nest]?.author == Ship("~master-littel-wolfur"))
    #expect(heads.channels[nest]?.recency == Date(timeIntervalSince1970: 1_788_904_992.224))

    let story = try json(#"""
    [
      {"inline":["hi ",{"ship":"~zod"},", see ",{"link":{"href":"https://urbit.org","content":"this"}},{"break":null},{"bold":["very ",{"italics":["good"]}]}," ",{"inline-code":"x"}]},
      {"block":{"image":{"src":"https://example.com/a.png","height":1,"width":1,"alt":""}}},
      {"inline":["  second  verse "]}
    ]
    """#)
    let content = GroupsWire.previewContent(story)
    let zod = try #require(Ship("~zod"))
    #expect(Story.plain(content) == "hi ~zod, see this very good x second verse")
    #expect(Story.plain(content, names: GroupsNames(contacts: [zod: ContactProfile(nickname: "Jo")])) == "hi Jo, see this very good x second verse")
}

@Test func messageTextUsesTheDisplayedMentionNameAndKeepsLiteralText() throws {
    let ship = try #require(Ship("~zod"))
    var names = GroupsNames(contacts: [ship: ContactProfile(nickname: "Jo")])
    let plain: [Verse] = [.inline([.text("Hello ~zod")])]
    #expect(Story.plain(plain, names: names) == "Hello ~zod")

    let mention: [Verse] = [.inline([.text("Hello "), .bold([.mention(ship)])])]
    #expect(Story.plain(mention, names: names) == "Hello Jo")
    #expect(Story.selectionText(mention, names: names) == "Hello Jo")
    names.showNicknames = false
    #expect(Story.plain(mention, names: names) == "Hello ~zod")
}

@Test func messageTextUsesLinkLabelsAndImageDescriptionsWhenAvailable() {
    let content: [Verse] = [
        .inline([.link(href: "/guide", content: "Guide"), .text(" or "), .link(href: "/help", content: "")]),
        .block(.image(src: URL(string: "/photo.png"), width: 1, height: 1, alt: "harbour")),
        .block(.link(LinkPreview(url: nil, raw: "/map", title: "Map", description: nil, site: nil))),
    ]
    #expect(Story.plain(content) == "Guide or /help Image: harbour Map")
}

@Test func directMessageSelectionKeepsParagraphsLineBreaksAndCodeIndentation() throws {
    let raw = #"""
    {"dms":[{"whom":"~nec","latest":{"essay":{"content":[
      {"inline":["Try ",{"inline-code":"run()"},{"break":null},"then"]},
      {"block":{"code":{"code":"if ready {\n    run()\n}"}}},
      {"inline":["Done."]}
    ]}}}]}
    """#
    let heads = try GroupsWire.heads(try json(raw))
    let ship = try #require(Ship("~nec"))
    let content = try #require(heads.dms[.ship(ship)]?.preview)
    #expect(Story.plain(content) == "Try run() then if ready { run() } Done.")
    #expect(Story.selectionText(content, names: GroupsNames()) == "Try run()\nthen\n\nif ready {\n    run()\n}\n\nDone.")
}

@Test func emptyFixturesGiveAnEmptyHome() throws {
    let list = try GroupsWire.groups(try groupsFixture("groups-empty.json"))
    let heads = try GroupsWire.heads(try groupsFixture("heads-empty.json"))
    let dms = try GroupsWire.dms(try groupsFixture("dms-empty.json"))
    let activity = try GroupsWire.activity(try groupsFixture("activity-dister.json"))
    let home = GroupsHome(list: list, activity: activity, heads: heads, dms: dms)
    #expect(home.isEmpty)
    #expect(home.litNow.isEmpty)
    #expect(home.skippedGroups == 0)
}

@Test func dmListKeepsValidShipsOnce() throws {
    let dms = try GroupsWire.dms(try json(#"["~nec","bad","~nec","~sampel-palnet",3]"#))
    #expect(dms.map(\.name) == ["~nec", "~sampel-palnet"])
}

@Test func clientLoadsTheHomeAndToleratesMissingExtras() async throws {
    let full = GroupsFixtureAccess(answers: [
        "groups/v3/groups": try groupsFixture("groups-master.json"),
        "activity/v6/activity": try groupsFixture("activity-master.json"),
        "groups-ui/v4/heads": try groupsFixture("heads-master.json"),
        "chat/dm": try json(#"["~nec"]"#),
    ])
    let home = try await GroupsClient(full).home()
    #expect(home.groups.count == 1)
    #expect(home.dms.map(\.id.whom) == ["~nec"])
    #expect(home.groups.first?.lastActivity == Date(timeIntervalSince1970: 1_788_904_992.224))

    let bare = GroupsFixtureAccess(answers: ["groups/v3/groups": try groupsFixture("groups-master.json")])
    let partial = try await GroupsClient(bare).home()
    #expect(partial.groups.count == 1)
    #expect(partial.dms.isEmpty)

    let none = GroupsFixtureAccess(answers: [:])
    await #expect(throws: (any Error).self) { try await GroupsClient(none).home() }
}

private struct GroupsFixtureAccess: ShipAccess {
    let answers: [String: JSONValue]

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse { throw AeroError.closed }
    func fetchJSON(path: ShipPath) async throws -> JSONValue { throw AeroError.closed }
    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription { throw AeroError.closed }
    func unsubscribe(_ subscription: Subscription) async throws {}

    func scry(app: Term, path: ShipPath) async throws -> JSONValue {
        guard let answer = answers[app.value + path.wire] else { throw AeroError.http(status: 404, body: "") }
        return answer
    }
}

@Test func clubAndInviteScriesJoinWithHeadsAndActivityByWhom() async throws {
    let access = GroupsFixtureAccess(answers: [
        "groups/v3/groups": try json(#"{"~zod/club":{"meta":{"title":"Tidepool"},"seats":{"~nec":{}}}}"#),
        "activity/v6/activity": try json(#"""
        {"club/0v42":{"count":2,"notify":true,"recency":8000,"unread":{"id":"~zod/55","time":"90"}},
         "ship/~nec":{"count":1,"notify":false,"recency":2000}}
        """#),
        "groups-ui/v4/heads": try json(#"""
        {"dms":[{"whom":"0v42","recency":7000,"latest":{"seal":{"id":"~zod/55","time":"90"},
            "essay":{"content":[{"inline":["Sailing?"]}],"author":"~zod","sent":6000}}}]}
        """#),
        "chat/dm": try json(#"["~nec","~bus"]"#),
        "chat/dm/invited": try json(#"["~bud"]"#),
        "chat/dm/archive": try json(#"["~bus"]"#),
        "chat/clubs": try json(#"""
        {"0v42":{"team":["~zod","~nec"],"hive":["~bud"],"net":"done","meta":{"title":""}},
         "0v71":{"net":"invited","meta":{"title":"Picnic"}},"0v19":{"net":"archive"}}
        """#),
    ])
    let home = try await GroupsClient(access).home()
    let club = try #require(DMID(whom: "0v42"))
    let me = try #require(Ship("~zod"))
    let first = try #require(home.dms.first)
    #expect(first.id == club)
    #expect(first.title(names: GroupsNames(), me: me) == "~bud, ~nec")
    #expect(first.preview(names: GroupsNames(), me: me) == "You: Sailing?")
    #expect(first.unread.count == 2)
    #expect(first.head?.id == PostID("90"))
    #expect(home.activity.dms[club]?.oldestUnread == PostID("90"))
    #expect(home.dms.filter(\.visible).map(\.id.whom) == ["0v42", "~nec"])
    #expect(home.dms.last(where: { $0.visible })?.sharedGroups == ["Tidepool"])
    #expect(home.dms.filter { $0.status == .incomingInvite }.map(\.id.whom) == ["0v71", "~bud"])
}

@Test func dmActivityNeverUsesAnAuthorsClockAndSystemPreviewsStandAlone() throws {
    let peer = try #require(DMID(whom: "~nec"))
    let club = try #require(DMID(whom: "0v42"))
    let activity = try GroupsWire.activity(json(#"{"ship/~nec":{"count":1,"unread":{"id":"~nec/70"}}}"#))
    let entry = try #require(activity.dms[peer])
    #expect(entry.oldestUnread == nil)
    #expect(entry.unread.count == 1)
    let heads = try GroupsWire.heads(json(#"""
    {"dms":[
      {"whom":"~nec","latest":{"type":"post","seal":{"id":"~nec/70","time":"92"},
       "essay":{"kind":"/chat/notice","author":"~nec","content":[{"inline":["~nec joined the chat"]}]}}},
      {"whom":"0v42","latest":{"type":"tombstone","id":"~nec/135","time":"156","deleted-at":12000}}
    ]}
    """#))
    let joined = try #require(heads.dms[peer])
    #expect(joined.author == nil)
    #expect(joined.id == PostID("92"))
    #expect(Story.plain(joined.preview, names: GroupsNames()) == "~nec joined the chat")
    let deleted = try #require(heads.dms[club])
    #expect(deleted.id == PostID("156"))
    #expect(Story.plain(deleted.preview, names: GroupsNames()) == "Message deleted")
}

@Test func clubActivityDecodesReadChangesAndIgnoresReplyUnreads() throws {
    let id = try #require(DMID(whom: "0v42"))
    let raw = try json(#"{"read":{"source":{"dm":{"club":"0v42"}},"activity":{"count":0}}}"#)
    #expect(GroupsWire.activityChanges(raw) == [.summary(.dm(id), ActivityEntry(unread: .zero, recency: nil))])
    #expect(ActivitySource(key: "dm-thread/0v42/12") == nil)
    #expect(ActivitySource(key: "club/~nec") == nil)
}
