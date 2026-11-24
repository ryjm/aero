import AeroKit
import Foundation
import Testing
@testable import Aero

private let zod = Ship("~zod")!

@Test func seerMasterLibraryResolvesQueueCardsAndTitles() throws {
    let master = try #require(Ship("~master-littel-wolfur"))
    let library = try SeerLibrary(seerFixture("stacks-master.json"), our: master)
    #expect(library.own.count == 2)
    #expect(library.followed.isEmpty)
    #expect(library.own.values.map { $0.items.count }.sorted() == [3, 3])
    #expect(library.own.values.map { $0.queued.count }.sorted() == [3, 3])
    #expect(library.queue.map(\.item.rawValue) == ["catalog", "canary", "config", "command-shape", "affected-limit", "authority"])
    let canary = try #require(library.queue.first { $0.item.rawValue == "canary" })
    #expect(canary.owner == master)
    #expect(canary.stack == (try StackName("seer-arch-bridge")))
    let item = try #require(library.item(canary))
    #expect(item.content.title == "Alignment canary")
    #expect(SeerNote(item.content.front).body == "What does check-ship-alignment.mjs verify?")
    #expect(item.learn.box == 0)
    #expect(item.lastReview == nil)
    #expect(library.stack(canary.stackKey)?.title == "Seer architecture 8: The bridge process (bridge/seer-ai-bridge.mjs)")
    #expect(library.due(in: canary.stackKey) == 3)
}

