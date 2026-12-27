import AeroKit
import Foundation
import Testing

struct DMWriteTests {
    let me: Ship
    let peer: DMID
    let club: ClubID
    let post: WritID
    let reply: WritID
    let sent = Date(timeIntervalSince1970: 1700000000.25)
    let content: JSONValue = .array([.object(["inline": .array([.string("Hello")])])])

    init() throws {
        me = try #require(Ship("~zod"))
        peer = try #require(DMID(whom: "~nec"))
        club = try #require(ClubID("0v1.abcde"))
        post = try #require(WritID("~nec/1.234"))
        reply = try #require(WritID("~zod/5678"))
    }

    private func check(_ write: DMWrite?, _ mark: String, _ raw: String, app: String = "chat") throws {
        let write = try #require(write)
        #expect(write.app == app)
        #expect(write.mark == mark)
        #expect(try write.json == JSONValue.parse(Data(raw.utf8)))
    }

    @Test func sendsAndRepliesUseTheCorrectEssayAndParent() throws {
        let add = """
        {"id":"~zod/5.678","delta":{"add":{"essay":{
            "content":[{"inline":["Hello"]}],"sent":1700000000250,
            "author":"~zod","kind":"/chat","meta":null,"blob":null
        },"time":null}}}
        """
        let replyDiff = """
        {"id":"~nec/1.234","delta":{"reply":{"id":"~zod/5.678","meta":null,"delta":{
            "add":{"reply-essay":{
                "content":[{"inline":["Hello"]}],"sent":1700000000250,"author":"~zod","blob":null
            },"time":null}
        }}}}
        """
        for (parent, diff) in [(nil as WritID?, add), (post, replyDiff)] {
            try check(
                .send(peer, id: reply, content: content, sent: sent, parent: parent),
                "chat-dm-action-2", #"{"ship":"~nec","diff":\#(diff)}"#
            )
            try check(
                .send(.club(club), id: reply, content: content, sent: sent, parent: parent),
                "chat-club-action-2", #"{"id":"0v1.abcde","diff":{"uid":"0v4","delta":{"writ":\#(diff)}}}"#
            )
        }
    }

    @Test func emojiAndRemovalTargetTheReactingAuthor() throws {
        try check(
            .react(peer, post: post, emoji: "❤️", ship: me), "chat-dm-action-2",
            #"{"ship":"~nec","diff":{"id":"~nec/1.234","delta":{"add-react":{"author":"~zod","react":"❤️"}}}}"#
        )
        try check(
            .unreact(peer, post: post, ship: me), "chat-dm-action-2",
            #"{"ship":"~nec","diff":{"id":"~nec/1.234","delta":{"del-react":"~zod"}}}"#
        )
        for invalid in ["", "1", "x", ":heart:", "👍👍"] {
            #expect(DMWrite.react(peer, post: post, emoji: invalid, ship: me) == nil)
        }
        for emoji in ["♥", "👩🏽‍💻", "🤣", "1️⃣"] {
            #expect(DMWrite.react(peer, post: post, emoji: emoji, ship: me) != nil)
        }
    }

    @Test func replyActionsKeepBothIDsThroughTheClubEnvelope() throws {
        let changes: [(DMWrite?, String)] = [
            (.react(.club(club), post: post, reply: reply, emoji: "🔥", ship: me), #"{"add-react":{"react":"🔥","author":"~zod"}}"#),
            (.unreact(.club(club), post: post, reply: reply, ship: me), #"{"del-react":"~zod"}"#),
            (.delete(.club(club), post: post, reply: reply), #"{"del":null}"#),
        ]
        for (write, delta) in changes {
            try check(write, "chat-club-action-2", """
            {
              "id":"0v1.abcde","diff":{"uid":"0v4","delta":{"writ":{
                "id":"~nec/1.234","delta":{"reply":{"id":"~zod/5.678","meta":null,"delta":\(delta)}}
              }}}
            }
            """)
        }
        try check(
            .delete(peer, post: reply), "chat-dm-action-2",
            #"{"ship":"~nec","diff":{"id":"~zod/5.678","delta":{"del":null}}}"#
        )
    }

    @Test func rsvpAndCreateAddressTheRightMembers() throws {
        for ok in [true, false] {
            try check(.rsvp(peer, ok: ok, ship: me), "chat-dm-rsvp", #"{"ship":"~nec","ok":\#(ok)}"#)
            try check(
                .rsvp(.club(club), ok: ok, ship: me), "chat-club-action-2",
                #"{"id":"0v1.abcde","diff":{"uid":"0v4","delta":{"team":{"ship":"~zod","ok":\#(ok)}}}}"#
            )
        }
        let nec = try #require(Ship("~nec"))
        let bud = try #require(Ship("~bud"))
        try check(
            .create(club, hive: [nec, bud]), "chat-club-create",
            #"{"id":"0v1.abcde","hive":["~bud","~nec"]}"#
        )
    }

    @Test func readsUseTheActivityDMSource() throws {
        try check(
            .read(peer), "activity-action-2",
            #"{"read":{"source":{"dm":{"ship":"~nec"}},"action":{"all":{"time":null,"deep":false}}}}"#,
            app: "activity"
        )
        try check(
            .read(.club(club)), "activity-action-2",
            #"{"read":{"source":{"dm":{"club":"0v1.abcde"}},"action":{"all":{"time":null,"deep":false}}}}"#,
            app: "activity"
        )
    }

    @Test(arguments: [Double.nan, .infinity, -.infinity, 1e300, -1e300, 0x1p63 / 1000])
    func sendingAtAnImpossibleDateSendsTheEpoch(_ seconds: Double) throws {
        let write = DMWrite.send(peer, id: post, content: content, sent: Date(timeIntervalSince1970: seconds))
        #expect(write == DMWrite.send(peer, id: post, content: content, sent: Date(timeIntervalSince1970: 0)))
    }
}
