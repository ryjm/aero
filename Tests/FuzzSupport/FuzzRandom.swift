/// A seeded SplitMix64 generator, so a printed seed replays the same inputs on every machine.
public struct FuzzRandom: RandomNumberGenerator, Sendable {
    private var state: UInt64

    public init(seed: UInt64) { state = seed }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// A value in `0..<bound`.
    public mutating func below(_ bound: Int) -> Int {
        precondition(bound > 0)
        return Int(next() % UInt64(bound))
    }

    /// True once in `odds` draws on average.
    public mutating func oneIn(_ odds: Int) -> Bool { below(odds) == 0 }

    public mutating func pick<C: RandomAccessCollection>(_ choices: C) -> C.Element {
        choices[choices.index(choices.startIndex, offsetBy: below(choices.count))]
    }

    /// A length in `0...limit`, skewed toward short values.
    public mutating func length(upTo limit: Int) -> Int {
        let ceiling = max(1, limit >> below(6))
        return below(min(ceiling, limit) + 1)
    }

    /// An integer drawn from boundary values as often as from the whole range.
    public mutating func int64() -> Int64 {
        switch below(4) {
        case 0: return pick(Self.boundaries)
        case 1: return pick(Self.boundaries) &+ Int64(below(7)) &- 3
        case 2: return Int64(below(4_096)) - 2_048
        default: return Int64(bitPattern: next())
        }
    }

    private static let boundaries: [Int64] = [
        .min, .max, 0, 1, -1, 127, 128, 255, 256, 65_535, 65_536,
        Int64(Int32.max), Int64(Int32.min), Int64(UInt32.max), 1 << 53, 1 << 62, 1_000_000_000_000,
    ]
}