@Test func seerSyntheticLibraryKeepsBuildFailuresFollowedStacksAndCardOrder() throws {
    let library = try SeerLibrary(seerFixture("stacks-synthetic.json"), our: zod)
    let practice = try #require(library.own[try StackName("practice")])
    guard case let .built(info) = practice.header else {
        Issue.record("expected built header")
        return
    }
    #expect(info.owner == zod)
    #expect(info.title == "Practice")
    #expect(info.created == Date(timeIntervalSince1970: 1_700_000_000))
    #expect(practice.subscribers == [try #require(Ship("~bud"))])
    #expect(practice.cards.map(\.name.rawValue) == ["new-card", "reviewed"])
    #expect(practice.queued == [try ItemName("new-card"), try ItemName("reviewed")])
    let broken = try #require(library.own[try StackName("broken")])
    #expect(broken.header == .failed(["build failed", "missing source"]))
    #expect(broken.title == "broken")
    let remoteKey = StackKey(owner: try #require(Ship("~nec")), name: try StackName("remote"))
    #expect(library.followed[remoteKey]?.title == "Remote")
    #expect(library.stack(remoteKey)?.key == remoteKey)
    // Our fork of ~nec's `remote` is a separate stack: `items` is our copy, `review-items` keeps ~nec's snapshot.
    let fork = try #require(library.stack(StackKey(owner: zod, name: try StackName("remote"))))
    #expect(fork.key.owner == zod)
    #expect(fork.items[try ItemName("reviewed")]?.content.author == zod)
    #expect(fork.items[try ItemName("reviewed")]?.content.back == "Forked back")
    #expect(fork.queued == [try ItemName("reviewed")])
    #expect(library.followed[remoteKey]?.items[try ItemName("reviewed")]?.content.back == "Remote back")
    let reviewed = try #require(practice.items[try ItemName("reviewed")])
    #expect(reviewed.content.author == zod)
    #expect(reviewed.learn.ease == 2.36)
    #expect(reviewed.learn.intervalSeconds == 129600)
    #expect(reviewed.learn.box == 3)
    #expect(reviewed.lastReview == Date(timeIntervalSince1970: 1_700_000_000.123))
    #expect(library.ownStacks.map(\.title) == ["broken", "Practice", "Remote"])
}

@Test func seerPrimaryDeltasUseSiggedOwnerAndPreserveOrderedQueue() throws {
    let root = try seerFixture("stacks-synthetic.json")
    var library = try SeerLibrary(root, our: zod)
    let order = library.queue
    let local = try seerCard("~zod", "practice", "reviewed")
    let remote = try seerCard("~nec", "practice", "reviewed")
    let deck = try SeerCursor(root).field("pubs").field("practice").value
    var added = try seerReplacing(deck, ["info", "owner"], with: .string("~nec"))
    added = try seerReplacing(added, ["info", "title"], with: .string("Followed"))
    func nested(_ tag: String, _ value: JSONValue) -> JSONValue {
        .object([tag: .object(["~nec": .object(["practice": value])])])
    }
    try library.apply(nested("add-stack", added))
    #expect(library.stack(remote.stackKey)?.title == "Followed")
    #expect(library.stack(local.stackKey)?.title == "Practice")
    let updated = try seerReplacing(added, ["items", "reviewed", "content", "back"], with: .string("Revised answer"))
    try library.apply(nested("update-stack", updated))
    #expect(library.item(remote)?.content.back == "Revised answer")
    #expect(library.item(local)?.content.back == "Stored back")
    let item = try SeerCursor(added).field("items").field("new-card").value
    try library.apply(nested("add-item", try seerReplacing(item, ["name"], with: .string("another"))))
    #expect(library.item(try seerCard("~nec", "practice", "another"))?.content.back == "New back")
    try library.apply(.object(["delete-item": .object(["who": .string("~nec"), "stack": .string("practice"), "item": .string("reviewed")])]))
    #expect(library.item(remote) == nil)
    #expect(library.stack(remote.stackKey)?.queued == [try ItemName("new-card")])
    #expect(library.item(local) != nil)
    try library.apply(.object(["delete-stack": .object(["who": .string("~nec"), "stack": .string("practice")])]))
    #expect(library.stack(remote.stackKey) == nil)
    #expect(library.stack(local.stackKey) != nil)
    try library.apply(.object(["update-review": .array([])]))
    #expect(library.queue == order)
}

@Test func seerAuraTextAcceptsTypedValues() throws {
    let cases: [(String, String, Double)] = [
        ("ease", ".2.36", 2.36), ("ease", ".0", 0),
        ("ease", ".-2.5", -2.5), ("ease", ".1e-3", 0.001),
        ("interval", "~s0", 0), ("interval", "~d1.h12", 129600),
        ("interval", "~m5.s30", 330), ("interval", "~d2.h3.m4.s5", 183845),
        ("interval", "~s0..8000", 0.5),
        ("interval", "~s1..8000.0000.0000.0000", 1.5),
        ("interval", "~s0..0001.8000", 3.0 / 131072.0),
        ("interval", "~s0..0000.0000.0000.8000", 32768.0 / 18446744073709551616.0),
        ("box", "0", 0), ("box", "3", 3), ("box", "1.024", 1024),
        ("box", "12.345.678", 12345678), ("box", "1024", 1024)
    ]
    for (field, text, expected) in cases {
        let source = try seerReplacing(seerFixture("stacks-synthetic.json"), ["pubs", "practice", "items", "reviewed", "learn", field], with: .string(text))
        let library = try SeerLibrary(source, our: zod)
        let item = try #require(library.own[try StackName("practice")]?.items[try ItemName("reviewed")])
        switch field {
        case "ease": #expect(item.learn.ease == expected)
        case "interval": #expect(item.learn.intervalSeconds == expected)
        default: #expect(item.learn.box == Int(expected))
        }
    }
}

@Test func seerAuraTextRejectsMalformedAndOverflowValues() throws {
    let cases: [(String, [String])] = [
        ("ease", ["2.36", "", ".", ".nan", ".inf", ".~", ".2.3.6", ".1e999", ". 2", ".2\n"]),
        ("interval", ["", "s0", "~", "~s-1", "~h1.d1", "~s1.s2", "~w1", "~s1junk", "~s1.", "~s0..8", "~s0..zzzz", "~s0..0000.0000.0000.0000.0000", "~s" + String(repeating: "9", count: 400)]),
        ("box", ["", "-1", "+1", "1.24", "1..024", ".123", "1.", "1,024", "1e3", " 3", "3\n", "999999999999999999999999999"])
    ]
    for (field, texts) in cases {
        for text in texts {
            let source = try seerReplacing(seerFixture("stacks-synthetic.json"), ["pubs", "practice", "items", "reviewed", "learn", field], with: .string(text))
            expectLibraryError(source, path: "pubs.practice.items.reviewed.learn.\(field)")
        }
    }
}

@Test func seerLibraryRequiredFieldsAndExactTypesReportPaths() throws {
    let fixture = try seerFixture("stacks-synthetic.json")
    let fields: [([String], JSONValue)] = [
        (["pubs"], .array([])), (["subs"], .array([])), (["review"], .object([:])),
        (["pubs", "practice", "info"], .null),
        (["pubs", "practice", "info", "owner"], .string("zod")),
        (["pubs", "practice", "info", "title"], .bool(false)),
        (["pubs", "practice", "items"], .array([])),
        (["pubs", "practice", "review-items"], .null),
        (["pubs", "practice", "items", "reviewed", "content"], .null),
        (["pubs", "practice", "items", "reviewed", "content", "author"], .string("~not-a-ship")),
        (["pubs", "practice", "items", "reviewed", "content", "title"], .null),
        (["pubs", "practice", "items", "reviewed", "content", "front"], .bool(true)),
        (["pubs", "practice", "items", "reviewed", "content", "back"], .array([])),
        (["pubs", "practice", "items", "reviewed", "learn"], .null),
        (["pubs", "practice", "items", "reviewed", "learn", "ease"], .double(2.36)),
        (["pubs", "practice", "items", "reviewed", "learn", "interval"], .int(0)),
        (["pubs", "practice", "items", "reviewed", "learn", "box"], .int(3)),
    ]
    for (path, wrongType) in fields {
        expectLibraryError(try seerReplacing(fixture, path, with: wrongType), path: path.joined(separator: "."))
        expectLibraryError(try seerReplacing(fixture, path, with: nil), path: path.joined(separator: "."), reason: "missing required key")
    }
    for bad in [JSONValue.string("1700000000123"), .bool(false)] {
        expectLibraryError(try seerReplacing(fixture, ["pubs", "practice", "items", "reviewed", "last-review"], with: bad), path: "pubs.practice.items.reviewed.last-review")
    }
    expectLibraryError(.array([]), path: "$")
    expectLibraryError(try seerReplacing(fixture, ["pubs", "broken", "info"], with: .array([.string("line"), .int(1)])), path: "pubs.broken.info[1]")
    expectLibraryError(try seerReplacing(fixture, ["subs", "~nec"], with: .object([:])), path: "subs.~nec")
    for field in ["who", "stack", "item"] {
        expectLibraryError(try seerReplacing(fixture, ["review", "0", field], with: nil), path: "review[0].\(field)", reason: "missing required key")
        expectLibraryError(try seerReplacing(fixture, ["review", "0", field], with: .int(1)), path: "review[0].\(field)")
    }
}

@Test func seerNamesRejectInvalidTerms() throws {
    for valid in ["a", "stack-2", "z9"] {
        #expect(try StackName(valid).rawValue == valid)
        #expect(try ItemName(valid).rawValue == valid)
    }
    for invalid in ["", "2bad", "Bad", "a_b", "a.b", "é", "a/b"] {
        #expect(throws: SeerDecodeError.self) { try StackName(invalid) }
        #expect(throws: SeerDecodeError.self) { try ItemName(invalid) }
    }
    let fixture = try seerFixture("stacks-synthetic.json")
    expectLibraryError(try seerReplacing(fixture, ["pubs", "Bad"], with: .object([:])), path: "pubs.Bad")
    for map in ["items", "review-items"] {
        expectLibraryError(try seerReplacing(fixture, ["pubs", "practice", map, "bad_id"], with: .object([:])), path: "pubs.practice.\(map).bad_id")
    }
    for field in ["stack", "item"] {
        expectLibraryError(try seerReplacing(fixture, ["review", "0", field], with: .string("Bad")), path: "review[0].\(field)")
    }
}

@Test func seerQueueEntriesWithoutCardsStillDecode() throws {
    let fixture = try seerFixture("stacks-synthetic.json")
    let library = try SeerLibrary(try seerReplacing(fixture, ["review", "0", "item"], with: .string("gone")), our: zod)
    let entry = try #require(library.queue.first)
    #expect(library.item(entry) == nil)
}

@Test func seerUnknownAndUnmodeledFieldsDoNotAffectTheLibrary() throws {
    let fixture = try seerFixture("stacks-synthetic.json")
    let expected = try SeerLibrary(fixture, our: zod)
    var source = fixture
    for path in [[], ["pubs", "practice"], ["pubs", "practice", "info"], ["pubs", "practice", "items", "reviewed"], ["pubs", "practice", "items", "reviewed", "content"], ["pubs", "practice", "items", "reviewed", "learn"], ["review", "0"]] {
        source = try seerReplacing(source, path + ["future"], with: .object(["nested": .null]))
    }
    for path in [["pubs", "practice", "contributors"], ["pubs", "practice", "items", "reviewed", "content", "comments"], ["pubs", "practice", "items", "reviewed", "content", "note-id"]] {
        source = try seerReplacing(source, path, with: nil)
    }
    #expect(try SeerLibrary(source, our: zod) == expected)
}

@Test func seerBodyTextFollowsTheWebRule() {
    #expect(SeerBody.text("plain") == "plain")
    #expect(SeerBody.text(":-  :~\n  [%title 'x']\n    ==\n;>\nBody") == "Body")
    #expect(SeerBody.text("An ordinary note\n;>\nKeep this") == "Keep this")
    #expect(SeerBody.text(";> x") == "x")
    #expect(SeerBody.text("a;>") == "")
    #expect(SeerBody.text("a;>b") == "")
    #expect(SeerBody.text("é;>\nü") == "ü")
}

private func expectLibraryError(_ json: JSONValue, path: String, reason: String? = nil) {
    do {
        _ = try SeerLibrary(json, our: zod)
        Issue.record("expected decode error at \(path)")
    } catch {
        #expect(error.path == path)
        if let reason { #expect(error.reason == reason) }
        #expect(!error.reason.isEmpty)
    }
}

func seerReplacing(_ value: JSONValue, _ path: [String], with replacement: JSONValue?) throws -> JSONValue {
    let first = try #require(path.first)
    let rest = Array(path.dropFirst())
    switch value {
    case var .object(fields):
        if rest.isEmpty {
            fields[first] = replacement
        } else {
            fields[first] = try seerReplacing(#require(fields[first]), rest, with: replacement)
        }
        return .object(fields)
    case var .array(values):
        let index = try #require(Int(first))
        try #require(values.indices.contains(index))
        if rest.isEmpty {
            values[index] = try #require(replacement)
        } else {
            values[index] = try seerReplacing(values[index], rest, with: replacement)
        }
        return .array(values)
    default:
        throw SeerDecodeError(path: path.joined(separator: "."), reason: "invalid test mutation")
    }
}
