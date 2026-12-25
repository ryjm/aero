import Foundation
import Testing
@testable import AeroKit

@Test(.timeLimit(.minutes(1))) func sseParsesAMegabyteLineInSmallChunks() async throws {
    let payload = Data(repeating: 0x78, count: 1_048_576)
    var wire = Data("id: large\ndata: ".utf8)
    wire.append(payload)
    wire.append(Data("\n\n".utf8))
    var parser = SSEParser()
    var frames: [(id: String, data: Data)] = []
    for offset in stride(from: 0, to: wire.count, by: 64) {
        try Task.checkCancellation()
        frames += parser.append(wire[offset..<min(offset + 64, wire.count)])
        if offset.isMultiple(of: 16_384) { await Task.yield() }
    }
    #expect(frames.map(\.id) == ["large"])
    #expect(frames.map(\.data) == [payload])
}

@Test func sseFramesSurviveEveryByteSplit() {
    let wire = Data(": heartbeat\r\nid:  12 \r\nevent: ignored\r\ndata: {\"text\":\"café 🛩️\",\r\ndata: \"n\":12}\r\n\r\nid:13\ndata: [true,null]\n\nid:14\ndata: incomplete".utf8)
    let payloads = [Data("{\"text\":\"café 🛩️\",\n\"n\":12}".utf8), Data("[true,null]".utf8)]
    for split in 0...wire.count {
        var parser = SSEParser()
        let frames = parser.append(Data(wire.prefix(split))) + parser.append(Data(wire.dropFirst(split)))
        #expect(frames.map(\.id) == ["12", "13"])
        #expect(frames.map(\.data) == payloads)
        let last = parser.append(Data("\n\n".utf8))
        #expect(last.map(\.id) == ["14"])
        #expect(last.map(\.data) == [Data("incomplete".utf8)])
    }
}

@Test func sseFramesSurviveFragmentationAndRetainTheirPayloads() {
    let values = (0..<64).map { String(repeating: "é😀", count: $0 + 1) }
    let wire = Data(values.enumerated().map { "id: \($0.offset)\ndata: \($0.element)\n\n" }.joined().utf8)
    for width in [1, 2, 7, 31, 256, wire.count] {
        var parser = SSEParser()
        var frames: [(id: String, data: Data)] = []
        for offset in stride(from: 0, to: wire.count, by: width) {
            frames += parser.append(wire.subdata(in: offset..<min(offset + width, wire.count)))
        }
        _ = parser.append(Data("id: 99\ndata: replacement\n\n".utf8))
        #expect(frames.map(\.id) == values.indices.map(String.init))
        #expect(frames.map(\.data) == values.map { Data($0.utf8) })
    }
}

@Test func sseAcceptsSlicedChunksAndEmptyAppends() {
    let wire = Data("discardid:7\r\ndata: first\r\ndata: second\r\n\r\n".utf8).dropFirst(7)
    for split in wire.startIndex...wire.endIndex {
        var parser = SSEParser()
        let first = parser.append(wire[..<split])
        #expect(parser.append(Data()).isEmpty)
        let last = parser.append(wire[split...])
        #expect((first + last).map(\.id) == ["7"])
        #expect((first + last).map(\.data) == [Data("first\nsecond".utf8)])
    }
}

@Test func sseIgnoresCommentsAndIncompleteFields() {
    let wire = Data(": ping\nretry: 10\nid\nid:lost\n\nid:empty\ndata:\n\ndata:orphan\n\nid:old\nid:new\ndata: one\ndata:  two\n\n".utf8)
    for width in [1, 3, wire.count] {
        var parser = SSEParser()
        let frames = stride(from: 0, to: wire.count, by: width).flatMap {
            parser.append(wire[$0..<min($0 + width, wire.count)])
        }
        #expect(frames.map(\.id) == ["new"])
        #expect(frames.map(\.data) == [Data("one\n two".utf8)])
    }
}

/// The limits are one byte short of what the second event needs, wherever the chunks fall.
@Test(arguments: [
    ("data:abcd\n\n", line: 8, event: 9),
    ("data:abc\r\n\r\n", line: 8, event: 9),
    ("data:abcd\n\n", line: 9, event: 3),
    ("data:ab\ndata:c\n\n", line: 9, event: 3),
])
func sseStopsAtALineOrAnEventOverItsLimit(_ second: String, line: Int, event: Int) {
    let wire = Data("id:1\ndata:a\n\nid:2\n\(second)id:3\ndata:a\n\n".utf8)
    for split in 0...wire.count {
        var parser = SSEParser(limits: SSEParser.Limits(line: line, event: event))
        #expect((parser.append(wire[..<split]) + parser.append(wire[split...])).map(\.id) == ["1"])
        #expect(parser.failure == .malformedEvent("size"))
        #expect(parser.append(Data("\n\nid:4\ndata:a\n\n".utf8)).isEmpty)

        var roomier = SSEParser(limits: SSEParser.Limits(line: line + 1, event: event + 1))
        #expect((roomier.append(wire[..<split]) + roomier.append(wire[split...])).map(\.id) == ["1", "2", "3"])
        #expect(roomier.failure == nil)
    }
}

@Test func sseDoesNotWaitForALineToEndToRefuseIt() {
    var parser = SSEParser(limits: SSEParser.Limits(line: 1_000, event: 1_000))
    #expect(parser.append(Data(repeating: 0x78, count: 1_000)).isEmpty)
    #expect(parser.failure == nil)
    #expect(parser.append(Data([0x78])).isEmpty)
    #expect(parser.failure == .malformedEvent("size"))
}

