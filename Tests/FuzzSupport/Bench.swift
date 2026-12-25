import Foundation

/// Opt-in micro-benchmarks. `AERO_BENCH=1` turns the suites on.
public enum Bench {
    public static let enabled = ProcessInfo.processInfo.environment["AERO_BENCH"] == "1"
    private static let samples = 9

    /// Prints the median and fastest time of one `body` call, repeated until each sample is long enough to time.
    public static func measure<T>(
        _ name: String, bytes: Int = 0, items: Int = 0, _ body: () throws -> T
    ) rethrows {
        let rounds = max(1, Int(20_000_000 / max(1, try nanoseconds(rounds: 1, body))))
        _ = try nanoseconds(rounds: rounds, body)
        var times: [Double] = []
        for _ in 0..<samples { times.append(try nanoseconds(rounds: rounds, body) / Double(rounds)) }
        times.sort()
        let median = times[times.count / 2]
        var line = "BENCH \(name) median=\(format(median)) min=\(format(times[0]))"
        if bytes > 0 { line += String(format: " %.1fMB/s", Double(bytes) / median * 1_000) }
        if items > 0 { line += " \(format(median / Double(items)))/item" }
        print(line)
    }

    private static func nanoseconds<T>(rounds: Int, _ body: () throws -> T) rethrows -> Double {
        let start = ContinuousClock.now
        for _ in 0..<rounds { keep(try body()) }
        let parts = (ContinuousClock.now - start).components
        return Double(parts.seconds) * 1e9 + Double(parts.attoseconds) / 1e9
    }

    @inline(never) @_optimize(none)
    private static func keep<T>(_ value: T) {}

    private static func format(_ nanoseconds: Double) -> String {
        switch nanoseconds {
        case ..<1_000: String(format: "%.1fns", nanoseconds)
        case ..<1_000_000: String(format: "%.2fus", nanoseconds / 1_000)
        default: String(format: "%.2fms", nanoseconds / 1_000_000)
        }
    }
}
