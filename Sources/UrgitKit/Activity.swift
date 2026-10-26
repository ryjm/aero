import AeroKit
import Foundation

public struct PeerActivity: Hashable, Sendable {
    public let id: String
    public let kind: Kind
    public let direction: Direction
    public let ship: Ship
    public let repository: RepositoryName
    public let status: Status
    public let message: String
    public let when: Date

    public enum Kind: String, Hashable, Sendable {
        case fork
        case serve
        case push
        case pullRequest = "pull-request"
    }

    public enum Direction: String, Hashable, Sendable {
        case incoming
        case outgoing
    }

    public enum Status: String, Hashable, Sendable {
        case active
        case success
        case failure
    }
}

public struct ForgeNotification: Hashable, Sendable {
    public let id: String
    public let event: String
    public let repository: RepositoryName
    public let message: String
    public let when: Date
}

public struct ActivitySnapshot: Hashable, Sendable {
    public let activity: [PeerActivity]
    public let notifications: [ForgeNotification]
}

extension PeerActivity: WireDecodable {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> PeerActivity {
        let id = try cursor.field("id").string()
        let kind = try cursor.field("kind").rawValue(Kind.self)
        let direction = try cursor.field("direction").rawValue(Direction.self)
        let ship = try cursor.field("ship").decode(Ship.self)
        let repository = try cursor.field("repository").decode(RepositoryName.self)
        let status = try cursor.field("status").rawValue(Status.self)
        let message = try cursor.field("message").string()
        let when = try cursor.field("when").hoonDate()
        return PeerActivity(id: id, kind: kind, direction: direction, ship: ship, repository: repository, status: status, message: message, when: when)
    }
}

extension ForgeNotification: WireDecodable {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> ForgeNotification {
        let id = try cursor.field("id").string()
        let event = try cursor.field("event").string()
        let repository = try cursor.field("repository").decode(RepositoryName.self)
        let message = try cursor.field("message").string()
        let when = try cursor.field("when").hoonDate()
        return ForgeNotification(id: id, event: event, repository: repository, message: message, when: when)
    }
}

extension ActivitySnapshot {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> ActivitySnapshot {
        let activity = try cursor.field("activity").elements(of: PeerActivity.self)
        let notifications = try cursor.field("notifications").elements(of: ForgeNotification.self)
        return ActivitySnapshot(activity: activity, notifications: notifications)
    }

    static func decode(fact json: JSONValue, mark: String?) throws(UrgitError) -> ActivitySnapshot {
        guard mark == nil || mark == "json" else {
            throw UrgitError.malformed(status: 0, path: "$", reason: "unexpected mark \(mark ?? "")")
        }
        return try decode(WireCursor(json, status: 0))
    }
}
