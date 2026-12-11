import Foundation
import Testing
@testable import Aero
@testable import AeroKit
@testable import UrgitKit

private let utc: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
    calendar.locale = Locale(identifier: "en_US")
    return calendar
}()

private func instant(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12, _ minute: Int = 0) throws -> Date {
    try #require(utc.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)))
}

private func event(
    _ id: String, _ kind: PeerActivity.Kind = .push, _ direction: PeerActivity.Direction = .incoming, ship: String = "~nec",
    repository: String = "aero", status: PeerActivity.Status = .success, message: String = "", when: Date
) throws -> PeerActivity {
    PeerActivity(
        id: id, kind: kind, direction: direction, ship: try #require(Ship(ship)), repository: repository, status: status,
        message: message, when: when
    )
}

private func feed(_ activity: [PeerActivity]) -> ActivityFeed {
    ActivityFeed(ActivitySnapshot(activity: activity, notifications: []), calendar: utc)
}

@Test(.timeLimit(.minutes(1)))
func activityFeedListsNewestFirstAndKeepsOneRowPerID() throws {
    let older = try event("a", when: try instant(2026, 10, 25))
    let newer = try event("b", .fork, when: try instant(2026, 10, 26))
    let tie = try event("c", .serve, when: try instant(2026, 10, 26))
    let repeated = try event("a", when: try instant(2026, 10, 25))
    let built = feed([older, newer, repeated, tie])
    #expect(built.events.map(\.id) == ["c", "b", "a"])
    #expect(built.newest?.id == "c")
    #expect(feed([]).events.isEmpty)
    #expect(feed([]).newest == nil)
}

@Test(.timeLimit(.minutes(1)))
func activityFeedGroupsConsecutiveEventsByCalendarDay() throws {
    let built = feed([
        try event("late", when: try instant(2026, 10, 26, 23, 59)),
        try event("early", when: try instant(2026, 10, 26, 0, 1)),
        try event("before", when: try instant(2026, 10, 24, 9)),
        try event("ancient", when: try instant(2025, 3, 2, 9)),
    ])
    #expect(built.days.map(\.start) == [try instant(2026, 10, 26, 0), try instant(2026, 10, 24, 0), try instant(2025, 3, 2, 0)])
    #expect(built.days.map { $0.events.map(\.id) } == [["late", "early"], ["before"], ["ancient"]])
}

@Test(.timeLimit(.minutes(1)))
func activityDayTitlesReadTodayYesterdayWeekdayThenDate() throws {
    let now = try instant(2026, 10, 27, 0, 3)
    func title(_ year: Int, _ month: Int, _ day: Int) throws -> String {
        ActivityDay.title(for: try instant(year, month, day, 0), now: now, calendar: utc)
    }
    #expect(try title(2026, 10, 27) == "Today")
    #expect(try title(2026, 10, 26) == "Yesterday")
    #expect(try title(2026, 10, 24) == "Saturday")
    #expect(try title(2026, 10, 21) == "Wednesday")
    #expect(try title(2026, 10, 20) == "Oct 20")
    #expect(try title(2026, 1, 2) == "Jan 2")
    #expect(try title(2025, 12, 31) == "Dec 31, 2025")
    #expect(try title(2026, 10, 28) == "Today")
}

