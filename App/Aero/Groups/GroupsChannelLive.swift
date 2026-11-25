import AeroKit
import Foundation

enum ChannelUpdate: Hashable, Sendable {
    case upsertPost(Post)
    case deletePost(PostID)
    case setReacts(PostID, [Reaction])
    case setEssay(PostID, Post)
    case upsertReply(parent: PostID, Reply, ReplySummary?)
    case deleteReply(parent: PostID, PostID, ReplySummary?)
    case setReplyReacts(parent: PostID, PostID, [Reaction])

    var post: PostID {
        switch self {
        case let .upsertPost(post): post.id
        case let .deletePost(id), let .setReacts(id, _), let .setEssay(id, _): id
        case let .upsertReply(parent, _, _), let .deleteReply(parent, _, _), let .setReplyReacts(parent, _, _): parent
        }
    }
}

struct ChannelFact: Hashable, Sendable {
    let nest: ChannelNest
    let update: ChannelUpdate
}

enum GroupsChannelWire {
    static func fact(_ json: JSONValue) -> ChannelFact? {
        guard case let .object(fields) = json,
              case let .string(raw) = fields["nest"], let nest = ChannelNest(raw),
              case let .object(response) = fields["response"],
              case let .object(post) = response["post"],
              let id = GroupsPostsWire.postID(post["id"]),
              case let .object(frond) = post["r-post"],
              let update = update(frond, id: id)
        else { return nil }
        return ChannelFact(nest: nest, update: update)
    }

    private static func update(_ frond: [String: JSONValue], id: PostID) -> ChannelUpdate? {
        if let set = frond["set"] {
            if isTombstone(set) { return .deletePost(id) }
            return GroupsPostsWire.post(set, key: id).map(ChannelUpdate.upsertPost)
        }
        if let reacts = frond["reacts"] {
            return .setReacts(id, GroupsPostsWire.reactions(reacts))
        }
        if let essay = frond["essay"] {
            let wrapped = JSONValue.object(["seal": .object(["id": .string(id.digits)]), "essay": essay])
            return GroupsPostsWire.post(wrapped, key: id).map { .setEssay(id, $0) }
        }
        if case let .object(reply) = frond["reply"] {
            return self.reply(reply, parent: id)
        }
        return nil
    }

    private static func reply(_ fields: [String: JSONValue], parent: PostID) -> ChannelUpdate? {
        guard let id = GroupsPostsWire.postID(fields["id"]), case let .object(frond) = fields["r-reply"] else { return nil }
        let summary = fields["meta"].flatMap { meta -> ReplySummary? in
            guard case .object = meta else { return nil }
            return GroupsPostsWire.summary(meta, thread: [])
        }
        if let set = frond["set"] {
            if isTombstone(set) { return .deleteReply(parent: parent, id, summary) }
            return GroupsPostsWire.reply(set, key: id).map { .upsertReply(parent: parent, $0, summary) }
        }
        if let reacts = frond["reacts"] {
            return .setReplyReacts(parent: parent, id, GroupsPostsWire.reactions(reacts))
        }
        return nil
    }

    private static func isTombstone(_ json: JSONValue) -> Bool {
        switch json {
        case .null: return true
        case let .object(fields): return fields["type"] == JSONValue.string("tombstone")
        default: return false
        }
    }
}

extension Message {
    func with(reactions: [Reaction]) -> Message {
        Message(id: id, author: author, sent: sent, content: content, reactions: reactions)
    }
}

extension Post {
    func applying(_ update: ChannelUpdate) -> Post {
        guard update.post == id else { return self }
        switch update {
        case let .upsertPost(post):
            return post.thread.isEmpty && !thread.isEmpty
                ? Post(message: post.message, kind: post.kind, title: post.title, cover: post.cover, replies: post.replies, thread: thread)
                : post
        case .deletePost:
            return self
        case let .setReacts(_, reactions):
            return with(message: message.with(reactions: reactions), thread: thread)
        case let .setEssay(_, essay):
            let message = Message(id: id, author: essay.author, sent: essay.sent, content: essay.content, reactions: reactions)
            return Post(message: message, kind: essay.kind ?? kind, title: essay.title, cover: essay.cover, replies: replies, thread: thread)
        case let .upsertReply(_, reply, summary):
            let others = thread.filter { $0.id != reply.id }
            return replacing(thread: (others + [reply]).sorted { $0.id < $1.id }, summary: summary)
        case let .deleteReply(_, reply, summary):
            return replacing(thread: thread.filter { $0.id != reply }, summary: summary)
        case let .setReplyReacts(_, reply, reactions):
            let updated: [Reply] = thread.map { (item: Reply) -> Reply in
                item.id == reply ? Reply(message: item.message.with(reactions: reactions), parent: item.parent) : item
            }
            return replacing(thread: updated, summary: nil)
        }
    }

    private func replacing(thread: [Reply], summary: ReplySummary?) -> Post {
        Post(message: message, kind: kind, title: title, cover: cover, replies: summary ?? replies, thread: thread)
    }
}

extension ChannelThread {
    func applying(_ update: ChannelUpdate) -> ChannelThread {
        var next = self
        let index = posts.firstIndex { $0.id == update.post }
        switch update {
        case let .upsertPost(post) where index == nil:
            next.posts = (posts + [post]).sorted { $0.id < $1.id }
            next.total = total + 1
        case let .deletePost(id):
            guard let index else { return self }
            next.posts.remove(at: index)
            next.total = max(0, total - 1)
            next.seams.remove(id)
        default:
            guard let index else { return self }
            next.posts[index] = posts[index].applying(update)
        }
        return next
    }
}
