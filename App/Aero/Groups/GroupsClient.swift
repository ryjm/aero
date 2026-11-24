import AeroKit
import Foundation

struct GroupsClient: Sendable {
    let access: any ShipAccess

    init(_ access: any ShipAccess) {
        self.access = access
    }

    func home() async throws -> GroupsHome {
        async let groups = scry("groups", "/v3/groups")
        async let activity = optional("activity", "/v6/activity")
        async let heads = optional("groups-ui", "/v4/heads")
        async let dms = optional("chat", "/dm")
        let list = try GroupsWire.groups(try await groups)
        let activityJSON = await activity
        let headsJSON = await heads
        let dmsJSON = await dms
        return GroupsHome(
            list: list,
            activity: activityJSON.flatMap { try? GroupsWire.activity($0) },
            heads: headsJSON.flatMap { try? GroupsWire.heads($0) },
            dms: dmsJSON.flatMap { try? GroupsWire.dms($0) } ?? []
        )
    }

    private func scry(_ app: String, _ path: String) async throws -> JSONValue {
        try await access.scry(app: try Term(app), path: try ShipPath(path))
    }

    private func optional(_ app: String, _ path: String) async -> JSONValue? {
        try? await scry(app, path)
    }
}