@Test(.timeLimit(.minutes(1)))
func activityEventsReadAsSentencesWithTheirKindWord() throws {
    let now = try instant(2026, 10, 27, 0, 3)
    let when = try instant(2026, 10, 26, 23, 51)
    let cases: [(PeerActivity.Kind, PeerActivity.Direction, String, String)] = [
        (.fork, .incoming, "Fork", "~sampel-palnet forked aero"),
        (.fork, .outgoing, "Fork", "Forked aero from ~sampel-palnet"),
        (.serve, .incoming, "Serve", "Served aero to ~sampel-palnet"),
        (.serve, .outgoing, "Serve", "~sampel-palnet served aero"),
        (.push, .incoming, "Push", "~sampel-palnet pushed to aero"),
        (.push, .outgoing, "Push", "Pushed aero to ~sampel-palnet"),
        (.pullRequest, .incoming, "PR", "~sampel-palnet opened a PR on aero"),
        (.pullRequest, .outgoing, "PR", "Sent a PR on aero to ~sampel-palnet"),
    ]
    for (kind, direction, word, sentence) in cases {
        let row = ActivityEvent(try event("x", kind, direction, ship: "~sampel-palnet", when: when))
        #expect(row.word == word)
        #expect(row.sentence == sentence)
        #expect(!row.symbol.isEmpty)
        #expect(row.spoken(now: now) == "\(sentence), 12 min")
    }
    let failed = ActivityEvent(try event("y", status: .failure, message: "remote refused the push", when: when))
    #expect(failed.spoken(now: now) == "~nec pushed to aero, remote refused the push, failed, 12 min")
    let active = ActivityEvent(try event("z", .pullRequest, status: .active, message: "update offered", when: when))
    #expect(active.spoken(now: now) == "~nec opened a PR on aero, update offered, in progress, 12 min")
}

@Test(.timeLimit(.minutes(1)))
func tickerSettlesOnTheFirstSnapshotWithoutAnArrival() throws {
    let start = ContinuousClock.now
    let first = ActivityEvent(try event("a", when: try instant(2026, 10, 26)))
    var ticker = ActivityTicker()
    #expect(ticker.offer(first, at: start) == .settle)
    #expect(ticker.shown == first)
    #expect(ticker.arrivals == 0)
    #expect(ticker.offer(first, at: start + .seconds(5)) == .none)
    #expect(ticker.arrivals == 0)
}

@Test(.timeLimit(.minutes(1)))
func tickerAnnouncesANewerEventAndIgnoresReplaysAndOlderOnes() throws {
    let start = ContinuousClock.now
    let first = ActivityEvent(try event("a", when: try instant(2026, 10, 26)))
    let second = ActivityEvent(try event("b", when: try instant(2026, 10, 26, 13)))
    let stale = ActivityEvent(try event("c", when: try instant(2026, 10, 25)))
    var ticker = ActivityTicker()
    _ = ticker.offer(first, at: start)
    #expect(ticker.offer(second, at: start + .seconds(1)) == .arrive)
    #expect(ticker.shown == second)
    #expect(ticker.arrivals == 1)
    #expect(ticker.offer(second, at: start + .seconds(9)) == .none)
    #expect(ticker.offer(stale, at: start + .seconds(9)) == .none)
    #expect(ticker.shown == second)
    #expect(ticker.arrivals == 1)
}

@Test(.timeLimit(.minutes(1)))
func tickerCoalescesABurstIntoOneArrivalPerSecondShowingTheNewest() throws {
    let start = ContinuousClock.now
    let base = try instant(2026, 10, 26)
    let events = try (0..<5).map { ActivityEvent(try event("e\($0)", when: base.addingTimeInterval(Double($0) * 60))) }
    var ticker = ActivityTicker()
    _ = ticker.offer(events[0], at: start)
    #expect(ticker.offer(events[1], at: start + .milliseconds(100)) == .arrive)
    #expect(ticker.offer(events[2], at: start + .milliseconds(300)) == .wait(until: start + .milliseconds(1100)))
    #expect(ticker.offer(events[3], at: start + .milliseconds(500)) == .wait(until: start + .milliseconds(1100)))
    #expect(ticker.offer(events[4], at: start + .milliseconds(700)) == .wait(until: start + .milliseconds(1100)))
    #expect(ticker.shown == events[1])
    #expect(ticker.pending == events[4])
    #expect(ticker.due == start + .milliseconds(1100))
    #expect(ticker.flush(at: start + .milliseconds(900)) == .wait(until: start + .milliseconds(1100)))
    #expect(ticker.flush(at: start + .milliseconds(1100)) == .arrive)
    #expect(ticker.shown == events[4])
    #expect(ticker.pending == nil)
    #expect(ticker.due == nil)
    #expect(ticker.arrivals == 2)
    #expect(ticker.flush(at: start + .seconds(5)) == .none)
    #expect(ticker.arrivals == 2)
}

