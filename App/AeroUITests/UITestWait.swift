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

    /// Proves `condition` keeps holding for `duration` seconds, failing with `claim` the moment it breaks.
    /// This spends the whole duration on purpose: use it only to show that something does not happen.
    @MainActor
    func assertHolds(
        _ condition: @autoclosure @escaping () -> Bool,
        for duration: TimeInterval,
        _ claim: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let broke = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !condition() }, object: nil)
        if XCTWaiter.wait(for: [broke], timeout: duration) != .timedOut {
            XCTFail(claim, file: file, line: line)
        }
    }

    /// Waits for `target` to exist and then for its frame to settle, hittable unless `hittable` is false.
    @MainActor
    func assertSettled(
        _ target: XCUIElement,
        hittable: Bool = true,
        timeout: TimeInterval = 20,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(target.waitForExistence(timeout: timeout), "\(target) does not exist", file: file, line: line)
        XCTAssertNotNil(target.settledFrame(hittable: hittable, timeout: timeout), "\(target) never settled", file: file, line: line)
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

    /// Waits until three reads in a row see the element at one frame, and hittable at each unless `hittable`
    /// is false. Returns that frame, or nil if the element did not settle within `timeout` seconds.
    @MainActor
    func settledFrame(hittable: Bool = true, timeout: TimeInterval = 10) -> CGRect? {
        var previous = CGRect.null
        var stable = 0
        let settled = NSPredicate { _, _ in
            guard self.exists, !hittable || self.isHittable else {
                previous = .null
                stable = 0
                return false
            }
            let frame = self.frame
            stable = frame == previous ? stable + 1 : 0
            previous = frame
            return stable >= 2
        }
        let met = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: settled, object: nil)], timeout: timeout) == .completed
        return met ? previous : nil
    }

    @MainActor
    private func satisfies(_ predicate: NSPredicate, within timeout: TimeInterval) -> Bool {
        XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: self)], timeout: timeout) == .completed
    }
}
