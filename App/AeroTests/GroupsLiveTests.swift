import AeroKit
import Foundation
import Testing
@testable import Aero

private struct GroupsLiveConfig {
    let url: URL
    let codeFile: String
    let nest: ChannelNest
    let flag: GroupFlag

    static let keys = ["LIVE_GROUPS_URL", "LIVE_CODE_FILE", "LIVE_GROUPS_NEST", "LIVE_GROUPS_FLAG"]

    static var configured: Bool {
        let environment = ProcessInfo.processInfo.environment
        return keys.allSatisfy { !(environment[$0] ?? "").isEmpty }
    }

    static func load() throws -> GroupsLiveConfig {
        let environment = ProcessInfo.processInfo.environment
        guard let url = environment["LIVE_GROUPS_URL"].flatMap(URL.init(string:)) else { throw GroupsLiveFailure.config("LIVE_GROUPS_URL") }
        guard let codeFile = environment["LIVE_CODE_FILE"], !codeFile.isEmpty else { throw GroupsLiveFailure.config("LIVE_CODE_FILE") }
        guard let nest = environment["LIVE_GROUPS_NEST"].flatMap(ChannelNest.init) else { throw GroupsLiveFailure.config("LIVE_GROUPS_NEST") }
        guard let flag = environment["LIVE_GROUPS_FLAG"].flatMap(GroupFlag.init) else { throw GroupsLiveFailure.config("LIVE_GROUPS_FLAG") }
        return GroupsLiveConfig(url: url, codeFile: codeFile, nest: nest, flag: flag)
    }

    func code() throws -> String {
        guard let data = FileManager.default.contents(atPath: codeFile),
              let text = String(data: data, encoding: .utf8)
        else { throw GroupsLiveFailure.config("LIVE_CODE_FILE unreadable") }
        let code = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty else { throw GroupsLiveFailure.config("LIVE_CODE_FILE empty") }
        return code
    }
}

private enum GroupsLiveFailure: Error, CustomStringConvertible {
    case config(String)
    case login
    case missing(String)

    var description: String {
        switch self {
        case let .config(what): "live groups config: \(what)"
        case .login: "live groups login failed"
        case let .missing(what): "live groups check failed: \(what)"
        }
    }
}

@MainActor
@Test(.enabled(if: GroupsLiveConfig.configured, "Set LIVE_GROUPS_URL, LIVE_CODE_FILE, LIVE_GROUPS_NEST and LIVE_GROUPS_FLAG to run the live Groups check."))
func groupsLivePostReactRead() async throws {
    let config = try GroupsLiveConfig.load()
    let session = AeroSession(shipURL: config.url)
    do {
        try await session.login(code: try config.code())
    } catch {
        try? await session.close()
        throw GroupsLiveFailure.login
    }
    do {
        let line = try await liveCheck(session, config: config)
        print(line)
    } catch {
        try? await session.close()
        throw error
    }
    try await session.close()
}

@MainActor
private func liveCheck(_ session: AeroSession, config: GroupsLiveConfig) async throws -> String {
    guard let me = await session.ship else { throw GroupsLiveFailure.missing("ship") }
    let client = GroupsClient(session)
    let nest = config.nest
    let sent = Date()
    let text = "aero live check \(ISO8601DateFormatter().string(from: sent))"
    try await client.send(nest: nest, text: text, author: me, sent: sent)
    let millis = GroupsWrites.millis(sent)
    let found: Post? = try await retry {
        let page = try await client.posts(nest: nest)
        return page.posts.first { $0.author.ship == me && GroupsWrites.millis($0.sent) == millis }
    }
    guard let post = found else { throw GroupsLiveFailure.missing("post") }
    try await client.react(nest: nest, post: post.id, reply: nil, emoji: "👍", ship: me)
    let reacted: Post? = try await retry {
        let fresh = try await client.post(nest: nest, id: post.id)
        let ours = fresh.reactions.contains { $0.emoji == "👍" && $0.ships.contains(me) }
        return ours ? fresh : nil
    }
    guard reacted != nil else { throw GroupsLiveFailure.missing("reaction") }
    try await client.markRead(nest: nest, group: config.flag)
    let read: Bool? = try await retry {
        let activity = try await liveActivity(session)
        return activity.channels[nest]?.unread.count == 0 ? true : nil
    }
    guard read == true else { throw GroupsLiveFailure.missing("read") }
    return "LIVE nest=\(nest.wire) post=\(post.id.dotted) react=ok read=ok"
}

