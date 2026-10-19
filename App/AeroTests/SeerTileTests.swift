import AeroKit
import Testing
@testable import Aero

@Test func seerTileAcceptsMasterFactAndZero() throws {
    let json = try seerFixture("seertile-master.json")
    #expect(try SeerTile(json).review == 165)
    #expect(try SeerTile(ChannelEvent.fact(id: 7, json: json, mark: nil)).review == 165)
    #expect(try SeerTile(ChannelEvent.fact(id: 8, json: json, mark: "json")).review == 165)
    #expect(try SeerTile(.object(["review": .int(0), "future": .null])).review == 0)
}

@Test func seerTileRejectsInvalidCountsAndRoots() {
    for value in [JSONValue.int(-1), .double(165), .double(1.5), .string("165"), .bool(true), .null, .array([]), .object([:])] {
        expectSeerTileError(.object(["review": value]), path: "review")
    }
    expectSeerTileError(.object([:]), path: "review", reason: "missing required key")
    for value in [JSONValue.null, .array([]), .int(165), .string("165"), .bool(false)] {
        expectSeerTileError(value, path: "$")
    }
}

@Test func seerTileRejectsEveryNonFactEvent() {
    let events: [ChannelEvent] = [
        .pokeAck(id: 1, result: .ok), .pokeAck(id: 1, result: .err("failed")),
        .watchAck(id: 1, result: .ok), .watchAck(id: 1, result: .err("failed")),
        .kick(id: 1)
    ]
    for event in events {
        do {
            _ = try SeerTile(event)
            Issue.record("expected non-fact error")
        } catch {
            #expect(error.path == "$")
            #expect(error.reason == "expected channel fact")
        }
    }
    do {
        _ = try SeerTile(ChannelEvent.fact(id: 1, json: .object(["review": .double(165)]), mark: nil))
        Issue.record("expected payload error")
    } catch {
        #expect(error.path == "review")
    }
}

private func expectSeerTileError(_ json: JSONValue, path: String, reason: String? = nil) {
    do {
        _ = try SeerTile(json)
        Issue.record("expected decode error at \(path)")
    } catch {
        #expect(error.path == path)
        if let reason { #expect(error.reason == reason) }
        #expect(!error.reason.isEmpty)
    }
}
