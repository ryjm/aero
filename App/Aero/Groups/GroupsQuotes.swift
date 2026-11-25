import AeroKit
import Foundation
import Observation

enum Cite: Hashable, Sendable {
    case post(nest: ChannelNest, post: PostID, reply: PostID?)
    case group(GroupFlag)
    case desk(flag: String, path: String)
    case other(String)

    var label: String {
        switch self {
        case let .post(nest, _, _): nest.wire
        case let .group(flag): flag.wire
        case let .desk(flag, path): flag + path
        case let .other(label): label
        }
    }
}

enum GroupsCite {
    static func parse(_ json: JSONValue) -> Cite {
        guard case let .object(fields) = json, fields.count == 1, let (kind, payload) = fields.first else { return .other("") }
        switch kind {
        case "chan":
            guard case let .object(chan) = payload, case let .string(raw)? = chan["nest"] else { return .other("") }
            guard let nest = ChannelNest(raw), case let .string(path)? = chan["where"], let (post, reply) = location(path) else {
                return .other(raw)
            }
            return .post(nest: nest, post: post, reply: reply)
        case "group":
            guard case let .string(raw) = payload else { return .other("") }
            return GroupFlag(raw).map(Cite.group) ?? .other(raw)
        case "desk":
            guard case let .object(desk) = payload, case let .string(flag)? = desk["flag"] else { return .other("") }
            var path = ""
            if case let .string(raw)? = desk["where"] { path = raw }
            return .desk(flag: flag, path: path)
        case "bait":
            guard case let .object(bait) = payload else { return .other("") }
            if case let .string(graph)? = bait["graph"] { return .other(graph) }
            if case let .string(group)? = bait["group"] { return .other(group) }
            return .other("")
        default:
            return .other(kind)
        }
    }

    static func json(_ cite: Cite) -> JSONValue? {
        switch cite {
        case let .post(nest, post, reply):
            var path = "/\(segment(nest.kind))/\(post.digits)"
            if let reply { path += "/\(reply.digits)" }
            return .object(["chan": .object(["nest": .string(nest.wire), "where": .string(path)])])
        case let .group(flag):
            return .object(["group": .string(flag.wire)])
        case let .desk(flag, path):
            return .object(["desk": .object(["flag": .string(flag), "where": .string(path)])])
        case .other:
            return nil
        }
    }

    static func segment(_ kind: ChannelKind) -> String {
        switch kind {
        case .chat: "msg"
        case .diary: "note"
        case .heap: "curio"
        }
    }

    private static let segments: Set<Substring> = ["msg", "note", "curio"]

    private static func location(_ raw: String) -> (PostID, PostID?)? {
        let parts = raw.split(separator: "/")
        guard parts.count == 2 || parts.count == 3, segments.contains(parts[0]), let post = id(parts[1]) else { return nil }
        guard parts.count == 3 else { return (post, nil) }
        guard let reply = id(parts[2]) else { return nil }
        return (post, reply)
    }

    private static func id(_ raw: Substring) -> PostID? {
        let digits = raw.filter { $0 != "." }
        guard !digits.isEmpty else { return nil }
        return PostID(String(digits))
    }
}

struct QuotedPost: Hashable, Sendable {
    let author: Author
    let sent: Date
    let snippet: String
    let channel: String?
    var replyMissing = false

    static let snippetLimit = 240

    init(author: Author, sent: Date, snippet: String, channel: String?, replyMissing: Bool = false) {
        self.author = author
        self.sent = sent
        self.snippet = snippet
        self.channel = channel
        self.replyMissing = replyMissing
    }

    init(_ post: Post, reply: PostID?, channel: String?) {
        if let reply, let found = post.thread.first(where: { $0.id == reply }) {
            self.init(author: found.message.author, sent: found.message.sent, snippet: Self.snippet(found.message.content), channel: channel)
        } else {
            self.init(author: post.author, sent: post.sent, snippet: Self.snippet(post.content), channel: channel, replyMissing: reply != nil)
        }
    }

    static func snippet(_ verses: [Verse]) -> String {
        let text = verses.map(label).filter { !$0.isEmpty }.joined(separator: " ")
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        guard text.count > snippetLimit else { return text }
        return String(text.prefix(snippetLimit - 1)) + "…"
    }

    private static func label(_ verse: Verse) -> String {
        switch verse {
        case let .inline(inlines):
            return inlines.map(spaced).joined()
        case let .block(block):
            switch block {
            case .image: return "Image"
            case .cite: return "Quote"
            case let .listing(listing): return listing.rows.map { Story.plain($0.content) }.joined(separator: ", ")
            case let .header(_, content): return Story.plain(content)
            case .rule: return ""
            case .code: return "Code"
            case let .link(preview): return preview.title ?? "Link"
            case .unsupported: return "Attachment"
            }
        }
    }

    private static func spaced(_ inline: Inline) -> String {
        switch inline {
        case .lineBreak: return " "
        case let .blockquote(content): return " " + content.map(spaced).joined() + " "
        default: return Story.plain(inline)
        }
    }
}

enum QuoteState: Hashable, Sendable {
    case loading
    case loaded(QuotedPost)
    case missing
    case failed

    var quoted: QuotedPost? {
        if case let .loaded(quoted) = self { return quoted }
        return nil
    }
}

@MainActor @Observable
final class GroupsQuotes {
    private(set) var states: [Cite: QuoteState] = [:]
    @ObservationIgnored private let client: GroupsClient
    @ObservationIgnored private let title: @MainActor (ChannelNest) -> String?
    @ObservationIgnored private var running: [Cite: Task<Void, Never>] = [:]

    init(client: GroupsClient, title: @escaping @MainActor (ChannelNest) -> String? = { _ in nil }) {
        self.client = client
        self.title = title
    }

    func state(_ cite: Cite) -> QuoteState? {
        states[cite]
    }

    func load(_ cite: Cite) async {
        if let task = running[cite] {
            await task.value
            return
        }
        guard states[cite] == nil else { return }
        await fetch(cite)
    }

    func retry(_ cite: Cite) async {
        if let task = running[cite] {
            await task.value
            return
        }
        guard states[cite] == .failed else { return }
        await fetch(cite)
    }

    private func fetch(_ cite: Cite) async {
        guard case let .post(nest, id, reply) = cite else { return }
        states[cite] = .loading
        let client = self.client
        let task = Task { [weak self] in
            let result: QuoteState
            do {
                let post = try await client.post(nest: nest, id: id)
                result = .loaded(QuotedPost(post, reply: reply, channel: self?.title(nest)))
            } catch {
                result = Self.failure(error)
            }
            self?.states[cite] = result
        }
        running[cite] = task
        await task.value
        running[cite] = nil
    }

    nonisolated static func failure(_ error: any Error) -> QuoteState {
        if let aero = error as? AeroError, case .http(status: 404, _) = aero { return .missing }
        if error is GroupsWireError { return .missing }
        return .failed
    }
}

enum QuoteTap: Equatable {
    case open(GroupsSelection)
    case web
}

enum QuoteRoute {
    static func tap(_ cite: Cite, selection: GroupsSelection, home: GroupsHome?) -> QuoteTap {
        guard case let .post(nest, post, _) = cite,
              let flag = selection.group,
              let group = home?.group(flag),
              group.channels[nest] != nil
        else { return .web }
        var next = selection
        next.select(nest)
        next.openThread(post)
        return .open(next)
    }
}

extension GroupsHome {
    func channelTitle(_ nest: ChannelNest) -> String? {
        for group in groups {
            if let channel = group.channels[nest] { return channel.meta.title }
        }
        return nil
    }
}
