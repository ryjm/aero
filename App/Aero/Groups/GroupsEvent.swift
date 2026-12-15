import AeroKit
import Foundation

enum GroupsFeed: String, CaseIterable, Sendable {
    case channels
    case activity
    case groups

    var path: String {
        switch self {
        case .channels: "/v4"
        case .activity: "/v6"
        case .groups: "/v1/groups"
        }
    }

    func event(_ json: JSONValue) -> GroupsEvent? {
        switch self {
        case .channels:
            if let fact = GroupsChannelWire.fact(json) { return .channel(fact) }
            return GroupsChannelWire.checkpoint(json)
        case .activity:
            return GroupsWire.activityChanges(json).map(GroupsEvent.activity)
        case .groups:
            guard case let .object(fields) = json,
                  case let .string(raw) = fields["flag"], GroupFlag(raw) != nil,
                  case let .object(response) = fields["r-group"], response.count == 1,
                  let (kind, payload) = response.first
            else { return nil }
            switch (kind, payload) {
            case ("delete", .null), ("create", .object), ("meta", .object), ("seat", .object),
                 ("channel", .object), ("section", .object), ("section-order", .object):
                return .groupsChanged
            default:
                return nil
            }
        }
    }
}

enum GroupsEvent: Equatable, Sendable {
    case channel(ChannelFact)
    case checkpoint(ChannelNest, [ChannelUpdate])
    case activity([ActivityChange])
    case groupsChanged
}

enum ActivityChange: Equatable, Sendable {
    case summary(ActivitySource, ActivityEntry)
    case added(ActivitySource, Date)
    case removed(ActivitySource)
}

enum ActivitySource: Hashable, Sendable {
    case channel(ChannelNest)
    case group(GroupFlag)
    case thread(ThreadKey)
    case dm(Ship)

    init?(key: String) {
        guard let slash = key.firstIndex(of: "/") else { return nil }
        let rest = String(key[key.index(after: slash)...])
        switch key[..<slash] {
        case "group":
            guard let flag = GroupFlag(rest) else { return nil }
            self = .group(flag)
        case "channel":
            guard let nest = ChannelNest(rest) else { return nil }
            self = .channel(nest)
        case "ship":
            guard let ship = Ship(rest) else { return nil }
            self = .dm(ship)
        case "thread":
            guard let split = rest.lastIndex(of: "/"),
                  let nest = ChannelNest(String(rest[..<split])),
                  let post = PostID(String(rest[rest.index(after: split)...]))
            else { return nil }
            self = .thread(ThreadKey(nest: nest, post: post))
        default:
            return nil
        }
    }

    init?(_ json: JSONValue?) {
        guard case let .object(fields) = json, fields.count == 1 else { return nil }
        if case let .string(raw) = fields["group"], let flag = GroupFlag(raw) {
            self = .group(flag)
        } else if case let .object(channel) = fields["channel"],
                  case let .string(raw) = channel["nest"], let nest = ChannelNest(raw) {
            self = .channel(nest)
        } else if case let .object(thread) = fields["thread"],
                  case let .string(raw) = thread["channel"], let nest = ChannelNest(raw),
                  case let .object(key) = thread["key"], let post = GroupsPostsWire.postID(key["time"]) {
            self = .thread(ThreadKey(nest: nest, post: post))
        } else if case let .object(dm) = fields["dm"],
                  case let .string(raw) = dm["ship"], let ship = Ship(raw) {
            self = .dm(ship)
        } else {
            return nil
        }
    }
}

struct GroupsBatch {
    private(set) var eventCount = 0
    private(set) var posts: [ChannelNest: [ChannelUpdate]] = [:]
    private(set) var activity: [ActivityChange] = []
    private(set) var groupsChanged = false

    var isEmpty: Bool { posts.isEmpty && activity.isEmpty && !groupsChanged }

    mutating func append(_ event: GroupsEvent) {
        eventCount += 1
        switch event {
        case let .channel(fact):
            posts[fact.nest, default: []].append(fact.update)
        case let .checkpoint(nest, updates):
            posts[nest, default: []].append(contentsOf: updates)
        case let .activity(changes):
            activity.append(contentsOf: changes)
        case .groupsChanged:
            groupsChanged = true
        }
    }
}
