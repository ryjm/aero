import Foundation
import Testing
@testable import AeroKit

final class ManualClock: AckTimerClock, @unchecked Sendable {
    private struct Waiter {
        let deadline: ContinuousClock.Instant
        let continuation: CheckedContinuation<Void, Error>
    }

    private let lock = NSLock()
    private var instant = ContinuousClock.now
    private var waiters: [UUID: Waiter] = [:]

    var now: ContinuousClock.Instant {
        lock.withLock { instant }
    }

    fileprivate var sleeperCount: Int {
        lock.withLock { waiters.count }
    }

    func sleep(until deadline: ContinuousClock.Instant) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let pending = lock.withLock {
                    guard !Task.isCancelled, deadline > instant else { return false }
                    waiters[id] = Waiter(deadline: deadline, continuation: continuation)
                    return true
                }
                if !pending { continuation.resume() }
            }
            try Task.checkCancellation()
        } onCancel: {
            let waiter = lock.withLock { waiters.removeValue(forKey: id) }
            waiter?.continuation.resume(throwing: CancellationError())
        }
    }

    func advance(by duration: Duration) {
        precondition(duration >= .zero)
        let due = lock.withLock {
            instant += duration
            let due = waiters.filter { $0.value.deadline <= instant }
            for id in due.keys { waiters.removeValue(forKey: id) }
            return due.values
        }
        for waiter in due { waiter.continuation.resume() }
    }
}

@Test func manualClockWakesOnlyDueSleepers() async throws {
    let clock = ManualClock()
    let start = clock.now
    let tasks = [1, 1, 2].map { seconds in
        Task { try await clock.sleep(until: start + .seconds(seconds)) }
    }
    defer { for task in tasks { task.cancel() } }
    try await waitFor { clock.sleeperCount == 3 }
    clock.advance(by: .seconds(1))
    #expect(clock.sleeperCount == 1)
    try await tasks[0].value
    try await tasks[1].value
    clock.advance(by: .seconds(1))
    #expect(clock.sleeperCount == 0)
    try await tasks[2].value
    try await clock.sleep(until: start)
}

@Test func cancellingAManualClockSleeperThrows() async throws {
    let clock = ManualClock()
    let task = Task { try await clock.sleep(until: clock.now + .seconds(1)) }
    defer { task.cancel() }
    try await waitFor { clock.sleeperCount == 1 }
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(clock.sleeperCount == 0)
}
