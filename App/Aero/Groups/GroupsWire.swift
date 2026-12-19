import AeroKit
import Foundation

enum GroupsWireError: Error, Equatable, Sendable {
    case unexpectedShape(String)
}

enum GroupsWire {
    static func groups(_ json: JSONValue) throws -> GroupList {
        guard case let .object(entries) = json else { throw GroupsWireError.unexpectedShape("groups") }
        var groups: [GroupSummary] = []
        var skipped = 0
        for (key, value) in entries {
            guard let flag = GroupFlag(key), let group = Self.group(flag: flag, json: value) else {
                skipped += 1
                continue
            }
            groups.append(group)
        }
        return GroupList(groups: GroupsHome.ordered(groups), skipped: skipped)
    }

    static func group(flag: GroupFlag, json: JSONValue) -> GroupSummary? {
        guard case let .object(fields) = json, let meta = Self.meta(fields["meta"]) else { return nil }
        var channels: [ChannelNest: GroupChannel] = [:]
        var dropped = 0
        if case let .object(rawChannels) = fields["channels"] {
            for (key, value) in rawChannels {
                guard let nest = ChannelNest(key), case let .object(channel) = value else {
                    dropped += 1
                    continue
                }
                let channelMeta = Self.meta(channel["meta"]) ?? GroupMeta(title: nest.name.value, description: "", image: nil, cover: nil)
                channels[nest] = GroupChannel(nest: nest, meta: channelMeta, readers: strings(channel["readers"]))
            }
        }
        let members: Set<Ship>
        let memberCount: Int
        if case let .object(seats) = fields["seats"] {
            memberCount = seats.count
            members = Set(seats.keys.compactMap(Ship.init))
        } else {
            memberCount = 0
            members = []
        }
        return GroupSummary(
            flag: flag,
            meta: meta,
            memberCount: memberCount,
            sections: sections(fields, channels: channels),
            channels: channels,
            droppedChannels: dropped, members: members
        )
    }

    private static func sections(_ fields: [String: JSONValue], channels: [ChannelNest: GroupChannel]) -> [GroupSection] {
        var placed: Set<ChannelNest> = []
        var result: [GroupSection] = []
        let rawSections: [String: JSONValue]
        if case let .object(value) = fields["sections"] {
            rawSections = value
        } else {
            rawSections = [:]
        }
        for id in strings(fields["section-order"]) {
            guard case let .object(section) = rawSections[id] else { continue }
            let nests = strings(section["order"]).compactMap(ChannelNest.init).filter { channels[$0] != nil && !placed.contains($0) }
            placed.formUnion(nests)
            let sectionMeta = meta(section["meta"]) ?? GroupMeta(title: "", description: "", image: nil, cover: nil)
            result.append(GroupSection(id: id, meta: sectionMeta, channels: nests))
        }
        let rest = channels.keys.filter { !placed.contains($0) }.sorted { lhs, rhs in
            let left = channels[lhs]?.meta.title ?? ""
            let right = channels[rhs]?.meta.title ?? ""
            return left == right ? lhs.wire < rhs.wire : left.localizedStandardCompare(right) == .orderedAscending
        }
        if !rest.isEmpty {
            result.append(GroupSection(id: "", meta: GroupMeta(title: "", description: "", image: nil, cover: nil), channels: rest))
        }
        return result
    }

    static func activity(_ json: JSONValue) throws -> GroupsActivity {
        guard case let .object(entries) = json else { throw GroupsWireError.unexpectedShape("activity") }
        var activity = GroupsActivity()
        for (key, value) in entries {
            guard let source = ActivitySource(key: key), let entry = activityEntry(value, source: source) else { continue }
            switch source {
            case let .group(flag): activity.groups[flag] = entry
            case let .channel(nest): activity.channels[nest] = entry
            case let .dm(id): activity.dms[id] = entry
            case .thread: break
            }
        }
        return activity
    }

    static func activityChanges(_ json: JSONValue) -> [ActivityChange]? {
        guard case let .object(fields) = json, fields.count == 1, let (kind, payload) = fields.first else { return nil }
        switch (kind, payload) {
        case let ("activity", .object(entries)):
            let changes = entries.compactMap { key, value -> ActivityChange? in
                guard let source = ActivitySource(key: key), let entry = activityEntry(value, source: source) else { return nil }
                return .summary(source, entry)
            }
            return changes.isEmpty ? nil : changes
        case let ("read", .object(read)):
            guard let source = ActivitySource(read["source"]), let summary = read["activity"],
                  let entry = activityEntry(summary, source: source) else { return nil }
            return [.summary(source, entry)]
        case let ("add", .object(add)):
            guard case let .string(key) = add["source-key"], let source = ActivitySource(key: key),
                  let time = date(add["time"]) else { return nil }
            return [.added(source, time)]
        case ("del", _):
            return ActivitySource(payload).map { [.removed($0)] }
        default:
            return nil
        }
    }

    static func threads(_ json: JSONValue, in nest: ChannelNest) throws -> [PostID: Unread] {
        guard case let .object(entries) = json else { throw GroupsWireError.unexpectedShape("threads") }
        var threads: [PostID: Unread] = [:]
        for (key, value) in entries {
            guard case let .thread(thread) = ActivitySource(key: key), thread.nest == nest,
                  let entry = activityEntry(value) else { continue }
            threads[thread.post] = entry.unread
        }
        return threads
    }

