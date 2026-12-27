import Foundation
import FuzzSupport
import Testing
@testable import AeroKit

@Suite(.enabled(if: Fuzz.enabled)) struct DMFuzzTests {
    @Test func identifiersRoundTrip() {
        let report = Fuzz.run("dm-identifiers", cases: 80_000) { random in
            let writ = "\(random.ship().name)/\(groupedDMNumber(String(random.next()), width: 3))"
            let raw = random.mutated(random.pick([writ, "0v1.abcde.fghij", "0v0", "170.141.184.505"]), edits: 2, tokens: [".", "/", "~", "0", "0v", "\u{301}"])
            if let club = ClubID(raw) {
                try checkEqual(DMID(whom: raw), .club(club), "whom")
                try checkEqual(DMID(activityKey: DMID.club(club).activityKey), .club(club), "activity key")
            }
            if let id = WritID(raw) { try checkEqual(WritID(id.wire), id, "writ id") }
            if let key = WritKey(raw) { try checkEqual(WritKey(key.dotted), key, "writ key") }
            let (a, b) = (random.next() >> UInt64(random.below(64)), random.next() >> UInt64(random.below(64)))
            guard let low = WritKey(String(a)), let high = WritKey(String(b)) else { throw FuzzFailure("\(a) or \(b) is refused") }
            try checkEqual(low < high, a < b, "order of \(a) and \(b)")
        }
        #expect(report.failures.isEmpty)
    }

    @Test func pagesAndEventsDecodeOrFailCleanly() throws {
        let page = try JSONValue.parse(Data(pageSample.utf8))
        let clubs = try JSONValue.parse(Data(clubSample.utf8))
        let events = try eventSamples.map { try JSONValue.parse(Data($0.utf8)) }
        let report = Fuzz.run("dm-wire", cases: 60_000) { random in
            if let page = try? DMWire.page(random.mutated(page, edits: 6)) {
                try checkEqual(page.writs.map(\.key), page.writs.map(\.key).sorted(), "page order")
                try check(page.skipped >= 0, "skipped \(page.skipped)")
                for writ in page.writs {
                    try check(writ.replyCount >= writ.replies.count, "reply count \(writ.replyCount)")
                    if case let .message(essay) = writ.body {
                        let sent = DMWrite.send(.ship(writ.id.author), id: writ.id, content: essay.content, sent: essay.sent)
                        try checkEqual(try JSONValue.parse(sent.json.utf8()), sent.json, "sent writ")
                    }
                }
            }
            for club in DMWire.clubs(random.mutated(clubs, edits: 5)).keys { try checkEqual(ClubID(club.uv), club, "club") }
            if case let .writ(dm, id)? = DMWire.event(random.mutated(random.pick(events), edits: 4)) {
                try checkEqual(DMID(activitySource: dm.activitySource), dm, "activity source")
                try checkEqual(WritID(id.wire), id, "event writ")
            }
        }
        #expect(report.failures.isEmpty)
    }

    @Test func writsCarryAnyDate() {
        let report = Fuzz.run("dm-dates", cases: 60_000) { random in
            let ship = random.ship()
            let sent = Date(timeIntervalSince1970: random.oneIn(20) ? random.pick([.nan, .infinity, -.infinity]) : random.double())
            let id = WritID.generate(author: ship, sent: sent)
            try checkEqual(WritID(id.wire), id, "generated id")
            let write = DMWrite.send(.ship(ship), id: id, content: random.json(depth: 1), sent: sent, parent: random.oneIn(2) ? id : nil)
            try checkEqual(try JSONValue.parse(write.json.utf8()), write.json, "write")
        }
        #expect(report.failures.isEmpty)
    }
}

private let pageSample = #"{"writs":{"170.141.184.507.799":{"seal":{"id":"~nec/170.141.184","time":"170.141.184.507.799","reacts":{"~zod":"👍"},"replies":{"170.141.184.507.900":{"seal":{"id":"~zod/170.141.185","parent-id":"~nec/170.141.184","time":"170.141.184.507.900","reacts":{}},"reply-essay":{"author":"~zod","sent":1700000000001,"content":[{"inline":["yes"]}]}}},"meta":{"replyCount":1,"lastReply":1700000000001}},"essay":{"author":"~nec","sent":1700000000000,"content":[{"inline":["hello",{"bold":["you"]}]}],"kind":"/chat","meta":null,"blob":null}},"170.141.184.508.000":{"type":"tombstone","id":"~zod/170.141.186","time":"170.141.184.508.000","deleted-at":1700000000002,"author":"~zod"}},"older":"170.141.184.507.000","newer":null,"total":2}"#
private let clubSample = #"{"0v1.abcde":{"net":"done","team":["~zod","~nec"],"hive":[],"meta":{"title":" Notes ","description":"Weekly","image":"https://example.org/club","cover":"file:///bad"}},"0vb":{"net":"invited","team":["~nec"],"hive":["~zod"],"meta":{}}}"#
private let eventSamples = [
    #"{"whom":"~nec","id":"~nec/170.141.184","response":{"add":{"essay":{},"time":null}}}"#,
    #"{"ship":"~nec","net":"inviting"}"#,
    #"{"id":"0v1.abcde","diff":{"uid":"0v4","delta":{"writ":{"id":"~nec/170.141.184","delta":{"del":null}}}}}"#,
]
