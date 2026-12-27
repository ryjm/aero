import AeroKit
import SwiftUI
import Testing
import UIKit
@testable import Aero

/// Shows a view in a window, so SwiftUI builds only what its lazy containers would build on a phone.
@MainActor
final class HostedView {
    let window: UIWindow

    init(_ view: some View) {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window = scene.map { UIWindow(windowScene: $0) } ?? UIWindow()
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 700)
        window.rootViewController = UIHostingController(rootView: view)
        window.isHidden = false
        window.layoutIfNeeded()
    }

    func close() { window.isHidden = true }

    var scrollView: UIScrollView? {
        func find(_ view: UIView) -> UIScrollView? {
            if let scroll = view as? UIScrollView, scroll.contentSize.height > scroll.bounds.height { return scroll }
            return view.subviews.lazy.compactMap(find).first
        }
        return find(window)
    }

    func turn(_ count: Int = 200, until done: () async -> Bool = { false }) async {
        for _ in 0..<count {
            if await done() { return }
            await withCheckedContinuation { (next: CheckedContinuation<Void, Never>) in
                CATransaction.setCompletionBlock { next.resume() }
                window.setNeedsLayout()
                window.layoutIfNeeded()
                CATransaction.flush()
            }
            await Task.yield()
        }
    }
}

private actor PagedChannel: ShipAccess {
    private(set) var olderReads = 0
    private let nest: ChannelNest

    init(_ nest: ChannelNest) { self.nest = nest }

    func request(_ request: ShipRequest, route: ShipRoute) async throws -> ShipResponse { throw AeroError.closed }
    func fetchJSON(path: ShipPath) async throws -> JSONValue { throw AeroError.closed }
    func subscribe(app: Term, path: ShipPath, ship: Ship?) async throws -> Subscription { throw AeroError.closed }
    func unsubscribe(_ subscription: Subscription) async throws {}
    func poke(app: Term, mark: Term, json: JSONValue) async throws {}

    func scry(app: Term, path: ShipPath) async throws -> JSONValue {
        if path.wire.contains("/posts/post/") { return Self.post(1_000, kind: nest.kind, replies: 60) }
        if path.wire.contains("/posts/older/") { olderReads += 1 }
        let last = 1_000 - 50 * olderReads
        var posts: [String: JSONValue] = [:]
        for id in (last - 49)...last { posts[String(id)] = Self.post(id, kind: nest.kind) }
        return .object(["posts": .object(posts), "older": .string(String(last - 50)), "total": .int(1_000)])
    }

    private static func essay(_ id: Int, kind: ChannelKind) -> JSONValue {
        let text = Array(repeating: "Post \(id) keeps going for a while.", count: 6).joined(separator: " ")
        return .object([
            "author": .string("~nec"), "sent": .int(Int64(id) * 1_000), "kind": .string("/\(kind.rawValue)"),
            "content": .array([.object(["inline": .array([.string(text)])])]),
        ])
    }

    private static func post(_ id: Int, kind: ChannelKind, replies count: Int = 0) -> JSONValue {
        var replies: [String: JSONValue] = [:]
        for reply in 0..<count {
            let key = String(2_000 + reply)
            replies[key] = .object([
                "seal": .object(["id": .string(key), "parent-id": .string(String(id)), "reacts": .object([:])]),
                "reply-essay": essay(2_000 + reply, kind: kind),
            ])
        }
        return .object([
            "seal": .object([
                "id": .string(String(id)), "replies": .object(replies), "reacts": .object([:]),
                "meta": .object(["replyCount": .int(Int64(count)), "lastReply": .null, "lastRepliers": .array([])]),
            ]),
            "essay": essay(id, kind: kind),
        ])
    }
}

private func room(_ nest: ChannelNest) -> RoomChannel {
    RoomChannel(
        channel: GroupChannel(nest: nest, meta: GroupMeta(title: "Room", description: "", image: nil, cover: nil), readers: []),
        section: "", depth: .commons, unread: .zero, head: nil, activity: nil
    )
}

@MainActor @Test func sendingAReplyBringsItIntoView() async throws {
    let nest = try #require(ChannelNest("chat/~zod/porch"))
    let parent = try #require(PostID("1000"))
    let threads = GroupsThreads(client: GroupsClient(PagedChannel(nest)), me: Ship("~zod"))
    await threads.loadReplies(nest: nest, id: parent)
    let hosted = HostedView(ReplyView(
        room: room(nest), id: parent, threads: threads, now: Date(timeIntervalSince1970: 3_000),
        openWeb: {}, back: nil, markRead: { _ in }
    ))
    defer { hosted.close() }
    await hosted.turn(until: { hosted.scrollView != nil })
    let scroll = try #require(hosted.scrollView)
    #expect(scroll.contentOffset.y <= 0)
    threads.hold("on its way", state: .failed, in: .replies(ThreadKey(nest: nest, post: parent)))
    func isAtEnd() -> Bool {
        scroll.contentOffset.y + scroll.bounds.height >= scroll.contentSize.height - 40
    }
    await hosted.turn(until: { isAtEnd() })
    #expect(isAtEnd())
}