@Test(.timeLimit(.minutes(1)))
func tickerAnnouncesTheFirstEventAfterAnEmptySnapshotAndClearsWhenTheFeedEmpties() throws {
    let start = ContinuousClock.now
    let first = ActivityEvent(try event("a", when: try instant(2026, 10, 26)))
    var ticker = ActivityTicker()
    #expect(ticker.offer(nil, at: start) == .none)
    #expect(ticker.offer(first, at: start + .seconds(2)) == .arrive)
    #expect(ticker.arrivals == 1)
    #expect(ticker.offer(nil, at: start + .seconds(4)) == .settle)
    #expect(ticker.shown == nil)
}

@Test(.timeLimit(.minutes(1)))
func tickerRefreshesTheShownAndPendingEventsWhenTheirStatusChangesWithoutAnArrival() throws {
    let start = ContinuousClock.now
    let when = try instant(2026, 10, 26, 23, 51)
    let active = ActivityEvent(try event("pr", .pullRequest, status: .active, message: "update offered", when: when))
    let failed = ActivityEvent(try event("pr", .pullRequest, status: .failure, message: "checks failed", when: when))
    var ticker = ActivityTicker()
    _ = ticker.offer(active, at: start)
    #expect(ticker.offer(failed, at: start + .seconds(3)) == .settle)
    #expect(ticker.shown == failed)
    #expect(ticker.arrivals == 0)
    #expect(ticker.offer(failed, at: start + .seconds(4)) == .none)
    #expect(ticker.shown == failed)

    let next = ActivityEvent(try event("b", when: when + 60))
    #expect(ticker.offer(next, at: start + .seconds(5)) == .arrive)
    let later = ActivityEvent(try event("c", status: .active, when: when + 120))
    let laterFailed = ActivityEvent(try event("c", status: .failure, message: "remote refused the push", when: when + 120))
    #expect(ticker.offer(later, at: start + .milliseconds(5200)) == .wait(until: start + .seconds(6)))
    #expect(ticker.offer(laterFailed, at: start + .milliseconds(5400)) == .none)
    #expect(ticker.pending == laterFailed)
    #expect(ticker.shown == next)
    #expect(ticker.arrivals == 1)
    #expect(ticker.due == start + .seconds(6))
    #expect(ticker.flush(at: start + .seconds(6)) == .arrive)
    #expect(ticker.shown == laterFailed)
    #expect(ticker.arrivals == 2)
}

@Test(.timeLimit(.minutes(1)))
func activityBackoffDoublesToItsCapAndResetsAfterASnapshot() {
    var backoff = ActivityBackoff()
    let delays = (0..<8).map { _ in backoff.next() }
    #expect(delays == [.seconds(1), .seconds(2), .seconds(4), .seconds(8), .seconds(16), .seconds(30), .seconds(30), .seconds(30)])
    backoff.reset()
    #expect(backoff.next() == .seconds(1))
}

@Test(.timeLimit(.minutes(1)))
func activityStateKeepsTheLastSnapshotOnScreenWhileReconnecting() throws {
    let start = ContinuousClock.now
    let snapshot = feed([try event("a", when: try instant(2026, 10, 26))])
    var state = ActivityState()
    #expect(state.display == .loading)
    state.fail(.transport)
    #expect(state.display == .failed(.transport))
    #expect(state.land(snapshot, at: start) == .settle)
    #expect(state.display == .loaded(snapshot))
    state.fail(.transport)
    #expect(state.display == .refreshing(snapshot))
    #expect(state.ticker.shown == snapshot.newest)
    #expect(state.land(snapshot, at: start + .seconds(3)) == .none)
    #expect(state.display == .loaded(snapshot))
    state.retry()
    #expect(state.display == .loaded(snapshot))
    state.fail(.transport)
    state.retry()
    #expect(state.display == .loaded(snapshot))
    var fresh = ActivityState()
    fresh.fail(.signedOut)
    fresh.retry()
    #expect(fresh.display == .loading)
}

