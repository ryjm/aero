import AeroKit
import Foundation

extension Error {
    /// Whether the same read may succeed shortly: no answer, a timeout, or a busy or failing server.
    var isTransientRead: Bool {
        guard case let .http(status, _)? = self as? AeroError else { return false }
        return status == 0 || status == 408 || status == 429 || (500...599).contains(status)
    }
}

enum GroupsWriteError: Error, Equatable {
    case empty
}

actor GroupsReadMark {
    private(set) var known: String?

    func remember(_ mark: String) {
        known = mark
    }
}

enum GroupsSideRead<Value: Sendable>: Sendable {
    case answered(Value?)
    case failed(transient: Bool)

    func value(keeping previous: Value?) -> Value? {
        switch self {
        case let .answered(value): value
        case .failed: previous
        }
    }

    var failed: Bool {
        if case .failed = self { return true }
        return false
    }

    var mayAnswerShortly: Bool {
        if case .failed(transient: true) = self { return true }
        return false
    }
}

struct GroupsHomeRead: Sendable {
    let list: GroupList
    let activity: GroupsSideRead<GroupsActivity>
    let heads: GroupsSideRead<GroupsHeads>
    let accepted: GroupsSideRead<[Ship]>
    let invited: GroupsSideRead<[Ship]>
    let archived: GroupsSideRead<[Ship]>
    let clubs: GroupsSideRead<[ClubID: DMClub]>

    var mayAnswerShortly: Bool {
        activity.mayAnswerShortly || heads.mayAnswerShortly || accepted.mayAnswerShortly
            || invited.mayAnswerShortly || archived.mayAnswerShortly || clubs.mayAnswerShortly
    }

    func home(keeping previous: GroupsHome?) -> GroupsHome {
        GroupsHome(
            list: list,
            activity: activity.value(keeping: previous?.activity),
            heads: heads.value(keeping: previous?.heads),
            conversations: conversations(keeping: previous?.dms ?? [])
        )
    }

    private func conversations(keeping previous: [DMSummary]) -> [DMSummary] {
        let roster = DMSummary.roster(
            accepted: accepted.value(keeping: nil) ?? [],
            invited: invited.value(keeping: nil) ?? [],
            archived: archived.value(keeping: nil) ?? [],
            clubs: clubs.value(keeping: nil) ?? [:]
        )
        guard !previous.isEmpty else { return roster }
        let shipsFailed = accepted.failed || invited.failed || archived.failed
        return [(true, shipsFailed), (false, clubs.failed)].flatMap { ships, failed in
            (failed ? previous : roster).filter { ($0.club == nil) == ships }
        }
    }
}

struct GroupsClient: Sendable {
    let access: any ShipAccess
    let readMark: GroupsReadMark

    init(_ access: any ShipAccess) {
        self.access = access
        readMark = GroupsReadMark()
    }

    func groups() async throws -> GroupList {
        try GroupsWire.groups(try await scry("groups", "/v3/groups"))
    }

    /// Nil when the ship could not be read, so a caller can ask again; an empty book is a loaded answer.
    func contacts() async -> [Ship: ContactProfile]? {
        if let directory = await optional("contacts", "/v1/directory"), case .object = directory {
            return GroupsContactsWire.profiles(directory)
        }
        guard !Task.isCancelled, let book = await optional("contacts", "/v1/book") else { return nil }
        return GroupsContactsWire.profiles(book)
    }

    func heads() async throws -> GroupsHeads {
        try GroupsWire.heads(try await scry("groups-ui", "/v4/heads"))
    }

    func home() async throws -> GroupsHome {
        try await homeRead().home(keeping: nil)
    }

    func homeRead() async throws -> GroupsHomeRead {
        async let groups = self.groups()
        async let activity = side("activity", "/v6/activity", GroupsWire.activity)
        async let heads = side("groups-ui", "/v4/heads", GroupsWire.heads)
        async let accepted = side("chat", "/dm") { DMWire.ships($0) }
        async let invited = side("chat", "/dm/invited") { DMWire.ships($0) }
        async let archived = side("chat", "/dm/archive") { DMWire.ships($0) }
        async let clubs = side("chat", "/clubs") { DMWire.clubs($0) }
        return try await GroupsHomeRead(
            list: groups, activity: activity, heads: heads,
            accepted: accepted, invited: invited, archived: archived, clubs: clubs
        )
    }

