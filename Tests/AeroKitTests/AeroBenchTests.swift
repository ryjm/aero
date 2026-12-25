import Foundation
import FuzzSupport
import Testing
@testable import AeroKit

@Suite(.serialized, .enabled(if: Bench.enabled)) struct AeroBenchTests {
    private static let rows = JSONValue.array((0..<500).map { index in
        .object([
            "id": .int(Int64(index)), "title": .string("Task \(index), café 🛩️"), "done": .bool(index.isMultiple(of: 3)),
            "details": .object(["tags": .array([.string("work"), .string("home")]), "rank": .double(1.25), "note": .null]),
        ])
    })

    @Test func jsonBenchmarks() throws {
        let text = Self.rows.utf8()
        try Bench.measure("json.parse.rows", bytes: text.count) { try JSONValue.parse(text) }
        Bench.measure("json.encode.rows", bytes: text.count) { Self.rows.utf8() }
        let prose = JSONValue.string(String(repeating: "The quick brown fox jumps over the lazy dog.\n", count: 1_000))
        let proseText = prose.utf8()
        try Bench.measure("json.parse.prose", bytes: proseText.count) { try JSONValue.parse(proseText) }
        Bench.measure("json.encode.prose", bytes: proseText.count) { prose.utf8() }
        for (name, line) in [("escapes", "\"name\":\t\"C:\\dir\"\n"), ("unicode", "Čas letí, … — 漢字 🛩️ ")] {
            let value = JSONValue.string(String(repeating: line, count: 2_000))
            Bench.measure("json.encode.\(name)", bytes: value.utf8().count) { value.utf8() }
        }
        let numbers = JSONValue.array((0..<4_000).map { .int($0 &* 1_234_567_891) })
        let numberText = numbers.utf8()
        try Bench.measure("json.parse.integers", bytes: numberText.count) { try JSONValue.parse(numberText) }
    }

    @Test func jsonObjectBenchmarks() throws {
        let copy = try JSONValue.parse(Self.rows.utf8())
        Bench.measure("json.equal.rows", items: 500) { Self.rows == copy }
        Bench.measure("json.hash.rows", items: 500) { copy.hashValue }
        guard case let .array(values) = copy else { return }
        let objects: [JSONObject] = values.compactMap { value in if case let .object(fields) = value { fields } else { nil } }
        Bench.measure("json.lookup.rows", items: 500) {
            objects.reduce(0) { $0 + ($1["title"] == nil ? 0 : 1) + ($1["missing"] == nil ? 0 : 1) }
        }
    }

    @Test func eyreBenchmarks() throws {
        let event = #"{"id":1,"json":{"text":"café 🛩️","done":false,"items":[1,2,3]},"response":"diff"}"#
        let wire = Data((0..<1_000).map { "id: \($0)\ndata: \(event)\n\n" }.joined().utf8)
        for width in [64, 16_384] {
            let chunks = stride(from: 0, to: wire.count, by: width).map { wire.subdata(in: $0..<min($0 + width, wire.count)) }
            Bench.measure("sse.parse.chunk\(width)", bytes: wire.count, items: 1_000) {
                var parser = SSEParser()
                return chunks.reduce(0) { $0 + parser.append($1).count }
            }
        }
        let long = Data("id: 1\ndata: \(String(repeating: "x", count: 1 << 20))\n\n".utf8)
        let packets = stride(from: 0, to: long.count, by: 1_400).map { long.subdata(in: $0..<min($0 + 1_400, long.count)) }
        Bench.measure("sse.parse.line.1MB", bytes: long.count) {
            var parser = SSEParser()
            return packets.reduce(0) { $0 + parser.append($1).count }
        }
        let data = Data(event.utf8)
        Bench.measure("eyre.decode.event", bytes: data.count) { ChannelEventDecoding(data) }
    }

    @Test func urbitBenchmarks() throws {
        for name in ["~zod", "~sampel-palnet", "~dozzod-dozzod-sampel-palnet"] {
            Bench.measure("ship.parse.\(name)") { Ship(name) }
        }
        let planet = Ship("~sampel-palnet")!
        Bench.measure("ship.atomBytes") { planet.atomBytes }
        try Bench.measure("path.parse") { try ShipPath("/apps/seer/api/v1/library") }
        var fields = JSONObject()
        for index in 0..<100 {
            fields["desk\(index)"] = .object([
                "title": .string("Desk"), "color": .string("0x0"), "version": .string("1.2.3"),
                "href": .object(["site": .string("/apps/desk\(index)")]), "chad": .object(["site": .null]),
            ])
        }
        let docket = JSONValue.object(["initial": .object(fields)])
        try Bench.measure("docket.charges.100", items: 100) { try charges(in: docket) }
    }
}
