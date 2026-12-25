import AeroKit
import Foundation
import FuzzSupport
import Testing
@testable import SeerCore

@Suite(.enabled(if: Fuzz.enabled)) struct SeerNounFuzzTests {
    @Test func jamRoundTrips() {
        let report = Fuzz.run("noun-jam", cases: 40_000) { random in
            let noun = random.noun(depth: random.below(8))
            try checkEqual(try SeerNoun.cue(noun.jam()), noun, "cue(jam)")
            try checkEqual(try SeerNoun.cue(ReferencingJam.encode(noun)), noun, "cue with back-references")
        }
        #expect(report.failures.isEmpty)
    }

    @Test func brokenJamsThrow() {
        let report = Fuzz.run("noun-cue", cases: 120_000) { random in
            let jam = random.oneIn(3) ? random.bytes(upTo: 200) : random.mutated(ReferencingJam.encode(random.noun(depth: 6)))
            guard let noun = try? SeerNoun.cue(jam) else { return }
            try check(noun.atomBytes <= SeerNoun.maximumAtomBytes, "accepted \(noun.atomBytes) atom bytes")
            _ = noun.hashValue
            _ = try? SeerLogin.all(noun)
            _ = try? SeerAccountSlot.all(noun)
            _ = try? noun.date()
        }
        #expect(report.failures.isEmpty)
    }

    @Test func repeatedAtomsCountEveryTime() {
        let report = Fuzz.run("noun-shared", cases: 300) { random in
            var noun = SeerNoun.atom([UInt8](repeating: 1, count: 1 + random.below(16_384)))
            for _ in 0..<random.below(9) {
                switch random.below(6) {
                case 0: noun = .cell(noun, .number(1))
                case 1: noun = .cell(.null, noun)
                default: noun = .cell(noun, noun)
                }
            }
            let jam = ReferencingJam.encode(noun)
            let cued = Result { try SeerNoun.cue(jam) }
            guard noun.atomBytes > SeerNoun.maximumAtomBytes else { return try checkEqual(try cued.get(), noun, "cue(jam)") }
            guard case let .failure(error) = cued else { throw FuzzFailure("accepted \(noun.atomBytes) atom bytes") }
            try checkEqual(error as? SeerNoun.CueError, .limitExceeded, "refusal")
        }
        #expect(report.failures.isEmpty)
    }

    @Test func aurasPrintEveryDigit() {
        let report = Fuzz.run("auras", cases: 80_000) { random in
            let noun = random.noun(depth: 0)
            let bytes = noun.bytes ?? []
            let printed = SeerAura.uv(bytes)
            let groups = printed.dropFirst(2).split(separator: ".", omittingEmptySubsequences: false)
            try check(printed.hasPrefix("0v") && groups.dropFirst().allSatisfy { $0.count == 5 }, "grouping: \(printed)")
            try check(printed == "0v0" || printed.dropFirst(2).first != "0", "leading zero: \(printed)")
            try checkEqual(try bytes32(groups.joined()), bytes, printed)

            let number = Int(random.int64())
            let decimal = SeerAura.ud(number)
            try checkEqual(decimal, SeerRenderedHead.decimal(number), "decimal printers of \(number)")
            guard number >= 0 else { return }
            let threes = decimal.split(separator: ".", omittingEmptySubsequences: false)
            try check(threes.dropFirst().allSatisfy { $0.count == 3 } && (1...3).contains(threes[0].count), decimal)
            try checkEqual(Int(threes.joined()), number, decimal)
        }
        #expect(report.failures.isEmpty)
    }

    @Test func accountsDecodeFromAnyTreap() {
        let report = Fuzz.run("noun-accounts", cases: 60_000) { random in
            let ids = Array(["l-1", "l-2", "l-3"].prefix(1 + random.below(3)))
            var noun = SeerNoun.null
            for id in ids { noun = .cell(.cell(.cord(id), login(id, &random)), random.oneIn(2) ? .cell(noun, .null) : .cell(.null, noun)) }
            let logins = try SeerLogin.all(noun)
            try checkEqual(Set(logins.map(\.id)), Set(ids), "login ids")
            for login in logins { try check(login.deadline.map { $0.timeIntervalSince1970.isFinite } ?? true, "deadline") }
            _ = try? SeerLogin.all(edited(noun, &random))
        }
        #expect(report.failures.isEmpty)
    }

    private func login(_ id: String, _ random: inout FuzzRandom) -> SeerNoun {
        var time = random.bytes(upTo: 8)
        time += [UInt8](repeating: 1, count: 8 - time.count) + [UInt8](repeating: 0xFF, count: 7) + [0x80 | UInt8(random.below(128))]
        let timestamp = SeerNoun.atom(time)
        return .tuple([
            .cord(id), .cord(random.pick(["codex", "claude"])), .cord(random.pick(["pending", "working", "done", "failed"])),
            .cord("https://example.com"), .cord(random.text(upTo: 6)), .null, .cord("denied"), .null, .null, .null, .null, .null,
            random.oneIn(2) ? .null : .unit(timestamp), .number(random.next() >> UInt64(1 + random.below(63))), timestamp, timestamp,
        ])
    }

    private func edited(_ noun: SeerNoun, _ random: inout FuzzRandom) -> SeerNoun {
        guard case let .cell(head, tail) = noun, !random.oneIn(12) else { return random.noun(depth: 2) }
        return random.oneIn(2) ? .cell(edited(head, &random), tail) : .cell(head, edited(tail, &random))
    }

    private func bytes32(_ digits: String) throws -> [UInt8] {
        var bits: [Bool] = []
        for digit in digits.reversed() {
            guard let value = Int(String(digit), radix: 32) else { throw FuzzFailure("not a base-32 digit: \(digit)") }
            for bit in 0..<5 { bits.append(value >> bit & 1 == 1) }
        }
        var out = [UInt8](repeating: 0, count: (bits.count + 7) / 8)
        for (index, bit) in bits.enumerated() where bit { out[index / 8] |= 1 << UInt8(index % 8) }
        while out.last == 0 { out.removeLast() }
        return out
    }
}

