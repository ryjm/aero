import Foundation
import Testing
import AeroKit

private func chatJSON(_ raw: String) throws -> JSONValue {
    try JSONValue.parse(Data(raw.utf8))
}

@Test func dmIdentifiersAndActivitySourcesRoundTrip() throws {
    let ship = try #require(Ship("~nec"))
    let club = try #require(ClubID("0v1.abcde.fghij"))
    let random = ClubID.random()
    #expect(ClubID(random.uv) == random)
    #expect(DMID(whom: "~nec") == .ship(ship))
    #expect(DMID(whom: club.uv) == .club(club))
    for id in [DMID.ship(ship), .club(club)] {
        #expect(DMID(activityKey: id.activityKey) == id)
        #expect(DMID(activitySource: id.activitySource) == id)
    }
    #expect(DMID(activityKey: "club/~nec") == nil)
    #expect(DMID(activityKey: "dm-thread/~nec/~zod/1") == nil)
    #expect(try DMID(activitySource: chatJSON(#"{"dm":{"ship":"0v1"}}"#)) == nil)
    #expect(try DMID(activitySource: chatJSON(#"{"dm":{"ship":"~nec","club":"0v1"}}"#)) == nil)
    for bad in ["", "~bad-name", "nec", "0v", "0vA", "0vw", "0v00", "0v1.", "0v1.abc", "0v123456", "0v../../"] {
        #expect(DMID(whom: bad) == nil)
    }
}

@Test func dmRostersParseShipsAndClubMembership() throws {
    let zod = try #require(Ship("~zod"))
    let nec = try #require(Ship("~nec"))
    let ships = try chatJSON(#"["~nec",null,"~nec","~bad-name","~zod"]"#)
    #expect(DMWire.ships(ships) == [nec, zod])
    let data = try chatJSON("""
    {
        "0va":{"net":"done","team":["~zod","~nec","~zod"],"hive":[],"meta":{"title":" Field notes ","description":"Weekly","image":"https://example.org/club","cover":"file:///bad"}},
        "0vb":{"net":"invited","team":["~nec"],"hive":["~zod"],"meta":{}},
        "0vc":{"net":"archive","team":[],"hive":[],"meta":{}},
        "0vd":{"team":["~zod"],"hive":[],"meta":{}},
        "~zod":{"net":"done"}
    }
    """)
    let clubs = DMWire.clubs(data)
    let a = try #require(ClubID("0va"))
    let b = try #require(ClubID("0vb"))
    let c = try #require(ClubID("0vc"))
    let d = try #require(ClubID("0vd"))
    #expect(clubs.count == 4)
    #expect(clubs[a]?.status == .active)
    #expect(clubs[a]?.metadata == ClubMetadata(
        title: "Field notes", description: "Weekly", image: URL(string: "https://example.org/club"), team: [zod, nec]
    ))
    #expect(clubs[b]?.status == .incomingInvite)
    #expect(clubs[b]?.metadata == ClubMetadata(team: [nec], hive: [zod]))
    #expect(clubs[c]?.status == .archived)
    #expect(clubs[d]?.status == .active)
}

@Test func writIDsRetainFullPrecisionAndPageByReceiveTime() throws {
    let peer = try #require(DMID(whom: "~nec"))
    let club = try #require(DMID(whom: "0v1.abcde"))
    let local = try #require(WritKey("170.141.184.506.810.867.950.850.571.672.058.068.992"))
    let remote = try #require(WritID("~zod/170.141.184.506.810.856.533.951.359.660.534.530.048"))
    #expect(WritKey(local.digits) == local)
    #expect(WritID("~zod/" + remote.digits) == remote)
    #expect(WritKey(remote.wire) == nil)
    #expect(WritID(local.digits) == nil)
    for bad in ["", "01", "-1", "1.00", "1234.567", "1..000", "١", "1/2"] {
        #expect(WritKey(bad) == nil)
        #expect(WritID("~nec/" + bad) == nil)
    }
    let generated = WritID.generate(author: remote.author, sent: Date(timeIntervalSince1970: 0.5))
    #expect(WritID(generated.wire) == generated)
    #expect(generated.digits >= "170141184475152167966726441182385143808")
    #expect(generated.digits <= "170141184475152167966726441186680111103")
    #expect(DMPageRequest.newest.path(for: peer, count: 5, mode: .light) == "/v4/dm/~nec/writs/newest/5/light")
    #expect(DMPageRequest.newest.path(for: club) == "/v4/club/0v1.abcde/writs/newest/50/heavy")
    #expect(DMPageRequest.older(local).path(for: peer) == "/v4/dm/~nec/writs/older/\(local.dotted)/50/heavy")
    #expect(DMPageRequest.newer(local).path(for: club) == "/v4/club/0v1.abcde/writs/newer/\(local.dotted)/50/heavy")
    #expect(DMPageRequest.around(local).path(for: peer) == "/v4/dm/~nec/writs/around/\(local.dotted)/50/heavy")
    #expect(DMPageRequest.aroundID(remote).path(for: club) == "/v4/club/0v1.abcde/writs/around/\(remote.wire)/50/heavy")
}

