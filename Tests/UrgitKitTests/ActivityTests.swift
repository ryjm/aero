import Foundation
import Testing
@testable import AeroKit
@testable import UrgitKit

private func expectedSnapshot() throws -> ActivitySnapshot {
    ActivitySnapshot(
        activity: [
            PeerActivity(
                id: "0v1.abcde.fghij",
                kind: .fork,
                direction: .outgoing,
                ship: try ship("~sampel-palnet"),
                repository: "aero",
                status: .success,
                message: "forked aero from ~sampel-palnet",
                when: try utc(2026, 10, 26, 21, 3, 5)
            ),
            PeerActivity(
                id: "0v2.klmno.pqrst",
                kind: .pullRequest,
                direction: .incoming,
                ship: try ship("~nec"),
                repository: "aero",
                status: .active,
                message: "update offered",
                when: try utc(2026, 10, 26, 21, 3, 5, fraction: 0.5)
            ),
        ],
        notifications: [
            ForgeNotification(
                id: "0v3.hijkl",
                event: "issue",
                repository: try repo("aero"),
                message: "~bud opened issue #1",
                when: try utc(2026, 10, 20, 9, 5, 0)
            ),
        ]
    )
}

@Test func activityFactDecodes() throws {
    #expect(try ActivitySnapshot.decode(try Fixture.cursor("activity-fact.json")) == expectedSnapshot())
}

private let activityPaths = [
    "$.activity", "$.activity[0].id", "$.activity[0].kind", "$.activity[0].direction", "$.activity[0].ship",
    "$.activity[0].repository", "$.activity[0].status", "$.activity[0].message", "$.activity[0].when",
    "$.notifications", "$.notifications[0].id", "$.notifications[0].event", "$.notifications[0].repository",
    "$.notifications[0].message", "$.notifications[0].when",
]

@Test(arguments: activityPaths)
func activityFieldRemovalAndWrongTypeAreMalformedAtThatPath(_ path: String) throws {
    try checkFieldShape("activity-fact.json", path) { try ActivitySnapshot.decode($0) }
}

@Test func activityClosedSetsRejectUnknownValues() throws {
    try checkInvariant("activity-fact.json", "$.activity[0].kind", .string("clone")) { try ActivitySnapshot.decode($0) }
    try checkInvariant("activity-fact.json", "$.activity[0].direction", .string("sideways")) { try ActivitySnapshot.decode($0) }
    try checkInvariant("activity-fact.json", "$.activity[0].status", .string("pending")) { try ActivitySnapshot.decode($0) }
    try checkInvariant("activity-fact.json", "$.activity[0].ship", .string("sampel")) { try ActivitySnapshot.decode($0) }
    try checkInvariant("activity-fact.json", "$.activity[0].when", .string("yesterday")) { try ActivitySnapshot.decode($0) }
    try checkInvariant("activity-fact.json", "$.notifications[0].repository", .string("")) { try ActivitySnapshot.decode($0) }
}

@Test func peerSuppliedRepositoryNamesAreKeptAsSent() throws {
    let json = try Fixture.json("activity-fact.json").replacing("$.activity[1].repository", with: .string("a b"))
    let snapshot = try ActivitySnapshot.decode(cursor(json))
    #expect(snapshot.activity[1].repository == "a b")
    #expect(snapshot.activity[1].message == "update offered")
    try checkInvariant("activity-fact.json", "$.notifications[0].repository", .string("a b")) { try ActivitySnapshot.decode($0) }
}

@Test func activityStreamYieldsOneSnapshotPerFactAndEndsOnKick() async throws {
    let fake = FakeAccess()
    let feed = try await UrgitClient(fake).activity()
    var iterator = feed.makeAsyncIterator()
    await fake.push(try Fixture.json("activity-fact.json"))
    #expect(try await iterator.next() == expectedSnapshot())
    await fake.push(.object(["activity": .array([]), "notifications": .array([]), "transfers": .array([])]), mark: nil)
    #expect(try await iterator.next() == ActivitySnapshot(activity: [], notifications: []))
    await fake.kick()
    #expect(try await iterator.next() == nil)
}