private extension SeerNoun {
    var atomBytes: Int {
        switch self {
        case let .atom(bytes): bytes.count
        case let .cell(head, tail): head.atomBytes + tail.atomBytes
        }
    }
}

/// `jam` the way the ship writes it, with back-references to every noun already written.
enum ReferencingJam {
    static func encode(_ noun: SeerNoun) -> [UInt8] {
        var writer = Writer()
        writer.write(noun)
        var bytes = [UInt8](repeating: 0, count: (writer.bits.count + 7) / 8)
        for (index, bit) in writer.bits.enumerated() where bit { bytes[index / 8] |= 1 << UInt8(index % 8) }
        while bytes.last == 0 { bytes.removeLast() }
        return bytes
    }

    private struct Writer {
        var bits: [Bool] = []
        var seen: [SeerNoun: Int] = [:]

        mutating func write(_ noun: SeerNoun) {
            if let position = seen[noun], reads(position) {
                bits += [true, true]
                measured(binary(position))
                return
            }
            if seen[noun] == nil { seen[noun] = bits.count }
            switch noun {
            case let .atom(bytes):
                bits.append(false)
                measured(binary(bytes))
            case let .cell(head, tail):
                bits += [true, false]
                write(head)
                write(tail)
            }
        }

        private func reads(_ position: Int) -> Bool { position < bits.count }

        private mutating func measured(_ value: [Bool]) {
            guard !value.isEmpty else { return bits.append(true) }
            let length = binary(value.count)
            bits += [Bool](repeating: false, count: length.count) + [true] + length.dropLast() + value
        }

        private func binary(_ value: Int) -> [Bool] {
            (0..<(Int.bitWidth - value.leadingZeroBitCount)).map { value >> $0 & 1 == 1 }
        }

        private func binary(_ bytes: [UInt8]) -> [Bool] {
            var out: [Bool] = bytes.flatMap { byte -> [Bool] in (0..<8).map { byte >> UInt8($0) & 1 == 1 } }
            while out.last == false { out.removeLast() }
            return out
        }
    }
}
