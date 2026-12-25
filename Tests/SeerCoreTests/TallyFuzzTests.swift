import AeroKit
import FuzzSupport
import Testing
@testable import TallyCore

@Suite(.enabled(if: Fuzz.enabled)) struct TallyFuzzTests {
    @Test func countNeverFallsBack() {
        let report = Fuzz.run("tally-count", cases: 60_000) { random in
            var count = TallyCount()
            var highest: Int64 = 0
            for _ in 0..<random.below(24) {
                if random.oneIn(5) {
                    count.interrupt()
                    try check(count.shown == nil, "shown while interrupted")
                    continue
                }
                let before = count
                let value = random.oneIn(4) ? random.json(depth: 2) : .int(random.int64())
                if count.read(value) {
                    guard case let .int(number) = value, number >= 0 else { throw FuzzFailure("read \(value)") }
                    highest = max(highest, number)
                    try checkEqual(count.shown, highest, "count")
                } else {
                    try checkEqual(count, before, "refused \(value)")
                }
            }
        }
        #expect(report.failures.isEmpty)
    }
}
