import AeroKit
import Foundation

enum GroupsWriteError: Error, Equatable {
    case empty
}

actor GroupsReadMark {
    private(set) var known: String?

    func remember(_ mark: String) {
        known = mark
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

    func contacts() async -> [Ship: ContactProfile] {
        if let directory = await optional("contacts", "/v1/directory"), case .object = directory {
            return GroupsContactsWire.profiles(directory)
        }
        guard !Task.isCancelled, let book = await optional("contacts", "/v1/book") else { return [:] }
        return GroupsContactsWire.profiles(book)
    }

    func home() async throws -> GroupsHome {
        async let groups = self.groups()
        async let activity = optional("activity", "/v6/activity")
        async let heads = optional("groups-ui", "/v4/heads")
        async let dms = conversations()
        let list = try await groups
        let activityJSON = await activity
        let headsJSON = await heads
        let roster = await dms
        return GroupsHome(
            list: list,
            activity: activityJSON.flatMap { try? GroupsWire.activity($0) },
            heads: headsJSON.flatMap { try? GroupsWire.heads($0) },
            conversations: roster
        )
    }

    private func conversations() async -> [DMSummary] {
        async let accepted = optional("chat", "/dm")
        async let invited = optional("chat", "/dm/invited")
        async let archived = optional("chat", "/dm/archive")
        async let clubs = optional("chat", "/clubs")
        return await DMSummary.roster(
            accepted: DMWire.ships(accepted ?? .null),
            invited: DMWire.ships(invited ?? .null),
            archived: DMWire.ships(archived ?? .null),
            clubs: DMWire.clubs(clubs ?? .null)
        )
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
