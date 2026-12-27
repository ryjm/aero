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

enum ChatRead: Equatable {
    case opening
    case latest
    case unread(ChatArrivals, Progress = .waiting)

    enum Progress: Equatable {
        case waiting
        case advancing
        case settling(until: ContinuousClock.Instant)
        case paused(remaining: Duration)
    }

    enum Visibility {
        case inactive, away, bottom, allUnread
    }

    var arrivals: ChatArrivals? {
        if case let .unread(batch, _) = self { return batch }
        return nil
    }

    var deadline: ContinuousClock.Instant? {
        if case let .unread(_, .settling(until)) = self { return until }
        return nil
    }

    mutating func scroll(forward: Bool) {
        if let arrivals { self = .unread(arrivals, forward ? .advancing : .waiting) }
    }

    mutating func receive(_ batch: ChatArrivals) {
        guard self != .opening else { return }
        let next = arrivals?.adding(batch) ?? batch
        if case .unread(_, .advancing) = self {
            self = .unread(next, .advancing)
        } else {
            self = .unread(next)
        }
    }

    func pendingRead(in visibility: Visibility, entry: ActivityEntry?, through last: PostID?) -> ActivityEntry? {
        guard self == .latest, visibility == .bottom || visibility == .allUnread,
              let entry, entry.unread.count > 0 else { return nil }
        if let first = entry.oldestUnread, let last, first > last { return nil }
        return entry
    }

    func updated(in visibility: Visibility, at now: ContinuousClock.Instant) -> Self {
        guard case let .unread(batch, progress) = self else { return self }
        switch (visibility, progress) {
        case let (.inactive, .settling(until)):
            return .unread(batch, .paused(remaining: max(.zero, now.duration(to: until))))
        case (.inactive, _), (.away, .advancing):
            return self
        case (_, .advancing):
            return .latest
        case (.away, _), (.bottom, _):
            return .unread(batch)
        case (.allUnread, .waiting):
            return .unread(batch, .settling(until: now.advanced(by: .seconds(3))))
        case let (.allUnread, .paused(remaining)):
            return .unread(batch, .settling(until: now.advanced(by: remaining)))
        case let (.allUnread, .settling(until)):
            return now >= until ? .latest : self
        }
    }
}

enum ChatAnchor: Equatable {
    case latest
    case keep
    case replace(PostID)

    static func settled(dragging: Bool, decelerating: Bool, offset: CGFloat, top: CGFloat, bottom: CGFloat) -> Bool {
        !dragging && !decelerating && offset >= top - 0.5 && offset <= max(top, bottom) + 0.5
    }

    static func layoutChanged(from old: ChannelThread, to next: ChannelThread) -> Bool {
        (old.older == nil) != (next.older == nil) || old.seams != next.seams || old.posts != next.posts
    }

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
    /// How many rows from the top ask for older posts: the first few, or everything up to a few past a gap.
    let prefetchRows: Int

    init(_ thread: ChannelThread) {
        self.thread = thread
        let start = thread.gap.map { gap in thread.posts.prefix { $0.id <= gap.below }.count } ?? 0
        prefetchRows = start + OlderPrefetch.rows
        prefetch = thread.posts.prefix(prefetchRows + 1).map(\.id.digits)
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