@Test func jsonPreservesNestedValuesAndCanonicalWireText() throws {
    let value = JSONValue.object([
        "z": .array([.int(.min), .int(.max), .double(-0.0), .bool(false), .null]),
        "a": .object(["text": .string("é😀\n\t\u{0000}\"\\")]),
    ])
    let golden = #"{"a":{"text":"é😀\n\t\u0000\"\\"},"z":[-9223372036854775808,9223372036854775807,-0.0,false,null]}"#
    #expect(value.jsonText() == golden)
    #expect(value.utf8() == Data(golden.utf8))
    #expect(try JSONValue.parse(Data(golden.utf8)) == value)
    let parsed = try JSONValue.parse(Data(#"{"same":1,"same":2,"escaped":"\uD83D\uDE00","integer":9007199254740993}"#.utf8))
    #expect(parsed == .object(["same": .int(2), "escaped": .string("😀"), "integer": .int(9_007_199_254_740_993)]))
}

@Test func jsonEscapesQuotesBackslashesAndControlsOnly() {
    let short = ["\n": "\\n", "\r": "\\r", "\t": "\\t", "\"": "\\\"", "\\": "\\\\"]
    for code in UInt8(0)..<0x80 {
        let text = String(Unicode.Scalar(code))
        let written = short[text] ?? (code < 0x20 ? String(format: "\\u%04x", Int(code)) : text)
        #expect(JSONValue.string("é\(text)\(text)🛩️").jsonText().utf8.elementsEqual("\"é\(written)\(written)🛩️\"".utf8))
        #expect(JSONValue.object([text: .null]).utf8() == Data("{\"\(written)\":null}".utf8))
    }
}

#if canImport(Darwin)
@Test func jsonWritesTextThatFoundationStillOwns() {
    let units = Array("café \"漢字\"\u{1} 🛩️, 24 kn".utf16)
    let text = NSString(characters: units, length: units.count) as String
    #expect(JSONValue.object([text: .string(text)]).jsonText() == #"{"café \"漢字\"\u0001 🛩️, 24 kn":"café \"漢字\"\u0001 🛩️, 24 kn"}"#)
    #expect(JSONObject([text: .null]) == [String(decoding: units, as: UTF16.self): .null])
}
#endif

@Test(arguments: ["-", "1.", "1e", "1e+", "1e999", "-9223372036854775809", "[1,]", "{\"a\":1,}", #""\uDC00""#, #""\uD800\u0041""#])
func jsonRejectsMalformedBoundaries(_ text: String) {
    #expect(throws: AeroError.self) { try JSONValue.parse(Data(text.utf8)) }
}

@Test(arguments: [("[", "]"), ("{\"a\":", "}")])
func jsonNestsOnlyAsDeepAsTheStackCanHold(open: String, close: String) throws {
    func nested(_ depth: Int) -> Data {
        Data((String(repeating: open, count: depth) + "1" + String(repeating: close, count: depth)).utf8)
    }
    let deepest = try JSONValue.parse(nested(JSONValue.maxDepth))
    #expect(deepest.utf8() == nested(JSONValue.maxDepth))
    #expect(Set([deepest, deepest]).count == 1)
    #expect(throws: AeroError.invalidJSON("nested too deeply")) { try JSONValue.parse(nested(JSONValue.maxDepth + 1)) }
    #expect(throws: AeroError.invalidJSON("nested too deeply")) { try JSONValue.parse(Data(String(repeating: open, count: 100_000).utf8)) }
}

@Test func jsonDepthCountsOnlyOpenContainers() throws {
    let siblings = Array(repeating: "[[]]", count: JSONValue.maxDepth * 2).joined(separator: ",")
    #expect(try JSONValue.parse(Data("[\(siblings)]".utf8)).utf8() == Data("[\(siblings)]".utf8))
}

@Test func jsonKeysThatOnlyLookAlikeStayApart() throws {
    let composed = "\u{E9}", decomposed = "e\u{301}"
    let text = "{\"\(decomposed)\":2,\"\(composed)\":1}"
    let value = try JSONValue.parse(Data(text.utf8))
    guard case var .object(fields) = value else {
        Issue.record("\(value) is not an object")
        return
    }
    #expect(fields.count == 2)
    #expect(fields[composed] == .int(1))
    #expect(fields[decomposed] == .int(2))
    #expect(value.jsonText().utf8.elementsEqual(text.utf8))
    fields[decomposed] = nil
    #expect(fields == [composed: .int(1)])
    #expect(fields != [decomposed: .int(1)])
    #expect(Set([fields, [decomposed: .int(1)]]).count == 2)
}

@Test func jsonObjectsReadLikeDictionaries() {
    var fields: JSONObject = ["b": .int(2), "a": .int(1)]
    #expect(fields.keys.sorted() == ["a", "b"])
    #expect(Set(fields.values) == [.int(1), .int(2)])
    #expect(fields == JSONObject(["a": .int(1), "b": .int(2)]))
    #expect(fields.reduce(into: [:]) { $0[$1.key] = $1.value } == ["a": JSONValue.int(1), "b": .int(2)])
    #expect(fields["c"] == nil)
    fields["a"] = nil
    #expect(fields.count == 1)
    #expect(JSONObject().isEmpty)
    #expect(String(describing: fields) == #"{"b":2}"#)
}

@Test func jsonKeysSortByBytes() throws {
    let text = #"{"Z":1,"a":2,"e\#u{301}":3,"\#u{E9}2":4,"\#u{FF5E}":5,"\#u{1F600}":6}"#
    #expect(try JSONValue.parse(Data(text.utf8)).jsonText().utf8.elementsEqual(text.utf8))
}
