import Foundation
import Testing
@testable import AeroKit

private struct FrozenSSEParserBeforeByteScan {
    private var partialLine = Data()
    private var eventID: String?
    private var payload = Data()

    mutating func append(_ chunk: Data) -> [(id: String, data: Data)] {
        var remaining = chunk[...]
        var frames: [(id: String, data: Data)] = []
        while let newline = remaining.firstIndex(of: 0x0A) {
            let line = remaining[..<newline]
            if partialLine.isEmpty {
                consumeLine(line, frames: &frames)
            } else {
                partialLine.append(line)
                consumeLine(partialLine, frames: &frames)
                partialLine.removeAll(keepingCapacity: true)
            }
            remaining = remaining[remaining.index(after: newline)...]
        }
        partialLine.append(remaining)
        return frames
    }

    private mutating func consumeLine(_ bytes: Data, frames: inout [(id: String, data: Data)]) {
        let line = bytes.last == 0x0D ? bytes.dropLast() : bytes
        if line.isEmpty {
            if let eventID, !payload.isEmpty {
                frames.append((eventID, payload))
            }
            eventID = nil
            payload.removeAll(keepingCapacity: true)
        } else if line.starts(with: "id:".utf8) {
            eventID = String(decoding: line.dropFirst(3), as: UTF8.self).trimmingCharacters(in: .whitespaces)
        } else if line.starts(with: "data:".utf8) {
            var body = line.dropFirst(5)
            if body.first == UInt8(ascii: " ") { body = body.dropFirst() }
            if !payload.isEmpty { payload.append(0x0A) }
            payload.append(contentsOf: body)
        }
    }
}

private struct SplitMix64 {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func below(_ bound: Int) -> Int {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Int((z ^ (z >> 31)) % UInt64(bound))
    }
}

private struct Emission: Equatable {
    let append: Int
    let id: String
    let data: Data
}

private enum ChunkSchedule: CaseIterable {
    case single, cycleTo3, cycleTo64, seeded, wide
}

private let sseFieldLines: [[UInt8]] = [
    ": heartbeat", "event: update", "retry: 3000", "data", "datum: x", "ID: 9", "id", ":",
].map { Array($0.utf8) }

private func sseLine(_ rng: inout SplitMix64, serial: Int) -> [UInt8] {
    switch rng.below(15) {
    case 0, 1: return []
    case 2: return Array("id: \(serial)".utf8)
    case 3: return Array("id:\(serial)".utf8)
    case 4: return Array("id: \t \(serial)  ".utf8)
    case 5: return Array("id:".utf8)
    case 6, 7: return Array("data: {\"n\":\(serial)}".utf8)
    case 8: return Array("data:café 🛩️ \(serial)".utf8)
    case 9: return Array(["data:", "data: ", "data:  two"][rng.below(3)].utf8)
    case 10: return sseFieldLines[rng.below(sseFieldLines.count)]
    case 11: return Array("data: ".utf8) + Array(repeating: UInt8(ascii: "x"), count: 80 + rng.below(240))
    case 12: return Array("data: a\rb\r".utf8)
    case 13: return Array("data: ".utf8) + [0xFF, 0xC3, 0x28, 0x80, 0xF0, 0x9F]
    default: return Array("id: ".utf8) + [0xFE, 0x80, UInt8(ascii: "7")]
    }
}

private func sseWire(_ rng: inout SplitMix64) -> [UInt8] {
    let terminators: [[UInt8]] = [[0x0A], [0x0A], [0x0D, 0x0A], [0x0D, 0x0A], [0x0D], [0x0D, 0x0D, 0x0A]]
    var wire: [UInt8] = []
    for serial in 0..<(4 + rng.below(28)) {
        wire += sseLine(&rng, serial: serial)
        wire += terminators[rng.below(terminators.count)]
        if rng.below(3) == 0 {
            wire += Array(repeating: 0x0A, count: 1 + rng.below(3))
        }
    }
    if rng.below(2) == 0 {
        wire += Array("data: unterminated".utf8)
    }
    return wire
}

private func chunkWidths(_ schedule: ChunkSchedule, total: Int, rng: inout SplitMix64) -> [Int] {
    var widths: [Int] = []
    var covered = 0
    while covered < total {
        let width = switch schedule {
        case .single: 1
        case .cycleTo3: widths.count % 4
        case .cycleTo64: widths.count % 65
        case .seeded: rng.below(97)
        case .wide: rng.below(total + 1)
        }
        widths.append(width)
        covered += width
    }
    return widths
}

@Test func sseParserMatchesFrozenPreByteScanParserOnSeededStreams() {
    var rng = SplitMix64(seed: 0x5EED_A000_A88)
    var appends = 0
    var frames = 0
    let streams = 64
    for stream in 0..<streams {
        let bytes = sseWire(&rng)
        let pad = 1 + stream % 13
        let source = (Data(repeating: 0x0A, count: pad) + bytes)[pad...]
        for schedule in ChunkSchedule.allCases {
            var parser = SSEParser()
            var reference = FrozenSSEParserBeforeByteScan()
            var got: [Emission] = []
            var want: [Emission] = []
            var offset = source.startIndex
            for (index, width) in chunkWidths(schedule, total: bytes.count, rng: &rng).enumerated() {
                let end = min(offset + width, source.endIndex)
                let slice = source[offset..<end]
                let owned = UnsafeMutableRawBufferPointer.allocate(byteCount: max(slice.count, 1), alignment: 1)
                owned.copyBytes(from: slice)
                let chunk = index.isMultiple(of: 2)
                    ? Data(slice)
                    : Data(bytesNoCopy: owned.baseAddress!, count: slice.count, deallocator: .none)
                got += parser.append(chunk).map { Emission(append: index, id: $0.id, data: $0.data) }
                want += reference.append(chunk).map { Emission(append: index, id: $0.id, data: $0.data) }
                owned.initializeMemory(as: UInt8.self, repeating: 0x0A)
                owned.deallocate()
                offset = end
                appends += 1
            }
            let flush = Data("\n\n".utf8)
            got += parser.append(flush).map { Emission(append: -1, id: $0.id, data: $0.data) }
            want += reference.append(flush).map { Emission(append: -1, id: $0.id, data: $0.data) }
            #expect(got == want, "stream \(stream) schedule \(schedule)")
            frames += want.count
        }
    }
    #expect(appends > 50_000)
    #expect(frames > 500)
}
