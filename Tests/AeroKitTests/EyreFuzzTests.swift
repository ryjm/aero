import Foundation
import FuzzSupport
import Testing
@testable import AeroKit

@Suite(.enabled(if: Fuzz.enabled)) struct EyreFuzzTests {
    @Test func framesDoNotDependOnChunking() {
        let report = Fuzz.run("sse-chunking", cases: 60_000) { random in
            let wire = random.oneIn(3) ? random.bytes(upTo: 400) : random.eyreWire()
            let limits = random.oneIn(2) ? SSEParser.Limits() : SSEParser.Limits(line: random.below(160), event: random.below(160))
            let want = referenceFrames(wire, limits)
            var parser = SSEParser(limits: limits)
            var got: [Frame] = []
            var offset = 0
            for width in random.chunks(total: wire.count) {
                got += parser.append(Data(wire[offset..<(offset + width)])).map(Frame.init)
                offset += width
            }
            try checkEqual(got, want.frames, "chunked frames")
            try checkEqual(parser.failure, want.fits ? nil : .malformedEvent("size"), "size limit")
        }
        #expect(report.failures.isEmpty)
    }

    @Test func mutatedStreamsDecodeOrFailCleanly() {
        let report = Fuzz.run("eyre-events", cases: 60_000) { random in
            let wire = random.mutated(random.eyreWire(), edits: 6, tokens: eyreTokens)
            var parser = SSEParser()
            for frame in parser.append(Data(wire)) {
                switch ChannelEventDecoding(frame.data) {
                case let .event(event): try checkEqual(try ChannelEvent(event.wire), event, "event round trip")
                case let .operationFailure(id, _): try check(id >= 0, "negative operation id \(id)")
                case .invalid: break
                }
            }
        }
        #expect(report.failures.isEmpty)
    }

    @Test func eventsDecodeFromArbitraryJSON() {
        let report = Fuzz.run("eyre-event-json", cases: 80_000) { random in
            let json = random.mutated(random.eyreEvent())
            guard let event = try? ChannelEvent(json) else { return }
            try checkEqual(try ChannelEvent(event.wire), event, "event round trip")
        }
        #expect(report.failures.isEmpty)
    }

    @Test func backoffStaysWithinItsCap() {
        let report = Fuzz.run("reconnect-backoff", cases: 50_000) { random in
            let attempt = Int(random.int64() & .max), base = random.below(60_000), cap = random.below(60_000)
            let delay = AeroSession.backoff(attempt: attempt, baseMS: base, capMS: cap)
            let next = AeroSession.backoff(attempt: max(attempt, attempt &+ 1), baseMS: base, capMS: cap)
            try check(delay >= .zero && delay <= .milliseconds(cap), "\(delay) is outside 0...\(cap)ms")
            try check(next >= delay, "attempt \(attempt) waits longer than the one after it")
        }
        #expect(report.failures.isEmpty)
    }
}

private struct Frame: Equatable {
    let id: String
    let data: [UInt8]

    init(id: String, data: [UInt8]) {
        self.id = id
        self.data = data
    }

    init(_ frame: (id: String, data: Data)) { self.init(id: frame.id, data: Array(frame.data)) }
}

private func referenceFrames(_ wire: [UInt8], _ limits: SSEParser.Limits) -> (frames: [Frame], fits: Bool) {
    var frames: [Frame] = []
    var id: String?
    var data: [UInt8] = []
    let lines = wire.split(separator: 0x0A, omittingEmptySubsequences: false)
    for (index, var line) in lines.enumerated() {
        if line.count > limits.line { return (frames, false) }
        if index == lines.count - 1 { break }
        if line.last == 0x0D { line = line.dropLast() }
        if line.isEmpty {
            if let id, !data.isEmpty { frames.append(Frame(id: id, data: data)) }
            id = nil
            data = []
        } else if line.starts(with: "id:".utf8) {
            id = String(decoding: line.dropFirst(3), as: UTF8.self).trimmingCharacters(in: .whitespaces)
        } else if line.starts(with: "data:".utf8) {
            var body = line.dropFirst(5)
            if body.first == 0x20 { body = body.dropFirst() }
            data += (data.isEmpty ? [] : [0x0A]) + body
            if data.count > limits.event { return (frames, false) }
        }
    }
    return (frames, true)
}

private let eyreTokens = ["\n\n", "\r\n", "id:", "id: ", "data:", "data: ", ":\n", "\"id\":", "\"response\":\"diff\"", "\"err\":", "null", "-1", "9223372036854775808"]

extension ChannelEvent {
    fileprivate var wire: JSONValue {
        func ack(_ id: Int, _ response: String, _ result: Ack) -> JSONValue {
            switch result {
            case .ok: .object(["id": .int(Int64(id)), "response": .string(response), "ok": .string("ok")])
            case let .err(text): .object(["id": .int(Int64(id)), "response": .string(response), "err": .string(text)])
            }
        }
        switch self {
        case let .pokeAck(id, result): return ack(id, "poke", result)
        case let .watchAck(id, result): return ack(id, "subscribe", result)
        case let .fact(id, json, mark):
            var fields: JSONObject = ["id": .int(Int64(id)), "response": .string("diff"), "json": json]
            fields["mark"] = mark.map(JSONValue.string)
            return .object(fields)
        case let .kick(id), let .interrupted(id):
            return .object(["id": .int(Int64(id)), "response": .string("quit")])
        }
    }
}

extension FuzzRandom {
    mutating func eyreEvent() -> JSONValue {
        let id = JSONValue.int(oneIn(6) ? int64() : Int64(below(9)))
        switch below(5) {
        case 0: return .object(["id": id, "response": .string("poke"), "ok": .string("ok")])
        case 1: return .object(["id": id, "response": .string("poke"), "err": .array([.string(text()), json(depth: 1)])])
        case 2: return .object(["id": id, "response": .string("subscribe"), "ok": .string("ok")])
        case 3: return .object(["id": id, "response": .string("quit")])
        default: return .object(["id": id, "response": .string("diff"), "json": json(), "mark": .string(text(upTo: 8))])
        }
    }

    fileprivate mutating func eyreWire() -> [UInt8] {
        var out: [UInt8] = []
        for serial in 0..<(1 + below(6)) {
            let end = pick(["\n", "\n", "\r\n"])
            if oneIn(4) { out += Array(":\(text(upTo: 4))\(end)".utf8) }
            if !oneIn(12) { out += Array("id: \(oneIn(9) ? Int(int64()) : serial)\(end)".utf8) }
            if oneIn(9) { out += Array("data:\(end)".utf8) }
            out += Array("data: \(eyreEvent().jsonText())\(end)\(end)".utf8)
        }
        return out
    }
}
