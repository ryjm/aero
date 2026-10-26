import Foundation
import Testing
@testable import Aero
@testable import AeroKit

@Test(.timeLimit(.minutes(1)))
func seerDeckStartsAtFrontAndFlipsWithoutAdvancing() {
    var deck = SeerDeckState()
    #expect(deck.index == 0)
    #expect(!deck.isBack)
    deck.flip()
    #expect(deck.isBack)
    #expect(deck.index == 0)
    deck.flip()
    #expect(!deck.isBack)
    #expect(deck.index == 0)
}

@Test(.timeLimit(.minutes(1)))
func seerDeckResetsToFrontOnlyWhenMovingToAnotherCard() {
    var deck = SeerDeckState()
    deck.flip()
    deck.move(by: -1, count: 3)
    #expect(deck.index == 0)
    #expect(deck.isBack)
    deck.move(by: 0, count: 3)
    #expect(deck.isBack)
    deck.move(by: 1, count: 3)
    #expect(deck.index == 1)
    #expect(!deck.isBack)
    deck.flip()
    deck.move(by: 1, count: 3)
    #expect(deck.index == 2)
    #expect(!deck.isBack)
    deck.flip()
    deck.move(by: 1, count: 3)
    #expect(deck.index == 2)
    #expect(deck.isBack)
    deck.move(by: -1, count: 3)
    #expect(deck.index == 1)
    #expect(!deck.isBack)
}

@Test(.timeLimit(.minutes(1)), arguments: [0, 1])
func seerDeckEmptyAndSingleCardMovementIsANoop(count: Int) {
    var deck = SeerDeckState()
    deck.flip()
    deck.move(by: 1, count: count)
    #expect(deck.index == 0)
    #expect(deck.isBack)
    deck.move(by: -1, count: count)
    #expect(deck.index == 0)
    #expect(deck.isBack)
}

@Test(.timeLimit(.minutes(1)))
func seerDeckClampsLargeOffsetsWithoutIntegerOverflow() {
    var deck = SeerDeckState()
    deck.move(by: 1, count: 3)
    deck.flip()
    deck.move(by: Int.max, count: 3)
    #expect(deck.index == 2)
    #expect(!deck.isBack)
    deck.flip()
    deck.move(by: Int.min, count: 3)
    #expect(deck.index == 0)
    #expect(!deck.isBack)
}