@Test func kickUnsubscribesExactlyOnceThroughModuleScope() async throws {
    let fake = FakeAccess()
    let scope = ModuleScope(fake)
    let feed = try await UrgitClient(scope).activity()
    var iterator = feed.makeAsyncIterator()
    await fake.push(try Fixture.json("activity-fact.json"))
    #expect(try await iterator.next() == expectedSnapshot())
    #expect(await fake.unsubscribed.isEmpty)
    await fake.kick()
    #expect(try await iterator.next() == nil)
    try await waitUntil { await fake.unsubscribed.count == 1 }
    try await waitUntil { await scope.subscriptionCount == 0 }
    await scope.end()
    #expect(await fake.unsubscribed.count == 1)
}

@Test func cancelUnsubscribesExactlyOnceThroughModuleScope() async throws {
    let fake = FakeAccess()
    let scope = ModuleScope(fake)
    let feed = try await UrgitClient(scope).activity()
    let seen = Counter()
    let consumer = Task {
        for try await _ in feed { await seen.bump() }
    }
    await fake.push(try Fixture.json("activity-fact.json"))
    try await waitUntil { await seen.value == 1 }
    #expect(await fake.unsubscribed.isEmpty)
    consumer.cancel()
    try await waitUntil { await fake.unsubscribed.count == 1 }
    try await waitUntil { await scope.subscriptionCount == 0 }
    await scope.end()
    #expect(await fake.unsubscribed.count == 1)
    #expect(await seen.value == 1)
}

@Test func activityStreamIgnoresAcks() async throws {
    let fake = FakeAccess()
    let feed = try await UrgitClient(fake).activity()
    var iterator = feed.makeAsyncIterator()
    await fake.pushAck()
    await fake.push(.object(["activity": .array([]), "notifications": .array([])]))
    #expect(try await iterator.next() == ActivitySnapshot(activity: [], notifications: []))
}

@Test func malformedFactFinishesTheStreamWithMalformed() async throws {
    let fake = FakeAccess()
    let feed = try await UrgitClient(fake).activity()
    var iterator = feed.makeAsyncIterator()
    await fake.push(.object(["activity": .int(1), "notifications": .array([])]))
    do {
        _ = try await iterator.next()
        Issue.record("expected malformed")
    } catch let UrgitError.malformed(status, path, _) {
        #expect(status == 0)
        #expect(path == "$.activity")
    } catch {
        Issue.record("unexpected error \(error)")
    }
}

@Test func factWithAForeignMarkIsMalformed() async throws {
    let fake = FakeAccess()
    let feed = try await UrgitClient(fake).activity()
    var iterator = feed.makeAsyncIterator()
    await fake.push(try Fixture.json("activity-fact.json"), mark: "urgit-update")
    do {
        _ = try await iterator.next()
        Issue.record("expected malformed")
    } catch let UrgitError.malformed(_, path, _) {
        #expect(path == "$")
    } catch {
        Issue.record("unexpected error \(error)")
    }
}

@Test func consumerCancellationTerminatesTheSubscriptionStream() async throws {
    let fake = FakeAccess()
    let feed = try await UrgitClient(fake).activity()
    let seen = Counter()
    let consumer = Task {
        for try await _ in feed { await seen.bump() }
    }
    await fake.push(try Fixture.json("activity-fact.json"))
    try await waitUntil { await seen.value == 1 }
    #expect(await fake.terminations.isEmpty)
    consumer.cancel()
    try await waitUntil { await fake.terminations.count == 1 }
    if case let .failure(error) = await consumer.result {
        Issue.record("consumer threw \(error)")
    }
    #expect(await seen.value == 1)
}

@Test func subscribeFailurePassesThrough() async throws {
    let fake = FakeAccess(failure: AeroError.closed)
    await #expect(throws: AeroError.closed) { try await UrgitClient(fake).activity() }
}
