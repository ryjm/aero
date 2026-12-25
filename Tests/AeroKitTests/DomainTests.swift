import Foundation
import Testing
@testable import AeroKit

@Test func shipsByClass() {
    #expect(Ship("~zod")?.clan == .galaxy)
    #expect(Ship("~nec")?.clan == .galaxy)
    #expect(Ship("~marzod")?.clan == .star)
    #expect(Ship("~sampel-palnet")?.clan == .planet)
    #expect(Ship("~dalwel-fadrun")?.clan == .planet)
    #expect(Ship("~doznec-sampel-palnet")?.clan == .moon)
    #expect(Ship("~master-littel-wolfur")?.clan == .moon)
    #expect(Ship("~mister-dister-dozzod-dozzod")?.clan == .moon)
    #expect(Ship("~doznec--dozzod-dozzod-dozzod-dozzod")?.clan == .comet)
    #expect(Ship("~hassun-hassel-pinrec-dilleg--sitmes-tolrus-lidmeg-marzod")?.clan == .comet)
}

@Test func shipAtomsUseUnobscuredLittleEndianBytes() {
    // https://github.com/urbit/urbit-ob/blob/3808c277fba9444a30946fc38c84c4751eae8d5f/test/co.test.js
    // The moon adds 1 << 32 to the reference planet's atom, preserving its suffix.
    #expect(Ship("~zod")?.atomBytes == [])
    #expect(Ship("~binzod")?.atomBytes == [0, 2])
    #expect(Ship("~poldec-tonteg")?.atomBytes == [0, 3, 151])
    #expect(Ship("~doznec-poldec-tonteg")?.atomBytes == [0, 3, 151, 0, 1])
    #expect(Ship("~doznec--dozzod-dozzod-dozzod-dozzod")?.atomBytes == [0, 0, 0, 0, 0, 0, 0, 0, 1])
}

@Test func shipNames() {
    let planet = Ship("~sampel-palnet")
    #expect(planet?.name == "~sampel-palnet")
    #expect(planet?.bare == "sampel-palnet")
    #expect(Ship("sampel-palnet") == nil)
    #expect(Ship("~not-a-ship") == nil)
    #expect(Ship("~zod-zod") == nil)
    #expect(Ship("~dozzod") == nil)
    #expect(Ship("~Sampel-palnet") == nil)
    #expect(Ship("") == nil)
}

@Test func paths() throws {
    let charges = try ShipPath("/charges")
    #expect(charges.knots == ["charges"])
    #expect(charges.wire == "/charges")
    let nested = try ShipPath("/foo/bar-2")
    #expect(nested.wire == "/foo/bar-2")
    #expect(try ShipPath("/").knots.isEmpty)
    #expect(try ShipPath("/groups/~zod/1.2.3").wire == "/groups/~zod/1.2.3")
    #expect(try ShipPath("/~/negotiate/status/json").wire == "/~/negotiate/status/json")
    #expect(try ShipPath("/desk/_v2").wire == "/desk/_v2")
    #expect(try ShipPath("/a/.../.b/c.").knots == ["a", "...", ".b", "c."])
    #expect(throws: AeroError.invalidPath("charges")) { try ShipPath("charges") }
    #expect(throws: AeroError.invalidPath("/Foo")) { try ShipPath("/Foo") }
    #expect(throws: AeroError.invalidPath("/a//b")) { try ShipPath("/a//b") }
    #expect(throws: AeroError.invalidPath("")) { try ShipPath("") }
    for raw in ["/.", "/..", "/a/./b", "/a/../b", "/a/.."] {
        #expect(throws: AeroError.invalidPath(raw)) { try ShipPath(raw) }
    }
}

@Test func jsonRoundTrip() throws {
    let raw = #"{"b":[true,null,"x"],"a":1,"n":1.5}"#
    let value = try JSONValue.parse(Data(raw.utf8))
    #expect(value == .object([
        "b": .array([.bool(true), .null, .string("x")]),
        "a": .int(1),
        "n": .double(1.5),
    ]))
    let again = try JSONValue.parse(value.utf8())
    #expect(again == value)
}

@Test func jsonRejectsGarbage() {
    #expect(throws: AeroError.self) { try JSONValue.parse(Data("{} trailing".utf8)) }
    #expect(throws: AeroError.self) { try JSONValue.parse(Data("{".utf8)) }
    #expect(throws: AeroError.self) { try JSONValue.parse(Data("01".utf8)) }
}

@Test func jsonStringEscapes() throws {
    let value = try JSONValue.parse(Data(#""a\"b\n\u0041""#.utf8))
    #expect(value == .string("a\"b\nA"))
    let grin = try JSONValue.parse(Data(#""\uD83D\uDE00""#.utf8))
    #expect(grin == .string("\u{1F600}"))
    #expect(throws: AeroError.self) { try JSONValue.parse(Data(#""\uD83D""#.utf8)) }
    #expect(throws: AeroError.self) { try JSONValue.parse(Data("9223372036854775808".utf8)) }
}

@Test func channelEventsFromWireJSON() throws {
    let poke = try ChannelEvent(.object([
        "id": .int(1),
        "response": .string("poke"),
        "ok": .string("ok"),
    ]))
    #expect(poke == .pokeAck(id: 1, result: .ok))

    let failed = try ChannelEvent(.object([
        "id": .int(2),
        "response": .string("poke"),
        "err": .string("nope"),
    ]))
    #expect(failed == .pokeAck(id: 2, result: .err("nope")))

    let watch = try ChannelEvent(.object([
        "id": .int(3),
        "response": .string("subscribe"),
        "ok": .string("ok"),
    ]))
    #expect(watch == .watchAck(id: 3, result: .ok))

    let fact = try ChannelEvent(.object([
        "id": .int(4),
        "response": .string("diff"),
        "json": .object(["n": .int(1)]),
        "mark": .string("json"),
    ]))
    #expect(fact == .fact(id: 4, json: .object(["n": .int(1)]), mark: "json"))

    let kick = try ChannelEvent(.object([
        "id": .int(4),
        "response": .string("quit"),
    ]))
    #expect(kick == .kick(id: 4))

    #expect(throws: AeroError.self) {
        try ChannelEvent(.object(["id": .int(1), "response": .string("nope")]))
    }
}