@Test(.timeLimit(.minutes(1)))
func seerScreenStartsLoadingWithoutCards() {
    let state = SeerScreenState()
    #expect(state.isLoading)
    #expect(state.groups.isEmpty)
    #expect(state.liveDue == nil)
    #expect(state.due == 0)
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true]) @MainActor
func seerScreenGroupsQueueInFirstAppearanceOrder(failedHeader: Bool) async throws {
    let json = try seerScreenInterleavedFixture(failedHeader: failedHeader)
    let queue = try SeerStacks(json).reviewQueue
    let access = SeerScreenTestAccess(json: json, events: [
        .fact(id: 1, json: try seerFixture("seertile-master.json"), mark: "json")
    ])
    let recorder = SeerScreenRecording()

    await recorder.run(access)

    #expect(recorder.loaded.count == 2)
    let fetched = try #require(recorder.loaded.first)
    #expect(fetched.groups.map { $0.name.rawValue } == ["seer-arch-commands", "seer-arch-bridge"])
    #expect(fetched.groups.map(\.title) == [
        "Seer architecture 3: Commands, receipts, authority and epochs",
        failedHeader ? "seer-arch-bridge" : "Seer architecture 8: The bridge process (bridge/seer-ai-bridge.mjs)"
    ])
    #expect(fetched.groups.map { $0.cards.count } == [4, 3])
    #expect(fetched.groups.map { $0.cards.map { $0.item.name.rawValue } } == [
        ["command-shape", "affected-limit", "authority", "command-shape"],
        ["catalog", "canary", "config"]
    ])
    for group in fetched.groups {
        #expect(group.cards == queue.filter { $0.stack == group.name })
    }
    #expect(fetched.liveDue == nil)
    #expect(fetched.due == 7)
    let live = try #require(recorder.loaded.last)
    #expect(live.groups == fetched.groups)
    #expect(live.liveDue == 165)
    #expect(live.due == 165)
    #expect(recorder.webCount == 0)
    #expect(access.calls == seerScreenExpectedCalls)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerScreenOmitsStacksWithoutDueCardsAndUsesReviewSnapshot() async throws {
    let access = SeerScreenTestAccess(json: try seerFixture("stacks-synthetic.json"))
    let recorder = SeerScreenRecording()

    await recorder.run(access)

    #expect(recorder.loaded.count == 1)
    let state = try #require(recorder.loaded.first)
    #expect(state.groups.map { $0.name.rawValue } == ["practice"])
    let group = try #require(state.groups.first)
    #expect(group.title == "Practice")
    #expect(group.cards.count == 1)
    #expect(group.cards.first?.item.content.title == "Review snapshot")
    #expect(group.cards.first?.item.content.front == "Review front")
    #expect(group.cards.first?.item.content.back == "Review back")
    #expect(state.due == 1)
    #expect(state.liveDue == nil)
    #expect(recorder.webCount == 0)
    #expect(access.calls == seerScreenExpectedCalls)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerScreenEmptyQueueStillReceivesLiveCountsIncludingZero() async throws {
    guard case var .object(root) = try seerFixture("stacks-synthetic.json") else {
        throw SeerScreenTestError.fixture
    }
    root["review"] = .array([])
    let access = SeerScreenTestAccess(json: .object(root), events: [
        seerScreenFact(12), seerScreenFact(0)
    ])
    let recorder = SeerScreenRecording()

    await recorder.run(access)

    #expect(recorder.loaded.count == 3)
    #expect(recorder.loaded.allSatisfy { $0.groups.isEmpty })
    #expect(recorder.loaded.map(\.due) == [0, 12, 0])
    #expect(recorder.loaded.map(\.liveDue) == [nil, 12, 0])
    #expect(recorder.webCount == 0)
    #expect(access.calls == seerScreenExpectedCalls)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerScreenIgnoresAcknowledgementsBeforeDecodingFact() async throws {
    let access = SeerScreenTestAccess(json: try seerFixture("stacks-synthetic.json"), events: [
        .watchAck(id: 1, result: .ok),
        .pokeAck(id: 2, result: .ok),
        .pokeAck(id: 3, result: .err("unrelated poke")),
        seerScreenFact(9)
    ])
    let recorder = SeerScreenRecording()

    await recorder.run(access)

    #expect(recorder.loaded.map(\.due) == [1, 9])
    #expect(recorder.loaded.map(\.liveDue) == [nil, 9])
    #expect(recorder.loaded.first?.groups == recorder.loaded.last?.groups)
    #expect(recorder.webCount == 0)
    #expect(access.calls == seerScreenExpectedCalls)
}

@Test(.timeLimit(.minutes(1)), arguments: [
    ChannelEvent.watchAck(id: 1, result: .err("denied")),
    ChannelEvent.kick(id: 1)
], [false, true]) @MainActor
func seerScreenWatchTerminationKeepsListAndStopsUpdates(termination: ChannelEvent, receivedFact: Bool) async throws {
    var events: [ChannelEvent] = receivedFact ? [seerScreenFact(8)] : []
    events.append(contentsOf: [termination, seerScreenMalformedFact, seerScreenFact(99)])
    let access = SeerScreenTestAccess(
        json: try seerFixture("stacks-synthetic.json"), events: events, failure: .stream
    )
    let recorder = SeerScreenRecording()

    await recorder.run(access)

    #expect(recorder.loaded.count == (receivedFact ? 2 : 1))
    let final = try #require(recorder.loaded.last)
    #expect(final.groups == recorder.loaded.first?.groups)
    #expect(final.groups.map { $0.name.rawValue } == ["practice"])
    #expect(final.liveDue == (receivedFact ? 8 : nil))
    #expect(final.due == (receivedFact ? 8 : 1))
    #expect(recorder.webCount == 0)
    #expect(access.calls == seerScreenExpectedCalls)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerScreenSubscribeRejectionKeepsQueueWithoutOpeningWeb() async throws {
    let access = SeerScreenTestAccess(
        json: try seerFixture("stacks-synthetic.json"),
        failure: .subscribe, error: AeroError.subscribeRejected("denied")
    )
    let recorder = SeerScreenRecording()

    await recorder.run(access)

    let state = try #require(recorder.loaded.first)
    #expect(recorder.loaded.count == 1)
    #expect(state.groups.map { $0.name.rawValue } == ["practice"])
    #expect(state.groups.first?.cards.first?.item.content.front == "Review front")
    #expect(state.due == 1)
    #expect(state.liveDue == nil)
    #expect(recorder.webCount == 0)
    #expect(access.calls == seerScreenExpectedCalls)
}