@Test func heavyWritPagesRetainNoticesReplyTargetsAndDeletedSlots() throws {
    let data = try chatJSON("""
    {
      "writs":{
        "170.141.184.506.810.867.950.850.571.672.058.068.992":{
          "type":"post",
          "seal":{
            "id":"~zod/170.141.184.506.810.856.533.951.359.660.534.530.048",
            "time":"170141184506810867950850571672058068992","seq":3,
            "reacts":{"~nec":"❤️"},
            "meta":{"replyCount":2,"lastReply":1700000003000,"lastRepliers":["~nec"]},
            "replies":{
              "33":{"type":"tombstone","time":"33","id":"~zod/5","deleted-at":1700000003000},
              "22":{
                "seal":{"id":"~nec/3","time":"22","parent-id":"~zod/170.141.184.506.810.856.533.951.359.660.534.530.048","reacts":{"~zod":"👍"}},
                "reply-essay":{"author":"~nec","sent":1700000002000,"content":[{"inline":["Agreed."]}],"blob":null}
              }
            }
          },
          "essay":{"kind":"/chat","author":"~zod","sent":1700000001000,"content":[{"inline":["Tomorrow?"]}]}
        },
        "1.000":{"type":"tombstone","time":"1000","seq":2,"author":"~nec","id":"~nec/9","deleted-at":1700000000000},
        "42":{"type":"post","seal":{"id":"~nec/111","time":"42"},"essay":{"kind":"/chat/notice","author":"~nec","sent":1699999999000,"content":[{"inline":["joined the chat"]}]}},
        "99":{"type":"post","seal":{"id":"~nec/2","time":"100"},"essay":{"author":"~nec","sent":1,"content":[]}},
        "100":{"type":"post","seal":{"id":"100","time":"100"},"essay":{"author":"~nec","sent":1,"content":[]}}
      },
      "older":"41","newer":null,"newest":3,"total":5
    }
    """)
    let page = try DMWire.page(data)
    #expect(page.older == WritKey("41"))
    #expect(page.newer == nil)
    #expect(page.skipped == 2)
    #expect(page.writs.map(\.key.digits) == ["42", "1000", "170141184506810867950850571672058068992"])
    try #require(page.writs.count == 3)
    guard case .notice = page.writs[0].body else {
        Issue.record("Expected a system notice")
        return
    }
    #expect(page.writs[1].body == .tombstone(Date(timeIntervalSince1970: 1700000000)))
    let writ = page.writs[2]
    #expect(writ.id.wire == "~zod/170.141.184.506.810.856.533.951.359.660.534.530.048")
    #expect(writ.replyCount == 2)
    #expect(writ.replies.map(\.id.wire) == ["~nec/3", "~zod/5"])
    guard case let .message(message) = writ.body, case let .message(reply) = writ.replies.first?.body else {
        Issue.record("Expected two essays")
        return
    }
    #expect(try message.reacts == chatJSON(#"{"~nec":"❤️"}"#))
    #expect(reply.author == .string("~nec"))
    #expect(try reply.content == chatJSON(#"[{"inline":["Agreed."]}]"#))
    #expect(try reply.reacts == chatJSON(#"{"~zod":"👍"}"#))
    #expect(writ.replies.last?.body == .tombstone(Date(timeIntervalSince1970: 1700000003)))
    #expect(throws: AeroError.self) { try DMWire.page(.null) }
}

@Test func chatV4FactsInvalidateOnlyTheChangedConversation() throws {
    let peer = try #require(Ship("~nec"))
    let club = try #require(ClubID("0va"))
    let post = try #require(WritID("~nec/1"))
    for status in [DMStatus.active, .incomingInvite, .outgoingPending, .archived] {
        let event = DMWire.event(.object(["ship": .string("~nec"), "net": .string(status.rawValue)]))
        #expect(event == .status(peer, status))
    }
    #expect(try DMWire.event(chatJSON(#"{"ship":"~nec","net":null}"#)) == .status(peer, nil))
    #expect(try DMWire.event(chatJSON(#"{"ship":"~nec"}"#)) == nil)
    #expect(try DMWire.event(chatJSON(#"{"id":"0va","diff":{"uid":"0v4","delta":{"team":{"ship":"~nec","ok":true}}}}"#)) == .club(club))
    for delta in [
        #"{"add":{"time":"8","seq":2,"essay":{}}}"#,
        #"{"del":null}"#,
        #"{"add-react":{"author":"~zod","react":"🔥"}}"#,
        #"{"del-react":"~zod"}"#,
        #"{"reply":{"id":"~zod/2","meta":null,"delta":{"del":null}}}"#,
    ] {
        let fact = try chatJSON(#"{"whom":"0va","id":"~nec/1","response":\#(delta)}"#)
        #expect(DMWire.event(fact) == .writ(.club(club), post))
    }
    #expect(try DMWire.event(chatJSON(#"{"whom":"~nec","id":"~nec/1","response":{"del":null}}"#)) == .writ(.ship(peer), post))
    #expect(try DMWire.event(chatJSON(#"{"whom":"~nec","id":"~nec/1","response":{"other":null}}"#)) == nil)
}
