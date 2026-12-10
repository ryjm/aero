import Foundation
import Testing
@testable import AeroKit
@testable import UrgitKit

enum Fixture {
    static func data(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    static func json(_ name: String) throws -> JSONValue {
        try JSONValue.parse(try data(name))
    }

    static func cursor(_ name: String) throws -> WireCursor {
        WireCursor(try json(name), status: 200)
    }

    static func response(_ name: String, status: Int = 200, contentType: String? = "application/json; charset=utf-8") throws -> ShipResponse {
        ShipResponse(status: status, contentType: contentType, body: try data(name))
    }
}

enum JSONPath {
    enum Step: Equatable {
        case key(String)
        case index(Int)
    }

    static func steps(_ path: String) throws -> [Step] {
        var steps: [Step] = []
        var rest = Substring(path)
        guard rest.hasPrefix("$") else { throw ShapeError.badPath(path) }
        rest = rest.dropFirst()
        while let head = rest.first {
            if head == "." {
                rest = rest.dropFirst()
                let end = rest.firstIndex { $0 == "." || $0 == "[" } ?? rest.endIndex
                steps.append(.key(String(rest[rest.startIndex..<end])))
                rest = rest[end...]
            } else if head == "[" {
                rest = rest.dropFirst()
                guard let close = rest.firstIndex(of: "]"), let index = Int(rest[rest.startIndex..<close]) else {
                    throw ShapeError.badPath(path)
                }
                steps.append(.index(index))
                rest = rest[rest.index(after: close)...]
            } else {
                throw ShapeError.badPath(path)
            }
        }
        return steps
    }

    enum ShapeError: Error {
        case badPath(String)
        case missing(String)
    }
}

extension JSONValue {
    func removing(_ path: String) throws -> JSONValue {
        try rewriting(try JSONPath.steps(path), path: path) { _ in nil }
    }

    func replacing(_ path: String, with replacement: JSONValue) throws -> JSONValue {
        try rewriting(try JSONPath.steps(path), path: path) { _ in replacement }
    }

    func value(at path: String) throws -> JSONValue {
        var current = self
        for step in try JSONPath.steps(path) {
            switch (step, current) {
            case let (.key(key), .object(fields)):
                guard let child = fields[key] else { throw JSONPath.ShapeError.missing(path) }
                current = child
            case let (.index(index), .array(values)):
                guard values.indices.contains(index) else { throw JSONPath.ShapeError.missing(path) }
                current = values[index]
            default:
                throw JSONPath.ShapeError.missing(path)
            }
        }
        return current
    }

    func replacingWithWrongType(_ path: String) throws -> JSONValue {
        let current = try value(at: path)
        let wrong: JSONValue
        switch current {
        case .int, .double:
            wrong = .string("not a number")
        default:
            wrong = .int(7)
        }
        return try replacing(path, with: wrong)
    }

