#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif
import Foundation
import XCTest
@testable import AeroKit

final class SDKPerformanceTests: XCTestCase, @unchecked Sendable {
    func testSDKWorkloads() async throws {
        let marker = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent(".aero-perf")
        guard ProcessInfo.processInfo.environment["AERO_PERF"] == "1" || FileManager.default.fileExists(atPath: marker.path) else {
            throw XCTSkip("Set AERO_PERF=1 to run SDK performance workloads")
        }
        let info = ProcessInfo.processInfo
        #if DEBUG
        let mode = "debug"
        #else
        let mode = "release"
        #endif
        print("PERF environment os=\(info.operatingSystemVersionString) cores=\(info.processorCount) memory=\(info.physicalMemory) mode=\(mode) samples=7 warmup=1")
        var load = [Double](repeating: 0, count: 3)
        if getloadavg(&load, 3) == 3 {
            print("PERF environment load1=\(load[0]) load5=\(load[1]) load15=\(load[2])")
        }
        let rows = JSONValue.array((0..<1_000).map { index in
            .object([
                "id": .int(Int64(index)),
                "title": .string("Aero task \(index), café 🛩️"),
                "done": .bool(index.isMultiple(of: 3)),
                "details": .object(["tags": .array([.string("work"), .string("home")]), "rank": .double(1.25), "note": .null]),
            ])
        })
        let encoded = rows.utf8()
        try measureSamples("json_decode", bytes: encoded.count, operations: 1, body: {
            try JSONValue.parse(encoded)
        }, verify: { XCTAssertEqual($0, rows) })
        try measureSamples("json_encode", bytes: encoded.count, operations: 1, body: {
            rows.utf8()
        }, verify: { XCTAssertEqual($0, encoded) })
        let event = Data(#"{"id":1,"json":{"text":"café 🛩️","done":false,"items":[1,2,3]},"response":"diff"}"#.utf8)
        let eventValue = try JSONValue.parse(event)
        for count in [500, 2_000] {
            let wire = Data((0..<count).map { "id: \($0)\ndata: \(String(decoding: event, as: UTF8.self))\n\n" }.joined().utf8)
            for width in [31, 4_096, 16_384, wire.count] {
                let chunks = stride(from: 0, to: wire.count, by: width).map { wire.subdata(in: $0..<min($0 + width, wire.count)) }
                let name = "sse_\(count)_chunk_\(width == wire.count ? "whole" : String(width))"
                try measureSamples(name, bytes: wire.count, operations: count, body: {
                    var parser = SSEParser()
                    return chunks.flatMap { parser.append($0) }
                }, verify: { frames in
                    XCTAssertEqual(frames.map(\.id), (0..<count).map(String.init))
                    XCTAssertEqual(frames.map(\.data), Array(repeating: event, count: count))
                })
                if width == 4_096 {
                    try measureSamples("dispatch_\(count)", bytes: wire.count, operations: count, body: {
                        var parser = SSEParser()
                        return try chunks.flatMap { chunk in
                            try parser.append(chunk).map { try ChannelEvent(JSONValue.parse($0.data)) }
                        }
                    }, verify: { events in
                        XCTAssertEqual(events, Array(repeating: try ChannelEvent(eventValue), count: count))
                    })
                }
            }
        }
        for size in [32_768, 131_072] {
            let body = Data(repeating: 0x78, count: size)
            var wire = Data("id: 1\ndata: ".utf8)
            wire.append(body)
            wire.append(Data("\n\n".utf8))
            for width in [64, 16_384] {
                let chunks = stride(from: 0, to: wire.count, by: width).map { wire.subdata(in: $0..<min($0 + width, wire.count)) }
                try measureSamples("sse_long_\(size)_chunk_\(width)", bytes: wire.count, operations: 1, body: {
                    var parser = SSEParser()
                    return chunks.flatMap { parser.append($0) }
                }, verify: { frames in
                    XCTAssertEqual(frames.map(\.id), ["1"])
                    XCTAssertEqual(frames.map(\.data), [body])
                })
            }
        }
        try await measureTransport(rows: rows, encoded: encoded)
    }

    private func measureSamples<T>(
        _ name: String,
        bytes: Int,
        operations: Int,
        body: () throws -> T,
        verify: (T) throws -> Void
    ) throws {
        var samples: [Double] = []
        var cpuSamples: [Double] = []
        for iteration in 0...7 {
            let start = ContinuousClock.now
            let cpuStart = clock()
            let result = try body()
            let cpuElapsed = Double(clock() - cpuStart) * 1_000 / Double(CLOCKS_PER_SEC)
            let elapsed = milliseconds(start.duration(to: .now))
            try verify(result)
            if iteration > 0 {
                samples.append(elapsed)
                cpuSamples.append(cpuElapsed)
                print("PERF \(name).sample\(iteration)=\(elapsed) ms bytes=\(bytes) operations=\(operations)")
                print("PERF \(name).cpu.sample\(iteration)=\(cpuElapsed) ms")
            }
        }
        report(name, samples: samples)
        report("\(name).cpu", samples: cpuSamples)
    }

    private func measureTransport(rows: JSONValue, encoded: Data) async throws {
        var samples: [String: [Double]] = [:]
        for iteration in 0...7 {
            let fake = FakeEyre()
            defer { fake.stop() }
            let session = AeroSession(shipURL: fake.url, ackTimeout: .seconds(10), ackClock: ManualClock(), reconnectBaseMS: 1, ackEvery: 20)
            try await fake.login(session)
            let app = try Term("docket")
            let path = try ShipPath("/charges")
            fake.setScryBody(String(decoding: encoded, as: UTF8.self))
            fake.setFile("/perf.json", contentType: "application/json", body: String(decoding: encoded, as: UTF8.self))
            var start = ContinuousClock.now
            let fetched = try await session.fetchJSON(path: try ShipPath("/perf.json"))
            record("fetch_json", start: start, iteration: iteration, samples: &samples)
            XCTAssertEqual(fetched, rows)
            start = .now
            let scried = try await session.scry(app: app, path: path)
            record("scry", start: start, iteration: iteration, samples: &samples)
            XCTAssertEqual(scried, rows)
            start = .now
            let subscription = try await session.subscribe(app: app, path: path)
            record("subscribe", start: start, iteration: iteration, samples: &samples)
            let bodies = (0..<2_000).map { #"{"id":1,"json":\#($0),"response":"diff"}"# }
            start = .now
            for body in bodies { fake.pushRaw(body) }
            let events = try await receive(2_000, from: subscription)
            record("fact_burst", start: start, iteration: iteration, samples: &samples)
            XCTAssertEqual(events, (0..<2_000).map { .fact(id: 1, json: .int(Int64($0)), mark: nil) })
            try await waitFor(timeout: .seconds(10)) { fake.ackedEvent() >= 1_994 }
            start = .now
            for index in 0..<10 {
                try await session.poke(app: app, mark: try Term("json"), json: .int(Int64(index)))
            }
            record("poke_10", start: start, iteration: iteration, samples: &samples)
            XCTAssertEqual(fake.pokeExecutions().count, 10)
            let reconnectGets = fake.requests().filter { $0.method == "GET" && $0.path.hasPrefix("/~/channel/") }.count
            start = .now
            var current = 1
            for index in 0..<5 {
                fake.dropStreams()
                // The reopened stream renews the watch under a new id; it resumes on that subscription's ack.
                let resumed = try await receive(2, from: subscription)
                guard case let .watchAck(renewed, .ok)? = resumed.last else {
                    XCTFail("expected the renewal ack, got \(resumed)")
                    return
                }
                XCTAssertEqual(resumed, [.interrupted(id: current), .watchAck(id: renewed, result: .ok)])
                XCTAssertGreaterThan(renewed, current)
                fake.pushFact(.int(Int64(index)))
                let fact = try await receive(1, from: subscription)
                XCTAssertEqual(fact, [.fact(id: renewed, json: .int(Int64(index)), mark: nil)])
                current = renewed
            }
            record("reconnect_5", start: start, iteration: iteration, samples: &samples)
            let requests = fake.requests()
            XCTAssertEqual(requests.filter { $0.method == "GET" && $0.path.hasPrefix("/~/channel/") }.count, reconnectGets + 5)
            XCTAssertEqual(requests.filter { $0.path == "/~/login" }.count, 1)
            XCTAssertEqual(requests.filter { $0.body.contains("\"action\":\"subscribe\"") }.count, 6)
            try await session.close()
            if iteration > 0 {
                print("PERF transport.sample\(iteration).work facts=2000 pokes=10 reconnects=5 acks=\(requests.filter { $0.body.contains("\"action\":\"ack\"") }.count) errors=0")
            }
        }
        for name in samples.keys.sorted() { report(name, samples: samples[name]!) }
    }

