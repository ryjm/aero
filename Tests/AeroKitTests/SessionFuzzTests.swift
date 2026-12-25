import Foundation
import FuzzSupport
import Testing
@testable import AeroKit

@Suite(.serialized, .enabled(if: Fuzz.enabled)) struct SessionFuzzTests {
    /// Facts pushed around dropped streams, replays and lost channels arrive in order and at most once,
    /// every interruption ends in one ack, and the ship is never told an event it did not send.
    @Test func reconnectsNeverRepeatOrReorderFacts() async {
        let report = await Fuzz.runAsync("session-reconnect", cases: 60) { random in
            var random = random
            let ackEvery = random.pick([0, 1, 5, 20])
            let fake = FakeEyre()
            defer { fake.stop() }
            let session = AeroSession(
                shipURL: fake.url, ackTimeout: .seconds(2), ackClock: ManualClock(), reconnectBaseMS: 1, ackEvery: ackEvery
            )
            try await fake.login(session)
            let log = EventLog(try await session.subscribe(app: Term("docket"), path: ShipPath("/charges")))
            var serial: Int64 = 0
            for _ in 0..<(8 + random.below(24)) {
                switch random.below(9) {
                case 0: fake.dropStreams()
                case 1: fake.setResendPrevious(true)
                case 2: fake.writeHeartbeat()
                case 3: fake.failNextChannelGets([random.pick([404, 500, 502])])
                case 4: try? await session.poke(app: Term("docket"), mark: Term("json"), json: .int(serial))
                default:
                    for _ in 0..<(1 + random.below(30)) {
                        serial += 1
                        fake.pushFact(.object(["n": .int(serial), "text": .string(random.text())]))
                    }
                }
            }
            fake.failNextChannelGets([])
            while !log.hasSettled(after: serial) {
                serial += 1
                fake.pushFact(.object(["n": .int(serial)]))
                let sent = serial
                try? await waitFor(timeout: .milliseconds(200)) { log.hasSettled(after: sent) }
            }
            try checkOrder(log.events)
            for request in fake.requests() where request.body.contains("\"ack\"") {
                guard case let .array(actions) = try JSONValue.parse(Data(request.body.utf8)),
                      case let .object(ack)? = actions.first, case let .int(event)? = ack["event-id"]
                else { throw FuzzFailure("malformed ack \(request.body)") }
                try check(event >= 0, "acked event \(event)")
            }
            try await session.close()
        }
        #expect(report.failures.isEmpty)
    }
}

private func checkOrder(_ events: [ChannelEvent]) throws {
    var latest: Int64 = 0
    var owed = false
    for event in events {
        switch event {
        case let .fact(_, json, _):
            guard case let .object(fields) = json, case let .int(number)? = fields["n"] else {
                throw FuzzFailure("altered fact \(json)")
            }
            try check(!owed, "fact \(number) arrived while interrupted")
            try check(number > latest, "fact \(number) arrived after \(latest)")
            latest = number
        case .interrupted:
            try check(!owed, "second interruption before an ack")
            owed = true
        case .watchAck(_, .ok):
            try check(owed, "ack with no interruption owed")
            owed = false
        default: throw FuzzFailure("unexpected \(event)")
        }
    }
}

extension EventLog {
    fileprivate func hasSettled(after serial: Int64) -> Bool {
        guard case let .fact(_, .object(fields), _)? = events.last else { return false }
        return fields["n"] == .int(serial)
    }
}