@Test(.timeLimit(.minutes(1)), arguments: [false, true]) @MainActor
func seerScreenStreamRejectionKeepsLastCountWithoutOpeningWeb(receivedFact: Bool) async throws {
    let access = SeerScreenTestAccess(
        json: try seerFixture("stacks-synthetic.json"),
        events: receivedFact ? [seerScreenFact(8)] : [],
        failure: .stream, error: AeroError.subscribeRejected("denied")
    )
    let recorder = SeerScreenRecording()

    await recorder.run(access)

    let state = try #require(recorder.loaded.last)
    #expect(recorder.loaded.map(\.due) == (receivedFact ? [1, 8] : [1]))
    #expect(state.groups == recorder.loaded.first?.groups)
    #expect(state.groups.map { $0.name.rawValue } == ["practice"])
    #expect(state.groups.first?.cards.first?.item.content.front == "Review front")
    #expect(state.liveDue == (receivedFact ? 8 : nil))
    #expect(recorder.webCount == 0)
    #expect(access.calls == seerScreenExpectedCalls)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerScreenFetchRejectionStillOpensWeb() async throws {
    let access = SeerScreenTestAccess(
        json: try seerFixture("stacks-synthetic.json"),
        failure: .fetch, error: AeroError.subscribeRejected("not a watch")
    )
    let recorder = SeerScreenRecording()

    await recorder.run(access)

    #expect(recorder.loaded.isEmpty)
    #expect(recorder.webCount == 1)
    #expect(access.calls == [.fetchJSON("/seer/stacks.json")])
}

@Test(.timeLimit(.minutes(1)), arguments: [SeerScreenFailure.subscribe, .stream]) @MainActor
func seerScreenOtherWatchErrorsStillOpenWeb(failure: SeerScreenFailure) async throws {
    let access = SeerScreenTestAccess(
        json: try seerFixture("stacks-synthetic.json"),
        failure: failure, error: AeroError.forbidden
    )
    let recorder = SeerScreenRecording()

    await recorder.run(access)

    #expect(recorder.loaded.map(\.due) == [1])
    #expect(recorder.webCount == 1)
    #expect(access.calls == seerScreenExpectedCalls)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerScreenMalformedFactOpensWebExactlyOnceAndStopsUpdates() async throws {
    let access = SeerScreenTestAccess(json: try seerFixture("stacks-synthetic.json"), events: [
        seerScreenFact(8), seerScreenMalformedFact, seerScreenMalformedFact, seerScreenFact(99)
    ], failure: .stream)
    let recorder = SeerScreenRecording()

    await recorder.run(access)

    #expect(recorder.loaded.map(\.due) == [1, 8])
    #expect(recorder.loaded.first?.groups == recorder.loaded.last?.groups)
    #expect(recorder.webCount == 1)
    #expect(access.calls == seerScreenExpectedCalls)
}

