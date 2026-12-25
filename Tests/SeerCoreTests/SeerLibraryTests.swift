import AeroKit
import Foundation
import Testing
@testable import SeerCore

@Test func seerErrorsNameThePlaceTheyFound() throws {
    let root = SeerCursor(SeerSamples.json(#"{"a":[0,{"b":{"c":"d"}}]}"#))
    let nested = try root.field("a").array()[1].field("b")
    #expect(nested.path == "a[1].b")
    #expect(try nested.entries().map { $0.cursor.path } == ["a[1].b.c"])
    #expect(throws: SeerDecodeError(path: "a[1].b.x", reason: "missing required key")) { try nested.field("x") }
    #expect(throws: SeerDecodeError(path: "a[1].b.c", reason: "expected array")) { try nested.field("c").array() }
    #expect(throws: SeerDecodeError(path: "$", reason: "expected string")) { try root.string() }
    #expect(SeerCursor(.null, path: "review").childPath("who") == "review.who")
}

private func learn(ease: String = ".2.5", interval: String = "~s0", box: String = "0") throws -> SeerLearn {
    try SeerLearn(SeerCursor(.object(["ease": .string(ease), "interval": .string(interval), "box": .string(box)])))
}

@Test func seerLearningTextReadsAsHoonPrintsIt() throws {
    let eases: [(String, Double)] = [(".2.36", 2.36), (".0", 0), (".-2.5", -2.5), (".1e-3", 0.001), (".1.5e+2", 150)]
    for (text, ease) in eases { #expect(try learn(ease: text).ease == ease) }
    let intervals: [(String, Double)] = [
        ("~s0", 0), ("~d1.h12", 129_600), ("~d2.h3.m4.s5", 183_845), ("~s0..8000", 0.5), ("~m1..0001.8000", 60 + 3.0 / 131_072),
    ]
    for (text, seconds) in intervals { #expect(try learn(interval: text).intervalSeconds == seconds) }
    for (text, box) in [("0", 0), ("1.024", 1_024), ("12.345.678", 12_345_678), ("1024", 1_024)] {
        #expect(try learn(box: text).box == box)
    }
}

@Test func seerLearningTextRefusesWhatHoonNeverPrints() {
    for text in ["", ".", "2.5", ".2.", ".2.3.6", ".-", ".--2", ".e3", ".2e", ".2e+", ".2.5 ", ".2\n", ".inf", ".1e999", ".٢"] {
        #expect(throws: SeerDecodeError.self, "\(text)") { try learn(ease: text) }
    }
    for text in ["", "~", "s1", "~1", "~s", "~w1", "~s1.m1", "~s1.s1", "~s1.", "~s-1", "~s1..", "~..8000", "~s1..8", "~s1..8000.", "~s1..8000..8000", "~s1..ABCD",
                 "~s1..0001.0001.0001.0001.0001", "~s٣"] {
        #expect(throws: SeerDecodeError.self, "\(text)") { try learn(interval: text) }
    }
    for text in ["", ".", "-1", "1.24", "1.0240", "1024.000", "1..024", ".123", "1.", " 1", "9.223.372.036.854.775.808", "٣"] {
        #expect(throws: SeerDecodeError.self, "\(text)") { try learn(box: text) }
    }
}

@Test(arguments: [("~s62392211200", 62_392_211_200), ("~d1000000", 86_400_000_000)])
func seerReviewsDueFromDistantFutureOnStillCount(_ interval: String, _ seconds: Double) throws {
    let text = SeerSamples.library.jsonText()
        .replacingOccurrences(of: "~d1.h12", with: interval).replacingOccurrences(of: "1700000000123", with: "1700000000000")
    let library = try SeerLibrary(SeerSamples.json(text), our: SeerSamples.our)
    let last = Date(timeIntervalSince1970: 1_700_000_000), due = last.addingTimeInterval(seconds)
    #expect(due >= .distantFuture)
    #expect(library.nextReview(after: last) == due)
    #expect(library.nextReview(after: due) == nil)
}

@Test func seerFactsChangeOnlyWhatTheyName() throws {
    let before = try SeerLibrary(SeerSamples.library, our: SeerSamples.our)
    let practice = try SeerCursor(SeerSamples.library).field("pubs").field("practice")
    let card = try practice.field("items").field("reviewed").value
    func filed(_ tag: String, _ stack: String, _ value: JSONValue) throws -> SeerPrimaryFact {
        try SeerPrimaryFact(.object([tag: .object(["~nec": .object([stack: value])])]))
    }
    let nec = try #require(Ship("~nec")), copy = try StackKey(owner: nec, name: StackName("practice"))
    var library = before
    try library.apply(filed("add-stack", "practice", practice.value))
    #expect(library.stack(copy)?.cards == before.own[copy.name]?.cards)
    try library.apply(filed("add-item", "remote", card))
    #expect(try library.item(CardKey(owner: nec, stack: StackName("remote"), item: ItemName("reviewed")))?.content.back == "Stored back")
    try library.apply(SeerPrimaryFact(.object(["delete-stack": .object(["who": .string("~nec"), "stack": .string("practice")])])))
    #expect(library.stack(copy) == nil)
    #expect(library.own == before.own)

    let orphan = try filed("add-item", "absent", card)
    #expect(throws: SeerDecodeError(path: "~nec.absent", reason: "missing parent stack")) { try library.apply(orphan) }
    #expect(throws: SeerDecodeError(path: "new-stack", reason: "unknown primary fact")) { try filed("new-stack", "practice", practice.value) }
}

@Test func seerFactsOfManyCardsAreLong() {
    func filed(_ tag: String, _ value: JSONValue) -> JSONValue { .object([tag: .object(["~zod": .object(["practice": value])])]) }
    for (count, long) in [(200, false), (201, true)] {
        let items = JSONObject(Dictionary(uniqueKeysWithValues: (0..<count).map { ("card-\($0)", JSONValue.null) }))
        #expect(SeerPrimaryFact.isLong(filed("update-stack", .object(["items": .object(items)]))) == long)
        #expect(SeerPrimaryFact.isLong(.object(["update-review": .array(Array(repeating: .null, count: count))])) == long)
    }
    let card = JSONValue.object(["who": .string("~zod"), "stack": .string("practice"), "item": .string("reviewed")])
    for short in [filed("add-item", .object(["name": .string("reviewed")])), filed("update-stack", .null), .object(["delete-item": card]), .null] {
        #expect(!SeerPrimaryFact.isLong(short))
    }
}
