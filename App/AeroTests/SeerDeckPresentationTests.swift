import AeroKit
import Foundation
import Testing
@testable import Aero

@Test func seerDeckSourcesPreserveInterleavedReviewOrder() throws {
    let fixture = try seerFixture("stacks-master.json")
    guard case let .object(root) = fixture, case let .array(queue)? = root["review"] else {
        Issue.record("expected master review queue")
        return
    }
    let order = [0, 3, 1, 4, 2, 5]
    let stacks = try SeerStacks(seerReplacing(fixture, ["review"], with: .array(order.map { queue[$0] })))
    let state = seerPresentationState(stacks)
    let all = state.cards(for: .all)
    #expect(all.map { $0.review } == stacks.reviewQueue)
    #expect(all.map { $0.review.item.name.rawValue } == ["catalog", "command-shape", "canary", "affected-limit", "config", "authority"])
    for group in state.groups {
        let cards = state.cards(for: .stack(group.name))
        #expect(cards.map { $0.review } == stacks.reviewQueue.filter { $0.stack == group.name })
        #expect(cards.allSatisfy { $0.stackTitle == group.title && $0.hueKey == group.name.rawValue })
    }
    #expect(state.cards(for: .stack(try StackName("missing"))).isEmpty)
    #expect(SeerScreenState().cards(for: .all).isEmpty)
}

@Test func seerDeckSRSLabelsUseHistoryAndInterval() throws {
    let cases: [(String, JSONValue, String, String)] = [
        ("0", .null, "~s0", "New"),
        ("0", .null, "~d3", "New"),
        ("0", .int(1), "~s0", "Box 0 · every 0 seconds"),
        ("3", .null, "~d3", "Box 3 · every 3 days"),
        ("2", .int(1), "~d3", "Box 2 · every 3 days"),
        ("2", .int(1), "~h3", "Box 2 · every 3 hours"),
        ("1", .int(1), "~m3", "Box 1 · every 3 minutes"),
        ("1", .int(1), "~s3", "Box 1 · every 3 seconds"),
        ("1", .int(1), "~d1", "Box 1 · every 1 day"),
        ("1", .int(1), "~h1", "Box 1 · every 1 hour"),
        ("1", .int(1), "~m1", "Box 1 · every 1 minute"),
        ("1", .int(1), "~s1", "Box 1 · every 1 second"),
        ("3", .int(1), "~d1.h12", "Box 3 · every 1.5 days")
    ]
    for (box, lastReview, interval, expected) in cases {
        let path = ["pubs", "practice", "review-items", "reviewed"]
        var fixture = try seerFixture("stacks-synthetic.json")
        fixture = try seerReplacing(fixture, path + ["learn", "box"], with: .string(box))
        fixture = try seerReplacing(fixture, path + ["learn", "interval"], with: .string(interval))
        fixture = try seerReplacing(fixture, path + ["last-review"], with: lastReview)
        let cards = seerPresentationState(try SeerStacks(fixture)).cards(for: .all)
        #expect(try #require(cards.first).srsLabel == expected)
    }
}

private func seerPresentationState(_ stacks: SeerStacks) -> SeerScreenState {
    var state = SeerScreenState()
    for review in stacks.reviewQueue {
        if let index = state.groups.firstIndex(where: { $0.name == review.stack }) {
            state.groups[index].cards.append(review)
        } else {
            let title: String
            if case let .built(info)? = stacks.pubs[review.stack]?.header {
                title = info.title
            } else {
                title = review.stack.rawValue
            }
            state.groups.append(SeerReviewGroup(name: review.stack, title: title, cards: [review]))
        }
    }
    return state
}

private func seerReplacing(_ value: JSONValue, _ path: [String], with replacement: JSONValue) throws -> JSONValue {
    let key = try #require(path.first)
    guard case var .object(fields) = value else {
        throw SeerDecodeError(path: path.joined(separator: "."), reason: "expected test object")
    }
    if path.count == 1 {
        fields[key] = replacement
    } else {
        fields[key] = try seerReplacing(#require(fields[key]), Array(path.dropFirst()), with: replacement)
    }
    return .object(fields)
}

@Test func seerDeckFacesShowMasterNoteBodiesWithoutFrontmatter() throws {
    let stacks = try SeerStacks(seerFixture("stacks-master.json"))
    let cards = seerPresentationState(stacks).cards(for: .all)
    #expect(!cards.isEmpty)
    for card in cards {
        for isBack in [false, true] {
            let face = card.face(isBack: isBack)
            let raw = isBack ? card.review.item.content.back : card.review.item.content.front
            #expect(face.body == SeerNote(raw).body)
            let shown = String(face.markdown.characters)
            #expect(!shown.contains("[%author"))
            #expect(!shown.contains(";>"))
            #expect(!shown.hasPrefix(":-"))
            #expect(face.accessibilityLabel == shown)
        }
    }
}
