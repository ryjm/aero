import AeroKit
import Foundation
import Testing
@testable import Aero

@Test func seerMasterResolvesCardsAndBrandedIDs() throws {
    let stacks = try SeerStacks(seerFixture("stacks-master.json"))
    #expect(stacks.pubs.count == 2)
    #expect(stacks.pubs.values.map { $0.items.count }.sorted() == [3, 3])
    #expect(stacks.pubs.values.map { $0.reviewItems.count }.sorted() == [3, 3])
    #expect(stacks.reviewQueue.count == 6)
    #expect(stacks.reviewQueue.map { $0.item.name.rawValue } == ["catalog", "canary", "config", "command-shape", "affected-limit", "authority"])
    let entry = try #require(stacks.reviewQueue.first { $0.item.name.rawValue == "canary" })
    #expect(entry.stack == (try StackName("seer-arch-bridge")))
    #expect(entry.item.name == (try ItemName("canary")))
    #expect(entry.who == Ship("~master-littel-wolfur"))
    #expect(entry.item.content.title == "Alignment canary")
    #expect(entry.item.content.front == ":-  :~\n  [%author '~master-littel-wolfur']\n  [%last-modified '~2026.09.11..22.56.04..e2e4']\n  [%title 'Alignment canary']\n  [%date-created '~2026.09.11..22.56.04..e2e4']\n    ==\n;>\nWhat does check-ship-alignment.mjs verify?")
    #expect(entry.item.content.back == ":-  :~\n  [%author '~master-littel-wolfur']\n  [%last-modified '~2026.09.11..22.56.04..e2e4']\n  [%title 'Alignment canary']\n  [%date-created '~2026.09.11..22.56.04..e2e4']\n    ==\n;>\nRead-only release canary: all 48 entries of seer-tool-contract.json (names, exact schemas, no unknown seer/* tools), orientation (32 KiB), a library read (4 KiB), watermark resume, and an unknown-operation receipt.\nExit 0 aligned, 1 drift, 2 config/connectivity. ensureToolCoverage at startup checks only the 31 required names, not stale extras.")
    #expect(stacks.reviewQueue.allSatisfy { $0.item.lastReviewMilliseconds == nil })
    #expect(entry.item.learn.ease == 2.5)
    #expect(entry.item.learn.intervalSeconds == 0)
    #expect(entry.item.learn.box == 0)
}

@Test func seerSyntheticPreservesBuildUnionAndReviewSnapshot() throws {
    let stacks = try SeerStacks(seerFixture("stacks-synthetic.json"))
    let practice = try #require(stacks.pubs[try StackName("practice")])
    guard case let .built(info) = practice.header else {
        Issue.record("expected built header")
        return
    }
    #expect(info.owner == Ship("~zod"))
    #expect(info.title == "Practice")
    let broken = try #require(stacks.pubs[try StackName("broken")])
    #expect(broken.header == .failed(["build failed", "missing source"]))
    #expect(stacks.pubs.count == 2)
    #expect(stacks.reviewQueue.count == 1)
    let entry = try #require(stacks.reviewQueue.first)
    #expect(entry.who == Ship("~nec"))
    #expect(entry.item.content.author == entry.who)
    #expect(entry.item.content.title == "Review snapshot")
    #expect(entry.item.content.front == "Review front")
    #expect(entry.item.content.back == "Review back")
    #expect(practice.items[try ItemName("reviewed")]?.content.title == "Stored card")
    #expect(entry.item.learn.ease == 2.36)
    #expect(entry.item.learn.intervalSeconds == 129600)
    #expect(entry.item.learn.box == 3)
    #expect(entry.item.lastReviewMilliseconds == 1700000000123)
    let newCard = try #require(practice.items[try ItemName("new-card")])
    #expect(newCard.lastReviewMilliseconds == nil)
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
        let stacks = try SeerStacks(source)
        let item = try #require(stacks.pubs[try StackName("practice")]?.items[try ItemName("reviewed")])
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
            expectSeerStacksError(source, path: "pubs.practice.items.reviewed.learn.\(field)")
        }
    }
}

@Test func seerReviewRejectsMissingTargetsAndWrongAuthor() throws {
    let fixture = try seerFixture("stacks-synthetic.json")
    for (field, value) in [("item", "missing"), ("item", "new-card"), ("stack", "remote"), ("who", "~zod"), ("who", "nec")] {
        let source = try seerReplacing(fixture, ["review", "0", field], with: .string(value))
        expectSeerStacksError(source, path: "review[0].\(field)")
    }
}