    private func rewriting(_ steps: [JSONPath.Step], path: String, _ transform: (JSONValue) -> JSONValue?) throws -> JSONValue {
        guard let step = steps.first else {
            guard let replaced = transform(self) else { throw JSONPath.ShapeError.badPath(path) }
            return replaced
        }
        let rest = Array(steps.dropFirst())
        switch (step, self) {
        case let (.key(key), .object(fields)):
            guard let child = fields[key] else { throw JSONPath.ShapeError.missing(path) }
            var updated = fields
            if rest.isEmpty {
                if let replaced = transform(child) {
                    updated[key] = replaced
                } else {
                    updated.removeValue(forKey: key)
                }
            } else {
                updated[key] = try child.rewriting(rest, path: path, transform)
            }
            return .object(updated)
        case let (.index(index), .array(values)):
            guard values.indices.contains(index) else { throw JSONPath.ShapeError.missing(path) }
            var updated = values
            if rest.isEmpty {
                if let replaced = transform(values[index]) {
                    updated[index] = replaced
                } else {
                    updated.remove(at: index)
                }
            } else {
                updated[index] = try values[index].rewriting(rest, path: path, transform)
            }
            return .array(updated)
        default:
            throw JSONPath.ShapeError.missing(path)
        }
    }
}

func malformedPath<T>(_ body: () throws -> T) -> String? {
    do {
        _ = try body()
        return nil
    } catch let UrgitError.malformed(_, path, _) {
        return path
    } catch {
        return nil
    }
}

func cursor(_ json: JSONValue) -> WireCursor {
    WireCursor(json, status: 200)
}

func checkFieldShape<T>(_ fixture: String, _ path: String, _ decode: (WireCursor) throws -> T) throws {
    let json = try Fixture.json(fixture)
    let removed = try json.removing(path)
    #expect(malformedPath { try decode(cursor(removed)) } == path, "removed \(path)")
    let wrong = try json.replacingWithWrongType(path)
    #expect(malformedPath { try decode(cursor(wrong)) } == path, "wrong type at \(path)")
}

func checkInvariant<T>(_ fixture: String, _ path: String, _ replacement: JSONValue, expecting expected: String? = nil, _ decode: (WireCursor) throws -> T) throws {
    let json = try Fixture.json(fixture).replacing(path, with: replacement)
    #expect(malformedPath { try decode(cursor(json)) } == (expected ?? path), "\(path) set to \(replacement.jsonText())")
}

func gitSignature(_ name: String, _ email: String, _ seconds: Int, _ offset: Int) -> Signature {
    Signature(name: name, email: email, when: unix(seconds, offset: offset))
}

func jakeCommit() throws -> GitCommit {
    GitCommit(
        oid: try oid(OIDs.main),
        parents: [try oid(OIDs.second)],
        subject: "Add ShipRoute",
        author: gitSignature("Jake", "jake@example.com", 1_793_048_585, 0),
        committer: gitSignature("Jake", "jake@example.com", 1_793_048_585, 7200)
    )
}

func adaCommit() throws -> GitCommit {
    GitCommit(
        oid: try oid(OIDs.second),
        parents: [try oid(OIDs.root)],
        subject: "Wire up client",
        author: gitSignature("Ada Lovelace", "ada@example.com", 1_793_000_000, -19800),
        committer: gitSignature("Ada Lovelace", "ada@example.com", 1_793_000_000, -19800)
    )
}

func rootCommit() throws -> GitCommit {
    GitCommit(oid: try oid(OIDs.root), parents: [], subject: "Initial commit", author: nil, committer: nil)
}

func zodSignature(_ seconds: Int) -> Signature {
    gitSignature("~zod", "~zod@urbit", seconds, 0)
}

func clayTwelve() throws -> ClayCommit {
    ClayCommit(
        revision: try clay(12),
        subject: "Clay revision 12",
        author: zodSignature(1_793_048_585),
        tako: "0v3.abcde.fghij",
        timestamp: try utc(2026, 10, 26, 21, 3, 5),
        mapped: ClayCommit.Mapped(commit: try oid(OIDs.main), direction: .clayToGit)
    )
}

func clayEleven() throws -> ClayCommit {
    ClayCommit(
        revision: try clay(11),
        subject: "Clay revision 11",
        author: zodSignature(1_792_929_600),
        tako: "0v2.klmno",
        timestamp: try utc(2026, 10, 25, 12, 0, 0),
        mapped: nil
    )
}

func textBody(_ text: String) -> Body {
    .inline(.text(text))
}

let pngSignature = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

func oid(_ hex: String) throws -> GitOID {
    try #require(GitOID(hex))
}

func ref(_ full: String) throws -> RefName {
    try #require(RefName(full))
}

func repo(_ name: String) throws -> RepositoryName {
    try #require(RepositoryName(name))
}

func file(_ slashed: String) throws -> FilePath {
    try #require(FilePath(slashed))
}

func dir(_ slashed: String) throws -> DirectoryPath {
    try #require(DirectoryPath(slashed))
}

func ship(_ name: String) throws -> Ship {
    try #require(Ship(name))
}

func clay(_ number: Int) throws -> ClayRevision {
    try #require(ClayRevision(number))
}

func utc(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0, fraction: Double = 0) throws -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
    let components = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
    let date = try #require(calendar.date(from: components))
    return date.addingTimeInterval(fraction)
}

