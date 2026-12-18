import AeroKit
import Foundation
import Testing
@testable import Aero

private func event(_ feed: GroupsFeed, _ raw: String) throws -> GroupsEvent? {
    feed.event(try JSONValue.parse(Data(raw.utf8)))
}

@Test func activityUpdatesCarryAbsoluteSummariesBySource() throws {
    let raw = #"""
    {"activity":{
        "channel/chat/~zod/hall":{"count":4,"notify":false,"notify-count":1,"recency":2000,
            "unread":{"id":"~nec/1.234","time":"2345","count":3,"notify":true}},
        "thread/chat/~zod/hall/1.234":{"count":1,"notify":false,"notify-count":0,"recency":2000,"unread":null},
        "group/~zod/club":{"count":7,"notify":true,"notify-count":2,"recency":2000,"unread":null},
        "ship/~nec":{"count":0,"notify":false,"notify-count":0,"recency":1000,"unread":null},
        "base":{"count":8}
    }}
    """#
    guard case let .activity(changes) = try event(.activity, raw) else {
        Issue.record("Missing activity summaries")
        return
    }
    let nest = try #require(ChannelNest("chat/~zod/hall"))
    let point = try #require(PostID("1234"))
    let flag = try #require(GroupFlag("~zod/club"))
    let ship = try #require(Ship("~nec"))
    let time = Date(timeIntervalSince1970: 2)
    #expect(changes.count == 4)
    #expect(changes.contains(.summary(.channel(nest), ActivityEntry(unread: Unread(count: 4, notify: true), recency: time, oldestUnread: point))))
    #expect(changes.contains(.summary(.thread(ThreadKey(nest: nest, post: point)), ActivityEntry(unread: Unread(count: 1, notify: false), recency: time))))
    #expect(changes.contains(.summary(.group(flag), ActivityEntry(unread: Unread(count: 7, notify: true), recency: time))))
    #expect(changes.contains(.summary(.dm(.ship(ship)), ActivityEntry(unread: .zero, recency: Date(timeIntervalSince1970: 1)))))
}

@Test func activityReadAddAndDeleteUseTheAgentsSourceFormats() throws {
    let nest = try #require(ChannelNest("chat/~zod/hall"))
    let time = Date(timeIntervalSince1970: 3)
    let read = #"""
    {"read":{"source":{"channel":{"nest":"chat/~zod/hall","group":"~zod/club"}},
             "activity":{"recency":3000,"count":0,"notify-count":0,"notify":false,"unread":null}}}
    """#
    let add = #"""
    {"add":{"source":{"channel":{"nest":"chat/~zod/hall","group":"~zod/club"}},
        "source-key":"channel/chat/~zod/hall","time":3000,"event":{"notified":true,
        "post":{"key":{"id":"~nec/123","time":"123"},"channel":"chat/~zod/hall","group":"~zod/club",
                "content":[{"inline":["hello"]}],"mention":false}}}}
    """#
    let del = #"""
    {"del":{"thread":{"channel":"chat/~zod/hall","group":"~zod/club","key":{"id":"~nec/123","time":"1.234"}}}}
    """#
    let post = try #require(PostID("1234"))
    #expect(try event(.activity, read) == .activity([.summary(.channel(nest), ActivityEntry(unread: .zero, recency: time))]))
    #expect(try event(.activity, add) == .activity([.added(.channel(nest), time)]))
    #expect(try event(.activity, del) == .activity([.removed(.thread(ThreadKey(nest: nest, post: post)))]))
}

@Test func groupResponsesInvalidateOnlyTheStructuralSnapshot() throws {
    for response in [
        #"{"create":{"meta":{"title":"Club"},"seats":{},"channels":{}}}"#,
        #"{"delete":null}"#,
        #"{"meta":{"title":"Club","description":"","image":"","cover":""}}"#,
        #"{"seat":{"ships":["~nec"],"r-seat":{"del":null}}}"#,
        #"{"channel":{"nest":"chat/~zod/hall","r-channel":{"del":null}}}"#,
        #"{"section":{"section-id":"first","r-section":{"move":{"idx":0}}}}"#,
        #"{"section-order":{"section-order":["first"]}}"#,
    ] {
        #expect(try event(.groups, #"{"flag":"~zod/club","r-group":\#(response)}"#) == .groupsChanged)
    }
}

@Test func groupsFeedsIgnoreUnknownFacts() throws {
    for feed in GroupsFeed.allCases {
        #expect(feed.event(.null) == nil)
        #expect(try event(feed, #"{"unknown":{}}"#) == nil)
    }
    #expect(try event(.activity, #"{"activity":{"base":{"count":4},"new/source":{"count":2}}}"#) == nil)
    #expect(try event(.activity, #"{"read":{"source":{"unknown":{}},"activity":{"count":0}}}"#) == nil)
    #expect(try event(.groups, #"{"flag":"~zod/club","r-group":{"flag-content":{}}}"#) == nil)
    #expect(try event(.channels, #"{"nest":"chat/~zod/hall","response":{"read":null}}"#) == nil)
}

@Test func essayAndReplyChangesPreserveTheirParentIDs() throws {
    func update(_ frond: String) throws -> ChannelUpdate? {
        let raw = #"{"nest":"chat/~zod/hall","response":{"post":{"id":"10","r-post":\#(frond)}}}"#
        guard case let .channel(fact) = try event(.channels, raw) else { return nil }
        return fact.update
    }
    let edit = #"{"essay":{"author":"~nec","sent":1000,"kind":"/chat","content":[{"inline":["edited"]}]}}"#
    guard case let .setEssay(id, post) = try update(edit) else {
        Issue.record("Missing edit")
        return
    }
    #expect(id == PostID("10"))
    #expect(Story.plain(post.content) == "edited")
    let reply = try #require(PostID("11"))
    let addition = #"""
    {"reply":{"id":"11","meta":{"replyCount":1,"lastReply":2000,"lastRepliers":["~nec"]},
        "r-reply":{"set":{"revision":"0","seal":{"id":"11","parent-id":"10","reacts":{}},
            "reply-essay":{"author":"~nec","sent":2000,"blob":null,"content":[{"inline":["new reply"]}]}}}}}
    """#
    guard case let .upsertReply(parent, added, summary) = try update(addition) else {
        Issue.record("Missing reply")
        return
    }
    #expect(parent == id)
    #expect(added.id == reply)
    #expect(Story.plain(added.message.content) == "new reply")
    #expect(summary?.count == 1)
    let deletion = #"""
    {"reply":{"id":"11","meta":{"replyCount":0,"lastReply":null,"lastRepliers":[]},
        "r-reply":{"set":{"id":"11","author":"~nec","seq":1,"deleted-at":3000,"type":"tombstone"}}}}
    """#
    let reaction = #"""
    {"reply":{"id":"11","meta":{"replyCount":1,"lastReply":2000,"lastRepliers":["~nec"]},
        "r-reply":{"reacts":{"~nec":{"any":"🔥"}}}}}
    """#
    #expect(try update(deletion) == .deleteReply(parent: id, reply, .empty))
    let ship = try #require(Ship("~nec"))
    #expect(try update(reaction) == .setReplyReacts(parent: id, reply, Reaction.grouped([ship: "🔥"])))
}

@Test func aChannelCheckpointAppliesOnlyTheChangedPosts() throws {
    let raw = #"""
    {"nest":"chat/~zod/hall","response":{"posts":{
        "1.001":{"id":"1001","author":"~nec","seq":1,"deleted-at":3000,"type":"tombstone"},
        "1.002":{"type":"post","revision":"1","seal":{"id":"1002","seq":2,"replies":{},"reacts":{},
            "meta":{"replyCount":0,"lastReply":null,"lastRepliers":[]}},
            "essay":{"author":"~nec","kind":"/chat","sent":2000,"content":[{"inline":["updated"]}]}}
    }}}
    """#
    let nest = try #require(ChannelNest("chat/~zod/hall"))
    var batch = GroupsBatch()
    batch.append(try #require(try event(.channels, raw)))
    let changes = try #require(batch.posts[nest])
    #expect(changes.count == 2)
    #expect(changes.first == .deletePost(try #require(PostID("1001"))))
    guard case let .upsertPost(post) = changes.last else {
        Issue.record("Missing checkpoint post")
        return
    }
    #expect(post.id == PostID("1002"))
    #expect(Story.plain(post.content) == "updated")
    #expect(try event(.channels, #"{"nest":"chat/~zod/hall","response":{"posts":{}}}"#) == nil)
}
