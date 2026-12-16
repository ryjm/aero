import AeroKit
import Foundation
import Observation

struct ChatArrivals: Equatable {
    let first: PostID
    let count: Int

    static func batch(after last: PostID?, posts: [Post], me: Ship?) -> Self? {
        guard let last, let newest = posts.last, newest.id > last else { return nil }
        var first: PostID?
        var count = 0
        for post in posts[posts.lowerBound(last)...] where post.id > last && post.author.ship != me {
            if first == nil { first = post.id }
            count += 1
        }
        return first.map { Self(first: $0, count: count) }
    }

    func adding(_ next: Self) -> Self {
        Self(first: first, count: count + next.count)
    }
}

enum ChatAnchor: Equatable {
    case latest
    case keep
    case replace(PostID)

    static func fraction(frame: CGRect, viewport: CGFloat, spacing: CGFloat) -> CGFloat? {
        guard frame.minY <= viewport / 2, frame.maxY + spacing > viewport / 2,
              abs(viewport - frame.height) >= 1 else { return nil }
        return frame.minY / (viewport - frame.height)
    }

    static func choose(atBottom: Bool, sending: Bool, first: String?, posts: [Post]) -> Self {
        if sending || atBottom { return .latest }
        guard let first, let id = PostID(first), let last = posts.last else { return .keep }
        let index = posts.lowerBound(id)
        guard index < posts.endIndex else { return .replace(last.id) }
        return posts[index].id == id ? .keep : .replace(posts[index].id)
    }
}

@MainActor @Observable
final class ChannelStore {
    var value: GroupsLoad<ChannelThread> = .loading {
        didSet { visiblePosts = value.value.map(VisiblePosts.init) }
    }
    private(set) var visiblePosts: VisiblePosts?
}

final class VisiblePosts: Sendable, Equatable {
    let thread: ChannelThread
    let prefetch: [String]

    init(_ thread: ChannelThread) {
        self.thread = thread
        prefetch = thread.posts.prefix(OlderPrefetch.rows + 1).map(\.id.digits)
    }

    static func == (lhs: VisiblePosts, rhs: VisiblePosts) -> Bool { lhs === rhs }

    func heading(_ post: Post, firstUnread: PostID?, now: Date, calendar: Calendar) -> (day: ThreadDay?, author: Bool) {
        let index = thread.posts.lowerBound(post.id)
        if index > 0 {
            let previous = thread.posts[index - 1]
            if calendar.isDate(previous.sent, inSameDayAs: post.sent) {
                let start = firstUnread == post.id || thread.seams.contains(post.id)
                    || previous.author.ship != post.author.ship
                    || post.sent.timeIntervalSince(previous.sent) > ThreadLayout.runWindow
                return (nil, start)
            }
        } else if thread.older != nil {
            return (nil, true)
        }
        let day = ThreadDay(
            key: ThreadLayout.dayKey(post.sent, calendar: calendar),
            label: ThreadLayout.dayLabel(post.sent, now: now, calendar: calendar)
        )
        return (day, true)
    }
}