func unix(_ seconds: Int, offset: Int) -> GitTime {
    GitTime(instant: Date(timeIntervalSince1970: TimeInterval(seconds)), utcOffsetSeconds: offset)
}

enum OIDs {
    static let main = "a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1"
    static let feature = "b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2"
    static let tag = "c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3c3"
    static let second = "d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4d4"
    static let root = "e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5e5"
    static let tree = "f6f6f6f6f6f6f6f6f6f6f6f6f6f6f6f6f6f6f6f6"
}

actor FakeAccess: ShipAccess {
    struct Call: Equatable {
        let request: ShipRequest
        let target: String
    }

    struct Watch: Equatable {
        let app: Term
        let path: ShipPath
        let ship: Ship?
    }

    private(set) var calls: [Call] = []
    private(set) var watches: [Watch] = []
    private(set) var unsubscribed: [UUID] = []
    private(set) var terminations: [UUID] = []
    private var responses: [ShipResponse]
    private let failure: (any Error)?
    private var continuations: [UUID: AsyncThrowingStream<ChannelEvent, Error>.Continuation] = [:]

    init(responses: [ShipResponse] = [], failure: (any Error)? = nil) {
        self.responses = responses
        self.failure = failure
    }

    init(response: ShipResponse) {
        self.init(responses: [response])
    }

    static func rejecting() throws -> FakeAccess {
        FakeAccess(response: try Fixture.response("error-404.json", status: 404))
    }

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse {
        calls.append(Call(request: request, target: route.target))
        if let failure { throw failure }
        guard let next = responses.first else { throw AeroError.http(status: 0, body: "fake has no response") }
        if responses.count > 1 { responses.removeFirst() }
        return next
    }

    func scry(app: Term, path: ShipPath) async throws -> JSONValue { .null }
    func fetchJSON(path: ShipPath) async throws -> JSONValue { .null }

    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription {
        if let failure { throw failure }
        watches.append(Watch(app: app, path: path, ship: ship))
        let token = UUID()
        let (events, continuation) = AsyncThrowingStream<ChannelEvent, Error>.makeStream()
        continuation.onTermination = { _ in
            Task { await self.terminated(token) }
        }
        continuations[token] = continuation
        return Subscription(events: events, token: token)
    }

    func unsubscribe(_ subscription: Subscription) async throws {
        unsubscribed.append(subscription.token)
        continuations.removeValue(forKey: subscription.token)?.finish()
    }

    func push(_ json: JSONValue, mark: String? = "json") {
        for continuation in continuations.values {
            continuation.yield(.fact(id: 1, json: json, mark: mark))
        }
    }

    func pushAck() {
        for continuation in continuations.values {
            continuation.yield(.watchAck(id: 1, result: .ok))
        }
    }

    func kick() {
        for continuation in continuations.values {
            continuation.yield(.kick(id: 1))
        }
    }

    private func terminated(_ token: UUID) {
        terminations.append(token)
        continuations[token] = nil
    }
}

actor Counter {
    private(set) var value = 0

    func bump() {
        value += 1
    }
}

func waitUntil(_ condition: @Sendable () async -> Bool) async throws {
    for _ in 0..<1000 {
        if await condition() { return }
        try await Task.sleep(for: .milliseconds(5))
    }
    Issue.record("condition never became true")
}

func fastestOfThree<Result>(_ work: () -> Result) -> (elapsed: Duration, result: Result) {
    func threadCPUTime() -> Duration {
        var time = timespec()
        guard clock_gettime(CLOCK_THREAD_CPUTIME_ID, &time) == 0 else {
            preconditionFailure("Could not read the thread CPU clock")
        }
        return .seconds(time.tv_sec) + .nanoseconds(time.tv_nsec)
    }

    func sample() -> (elapsed: Duration, result: Result) {
        let start = threadCPUTime()
        let result = work()
        return (threadCPUTime() - start, result)
    }

    var best = sample()
    for _ in 1..<3 {
        let next = sample()
        if next.elapsed < best.elapsed { best = next }
    }
    return best
}
