#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif
import Foundation

/// Opt-in fuzzing. `AERO_FUZZ=1` turns the suites on, `AERO_FUZZ_SEED` picks another run,
/// `AERO_FUZZ_SCALE` multiplies every case count, and `AERO_FUZZ_CASE` replays a single case.
public enum Fuzz {
    public static let enabled = environment["AERO_FUZZ"] == "1"
    public static let seed = environment["AERO_FUZZ_SEED"].flatMap(unsigned) ?? 0xAE20_F022
    public static let scale = max(1, environment["AERO_FUZZ_SCALE"].flatMap { Int($0) } ?? 1)
    private static let onlyCase = environment["AERO_FUZZ_CASE"].flatMap { Int($0) }
    private static let environment = ProcessInfo.processInfo.environment

    /// Runs `body` once per case, each with a generator derived from the run's seed, the name and the case number.
    ///
    /// A thrown error is a failure. A trap leaves `aero-fuzz-<name>.txt` in the temporary directory, naming the
    /// case that was running; the file is removed when the run ends.
    public static func run(
        _ name: String, cases: Int, seed: UInt64 = Fuzz.seed, _ body: (inout FuzzRandom) throws -> Void
    ) -> FuzzReport {
        var run = FuzzRun(name: name, seed: seed)
        for index in indices(cases) where !run.isDone {
            var random = run.begin(index)
            let started = ContinuousClock.now
            let result = Result { try body(&random) }
            run.end(index, result, took: ContinuousClock.now - started)
        }
        return run.finish()
    }

    /// `run` for a body that awaits, one case at a time.
    public static func runAsync(
        _ name: String, cases: Int, seed: UInt64 = Fuzz.seed, _ body: (FuzzRandom) async throws -> Void
    ) async -> FuzzReport {
        var run = FuzzRun(name: name, seed: seed)
        for index in indices(cases) where !run.isDone {
            let random = run.begin(index)
            let started = ContinuousClock.now
            let result: Result<Void, any Error>
            do {
                result = .success(try await body(random))
            } catch {
                result = .failure(error)
            }
            run.end(index, result, took: ContinuousClock.now - started)
        }
        return run.finish()
    }

    private static func indices(_ cases: Int) -> Range<Int> {
        onlyCase.map { $0..<($0 + 1) } ?? 0..<(cases * scale)
    }

    private static func unsigned(_ raw: String) -> UInt64? {
        raw.hasPrefix("0x") ? UInt64(raw.dropFirst(2), radix: 16) : UInt64(raw)
    }
}

private struct FuzzRun {
    private var report: FuzzReport
    private let trace: CaseTrace
    private let started = ContinuousClock.now

    init(name: String, seed: UInt64) {
        report = FuzzReport(name: name, seed: seed)
        trace = CaseTrace(name: name, seed: seed)
    }

    var isDone: Bool { report.failures.count >= FuzzReport.failureLimit }

    func begin(_ index: Int) -> FuzzRandom {
        trace.record(index)
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in report.name.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01B3 }
        var mixer = FuzzRandom(seed: (report.seed ^ hash) &+ UInt64(index) &* 0xA076_1D64_78BD_642F)
        return FuzzRandom(seed: mixer.next())
    }

    mutating func end(_ index: Int, _ result: Result<Void, any Error>, took: Duration) {
        if case let .failure(error) = result { report.record(error, at: index) }
        report.finish(index, took: took)
    }

    mutating func finish() -> FuzzReport {
        trace.remove()
        report.elapsed = ContinuousClock.now - started
        print(report.summary)
        return report
    }
}

public struct FuzzReport: Sendable {
    static let failureLimit = 5

    public let name: String
    public let seed: UInt64
    public private(set) var cases = 0
    public private(set) var failures: [String] = []
    public private(set) var slowest: (index: Int, took: Duration) = (0, .zero)
    public internal(set) var elapsed: Duration = .zero

    init(name: String, seed: UInt64) {
        self.name = name
        self.seed = seed
    }

    mutating func record(_ error: any Error, at index: Int) {
        failures.append("\(name) seed=0x\(String(seed, radix: 16)) case=\(index): \(error)")
    }

    mutating func finish(_ index: Int, took: Duration) {
        cases += 1
        if took > slowest.took { slowest = (index, took) }
    }

    public var summary: String {
        let head = "FUZZ \(name) seed=0x\(String(seed, radix: 16)) cases=\(cases) failures=\(failures.count)"
        let times = "elapsed=\(milliseconds(elapsed))ms slowest=\(milliseconds(slowest.took))ms at case \(slowest.index)"
        return ([head + " " + times] + failures).joined(separator: "\n")
    }
}

public struct FuzzFailure: Error, CustomStringConvertible {
    public let description: String

    public init(_ description: String) { self.description = description }
}

/// Fails the current case unless `condition` holds.
public func check(_ condition: Bool, _ message: @autoclosure () -> String) throws {
    if !condition { throw FuzzFailure(message()) }
}

/// Fails the current case unless both values match.
public func checkEqual<T: Equatable>(_ got: T, _ want: T, _ message: @autoclosure () -> String) throws {
    if got != want { throw FuzzFailure("\(message()): got \(clipped(got)), want \(clipped(want))") }
}

private func clipped(_ value: some Any) -> String {
    let text = String(reflecting: value)
    return text.count > 600 ? text.prefix(600) + "…" : text
}

func milliseconds(_ duration: Duration) -> String {
    let parts = duration.components
    return String(format: "%.3f", Double(parts.seconds) * 1_000 + Double(parts.attoseconds) / 1e15)
}

/// The number of the running case, on disk so that it outlives a trap.
private struct CaseTrace {
    private let path: String
    private let descriptor: Int32

    init(name: String, seed: UInt64) {
        path = NSTemporaryDirectory() + "aero-fuzz-\(name).txt"
        descriptor = open(path, O_CREAT | O_TRUNC | O_WRONLY, 0o600)
        let header = Array("seed=0x\(String(seed, radix: 16))\n".utf8)
        _ = pwrite(descriptor, header, header.count, 0)
    }

    func record(_ index: Int) {
        let digits = String(index)
        let line = Array(("case=" + String(repeating: "0", count: 12 - min(12, digits.count)) + digits + "\n").utf8)
        _ = pwrite(descriptor, line, line.count, 32)
    }

    func remove() {
        close(descriptor)
        unlink(path)
    }
}
