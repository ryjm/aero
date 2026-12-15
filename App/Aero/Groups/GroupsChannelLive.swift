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

    static func checkpoint(_ json: JSONValue) -> GroupsEvent? {
        guard case let .object(fields) = json,
              case let .string(raw) = fields["nest"], let nest = ChannelNest(raw),
              let response = fields["response"], let page = try? GroupsPostsWire.page(response),
              !page.posts.isEmpty || !page.deleted.isEmpty
        else { return nil }
        let updates = page.deleted.map(ChannelUpdate.deletePost) + page.posts.map(ChannelUpdate.upsertPost)
        return .checkpoint(nest, updates)
    }

    private static func update(_ frond: [String: JSONValue], id: PostID) -> ChannelUpdate? {
        if let set = frond["set"] {
            if GroupsPostsWire.isTombstone(set) { return .deletePost(id) }
            guard let post = GroupsPostsWire.post(set, key: id), post.id == id else { return nil }
            return .upsertPost(post)
        }
        if let reacts = frond["reacts"], case .object = reacts {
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
            if GroupsPostsWire.isTombstone(set) { return .deleteReply(parent: parent, id, summary) }
            guard let reply = GroupsPostsWire.reply(set, key: id), reply.id == id,
                  reply.parent == nil || reply.parent == parent else { return nil }
            return .upsertReply(parent: parent, reply, summary)
        }
        if let reacts = frond["reacts"], case .object = reacts {
            return .setReplyReacts(parent: parent, id, GroupsPostsWire.reactions(reacts))
        }
        return nil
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
            return post.replies.count > 0 && post.thread.isEmpty && !thread.isEmpty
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
            var next = thread
            let index = next.lowerBound(reply.id)
            if index < next.count, next[index].id == reply.id {
                next[index] = reply
            } else {
                next.insert(reply, at: index)
            }
            return replacing(thread: next, summary: summary)
        case let .deleteReply(_, reply, summary):
            var next = thread
            if let index = next.index(ofID: reply) { next.remove(at: index) }
            return replacing(thread: next, summary: summary)
        case let .setReplyReacts(_, reply, reactions):
            guard let index = thread.index(ofID: reply) else { return self }
            var next = thread
            let item = thread[index]
            next[index] = Reply(message: item.message.with(reactions: reactions), parent: item.parent)
            return replacing(thread: next, summary: nil)
        }
    }

    private func replacing(thread: [Reply], summary: ReplySummary?) -> Post {
        Post(message: message, kind: kind, title: title, cover: cover, replies: summary ?? replies, thread: thread)
    }
}

extension Array where Element: Identifiable, Element.ID == PostID {
    func lowerBound(_ id: PostID) -> Int {
        guard let last, last.id >= id else { return endIndex }
        var lo = startIndex
        var hi = endIndex - 1
        while lo < hi {
            let mid = lo + (hi - lo) / 2
            if self[mid].id < id {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return lo
    }

    func index(ofID id: PostID) -> Int? {
        let index = lowerBound(id)
        return index < endIndex && self[index].id == id ? index : nil
    }
}

extension ChannelThread {
    @discardableResult
    mutating func apply(_ update: ChannelUpdate) -> Bool {
        let id = update.post
        let index = posts.lowerBound(id)
        if index == posts.endIndex || posts[index].id != id {
            guard case let .upsertPost(post) = update else { return false }
            if index == posts.endIndex {
                posts.append(post)
            } else {
                posts.insert(post, at: index)
            }
            total += 1
        } else if case .deletePost = update {
            posts.remove(at: index)
            total = max(0, total - 1)
            seams.remove(id)
        } else {
            let next = posts[index].applying(update)
            guard next != posts[index] else { return false }
            posts[index] = next
        }
        return true
    }
}
