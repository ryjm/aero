import AeroKit
import Foundation
import FuzzSupport
import Testing
@testable import SeerCore

@Suite(.serialized, .enabled(if: Bench.enabled)) struct SeerBenchTests {
    @Test func nounBenchmarks() throws {
        let query = SeerReadQuery(kind: .card, stack: "practice", detail: true, owner: SeerSamples.our)
        try Bench.measure("noun.query.path") { try query.path }
        let big = SeerNoun.tuple((0..<2_000).map { .cell(.cord("key-\($0 % 100)"), .cord(String(repeating: "value ", count: 8))) }.chunked(100))
        let jam = big.jam()
        Bench.measure("noun.jam", bytes: jam.count) { big.jam() }
        try Bench.measure("noun.cue", bytes: jam.count) { try SeerNoun.cue(jam) }
        let shared = ReferencingJam.encode(big)
        try Bench.measure("noun.cue.shared", bytes: shared.count) { try SeerNoun.cue(shared) }
    }

    @Test func libraryBenchmarks() throws {
        let cards = 5_000
        var random = FuzzRandom(seed: 1)
        var stacks = JSONObject()
        for stack in 0..<10 {
            var items = JSONObject()
            for item in 0..<(cards / 10) { items["card-\(item)"] = random.itemJSON("card-\(item)", owner: SeerSamples.our) }
            stacks["stack-\(stack)"] = random.stackJSON(owner: SeerSamples.our, items: items)
        }
        let json = JSONValue.object(["pubs": .object(stacks), "subs": .object([:]), "review": .array([])])
        let library = try SeerLibrary(json, our: SeerSamples.our)
        try Bench.measure("library.decode.5000", items: cards) { try SeerLibrary(json, our: SeerSamples.our) }
        Bench.measure("library.nextReview.5000", items: cards) { library.nextReview(after: .distantPast) }
        let fact = JSONValue.object(["add-item": .object(["~zod": .object(["stack-1": random.itemJSON("card-250", owner: SeerSamples.our)])])])
        try Bench.measure("library.apply.add-item") {
            var copy = library
            try copy.apply(fact)
        }
    }

    @Test func wireBenchmarks() throws {
        let date = "~2026.11.23..21.00.00..8a3f"
        Bench.measure("epoch") { SeerEpoch(date) }
        Bench.measure("date") { SeerTime.date(date) }
        try Bench.measure("evidence.reference") { try SeerEvidence.reference("0x1234.abcd") }
        try Bench.measure("question.decode") { try SeerQuestion(SeerCursor(SeerSamples.question)) }
        try Bench.measure("source.decode") { try SeerSource(SeerCursor(SeerSamples.source)) }
    }

    @Test func textBenchmarks() throws {
        let prose = String(repeating: "A gate is a core with one arm, `$`, and a %noun sample. Use |= to make one.\n", count: 25)
        let code = String(repeating: "|=  a=@ud\n  ?:  =(0 a)  1\n  (mul a $(a (dec a)))\n", count: 25)
        for (name, body) in [("prose", prose), ("code", code)] {
            Bench.measure("note.blocks.\(name)", bytes: body.utf8.count) { SeerNoteBlock<String>.split(body) }
            Bench.measure("note.\(name)", bytes: body.utf8.count) { SeerNote(body: body) }
        }
        let page = Data(ReviewPage.card("~zod|practice|gate", SeerRenderedText(title: "Gate", origin: "Practice", box: "3", front: prose, back: code)).utf8)
        try Bench.measure("rendered-head", bytes: page.count) { try SeerRenderedHead.read(page) }
    }
}

private extension Array where Element == SeerNoun {
    func chunked(_ size: Int) -> [SeerNoun] {
        stride(from: 0, to: count, by: size).map { .tuple(Array(self[$0..<Swift.min($0 + size, count)])) }
    }
}
