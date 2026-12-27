import AeroKit
import Foundation

enum GroupsFeed: String, CaseIterable, Sendable {
    case channels
    case chat
    case activity
    case groups

    var path: String {
        switch self {
        case .channels, .chat: "/v4"
        case .activity: "/v6"
        case .groups: "/v1/groups"
        }
    }

    func event(_ json: JSONValue) -> GroupsEvent? {
        switch self {
        case .chat:
            return DMWire.event(json).map(GroupsEvent.chat)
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
    case chat(DMEvent)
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
    case dm(DMID)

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
        case "ship", "club":
            guard let id = DMID(activityKey: key) else { return nil }
            self = .dm(id)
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
        } else if let json, let id = DMID(activitySource: json) {
            self = .dm(id)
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

    var direct: [DMUpdate] = []
    private(set) var clubs: Set<ClubID> = []
    private(set) var writs: [DMID: Set<WritID>] = [:]

    var isEmpty: Bool {
        posts.isEmpty && activity.isEmpty && !groupsChanged && direct.isEmpty && clubs.isEmpty && writs.isEmpty
    }

    mutating func takeFacts() -> GroupsBatch {
        var facts = GroupsBatch()
        swap(&facts.posts, &posts)
        swap(&facts.activity, &activity)
        return facts
    }

    mutating func append(_ event: GroupsEvent) {
        eventCount += 1
        switch event {
        case let .chat(.status(ship, net)):
            if let net, net != .archived {
                direct.append(.upsert(DMSummary(peer: .ship(ship), status: net)))
            } else {
                direct.append(.remove(.ship(ship)))
            }
        case let .chat(.club(id)):
            clubs.insert(id)
        case let .chat(.writ(id, target)):
            writs[id, default: []].insert(target)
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
