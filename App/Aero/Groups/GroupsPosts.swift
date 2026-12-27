import AeroKit
import Foundation

extension PostID {
    var dotted: String {
        var groups: [Substring] = []
        var end = digits.endIndex
        while end > digits.startIndex {
            let start = digits.index(end, offsetBy: -3, limitedBy: digits.startIndex) ?? digits.startIndex
            groups.append(digits[start..<end])
            end = start
        }
        return groups.reversed().joined(separator: ".")
    }
}

struct Author: Hashable, Sendable {
    let ship: Ship
    var nickname: String?
    var avatar: URL?
    var bot = false
}

struct GroupsNames: Sendable {
    var showNicknames = true
    var contacts: [Ship: ContactProfile] = [:]

    func name(_ author: Author) -> String {
        name(author.ship, nickname: author.nickname)
    }

    func name(_ ship: Ship, nickname: String? = nil) -> String {
        guard showNicknames else { return ship.name }
        if let nickname, !nickname.isEmpty { return nickname }
        return contacts[ship]?.nickname ?? ship.name
    }
}

enum Inline: Hashable, Sendable {
    case text(String)
    case bold([Inline])
    case italic([Inline])
    case strike([Inline])
    case mention(Ship)
    case role(String?)
    case lineBreak
    case code(String)
    case blockquote([Inline])
    case blockReference(index: Int, text: String)
    case tag(String)
    case link(href: String, content: String)
    case task(checked: Bool, content: [Inline])
    case unsupported(String)
}

enum ListingStyle: Hashable, Sendable {
    case ordered
    case unordered
    case tasks
}

enum Listing: Hashable, Sendable {
    case item([Inline])
    case list(style: ListingStyle, items: [Listing], contents: [Inline])
}

struct ListRow: Hashable, Sendable {
    let depth: Int
    let marker: String
    let content: [Inline]
}

extension Listing {
    var rows: [ListRow] {
        var rows: [ListRow] = []
        Self.flatten(self, depth: 0, marker: "•", into: &rows)
        return rows
    }

    private static func flatten(_ listing: Listing, depth: Int, marker: String, into rows: inout [ListRow]) {
        switch listing {
        case let .item(content):
            rows.append(ListRow(depth: depth, marker: marker, content: content))
        case let .list(style, items, contents):
            var childDepth = depth
            if !contents.isEmpty {
                rows.append(ListRow(depth: depth, marker: marker, content: contents))
                childDepth = depth + 1
            }
            for (index, item) in items.enumerated() {
                let mark: String
                switch style {
                case .ordered: mark = "\(index + 1)."
                case .unordered: mark = "•"
                case .tasks: mark = "☐"
                }
                flatten(item, depth: childDepth, marker: mark, into: &rows)
            }
        }
    }
}

struct LinkPreview: Hashable, Sendable {
    let url: URL?
    let raw: String
    let title: String?
    let description: String?
    let site: String?
}

enum Block: Hashable, Sendable {
    case image(src: URL?, width: Double, height: Double, alt: String)
    case cite(Cite)
    case listing(Listing)
    case header(level: Int, content: [Inline])
    case rule
    case code(code: String, language: String)
    case link(LinkPreview)
    case unsupported(String)
}

enum Verse: Hashable, Sendable {
    case inline([Inline])
    case block(Block)
}

struct Reaction: Hashable, Sendable, Identifiable {
    let emoji: String
    let isShortcode: Bool
    let ships: [Ship]

    var id: String { emoji }
    var count: Int { ships.count }

    static let shortcodes: [String: String] = [
        ":+1:": "👍",
        ":thumbsup:": "👍",
        ":heart:": "❤️",
        ":joy:": "😂",
        ":fire:": "🔥",
        ":pray:": "🙏",
        ":eyes:": "👀",
        ":tada:": "🎉",
        ":100:": "💯",
    ]

    static func display(_ raw: String) -> (text: String, shortcode: Bool) {
        if let emoji = shortcodes[raw] { return (emoji, false) }
        let isCode = raw.count > 2 && raw.hasPrefix(":") && raw.hasSuffix(":")
        return (raw, isCode)
    }