@Test(.timeLimit(.minutes(1)), arguments: SeerScreenFailure.allCases) @MainActor
func seerScreenRequestAndStreamFailuresOpenWebOnce(failure: SeerScreenFailure) async throws {
    let json = try seerFixture("stacks-synthetic.json")
    let access = SeerScreenTestAccess(json: failure == .decode ? .null : json, failure: failure)
    let recorder = SeerScreenRecording()

    await recorder.run(access)

    #expect(recorder.webCount == 1)
    #expect(recorder.loaded.count == ([SeerScreenFailure.fetch, .decode].contains(failure) ? 0 : 1))
    #expect(access.calls == ([SeerScreenFailure.fetch, .decode].contains(failure)
        ? [.fetchJSON("/seer/stacks.json")] : seerScreenExpectedCalls))
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerScreenStreamFailureKeepsLastPublishedSnapshot() async throws {
    let access = SeerScreenTestAccess(json: try seerFixture("stacks-synthetic.json"), events: [
        seerScreenFact(6)
    ], failure: .stream)
    let recorder = SeerScreenRecording()

    await recorder.run(access)

    #expect(recorder.loaded.map(\.due) == [1, 6])
    #expect(recorder.loaded.first?.groups == recorder.loaded.last?.groups)
    #expect(recorder.webCount == 1)
    #expect(access.calls == seerScreenExpectedCalls)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerScreenAwaitsWebFallbackBeforeReturning() async throws {
    let access = SeerScreenTestAccess(json: try seerFixture("stacks-synthetic.json"), failure: .fetch)
    var webCount = 0
    var returned = false

    await withSeerScreenAccess(access) {
        let task = Task {
            await SeerScreenLoader.run(access: access, update: { _ in }, openWeb: {
                webCount += 1
                access.entered.open()
                await access.release.wait()
            })
            returned = true
        }
        await access.entered.wait()
        #expect(webCount == 1)
        #expect(!returned)
        access.release.open()
        await task.value
        #expect(returned)
    }
    #expect(access.calls == [.fetchJSON("/seer/stacks.json")])
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerScreenAlreadyCancelledRunDoesNothing() async throws {
    let access = SeerScreenTestAccess(json: try seerFixture("stacks-synthetic.json"))
    let recorder = SeerScreenRecording()
    let task = Task {
        await access.release.wait()
        await recorder.run(access)
    }

    task.cancel()
    access.release.open()
    await task.value

    #expect(recorder.states.isEmpty)
    #expect(recorder.webCount == 0)
    #expect(access.calls.isEmpty)
}

@Test(.timeLimit(.minutes(1)), arguments: [SeerScreenFailure.fetch, .subscribe], [false, true]) @MainActor
func seerScreenCancellationIgnoresLateRequestResults(boundary: SeerScreenFailure, throwsLate: Bool) async throws {
    let access = SeerScreenTestAccess(
        json: try seerFixture("stacks-synthetic.json"),
        events: [seerScreenMalformedFact, seerScreenFact(99)],
        failure: throwsLate ? boundary : nil,
        pause: boundary
    )
    let recorder = SeerScreenRecording()

    await withSeerScreenAccess(access) {
        let task = Task { await recorder.run(access) }
        await access.entered.wait()
        let beforeCancellation = recorder.states
        task.cancel()
        access.release.open()
        await task.value
        #expect(recorder.states == beforeCancellation)
        #expect(recorder.webCount == 0)
    }
    #expect(access.calls == (boundary == .fetch ? [.fetchJSON("/seer/stacks.json")] : seerScreenExpectedCalls))
}

@Test(.timeLimit(.minutes(1))) @MainActor
func seerScreenCancellationStopsLiveUpdatesWithoutOpeningWeb() async throws {
    let access = SeerScreenTestAccess(
        json: try seerFixture("stacks-synthetic.json"), events: [seerScreenFact(7)], finishes: false
    )
    let recorder = SeerScreenRecording()

    await withSeerScreenAccess(access) {
        let task = Task { await recorder.run(access) }
        await recorder.liveSeen.wait()
        let beforeCancellation = recorder.states
        task.cancel()
        access.emit(seerScreenMalformedFact)
        access.emit(seerScreenFact(99))
        access.finish(throwing: SeerScreenTestError.request)
        await task.value
        #expect(recorder.states == beforeCancellation)
        #expect(recorder.loaded.map(\.due) == [1, 7])
        #expect(recorder.webCount == 0)
    }
    #expect(access.calls == seerScreenExpectedCalls)
}

private func seerScreenInterleavedFixture(failedHeader: Bool) throws -> JSONValue {
    guard case var .object(root) = try seerFixture("stacks-master.json"),
          case let .array(queue)? = root["review"],
          case var .object(pubs)? = root["pubs"],
          case var .object(bridge)? = pubs["seer-arch-bridge"],
          queue.count == 6 else {
        throw SeerScreenTestError.fixture
    }
    root["review"] = .array([queue[3], queue[0], queue[4], queue[1], queue[5], queue[2], queue[3]])
    if failedHeader {
        bridge["info"] = .array([.string("build failed")])
        pubs["seer-arch-bridge"] = .object(bridge)
        root["pubs"] = .object(pubs)
    }
    return .object(root)
}

private func seerScreenFact(_ due: Int64) -> ChannelEvent {
    .fact(id: 1, json: .object(["review": .int(due)]), mark: nil)
}

private let seerScreenMalformedFact = ChannelEvent.fact(id: 1, json: .object(["review": .string("bad")]), mark: nil)

private let seerScreenExpectedCalls: [SeerScreenCall] = [
    .fetchJSON("/seer/stacks.json"), .subscribe("seer", "/seertile", nil)
]

private enum SeerScreenCall: Equatable, Sendable {
    case request(ShipRequest, String)
    case fetchJSON(String)
    case subscribe(String, String, Ship?)
    case scry(String, String)
    case unsubscribe
}

private enum SeerScreenTestError: Error {
    case fixture
    case request
    case unexpectedCall
}

enum SeerScreenFailure: CaseIterable, Equatable, Sendable {
    case fetch
    case decode
    case subscribe
    case stream
}

@MainActor private final class SeerScreenRecording {
    private(set) var states: [SeerScreenState] = []
    private(set) var webCount = 0
    let liveSeen = SeerScreenTestGate()

    var loaded: [SeerScreenState] { states.filter { !$0.isLoading } }

    func run(_ access: SeerScreenTestAccess) async {
        await SeerScreenLoader.run(access: access, update: { state in
            self.states.append(state)
            if state.liveDue != nil { self.liveSeen.open() }
        }, openWeb: {
            self.webCount += 1
        })
    }
}

@MainActor private final class SeerScreenTestGate {
    private var opened = false
    private var waiters: [UUID: CheckedContinuation<Void, Never>] = [:]

    func wait(ignoringCancellation: Bool = false) async {
        if opened { return }
        let token = UUID()
        if ignoringCancellation {
            await withCheckedContinuation { waiters[token] = $0 }
            return
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume()
                } else {
                    waiters[token] = continuation
                }
            }
        } onCancel: {
            Task { @MainActor in self.waiters.removeValue(forKey: token)?.resume() }
        }
    }

    func open() {
        opened = true
        let pending = waiters
        waiters.removeAll()
        for waiter in pending.values { waiter.resume() }
    }
}

