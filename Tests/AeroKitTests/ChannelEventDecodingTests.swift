import Foundation
import Testing
@testable import AeroKit

private enum DecodingOutcome: Equatable {
    case delivered(ChannelEvent)
    case attributed(id: Int, error: String)
    case reset(error: String)

    init(_ decoding: ChannelEventDecoding) {
        switch decoding {
        case let .event(event):
            self = .delivered(event)
        case let .operationFailure(id, error):
            self = .attributed(id: id, error: String(reflecting: error))
        case let .invalid(error):
            self = .reset(error: String(reflecting: error))
        }
    }

    var kind: String {
        switch self {
        case .delivered: "delivered"
        case .attributed: "attributed"
        case .reset: "reset"
        }
    }
}

private enum FrozenPreParseOnceDecision {
    static func outcome(_ data: Data) -> DecodingOutcome {
        do {
            let json = try JSONValue.parse(data)
            return .delivered(try ChannelEvent(json))
        } catch {
            if let id = operationID(in: data) {
                return .attributed(id: id, error: String(reflecting: error))
            }
            return .reset(error: String(reflecting: error))
        }
    }

    private static func operationID(in data: Data) -> Int? {
        guard let json = try? JSONValue.parse(data),
              case let .object(fields) = json,
              case let .int(number) = fields["id"],
              let id = Int(exactly: number), id >= 0
        else { return nil }
        return id
    }
}

private struct SplitMix64: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private let validFrames: [String] = [
    #"{"id":1,"response":"poke","ok":"ok"}"#,
    #"{"id":2,"response":"poke","err":["bad","poke"]}"#,
    #"{"id":3,"response":"subscribe","ok":"ok"}"#,
    #"{"id":4,"response":"subscribe","err":"nope"}"#,
    #"{"id":5,"response":"diff","json":{"a":[1,2.5,true,null,"é😀"]},"mark":"json"}"#,
    #"{"id":6,"response":"diff","json":-12}"#,
    #"{"id":7,"response":"quit"}"#,
    #"{"id":0,"response":"poke","ok":null}"#,
    #"{"id":9223372036854775807,"response":"quit"}"#,
]

private let malformedText: [String] = [
    "",
    " ",
    "{",
    "nul",
    #"{"id":1,"#,
    #"{"id":1}x"#,
    #"[1,]"#,
    #"{"id":01,"response":"quit"}"#,
    #""abc"#,
    #"{"id":1,"response":"poke","ok":tru}"#,
    #"{"id":1,"response":"\q"}"#,
    #"{"id":1,"response":"\ud800"}"#,
    "{}",
    #"{"id":1}"#,
    #"{"response":"poke","ok":"ok"}"#,
    #"{"id":1,"response":"poke"}"#,
    #"{"id":2,"response":"diff"}"#,
    #"{"id":3,"response":"diff","json":1,"mark":5}"#,
    #"{"id":4,"response":7}"#,
    #"{"id":"1","response":"poke","ok":"ok"}"#,
    #"{"id":"1","response":"poke"}"#,
    #"{"id":1.0,"response":"poke"}"#,
    #"{"id":-1,"response":"poke"}"#,
    #"{"id":1e30,"response":"poke"}"#,
    #"{"id":null,"response":"poke"}"#,
    #"{"id":true,"response":"poke"}"#,
    #"{"id":[1],"response":"poke"}"#,
    #"{"id":-0,"response":"poke"}"#,
    #"{"id":9223372036854775807,"response":"poke"}"#,
    #"{"id":9223372036854775808,"response":"poke"}"#,
    #"{"id":5,"response":"nope"}"#,
    #"{"id":6,"response":"diff","json":{},"mark":null}"#,
    "1",
    #""text""#,
    "[]",
    "null",
    "true",
    #"[{"id":1,"response":"quit"}]"#,
]

private let invalidUTF8: [Data] = [
    Data([0xFF]),
    Data([0xC0, 0x80]),
    Data([0x80]),
    Data(#"{"id":1,"response":""#.utf8) + Data([0xC3]) + Data(#""}"#.utf8),
    Data(#"{"id":1,"response":"quit"}"#.utf8) + Data([0xFE]),
    Data(#"{"id":2,"#.utf8) + Data([0xED, 0xA0, 0x80]) + Data(#":1,"response":"quit"}"#.utf8),
]

private let namedFrames: [Data] = (validFrames + malformedText).map { Data($0.utf8) } + invalidUTF8

private let mutationBytes: [UInt8] = Array(#"{}[]":,-+.0123456789eE \"#.utf8) + [0x00, 0x0A, 0x80, 0xC3, 0xFF]

private func mutate(_ frame: Data, using rng: inout SplitMix64) -> Data {
    var bytes = Array(frame)
    for _ in 0..<Int.random(in: 1...3, using: &rng) {
        let position = bytes.isEmpty ? 0 : Int.random(in: 0..<bytes.count, using: &rng)
        switch Int.random(in: 0..<5, using: &rng) {
        case 0 where !bytes.isEmpty:
            bytes[position] = mutationBytes.randomElement(using: &rng)!
        case 1 where !bytes.isEmpty:
            bytes.remove(at: position)
        case 2:
            bytes.insert(mutationBytes.randomElement(using: &rng)!, at: position)
        case 3 where !bytes.isEmpty:
            let end = min(bytes.count, position + Int.random(in: 1...8, using: &rng))
            bytes.insert(contentsOf: bytes[position..<end], at: end)
        default:
            bytes.removeSubrange(position..<bytes.count)
        }
    }
    return Data(bytes)
}

@Test func channelEventDecodingMatchesTheFrozenPreParseOnceDecision() {
    var rng = SplitMix64(state: 0x5EED_0088_F8CF)
    let seeds = validFrames.map { Data($0.utf8) }
    let mutants = (0..<1_500).map { _ in mutate(seeds.randomElement(using: &rng)!, using: &rng) }
    var kinds: [String: Int] = [:]
    for frame in namedFrames + mutants {
        let outcome = DecodingOutcome(ChannelEventDecoding(frame))
        #expect(outcome == FrozenPreParseOnceDecision.outcome(frame), "\(Array(frame))")
        kinds[outcome.kind, default: 0] += 1
    }
    #expect(kinds.keys.sorted() == ["attributed", "delivered", "reset"])
    #expect(kinds.values.allSatisfy { $0 >= 20 }, "\(kinds)")
}