    private func side<Value: Sendable>(
        _ app: String, _ path: String, _ decode: @Sendable (JSONValue) throws -> Value
    ) async -> GroupsSideRead<Value> {
        do {
            return .answered(try decode(try await scry(app, path)))
        } catch AeroError.http(status: 404, body: _) {
            return .answered(nil)
        } catch {
            return .failed(transient: error.isTransientRead)
        }
    }

    func clubs() async throws -> [ClubID: DMClub] {
        let json = try await scry("chat", "/clubs")
        guard case .object = json else { throw GroupsWireError.unexpectedShape("clubs") }
        return DMWire.clubs(json)
    }

    func writs(_ id: DMID, _ request: DMPageRequest = .newest, count: Int = pageSize, mode: DMPageMode = .heavy) async throws -> DMPage {
        try DMWire.page(try await scry("chat", request.path(for: id, count: count, mode: mode)))
    }

    func write(_ action: DMWrite) async throws {
        try await access.poke(app: try Term(action.app), mark: try Term(action.mark), json: action.json)
    }

    static let pageSize = 50

    func posts(nest: ChannelNest) async throws -> ThreadPage {
        try GroupsPostsWire.page(try await scry("channels", "/v5/\(nest.wire)/posts/newest/\(Self.pageSize)/post"))
    }

    func older(nest: ChannelNest, cursor: PostID) async throws -> ThreadPage {
        try GroupsPostsWire.page(try await scry("channels", "/v5/\(nest.wire)/posts/older/\(cursor.dotted)/\(Self.pageSize)/post"))
    }

    func post(nest: ChannelNest, id: PostID) async throws -> Post {
        try GroupsPostsWire.single(try await scry("channels", "/v5/\(nest.wire)/posts/post/\(id.dotted)"))
    }

    func send(nest: ChannelNest, text: String, author: Ship, sent: Date) async throws {
        guard let write = GroupsWrites.post(nest: nest, text: text, author: author, sent: sent) else { throw GroupsWriteError.empty }
        try await poke(write)
    }

    func quote(nest: ChannelNest, cite: Cite, text: String, author: Ship, sent: Date) async throws {
        guard let write = GroupsWrites.quote(nest: nest, cite: cite, text: text, author: author, sent: sent) else { throw GroupsWriteError.empty }
        try await poke(write)
    }

    func reply(nest: ChannelNest, parent: PostID, text: String, author: Ship, sent: Date) async throws {
        guard let write = GroupsWrites.reply(nest: nest, parent: parent, text: text, author: author, sent: sent) else { throw GroupsWriteError.empty }
        try await poke(write)
    }

    func note(nest: ChannelNest, essay: NoteEssay, author: Ship, sent: Date) async throws {
        try await poke(GroupsWrites.note(nest: nest, essay: essay, author: author, sent: sent))
    }

    func react(nest: ChannelNest, post: PostID, reply: PostID?, emoji: String, ship: Ship) async throws {
        try await poke(GroupsWrites.react(nest: nest, post: post, reply: reply, emoji: emoji, ship: ship))
    }

    func unreact(nest: ChannelNest, post: PostID, reply: PostID?, ship: Ship) async throws {
        try await poke(GroupsWrites.unreact(nest: nest, post: post, reply: reply, ship: ship))
    }

    func markRead(nest: ChannelNest, group: GroupFlag) async throws {
        try await read(GroupsWrites.readChannel(nest: nest, group: group))
    }

    func markThreadRead(nest: ChannelNest, group: GroupFlag, post: PostID, author: Ship) async throws {
        try await read(GroupsWrites.readThread(nest: nest, group: group, post: post, author: author))
    }

    func threadUnreads(nest: ChannelNest, group: GroupFlag) async throws -> [PostID: Unread] {
        let path = "/v6/activity/threads/\(group.wire)/\(nest.wire)"
        return try GroupsWire.threads(try await scry("activity", path), in: nest)
    }

    private func read(_ write: GroupsWrite) async throws {
        if let known = await readMark.known {
            try await poke(write.marked(known))
            return
        }
        var failure: any Error = GroupsWriteError.empty
        for mark in GroupsWrites.readMarks {
            do {
                try await poke(write.marked(mark))
                await readMark.remember(mark)
                return
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failure = error
            }
        }
        throw failure
    }

    private func poke(_ write: GroupsWrite) async throws {
        try await access.poke(app: try Term(write.app), mark: try Term(write.mark), json: write.json)
    }

    private func scry(_ app: String, _ path: String) async throws -> JSONValue {
        try await access.scry(app: try Term(app), path: try ShipPath(path))
    }

    private func optional(_ app: String, _ path: String) async -> JSONValue? {
        try? await scry(app, path)
    }
}
