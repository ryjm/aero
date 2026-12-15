#if DEBUG
import AeroKit

actor GroupsStageFeeds {
    enum Step: String, CaseIterable, Sendable {
        case post, more, react, edit, delete, unread, burst, rename, history
    }

    private typealias Stream = AsyncThrowingStream<ChannelEvent, Error>
    private typealias Fixture = GroupsThreadFixture
    private var watches: [GroupsFeed: (id: Subscription.ID, stream: Stream.Continuation)] = [:]
    private(set) var groups = GroupsFixture.groups

    func subscribe(_ app: Term, _ path: ShipPath) throws -> Subscription {
        guard let feed = GroupsFeed(rawValue: app.value), feed.path == path.wire else { throw AeroError.closed }
        let (events, stream) = Stream.makeStream()
        let subscription = Subscription(events: events)
        watches[feed] = (subscription.id, stream)
        return subscription
    }

    func unsubscribe(_ subscription: Subscription) {
        guard let feed = watches.first(where: { $0.value.id == subscription.id })?.key else { return }
        watches.removeValue(forKey: feed)?.stream.finish()
    }

    func send(_ step: Step) {
        let first = line(0, "The new build is up. Can someone check the folded view?")
        switch step {
        case .post:
            add(first)
        case .more:
            add(line(1, "Checking on the train now."))
            add(line(2, "The thread stayed put when I folded it."))
            add(line(3, "Looks good here too."))
        case .react:
            update(first, "reacts", .object(["~palfun-foslup": .string("👍")]))
        case .edit:
            edit(line(0, "Build 215 is up. Can someone check the folded view?"))
        case .delete:
            delete(first)
        case .history:
            guard let early = Fixture.workshop.first(where: { $0.minutes == 240 }),
                  let removed = Fixture.workshop.first(where: { $0.minutes == 297 }) else { return }
            update(early, "reacts", .object(["~palfun-foslup": .string("👍")]))
            edit(Fixture.Line(minutes: early.minutes, author: early.author, content: [
                Fixture.text("Checked with the largest type size. The post wraps and the controls still fit on the screen.")
            ]))
            delete(removed)
        case .unread:
            let summary = GroupsFixture.summary(unread: 7, notify: true, minutes: 0)
            yield(.activity, .object(["activity": .object([
                "channel/\(Fixture.porch)": summary,
                "channel/chat/~master-littel-wolfur/general": summary,
            ])]))
        case .burst:
            for index in 1...200 { add(line(index + 3, "Workshop update \(index)")) }
        case .rename:
            guard case var .object(list) = groups, case var .object(group) = list[GroupsFixture.tidepool] else { return }
            let meta = GroupsFixture.meta("Tidepool Studio")
            group["meta"] = meta
            list[GroupsFixture.tidepool] = .object(group)
            groups = .object(list)
            yield(.groups, .object([
                "flag": .string(GroupsFixture.tidepool), "r-group": .object(["meta": meta])
            ]))
        }
    }

    private func line(_ index: Int, _ text: String) -> Fixture.Line {
        let authors = [Fixture.nocsyx, Fixture.palfun, Fixture.ritpub, Fixture.hastuc]
        return Fixture.Line(minutes: -Double(index) / 60, author: authors[index % authors.count], content: [Fixture.text(text)])
    }

    private func add(_ line: Fixture.Line) {
        update(line, "set", Fixture.post(line, kind: "/chat", withReplies: true))
    }

    private func edit(_ line: Fixture.Line) {
        if case let .object(post) = Fixture.post(line, kind: "/chat", withReplies: false), let essay = post["essay"] {
            update(line, "essay", essay)
        }
    }

    private func delete(_ line: Fixture.Line) {
        update(line, "set", .object([
            "type": .string("tombstone"), "id": .string(Fixture.id(line)), "author": line.author,
            "seq": .int(1), "deleted-at": GroupsFixture.millis(0)
        ]))
    }

    private func update(_ line: Fixture.Line, _ key: String, _ value: JSONValue) {
        yield(.channels, .object([
            "nest": .string(GroupsFixture.workshop),
            "response": .object(["post": .object([
                "id": .string(Fixture.id(line)), "r-post": .object([key: value])
            ])])
        ]))
    }

    private func yield(_ feed: GroupsFeed, _ json: JSONValue) {
        watches[feed]?.stream.yield(.fact(id: 1, json: json, mark: nil))
    }
}
#endif