    private static func activityEntry(_ json: JSONValue, source: ActivitySource? = nil) -> ActivityEntry? {
        guard case let .object(fields) = json, let rawCount = integer(fields["count"]) else { return nil }
        let count = max(0, rawCount)
        let notifyCount = integer(fields["notify-count"]) ?? 0
        let notify: Bool
        if case let .bool(flag) = fields["notify"] {
            notify = flag || notifyCount > 0
        } else {
            notify = notifyCount > 0
        }
        return ActivityEntry(
            unread: Unread(count: count, notify: notify),
            recency: date(fields["recency"]),
            oldestUnread: unreadPoint(fields["unread"], source: source)
        )
    }

    private static func unreadPoint(_ json: JSONValue?, source: ActivitySource?) -> PostID? {
        guard case let .object(point) = json else { return nil }
        if case .dm = source { return GroupsPostsWire.postID(point["time"]) }
        for key in ["id", "time"] {
            guard case let .string(raw) = point[key], let last = raw.split(separator: "/").last else { continue }
            if let id = PostID(String(last)) { return id }
        }
        return nil
    }

    static func heads(_ json: JSONValue) throws -> GroupsHeads {
        guard case let .object(fields) = json else { throw GroupsWireError.unexpectedShape("heads") }
        var heads = GroupsHeads()
        if case let .array(channels) = fields["channels"] {
            for item in channels {
                guard case let .object(entry) = item, case let .string(raw) = entry["nest"], let nest = ChannelNest(raw) else { continue }
                heads.channels[nest] = head(entry, content: nest.kind == .chat ? GroupsPostsWire.story : previewContent)
            }
        }
        if case let .array(dms) = fields["dms"] {
            for item in dms {
                guard case let .object(entry) = item, case let .string(raw) = entry["whom"], let id = DMID(whom: raw) else { continue }
                heads.dms[id] = head(entry, content: GroupsPostsWire.story)
            }
        }
        return heads
    }

    private static func head(_ entry: [String: JSONValue], content: (JSONValue?) -> [Verse]) -> ChannelHead {
        var preview: [Verse] = []
        var author: Author?
        var sent: Date?
        var id: PostID?
        if case let .object(latest) = entry["latest"] {
            if entry["whom"] != nil, latest["type"] == .string("tombstone") {
                preview = [.inline([.text("Message deleted")])]
                id = GroupsPostsWire.postID(latest["time"])
            } else if case let .object(essay) = latest["essay"] {
                if case let .object(seal) = latest["seal"] {
                    let time = GroupsPostsWire.postID(seal["time"])
                    id = entry["whom"] == nil ? GroupsPostsWire.postID(seal["id"]) ?? time : time
                }
                preview = content(essay["content"])
                if essay["kind"] != .string("/chat/notice") { author = GroupsPostsWire.author(essay["author"]) }
                sent = date(essay["sent"])
            }
        }
        return ChannelHead(
            preview: preview, author: author?.ship, recency: date(entry["recency"]),
            id: id, sent: sent, nickname: author?.nickname
        )
    }

    static func dms(_ json: JSONValue) throws -> [Ship] {
        guard case .array = json else { throw GroupsWireError.unexpectedShape("dms") }
        return DMWire.ships(json)
    }

    static func previewContent(_ story: JSONValue?) -> [Verse] {
        guard case let .array(verses) = story else { return [] }
        return verses.compactMap { verse in
            guard case let .object(fields) = verse, case let .array(inlines) = fields["inline"] else { return nil }
            return .inline(inlines.map(GroupsPostsWire.inline))
        }
    }

    static func meta(_ json: JSONValue?) -> GroupMeta? {
        guard case let .object(fields) = json, case let .string(rawTitle) = fields["title"] else { return nil }
        let description: String
        if case let .string(text) = fields["description"] {
            description = clean(text)
        } else {
            description = ""
        }
        let image: GroupImage?
        if case let .string(raw) = fields["image"] {
            let value = clean(raw)
            image = webURL(value).map(GroupImage.url) ?? DocketColor(hex: value).map(GroupImage.color)
        } else {
            image = nil
        }
        return GroupMeta(title: clean(rawTitle), description: description, image: image, cover: url(fields["cover"]))
    }

    static func clean(_ text: String) -> String {
        text.trimmingCharacters(in: invisible)
    }

    private static let invisible = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{2060}\u{200B}\u{FEFF}"))

    static func url(_ json: JSONValue?) -> URL? {
        guard case let .string(raw) = json else { return nil }
        return webURL(clean(raw))
    }

    static func webURL(_ raw: String) -> URL? {
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http", let host = url.host(), !host.isEmpty,
              url.user == nil, url.password == nil else { return nil }
        return url
    }

    private static func strings(_ json: JSONValue?) -> [String] {
        guard case let .array(items) = json else { return [] }
        return items.compactMap { item in
            if case let .string(text) = item { return text }
            return nil
        }
    }

    private static func integer(_ json: JSONValue?) -> Int? {
        switch json {
        case let .int(value)?:
            return Int(exactly: value)
        case let .double(value)?:
            return Int(exactly: value.rounded(.towardZero))
        default:
            return nil
        }
    }

    private static func date(_ json: JSONValue?) -> Date? {
        let millis: Double
        switch json {
        case let .int(value)?:
            millis = Double(value)
        case let .double(value)?:
            millis = value
        default:
            return nil
        }
        guard millis > 0 else { return nil }
        return Date(timeIntervalSince1970: millis / 1000)
    }
}