    static func grouped(_ reacts: [Ship: String]) -> [Reaction] {
        var ships: [String: [Ship]] = [:]
        var codes: [String: Bool] = [:]
        for (ship, raw) in reacts {
            let shown = display(raw)
            guard !shown.text.isEmpty else { continue }
            ships[shown.text, default: []].append(ship)
            codes[shown.text] = shown.shortcode
        }
        return ships.map { text, members in
            Reaction(emoji: text, isShortcode: codes[text] ?? false, ships: members.sorted { $0.name < $1.name })
        }
        .sorted { lhs, rhs in
            lhs.count == rhs.count ? lhs.emoji < rhs.emoji : lhs.count > rhs.count
        }
    }
}

struct ReplySummary: Hashable, Sendable {
    let count: Int
    let lastRepliers: [Author]
    let lastReply: Date?

    static let empty = ReplySummary(count: 0, lastRepliers: [], lastReply: nil)

    var label: String {
        count == 1 ? "1 reply" : "\(count.formatted()) replies"
    }

    func caption(now: Date) -> String {
        guard let when = Self.ago(lastReply, now: now) else { return label }
        return "\(label), last \(when)"
    }

    static func ago(_ date: Date?, now: Date) -> String? {
        guard let date else { return nil }
        let minutes = Int(max(0, now.timeIntervalSince(date)) / 60)
        if minutes < 1 { return "just now" }
        if minutes < 60 { return "\(minutes)m ago" }
        if minutes < 60 * 24 { return "\(minutes / 60)h ago" }
        if minutes < 60 * 48 { return "yesterday" }
        if minutes < 60 * 24 * 7 { return "\(minutes / (60 * 24))d ago" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}

struct Message: Hashable, Sendable, Identifiable {
    let id: PostID
    let author: Author
    let sent: Date
    let content: [Verse]
    let reactions: [Reaction]
}

struct Reply: Hashable, Sendable, Identifiable {
    let message: Message
    let parent: PostID?
    var id: PostID { message.id }
}

struct Post: Hashable, Sendable, Identifiable {
    let message: Message
    let kind: ChannelKind?
    let title: String?
    let cover: URL?
    let replies: ReplySummary
    let thread: [Reply]

    var id: PostID { message.id }
    var author: Author { message.author }
    var sent: Date { message.sent }
    var content: [Verse] { message.content }
    var reactions: [Reaction] { message.reactions }
}

struct ThreadPage: Hashable, Sendable {
    let posts: [Post]
    let older: PostID?
    let newer: PostID?
    let total: Int
    let deleted: Set<PostID>
    let skipped: Int
}

enum Story {
    static func plain(_ verses: [Verse], names: GroupsNames = GroupsNames()) -> String {
        selectionText(verses, names: names)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    static func selectionText(_ verses: [Verse], names: GroupsNames) -> String {
        verses.map { plain($0, names: names) }.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    private static func plain(_ verse: Verse, names: GroupsNames) -> String {
        switch verse {
        case let .inline(inlines):
            return plain(inlines, names: names, lineBreak: "\n")
        case let .block(block):
            switch block {
            case let .image(_, _, _, alt): return alt.isEmpty ? "Image" : "Image: \(alt)"
            case .cite: return "Quoted post"
            case let .listing(listing): return listing.rows.map { plain($0.content, names: names) }.joined(separator: ", ")
            case let .header(_, content): return plain(content, names: names)
            case .rule: return ""
            case let .code(code, _): return code
            case let .link(preview): return preview.title ?? preview.raw
            case .unsupported: return "Can't show this yet"
            }
        }
    }

    static func plain(_ inlines: [Inline], names: GroupsNames, lineBreak: String = " ") -> String {
        inlines.map { plain($0, names: names, lineBreak: lineBreak) }.joined()
    }

    static func plain(_ inline: Inline, names: GroupsNames, lineBreak: String = " ") -> String {
        switch inline {
        case let .text(text): return text
        case let .bold(content), let .italic(content), let .strike(content), let .blockquote(content):
            return plain(content, names: names, lineBreak: lineBreak)
        case let .mention(ship): return names.name(ship)
        case let .role(role): return "@" + (role ?? "all")
        case .lineBreak: return lineBreak
        case let .code(code): return code
        case let .blockReference(_, text): return text
        case let .tag(tag): return "#" + tag
        case let .link(href, content): return content.isEmpty ? href : content
        case let .task(checked, content): return (checked ? "done: " : "to do: ") + plain(content, names: names, lineBreak: lineBreak)
        case .unsupported: return ""
        }
    }

    static func firstParagraph(_ verses: [Verse], names: GroupsNames = GroupsNames()) -> String {
        for verse in verses {
            guard case let .inline(inlines) = verse else { continue }
            let text = plain(inlines, names: names).trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { return text }
        }
        return ""
    }

    static func firstImage(_ verses: [Verse]) -> (url: URL, ratio: Double)? {
        for verse in verses {
            if case let .block(.image(src?, width, height, _)) = verse {
                return (src, width > 0 && height > 0 ? width / height : 1)
            }
        }
        return nil
    }

    static func firstLink(_ verses: [Verse]) -> LinkPreview? {
        for verse in verses {
            if case let .block(.link(preview)) = verse { return preview }
        }
        return nil
    }
}

enum GroupsPostsWire {
    static func page(_ json: JSONValue) throws -> ThreadPage {
        guard case let .object(fields) = json, case let .object(entries) = fields["posts"] else {
            throw GroupsWireError.unexpectedShape("posts")
        }
        var posts: [PostID: Post] = [:]
        var deleted = Set<PostID>()
        var skipped = 0
        for (key, value) in entries {
            if isTombstone(value), let id = PostID(key) {
                deleted.insert(id)
                continue
            }
            guard let parsed = post(value, key: PostID(key)) else {
                skipped += 1
                continue
            }
            posts[parsed.id] = parsed
        }
        return ThreadPage(
            posts: posts.values.sorted { $0.id < $1.id },
            older: postID(fields["older"]),
            newer: postID(fields["newer"]),
            total: integer(fields["total"]) ?? posts.count,
            deleted: deleted,
            skipped: skipped
        )
    }

    static func isTombstone(_ json: JSONValue) -> Bool {
        switch json {
        case .null: true
        case let .object(fields): fields["type"] == .string("tombstone")
        default: false
        }
    }

    static func single(_ json: JSONValue) throws -> Post {
        guard let parsed = post(json, key: nil) else { throw GroupsWireError.unexpectedShape("post") }
        return parsed
    }

    static func post(_ json: JSONValue, key: PostID?) -> Post? {
        guard case let .object(fields) = json,
              case let .object(seal) = fields["seal"],
              case let .object(essay) = fields["essay"],
              let id = postID(seal["id"]) ?? key,
              let writer = author(essay["author"]),
              let sent = date(essay["sent"])
        else { return nil }
        let message = Message(
            id: id,
            author: writer,
            sent: sent,
            content: story(essay["content"]),
            reactions: reactions(seal["reacts"])
        )
        let thread = replies(seal["replies"])
        var title: String?
        var cover: URL?
        if case let .object(meta) = essay["meta"] {
            if case let .string(raw) = meta["title"] {
                let clean = GroupsWire.clean(raw)
                title = clean.isEmpty ? nil : clean
            }
            cover = GroupsWire.url(meta["image"]) ?? GroupsWire.url(meta["cover"])
        }
        return Post(
            message: message,
            kind: kind(essay["kind"]),
            title: title,
            cover: cover,
            replies: summary(seal["meta"], thread: thread),
            thread: thread
        )
    }

    private static func kind(_ json: JSONValue?) -> ChannelKind? {
        guard case let .string(raw) = json else { return nil }
        return ChannelKind(rawValue: raw.hasPrefix("/") ? String(raw.dropFirst()) : raw)
    }

    static func summary(_ json: JSONValue?, thread: [Reply]) -> ReplySummary {
        guard case let .object(meta) = json else {
            return ReplySummary(count: thread.count, lastRepliers: [], lastReply: thread.last?.message.sent)
        }
        var repliers: [Author] = []
        if case let .array(items) = meta["lastRepliers"] {
            repliers = items.compactMap { author($0) }
        }
        return ReplySummary(
            count: max(0, integer(meta["replyCount"]) ?? thread.count),
            lastRepliers: repliers,
            lastReply: date(meta["lastReply"])
        )
    }

    static func replies(_ json: JSONValue?) -> [Reply] {
        var pairs: [(PostID?, JSONValue)] = []
        switch json {
        case let .object(entries)?:
            pairs = entries.map { (PostID($0.key), $0.value) }
        case let .array(items)?:
            for item in items {
                guard case let .array(tuple) = item, tuple.count == 2 else { continue }
                pairs.append((postID(tuple[0]), tuple[1]))
            }
        default:
            return []
        }
        var replies: [PostID: Reply] = [:]
        for (key, value) in pairs {
            guard let parsed = reply(value, key: key) else { continue }
            replies[parsed.id] = parsed
        }
        return replies.values.sorted { $0.id < $1.id }
    }

    static func reply(_ json: JSONValue, key: PostID?) -> Reply? {
        guard case let .object(fields) = json,
              case let .object(seal) = fields["seal"],
              case let .object(essay) = fields["reply-essay"] ?? fields["memo"],
              let id = postID(seal["id"]) ?? key,
              let writer = author(essay["author"]),
              let sent = date(essay["sent"])
        else { return nil }
        return Reply(
            message: Message(
                id: id,
                author: writer,
                sent: sent,
                content: story(essay["content"]),
                reactions: reactions(seal["reacts"])
            ),
            parent: postID(seal["parent-id"])
        )
    }

    static func author(_ json: JSONValue?) -> Author? {
        switch json {
        case let .string(raw)?:
            return Ship(raw).map { Author(ship: $0) }
        case let .object(fields)?:
            guard case let .string(raw) = fields["ship"], let ship = Ship(raw) else { return nil }
            var nickname: String?
            if case let .string(name) = fields["nickname"] {
                let clean = GroupsWire.clean(name)
                nickname = clean.isEmpty ? nil : clean
            }
            return Author(ship: ship, nickname: nickname, avatar: GroupsWire.url(fields["avatar"]), bot: true)
        default:
            return nil
        }
    }

    static func reactions(_ json: JSONValue?) -> [Reaction] {
        guard case let .object(entries) = json else { return [] }
        var reacts: [Ship: String] = [:]
        for (key, value) in entries {
            guard let ship = Ship(key) else { continue }
            switch value {
            case let .string(raw):
                reacts[ship] = raw
            case let .object(fields):
                if case let .string(raw) = fields["any"] { reacts[ship] = raw }
            default:
                continue
            }
        }
        return Reaction.grouped(reacts)
    }

    static func story(_ json: JSONValue?) -> [Verse] {
        guard case let .array(items) = json else { return [] }
        return items.map(verse)
    }

    static func verse(_ json: JSONValue) -> Verse {
        guard case let .object(fields) = json else { return .block(.unsupported("verse")) }
        if case let .array(inlines) = fields["inline"] {
            return .inline(inlines.map(inline))
        }
        if let block = fields["block"] {
            return .block(self.block(block))
        }
        return .block(.unsupported(fields.keys.sorted().first ?? "verse"))
    }

    static func inlines(_ json: JSONValue?) -> [Inline] {
        guard case let .array(items) = json else { return [] }
        return items.map(inline)
    }

    static func inline(_ json: JSONValue) -> Inline {
        switch json {
        case let .string(text):
            return .text(text)
        case let .object(fields):
            guard fields.count == 1, let (tag, payload) = fields.first else { return .unsupported("inline") }
            switch tag {
            case "bold": return .bold(inlines(payload))
            case "italics": return .italic(inlines(payload))
            case "strike": return .strike(inlines(payload))
            case "blockquote": return .blockquote(inlines(payload))
            case "ship":
                guard case let .string(raw) = payload else { return .unsupported(tag) }
                return Ship(raw).map(Inline.mention) ?? .text(raw)
            case "sect":
                if case let .string(role) = payload { return .role(role) }
                return .role(nil)
            case "break":
                return .lineBreak
            case "inline-code", "code":
                guard case let .string(code) = payload else { return .unsupported(tag) }
                return .code(code)
            case "tag":
                guard case let .string(name) = payload else { return .unsupported(tag) }
                return .tag(name)
            case "block":
                guard case let .object(block) = payload else { return .unsupported(tag) }
                return .blockReference(index: integer(block["index"]) ?? 0, text: string(block["text"]) ?? "")
            case "link":
                guard case let .object(link) = payload, let href = string(link["href"]) else { return .unsupported(tag) }
                return .link(href: href, content: string(link["content"]) ?? "")
            case "task":
                guard case let .object(task) = payload else { return .unsupported(tag) }
                var checked = false
                if case let .bool(flag) = task["checked"] { checked = flag }
                return .task(checked: checked, content: inlines(task["content"]))
            default:
                return .unsupported(tag)
            }
        default:
            return .unsupported("inline")
        }
    }

    static func block(_ json: JSONValue) -> Block {
        guard case let .object(fields) = json, fields.count == 1, let (tag, payload) = fields.first else {
            return .unsupported("block")
        }
        switch tag {
        case "image":
            guard case let .object(image) = payload else { return .unsupported(tag) }
            return .image(
                src: GroupsWire.url(image["src"]),
                width: number(image["width"]) ?? 0,
                height: number(image["height"]) ?? 0,
                alt: string(image["alt"]) ?? ""
            )
        case "cite":
            return .cite(GroupsCite.parse(payload))
        case "listing":
            return listing(payload).map(Block.listing) ?? .unsupported(tag)
        case "header":
            guard case let .object(header) = payload else { return .unsupported(tag) }
            let raw = string(header["tag"]) ?? "h2"
            let level = Int(raw.dropFirst()).map { min(6, max(1, $0)) } ?? 2
            return .header(level: level, content: inlines(header["content"]))
        case "rule":
            return .rule
        case "code":
            guard case let .object(code) = payload else { return .unsupported(tag) }
            return .code(code: string(code["code"]) ?? "", language: string(code["lang"]) ?? "")
        case "link":
            guard case let .object(link) = payload, let raw = string(link["url"]) else { return .unsupported(tag) }
            var meta: [String: JSONValue] = [:]
            if case let .object(fields) = link["meta"] { meta = fields }
            return .link(LinkPreview(
                url: GroupsWire.webURL(raw),
                raw: raw,
                title: nonEmpty(meta["title"]),
                description: nonEmpty(meta["description"]),
                site: nonEmpty(meta["siteName"]) ?? nonEmpty(meta["site_name"])
            ))
        default:
            return .unsupported(tag)
        }
    }

    static func listing(_ json: JSONValue) -> Listing? {
        guard case let .object(fields) = json else { return nil }
        if let item = fields["item"] {
            return .item(inlines(item))
        }
        guard case let .object(list) = fields["list"] else { return nil }
        let style: ListingStyle
        switch string(list["type"]) {
        case "ordered": style = .ordered
        case "tasklist": style = .tasks
        default: style = .unordered
        }
        var items: [Listing] = []
        if case let .array(raw) = list["items"] {
            items = raw.compactMap(listing)
        }
        return .list(style: style, items: items, contents: inlines(list["contents"]))
    }

    static func postID(_ json: JSONValue?) -> PostID? {
        switch json {
        case let .string(raw)?: return PostID(raw)
        case let .int(value)? where value >= 0: return PostID(String(value))
        default: return nil
        }
    }

    private static func string(_ json: JSONValue?) -> String? {
        if case let .string(text) = json { return text }
        return nil
    }

    private static func nonEmpty(_ json: JSONValue?) -> String? {
        guard let text = string(json).map(GroupsWire.clean), !text.isEmpty else { return nil }
        return text
    }

    private static func number(_ json: JSONValue?) -> Double? {
        switch json {
        case let .int(value)?: return Double(value)
        case let .double(value)?: return value
        case let .string(raw)?: return Double(raw)
        default: return nil
        }
    }

    private static func integer(_ json: JSONValue?) -> Int? {
        number(json).flatMap { Int(exactly: $0.rounded(.towardZero)) }
    }

    private static func date(_ json: JSONValue?) -> Date? {
        guard let millis = number(json), millis > 0 else { return nil }
        return Date(timeIntervalSince1970: millis / 1000)
    }
}

struct AuthorRun: Hashable, Sendable, Identifiable {
    let author: Author
    let messages: [Message]
    var id: String { messages.first?.id.digits ?? "" }
}

struct ThreadDay: Hashable, Sendable {
    let key: String
    let label: String
}

struct ChatUnread: Hashable, Sendable {
    let lastRead: PostID?
    let first: PostID
    let count: Int

    var label: String { "\(count.formatted()) new" }
    var id: String { "new-" + first.digits }
}

enum ChatOpening: Equatable, Sendable {
    case earlier
    case latest
    case unread(ChatUnread)
}

extension ChannelThread {
    func opening(newSince point: PostID?) -> ChatOpening {
        guard let point else { return .latest }
        let start = posts.lowerBound(point)
        if start == posts.startIndex, older != nil { return .earlier }
        if let gap, point > gap.below, start > posts.startIndex, start < posts.endIndex,
           posts[start - 1].id <= gap.below, posts[start].id != point {
            return .earlier
        }
        guard start < posts.endIndex else { return .latest }
        return .unread(ChatUnread(lastRead: posts[..<start].last?.id, first: posts[start].id, count: posts.count - start))
    }
}

enum ThreadItem: Hashable, Sendable, Identifiable {
    case day(ThreadDay)
    case unread(ChatUnread)
    case run(AuthorRun)

    var id: String {
        switch self {
        case let .unread(unread): unread.id
        case let .day(day): "day-" + day.key
        case let .run(run): "run-" + run.id
        }
    }
}

enum ThreadLayout {
    static let runWindow: TimeInterval = 5 * 60

    static func items(thread: ChannelThread, now: Date, calendar: Calendar, unread: ChatUnread? = nil) -> [ThreadItem] {
        items(thread.posts.map(\.message), seams: thread.seams, openTop: thread.older != nil, now: now, calendar: calendar, unread: unread)
    }

    static func items(_ messages: [Message], seams: Set<PostID> = [], openTop: Bool = false, now: Date, calendar: Calendar, unread: ChatUnread? = nil) -> [ThreadItem] {
        var items: [ThreadItem] = []
        var run: [Message] = []
        var day: String?
        func flush() {
            if let first = run.first {
                items.append(.run(AuthorRun(author: first.author, messages: run)))
            }
            run = []
        }
        for message in messages {
            let key = dayKey(message.sent, calendar: calendar)
            if key != day {
                flush()
                if day != nil || !openTop {
                    items.append(.day(ThreadDay(key: key, label: dayLabel(message.sent, now: now, calendar: calendar))))
                }
                day = key
            }
            if let unread, unread.first == message.id {
                flush()
                items.append(.unread(unread))
            }
            if let last = run.last,
               seams.contains(message.id)
                || last.author.ship != message.author.ship
                || message.sent.timeIntervalSince(last.sent) > runWindow {
                flush()
            }
            run.append(message)
        }
        flush()
        return items
    }

    static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func dayLabel(_ date: Date, now: Date, calendar: Calendar) -> String {
        let day = calendar.startOfDay(for: date)
        let today = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: day, to: today).day ?? 0
        let locale = calendar.locale ?? Locale.current
        let style = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        switch days {
        case 0: return "Today"
        case 1: return "Yesterday"
        case 2..<7: return date.formatted(style.weekday(.wide))
        default:
            let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
            return sameYear
                ? date.formatted(style.month(.abbreviated).day())
                : date.formatted(style.year().month(.abbreviated).day())
        }
    }
}

enum OlderPrefetch {
    static let rows = 10

    static func due(first: String?, ids: [String], within: Int = rows) -> Bool {
        guard let first else { return ids.count <= within }
        return ids.prefix(within).contains(first)
    }
}

enum InlineSegment: Hashable, Sendable {
    case text([Inline])
    case quote([Inline])
    case unsupported(String)

    static func split(_ inlines: [Inline]) -> [InlineSegment] {
        var segments: [InlineSegment] = []
        var flowing: [Inline] = []
        func flush() {
            let trimmed = trimBreaks(flowing)
            if !trimmed.isEmpty { segments.append(.text(trimmed)) }
            flowing = []
        }
        for inline in inlines {
            switch inline {
            case let .blockquote(content):
                flush()
                segments.append(.quote(content))
            case let .unsupported(kind):
                flush()
                segments.append(.unsupported(kind))
            default:
                flowing.append(inline)
            }
        }
        flush()
        return segments
    }

    private static func trimBreaks(_ inlines: [Inline]) -> [Inline] {
        var slice = inlines[...]
        while slice.first == .lineBreak { slice = slice.dropFirst() }
        while slice.last == .lineBreak { slice = slice.dropLast() }
        return Array(slice)
    }
}

enum LinkText {
    static func short(_ href: String, limit: Int = 40) -> String {
        var text = href
        for prefix in ["https://", "http://"] where text.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count))
        }
        if text.hasPrefix("www.") { text = String(text.dropFirst(4)) }
        if text.hasSuffix("/") { text = String(text.dropLast()) }
        guard text.count > limit else { return text }
        return String(text.prefix(limit - 1)) + "…"
    }
}

enum PostSpeech {
    @MainActor static func label(_ message: Message, replies: ReplySummary?, now: Date, names: GroupsNames) -> String {
        var parts = [names.name(message.author)]
        if let time = GroupsTime.spoken(message.sent, now: now) { parts.append(time) }
        let text = Story.plain(message.content, names: names)
        if !text.isEmpty { parts.append(text) }
        if !message.reactions.isEmpty {
            parts.append("reactions: " + message.reactions.map { "\($0.emoji) \($0.count)" }.joined(separator: ", "))
        }
        if let replies, replies.count > 0 { parts.append(replies.label) }
        return parts.joined(separator: ", ")
    }
}