private func liveActivity(_ session: AeroSession) async throws -> GroupsActivity {
    let app = try Term("activity")
    if let json = try? await session.scry(app: app, path: try ShipPath("/v6/activity")) {
        return try GroupsWire.activity(json)
    }
    return try GroupsWire.activity(try await session.scry(app: app, path: try ShipPath("/v4/activity")))
}

@MainActor
private func retry<Value>(_ attempt: @MainActor () async throws -> Value?) async throws -> Value? {
    for round in 0..<10 {
        if round > 0 { try await Task.sleep(for: .seconds(1)) }
        if let value = try await attempt() { return value }
    }
    return nil
}

private enum GroupsLiveQuoteConfig {
    static var configured: Bool {
        GroupsLiveConfig.configured && !(ProcessInfo.processInfo.environment["LIVE_QUOTE_POST"] ?? "").isEmpty
    }

    static func post() throws -> PostID {
        guard let id = ProcessInfo.processInfo.environment["LIVE_QUOTE_POST"].flatMap(PostID.init) else {
            throw GroupsLiveFailure.config("LIVE_QUOTE_POST")
        }
        return id
    }
}

@MainActor
@Test(.enabled(if: GroupsLiveQuoteConfig.configured, "Set the live Groups variables and LIVE_QUOTE_POST to run the live quote check."))
func groupsLiveQuote() async throws {
    let config = try GroupsLiveConfig.load()
    let quoted = try GroupsLiveQuoteConfig.post()
    let session = AeroSession(shipURL: config.url)
    do {
        try await session.login(code: try config.code())
    } catch {
        try? await session.close()
        throw GroupsLiveFailure.login
    }
    do {
        let line = try await liveQuote(session, config: config, quoted: quoted)
        print(line)
    } catch {
        try? await session.close()
        throw error
    }
    try await session.close()
}

@MainActor
private func liveQuote(_ session: AeroSession, config: GroupsLiveConfig, quoted: PostID) async throws -> String {
    guard let me = await session.ship else { throw GroupsLiveFailure.missing("ship") }
    let client = GroupsClient(session)
    let nest = config.nest
    let original = try await client.post(nest: nest, id: quoted)
    let sent = Date()
    let text = "aero quote check \(ISO8601DateFormatter().string(from: sent))"
    let citation = Cite.post(nest: nest, post: quoted, reply: nil)
    guard let write = GroupsWrites.quote(nest: nest, cite: citation, text: text, author: me, sent: sent) else {
        throw GroupsLiveFailure.missing("quote write")
    }
    guard case let .object(channel) = write.json,
          case let .object(body)? = channel["channel"],
          body["nest"] == .string(nest.wire)
    else { throw GroupsLiveFailure.missing("quote write targets \(nest.wire)") }
    try await client.quote(nest: nest, cite: citation, text: text, author: me, sent: sent)
    let millis = GroupsWrites.millis(sent)
    let found: Post? = try await retry {
        let page = try await client.posts(nest: nest)
        return page.posts.first { $0.author.ship == me && GroupsWrites.millis($0.sent) == millis }
    }
    guard let post = found else { throw GroupsLiveFailure.missing("post") }
    let fresh = try await client.post(nest: nest, id: post.id)
    guard case let .block(.cite(cite))? = fresh.content.first else { throw GroupsLiveFailure.missing("cite block") }
    guard cite == citation else { throw GroupsLiveFailure.missing("cite parsed as \(cite)") }
    let quotes = GroupsQuotes(client: client)
    await quotes.load(cite)
    guard let loaded = quotes.state(cite)?.quoted else { throw GroupsLiveFailure.missing("quote state \(String(describing: quotes.state(cite)))") }
    let expected = QuotedPost(original, reply: nil, channel: nil)
    guard loaded.author.ship == original.author.ship else { throw GroupsLiveFailure.missing("quoted author") }
    let snippet = loaded.snippet()
    guard snippet == expected.snippet() else { throw GroupsLiveFailure.missing("quoted snippet") }
    return "LIVE quote nest=\(nest.wire) post=\(post.id.dotted) quoted=\(quoted.dotted) snippet=\(String(snippet.prefix(40)))"
}