@Test(.timeLimit(.minutes(1)))
func forgeStackOpensTheFeedOnlyFromTheTopAndARepositoryFromTheFeed() async throws {
    let repository = try await UrgitClient(ForgeStageAccess(scene: .repos)).repository(try #require(RepositoryName("aero")))
    var stack = ForgeStack()
    #expect(stack.openActivity() == true)
    #expect(stack.routes == [.activity])
    #expect(stack.top == .activity)
    #expect(stack.backTitle == "Forge")
    #expect(stack.repository == nil)
    #expect(stack.openActivity() == false)
    #expect(stack.openRepo(repository, at: .ref(repository.head)) == true)
    #expect(stack.routes == [.activity, .repo(repository.name)])
    #expect(stack.backTitle == "Activity")
    #expect(stack.repository == repository.name)
    #expect(stack.openActivity() == false)
    #expect(stack.openRepo(repository, at: .ref(repository.head)) == false)
    stack.enter(try #require(DirectoryPath("Sources")))
    #expect(stack.backTitle == "aero")
    stack.pop()
    #expect(stack.backTitle == "Activity")
    stack.pop()
    #expect(stack.routes == [.activity])
    stack.pop()
    #expect(stack.isEmpty)
    var browsing = ForgeStack()
    browsing.openRepo(repository, at: .ref(repository.head))
    #expect(browsing.openActivity() == false)
    #expect(ForgeLevel.activity.title == "Activity")
}

@MainActor private final class Updates {
    var seen: [ActivityUpdate] = []
}

private actor Sleeps {
    private(set) var seen: [Duration] = []
    private let limit: Int

    init(limit: Int) {
        self.limit = limit
    }

    func sleep(_ duration: Duration) throws {
        seen.append(duration)
        if seen.count >= limit { throw CancellationError() }
    }
}

private actor ScriptedActivityAccess: ShipAccess {
    enum Outcome {
        case refuse(any Error)
        case facts([JSONValue], thenKick: Bool)
    }

    private var outcomes: [Outcome]
    private(set) var subscribes = 0
    private(set) var terminations = 0

    init(_ outcomes: [Outcome]) {
        self.outcomes = outcomes
    }

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse { throw AeroError.closed }
    func scry(app: Term, path: ShipPath) async throws -> JSONValue { throw AeroError.closed }
    func fetchJSON(path: ShipPath) async throws -> JSONValue { throw AeroError.closed }
    func unsubscribe(_ subscription: Subscription) async throws {}

    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription {
        subscribes += 1
        guard !outcomes.isEmpty else { throw AeroError.closed }
        switch outcomes.removeFirst() {
        case let .refuse(error):
            throw error
        case let .facts(facts, thenKick):
            let (events, continuation) = AsyncThrowingStream<ChannelEvent, Error>.makeStream()
            continuation.yield(.watchAck(id: 1, result: .ok))
            for fact in facts { continuation.yield(.fact(id: 1, json: fact, mark: "json")) }
            if thenKick { continuation.yield(.kick(id: 1)) }
            continuation.onTermination = { _ in Task { await self.terminated() } }
            return Subscription(events: events)
        }
    }

    private func terminated() {
        terminations += 1
    }
}

private func snapshotJSON() throws -> JSONValue {
    try JSONValue.parse(Data(#"""
    {"activity":[{"id":"0v1","kind":"fork","direction":"incoming","ship":"~sampel-palnet","repository":"aero",
    "status":"success","message":"","when":"~2026.10.26..23.51.05"}],"notifications":[]}
    """#.utf8))
}

@Test(.timeLimit(.minutes(1))) @MainActor
func activityStreamReconnectsWithBackoffAndResetsItAfterASnapshot() async throws {
    let access = ScriptedActivityAccess([
        .refuse(AeroError.closed), .refuse(AeroError.closed), .facts([try snapshotJSON()], thenKick: true), .refuse(AeroError.unauthorized),
    ])
    let sleeps = Sleeps(limit: 4)
    let updates = Updates()
    await ForgeActivityStream.run(client: UrgitClient(access), calendar: utc, sleep: { try await sleeps.sleep($0) }) { update in
        updates.seen.append(update)
    }
    let expected = try await UrgitClient(ScriptedActivityAccess([.facts([try snapshotJSON()], thenKick: true)])).activity()
    var iterator = expected.makeAsyncIterator()
    let snapshot = try #require(try await iterator.next())
    #expect(updates.seen == [.failed(.transport), .failed(.transport), .snapshot(ActivityFeed(snapshot, calendar: utc)), .failed(.signedOut)])
    #expect(await sleeps.seen == [.seconds(1), .seconds(2), .seconds(1), .seconds(2)])
    #expect(await access.subscribes == 4)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func cancellingTheActivityStreamEndsTheSubscriptionWithoutReconnecting() async throws {
    let access = ScriptedActivityAccess([.facts([try snapshotJSON()], thenKick: false)])
    let sleeps = Sleeps(limit: 100)
    let updates = Updates()
    let client = UrgitClient(access)
    let runner = Task { @MainActor in
        await ForgeActivityStream.run(client: client, calendar: utc, sleep: { try await sleeps.sleep($0) }) { update in
            updates.seen.append(update)
        }
    }
    while updates.seen.isEmpty { await Task.yield() }
    runner.cancel()
    await runner.value
    while await access.terminations == 0 { await Task.yield() }
    #expect(updates.seen.count == 1)
    #expect(await sleeps.seen.isEmpty)
    #expect(await access.subscribes == 1)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeLiveSceneStreamsASecondEventOnlyOnceTheTestReleasesIt() async throws {
    let (cued, cue) = AsyncStream<Void>.makeStream()
    let (released, release) = AsyncStream<Void>.makeStream()
    let access = ForgeStageAccess(scene: .reposLive, cue: {
        cue.yield()
        for await _ in released { return }
    })
    let stream = try await UrgitClient(access).activity()
    var iterator = stream.makeAsyncIterator()
    let first = ActivityFeed(try #require(try await iterator.next()), calendar: ForgeStage.calendar)
    var cues = cued.makeAsyncIterator()
    #expect(await cues.next() != nil)
    release.yield()
    let second = ActivityFeed(try #require(try await iterator.next()), calendar: ForgeStage.calendar)
    let leading = try #require(first.newest)
    #expect(leading.ship.name == "~sampel-palnet")
    #expect(leading.sentence == "~sampel-palnet forked aero")
    #expect(Age.describe(leading.when, from: ForgeStage.now) == "12 min")
    let arrived = try #require(second.newest)
    #expect(arrived.sentence == "~dister-dozzod pushed to seer")
    #expect(Age.describe(arrived.when, from: ForgeStage.now) == "now")
    #expect(second.events.count == first.events.count + 1)
    #expect(Array(second.events.dropFirst()) == first.events)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeActivitySceneSpansFourDaysAndIncludesAnUnlistedRepository() async throws {
    let stream = try await UrgitClient(ForgeStageAccess(scene: .activity)).activity()
    var iterator = stream.makeAsyncIterator()
    let built = ActivityFeed(try #require(try await iterator.next()), calendar: ForgeStage.calendar)
    #expect(built.days.map { ActivityDay.title(for: $0.start, now: ForgeStage.now, calendar: ForgeStage.calendar) } == ["Today", "Yesterday", "Saturday", "Oct 12"])
    #expect(built.days.map { $0.events.map(\.id) } == [["0v1a"], ["0v2b", "0v3c"], ["0v4d", "0v5e"], ["0v6f", "0v7g"]])
    #expect(Set(built.events.map(\.kind)) == [.fork, .serve, .push, .pullRequest])
    #expect(built.events.contains { $0.ship.clan == .moon })
    #expect(built.events.contains { $0.status == .failure })
    #expect(built.events.contains { $0.repository == "dotfiles" })
    #expect(built.events.first?.id == ForgeFixtures.activityTodayID)
}

@Test(.timeLimit(.minutes(1)))
func forgeEmptyAndFailedActivityScenes() async throws {
    let empty = try await UrgitClient(ForgeStageAccess(scene: .activityEmpty)).activity()
    var iterator = empty.makeAsyncIterator()
    #expect(try await iterator.next() == ActivitySnapshot(activity: [], notifications: []))
    await #expect(throws: AeroError.closed) { try await UrgitClient(ForgeStageAccess(scene: .activityFailed)).activity() }
    await #expect(throws: AeroError.closed) { try await UrgitClient(ForgeStageAccess(scene: .repo)).activity() }
}

@Test(.timeLimit(.minutes(1)))
func forgeActivityStagesOpenOnTheFeedWithTheRepositoriesLoaded() async throws {
    for scene in [ForgeScene.activity, .activityEmpty, .activityFailed] {
        let state = await ForgeStage.initialState(scene)
        #expect(state.stack.routes == [.activity], "\(scene)")
        #expect(state.repos.cards?.map { $0.name.value } == ["aero", "scratch", "seer"], "\(scene)")
    }
    let live = await ForgeStage.initialState(.reposLive)
    #expect(live.stack.isEmpty)
    #expect(live.repos == .loading)
    let slow = await ForgeStage.initialState(.reposLiveSlow)
    #expect(slow.stack.isEmpty)
    #expect(slow.repos == .loading)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeSlowLiveSceneStreamsAtOnceWhileItsRepositoriesLag() async throws {
    #expect(ForgeStage.delay(for: .reposLiveSlow) >= .seconds(4))
    #expect(ForgeStage.delay(for: .reposLive) < .seconds(1))
    let stream = try await UrgitClient(ForgeStageAccess(scene: .reposLiveSlow)).activity()
    var iterator = stream.makeAsyncIterator()
    let first = ActivityFeed(try #require(try await iterator.next()), calendar: ForgeStage.calendar)
    #expect(first.newest?.sentence == "~sampel-palnet forked aero")
    #expect(first.events.allSatisfy { $0.repository == "aero" })
}

@Test(.timeLimit(.minutes(1)))
func activityRowsOpenOnlyRepositoriesTheListKnows() async throws {
    guard case let .loaded(cards) = await ForgeLoader.repos(client: UrgitClient(ForgeStageAccess(scene: .repos))) else {
        Issue.record("Expected loaded cards")
        return
    }
    let known = ActivityEvent(try event("a", repository: "seer", when: try instant(2026, 10, 26)))
    let unknown = ActivityEvent(try event("b", repository: "dotfiles", when: try instant(2026, 10, 26)))
    let cardsByName = ReposState.loaded(cards).cardsByName
    let seer = try #require(known.card(in: cardsByName))
    #expect(seer.name.value == "seer")
    #expect(unknown.card(in: cardsByName) == nil)
    #expect(known.card(in: ReposState.loading.cardsByName) == nil)

    let unavailable = RepoCard(seer.repository, answer: .failure(UrgitError.rejected(status: 404, message: "Gone")))
    let refreshing = ReposState.refreshing([unavailable] + cards)
    #expect(known.card(in: refreshing.cardsByName) == unavailable)
}