@Test func seerRequiredFieldsAndExactTypesReportPaths() throws {
    let fixture = try seerFixture("stacks-synthetic.json")
    let fields: [([String], JSONValue)] = [
        (["pubs"], .array([])), (["review"], .object([:])),
        (["pubs", "practice", "info"], .null),
        (["pubs", "practice", "info", "owner"], .string("zod")),
        (["pubs", "practice", "info", "title"], .bool(false)),
        (["pubs", "practice", "items"], .array([])),
        (["pubs", "practice", "review-items"], .null),
        (["pubs", "practice", "items", "reviewed", "name"], .int(1)),
        (["pubs", "practice", "items", "reviewed", "content"], .null),
        (["pubs", "practice", "items", "reviewed", "content", "note-id"], .int(1)),
        (["pubs", "practice", "items", "reviewed", "content", "author"], .string("~not-a-ship")),
        (["pubs", "practice", "items", "reviewed", "content", "title"], .null),
        (["pubs", "practice", "items", "reviewed", "content", "front"], .bool(true)),
        (["pubs", "practice", "items", "reviewed", "content", "back"], .array([])),
        (["pubs", "practice", "items", "reviewed", "learn"], .null),
        (["pubs", "practice", "items", "reviewed", "learn", "ease"], .double(2.36)),
        (["pubs", "practice", "items", "reviewed", "learn", "interval"], .int(0)),
        (["pubs", "practice", "items", "reviewed", "learn", "box"], .int(3)),
        (["pubs", "practice", "items", "reviewed", "last-review"], .string("1700000000123"))
    ]
    for (path, wrongType) in fields {
        expectSeerStacksError(try seerReplacing(fixture, path, with: wrongType), path: path.joined(separator: "."))
        expectSeerStacksError(try seerReplacing(fixture, path, with: nil), path: path.joined(separator: "."), reason: "missing required key")
    }
    for bad in [JSONValue.double(1700000000123), .bool(false)] {
        expectSeerStacksError(try seerReplacing(fixture, ["pubs", "practice", "items", "reviewed", "last-review"], with: bad), path: "pubs.practice.items.reviewed.last-review")
    }
    expectSeerStacksError(.array([]), path: "$")
    expectSeerStacksError(try seerReplacing(fixture, ["pubs", "broken", "info"], with: .array([.string("line"), .int(1)])), path: "pubs.broken.info[1]")
    for field in ["who", "stack", "item"] {
        expectSeerStacksError(try seerReplacing(fixture, ["review", "0", field], with: nil), path: "review[0].\(field)", reason: "missing required key")
        expectSeerStacksError(try seerReplacing(fixture, ["review", "0", field], with: .int(1)), path: "review[0].\(field)")
    }
}

@Test func seerNamesRejectInvalidTermsAndMismatchedIdentity() throws {
    for valid in ["a", "stack-2", "z9"] {
        #expect(try StackName(valid).rawValue == valid)
        #expect(try ItemName(valid).rawValue == valid)
    }
    for invalid in ["", "2bad", "Bad", "a_b", "a.b", "é", "a/b"] {
        #expect(throws: SeerDecodeError.self) { try StackName(invalid) }
        #expect(throws: SeerDecodeError.self) { try ItemName(invalid) }
    }
    let fixture = try seerFixture("stacks-synthetic.json")
    expectSeerStacksError(try seerReplacing(fixture, ["pubs", "Bad"], with: .object([:])), path: "pubs.Bad")
    for map in ["items", "review-items"] {
        expectSeerStacksError(try seerReplacing(fixture, ["pubs", "practice", map, "bad_id"], with: .object([:])), path: "pubs.practice.\(map).bad_id")
    }
    for path in [["name"], ["content", "note-id"]] {
        let full = ["pubs", "practice", "items", "reviewed"] + path
        expectSeerStacksError(try seerReplacing(fixture, full, with: .string("different")), path: full.joined(separator: "."))
    }
    for field in ["stack", "item"] {
        expectSeerStacksError(try seerReplacing(fixture, ["review", "0", field], with: .string("Bad")), path: "review[0].\(field)")
    }
}

@Test func seerUnknownAndUnmodeledFieldsDoNotAffectReview() throws {
    let fixture = try seerFixture("stacks-synthetic.json")
    let expected = try SeerStacks(fixture)
    var source = fixture
    for path in [[], ["pubs", "practice"], ["pubs", "practice", "info"], ["pubs", "practice", "items", "reviewed"], ["pubs", "practice", "items", "reviewed", "content"], ["pubs", "practice", "items", "reviewed", "learn"], ["review", "0"]] {
        source = try seerReplacing(source, path + ["future"], with: .object(["nested": .null]))
    }
    for path in [["subs"], ["pubs", "practice", "contributors"], ["pubs", "practice", "subscribers"], ["pubs", "practice", "items", "reviewed", "content", "comments"]] {
        source = try seerReplacing(source, path, with: nil)
    }
    #expect(try SeerStacks(source) == expected)
}

private func expectSeerStacksError(_ json: JSONValue, path: String, reason: String? = nil) {
    do {
        _ = try SeerStacks(json)
        Issue.record("expected decode error at \(path)")
    } catch {
        #expect(error.path == path)
        if let reason { #expect(error.reason == reason) }
        #expect(!error.reason.isEmpty)
    }
}

private func seerReplacing(_ value: JSONValue, _ path: [String], with replacement: JSONValue?) throws -> JSONValue {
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