    private func receive(_ count: Int, from subscription: Subscription) async throws -> [ChannelEvent] {
        try await withThrowingTaskGroup(of: [ChannelEvent].self) { group in
            group.addTask {
                var events: [ChannelEvent] = []
                for try await event in subscription.events {
                    events.append(event)
                    if events.count == count { return events }
                }
                throw PerformanceTimeout()
            }
            group.addTask {
                try await Task.sleep(for: .seconds(10))
                throw PerformanceTimeout()
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }

    private func record(_ name: String, start: ContinuousClock.Instant, iteration: Int, samples: inout [String: [Double]]) {
        let elapsed = milliseconds(start.duration(to: .now))
        guard iteration > 0 else { return }
        samples[name, default: []].append(elapsed)
        print("PERF \(name).sample\(iteration)=\(elapsed) ms")
    }

    private func report(_ name: String, samples: [Double]) {
        let ordered = samples.sorted()
        print("PERF \(name).median=\(ordered[ordered.count / 2]) ms min=\(ordered.first!) max=\(ordered.last!) samples=\(ordered.count)")
    }

    private func milliseconds(_ duration: Duration) -> Double {
        let components = duration.components
        return Double(components.seconds) * 1_000 + Double(components.attoseconds) / 1e15
    }
}

private struct PerformanceTimeout: Error {}
