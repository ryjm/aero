import XCTest

// The one place UI tests wait. Every wait here polls an observable condition through XCTest's own
// waiter, so the run loop keeps turning and the test moves on the moment the app is ready. Only
// `assertHolds` spends a fixed time, and only to show that something does not happen.
// scripts/check-uitest-waits.py rejects fixed sleeps and hand-rolled polling everywhere else.

extension XCTestCase {
    /// Waits until `condition` holds. Fails with `message`, read when the wait gives up, after `timeout` seconds.
    @MainActor
    @discardableResult
    func waitFor(
        _ condition: @autoclosure @escaping () -> Bool,
        _ message: @autoclosure () -> String,
        timeout: TimeInterval = 10,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> Bool {
        let met = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        let completed = XCTWaiter.wait(for: [met], timeout: timeout) == .completed
        if !completed { XCTFail(message(), file: file, line: line) }
        return completed
    }

    /// Proves `condition` holds at every observation over `duration` seconds: on entry, at each of XCTest's polls
    /// and at the end. Fails with `claim` if any observation finds it false; a change between polls goes unseen.
    /// This spends the whole duration on purpose: use it only to show that something does not happen.
    @MainActor
    func assertHolds(
        _ condition: @autoclosure @escaping () -> Bool,
        for duration: TimeInterval,
        _ claim: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard condition() else {
            XCTFail(claim, file: file, line: line)
            return
        }
        let broke = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !condition() }, object: nil)
        // The waiter polls at its own pace; read the condition once more so the end of the span always counts.
        if XCTWaiter.wait(for: [broke], timeout: duration) != .timedOut || !condition() {
            XCTFail(claim, file: file, line: line)
        }
    }

    /// Waits for `target` to exist and for its frame to settle, hittable unless `hittable` is false, all within `timeout`.
    @MainActor
    func assertSettled(
        _ target: XCUIElement,
        hittable: Bool = true,
        timeout: TimeInterval = 20,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        // settledFrame waits for existence too, so one deadline covers both.
        if target.settledFrame(hittable: hittable, timeout: timeout) == nil {
            XCTFail(target.exists ? "\(target) never settled" : "\(target) does not exist", file: file, line: line)
        }
    }
}

extension XCUIElement {
    /// Waits for the element to leave the hierarchy; the counterpart of `waitForExistence(timeout:)`.
    @MainActor
    func waitForAbsence(timeout: TimeInterval) -> Bool {
        satisfies(NSPredicate(format: "exists == false"), within: timeout)
    }

    @MainActor
    func waitForLabel(_ label: String, timeout: TimeInterval) -> Bool {
        satisfies(NSPredicate(format: "label == %@", label), within: timeout)
    }

    @MainActor
    func waitForValue(_ value: String, timeout: TimeInterval) -> Bool {
        satisfies(NSPredicate(format: "value == %@", value), within: timeout)
    }

    /// Waits until three reads in a row, spanning at least `quiet` seconds, see the element at one frame, and
    /// hittable at each unless `hittable` is false. Returns that frame, or nil if it did not settle within `timeout`.
    @MainActor
    func settledFrame(hittable: Bool = true, quiet: TimeInterval = 0.3, timeout: TimeInterval = 10) -> CGRect? {
        // Reads count and time both, so the rule holds however fast XCTest polls. Uptime is monotonic.
        let now = { ProcessInfo.processInfo.systemUptime }
        var previous: CGRect?
        var stable = 0
        var since = now()
        let settled = NSPredicate { _, _ in
            guard self.exists, !hittable || self.isHittable else {
                previous = nil
                stable = 0
                return false
            }
            let frame = self.frame
            if frame == previous {
                stable += 1
            } else {
                previous = frame
                stable = 0
                since = now()
            }
            return stable >= 2 && now() - since >= quiet
        }
        let met = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: settled, object: nil)], timeout: timeout) == .completed
        return met ? previous : nil
    }

    @MainActor
    private func satisfies(_ predicate: NSPredicate, within timeout: TimeInterval) -> Bool {
        XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: self)], timeout: timeout) == .completed
    }
}
