import AeroKit
import Foundation
import Testing
@testable import Aero

private actor FlakyHome: ShipAccess {
    private var failing: Set<String> = []
    private var answers: [String: JSONValue]

    init() throws {
        func json(_ text: String) throws -> JSONValue { try JSONValue.parse(Data(text.utf8)) }
        answers = [
            "groups/v3/groups": try json(#"{"~zod/club":{"meta":{"title":"Tidepool"},"seats":{"~nec":{}}}}"#),
            "activity/v6/activity": try json(#"""
            {"group/~zod/club":{"count":4,"notify":true,"recency":9000},
             "ship/~nec":{"count":1,"notify":false,"recency":2000}}
            """#),
            "groups-ui/v4/heads": try json("{}"),
            "chat/dm": try json(#"["~nec","~bud"]"#),
            "chat/dm/invited": try json("[]"),
            "chat/dm/archive": try json(#"["~bud"]"#),
            "chat/clubs": try json(#"{"0v42":{"team":["~nec"],"hive":[],"meta":{"title":"Sail"}}}"#),
        ]
    }

    func fail(_ paths: Set<String>) { failing = paths }
    func answer(_ path: String, _ json: JSONValue) { answers[path] = json }

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse { throw AeroError.closed }
    func fetchJSON(path: ShipPath) async throws -> JSONValue { throw AeroError.closed }
    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription { throw AeroError.closed }
    func unsubscribe(_ subscription: Subscription) async throws {}

    func scry(app: Term, path: ShipPath) async throws -> JSONValue {
        let key = app.value + path.wire
        if failing.contains(key) { throw AeroError.http(status: 502, body: "") }
        guard let answer = answers[key] else { throw AeroError.http(status: 404, body: "") }
        return answer
    }
}

@MainActor @Test(arguments: [
    ["activity/v6/activity"],
    ["chat/dm"],
    ["chat/dm/archive"],
    ["chat/clubs"],
    ["activity/v6/activity", "groups-ui/v4/heads", "chat/dm", "chat/dm/invited", "chat/dm/archive", "chat/clubs"],
])
func aReloadKeepsWhatItCouldNotReadAgain(_ failing: [String]) async throws {
    let ship = try FlakyHome()
    let state = GroupsState(client: GroupsClient(ship))
    let nec = try #require(Ship("~nec"))
    let flag = try #require(GroupFlag("~zod/club"))
    await state.load()
    let before = try #require(state.phase.home)
    #expect(before.dms.count == 2)
    #expect(before.summary(.ship(nec))?.unread.count == 1)
    #expect(before.group(flag)?.unread.count == 4)

    await ship.fail(Set(failing))
    await state.load()
    let after = try #require(state.phase.home)
    #expect(Set(after.dms.map(\.id)) == Set(before.dms.map(\.id)))
    #expect(after.summary(.ship(nec))?.unread.count == 1)
    #expect(after.group(flag)?.unread.count == 4)
}

@MainActor @Test func aReloadStillClearsWhatTheShipSaysIsGone() async throws {
    let ship = try FlakyHome()
    let state = GroupsState(client: GroupsClient(ship))
    await state.load()
    await ship.answer("chat/dm", .array([]))
    await ship.answer("chat/clubs", .object([:]))
    await ship.answer("activity/v6/activity", .object([:]))
    await state.load()
    let home = try #require(state.phase.home)
    #expect(home.dms.isEmpty)
    #expect(home.groups.first?.unread == .zero)
}