@MainActor private final class SeerScreenTestAccess: ShipAccess {
    let entered = SeerScreenTestGate()
    let release = SeerScreenTestGate()
    private(set) var calls: [SeerScreenCall] = []
    private let json: JSONValue
    private let failure: SeerScreenFailure?
    private let error: any Error
    private let pause: SeerScreenFailure?
    private let stream: AsyncThrowingStream<ChannelEvent, Error>
    private let continuation: AsyncThrowingStream<ChannelEvent, Error>.Continuation

    init(
        json: JSONValue,
        events: [ChannelEvent] = [],
        failure: SeerScreenFailure? = nil,
        error: any Error = SeerScreenTestError.request,
        pause: SeerScreenFailure? = nil,
        finishes: Bool = true
    ) {
        self.json = json
        self.failure = failure
        self.error = error
        self.pause = pause
        (stream, continuation) = AsyncThrowingStream<ChannelEvent, Error>.makeStream()
        for event in events { continuation.yield(event) }
        if finishes {
            continuation.finish(throwing: failure == .stream ? error : nil)
        }
    }

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse {
        calls.append(.request(request, route.target))
        Issue.record("Unexpected request call")
        throw SeerScreenTestError.unexpectedCall
    }

    func fetchJSON(path: ShipPath) async throws -> JSONValue {
        calls.append(.fetchJSON(path.wire))
        if pause == .fetch {
            entered.open()
            await release.wait(ignoringCancellation: true)
        }
        if failure == .fetch { throw error }
        return json
    }

    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription {
        calls.append(.subscribe(app.value, path.wire, ship))
        if pause == .subscribe {
            entered.open()
            await release.wait(ignoringCancellation: true)
        }
        if failure == .subscribe { throw error }
        return Subscription(events: stream, token: UUID())
    }

    func scry(app: Term, path: ShipPath) async throws -> JSONValue {
        calls.append(.scry(app.value, path.wire))
        throw SeerScreenTestError.unexpectedCall
    }

    func unsubscribe(_ subscription: Subscription) async throws {
        calls.append(.unsubscribe)
        throw SeerScreenTestError.unexpectedCall
    }

    func emit(_ event: ChannelEvent) { continuation.yield(event) }

    func finish(throwing error: (any Error)? = nil) { continuation.finish(throwing: error) }

    func releaseAll() {
        entered.open()
        release.open()
        finish()
    }
}

@MainActor private func withSeerScreenAccess(
    _ access: SeerScreenTestAccess,
    operation: @MainActor () async -> Void
) async {
    defer { access.releaseAll() }
    await withTaskCancellationHandler {
        await operation()
    } onCancel: {
        Task { @MainActor in access.releaseAll() }
    }
}
