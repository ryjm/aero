import Foundation
import AeroKit

struct SeerReviewGroup: Equatable, Sendable {
    let name: StackName
    let title: String
    var cards: [SeerReview]
}

enum SeerDeckSource: Hashable, Sendable {
    case stack(StackName)
    case all
}

struct SeerDeckCard {
    let review: SeerReview
    let stackTitle: String
    let hueKey: String
    let front: SeerNote
    let back: SeerNote
    let srsLabel: String

    init(review: SeerReview, stackTitle: String) {
        self.review = review
        self.stackTitle = stackTitle
        hueKey = review.stack.rawValue
        front = SeerNote(review.item.content.front)
        back = SeerNote(review.item.content.back)
        srsLabel = Self.srsLabel(for: review.item)
    }

    func face(isBack: Bool) -> SeerNote {
        isBack ? back : front
    }

    private static func srsLabel(for item: SeerItem) -> String {
        if item.learn.box == 0 && item.lastReviewMilliseconds == nil {
            return "New"
        }
        let seconds = item.learn.intervalSeconds
        let amount: Double
        let unit: String
        switch seconds {
        case 86400...:
            amount = seconds / 86400
            unit = "day"
        case 3600...:
            amount = seconds / 3600
            unit = "hour"
        case 60...:
            amount = seconds / 60
            unit = "minute"
        default:
            amount = seconds
            unit = "second"
        }
        let value = amount.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).grouping(.never))
        return "Box \(item.learn.box) · every \(value) \(unit)\(amount == 1 ? "" : "s")"
    }
}

struct SeerScreenState: Equatable, Sendable {
    var isLoading = true
    var groups: [SeerReviewGroup] = []
    var liveDue: Int?

    var due: Int { liveDue ?? groups.reduce(0) { $0 + $1.cards.count } }

    func cards(for source: SeerDeckSource) -> [SeerDeckCard] {
        var cards: [SeerDeckCard] = []
        for group in groups {
            if case let .stack(name) = source, group.name != name { continue }
            for review in group.cards {
                cards.append(SeerDeckCard(review: review, stackTitle: group.title))
            }
        }
        if case .all = source {
            cards.sort { $0.review.queueIndex < $1.review.queueIndex }
        }
        return cards
    }
}

struct SeerDeckState: Equatable, Sendable {
    private(set) var index = 0
    private(set) var isBack = false

    mutating func flip() { isBack.toggle() }

    mutating func move(by offset: Int, count: Int) {
        guard count > 0 else { return }
        let (proposed, overflow) = index.addingReportingOverflow(offset)
        let next = overflow ? (offset > 0 ? count - 1 : 0) : min(max(proposed, 0), count - 1)
        guard next != index else { return }
        index = next
        isBack = false
    }
}

@MainActor enum SeerScreenLoader {
    static func run(
        access: any ShipAccess,
        update: @MainActor (SeerScreenState) -> Void,
        openWeb: @MainActor () async -> Void
    ) async {
        do {
            try Task.checkCancellation()
            var state = SeerScreenState()
            update(state)
            try Task.checkCancellation()
            let json = try await access.fetchJSON(path: ShipPath("/seer/stacks.json"))
            try Task.checkCancellation()
            state.groups = grouped(try SeerStacks(json))
            state.isLoading = false
            try Task.checkCancellation()
            update(state)
            try Task.checkCancellation()
            do {
                let subscription = try await access.subscribe(app: Term("seer"), path: ShipPath("/seertile"), ship: nil)
                try Task.checkCancellation()
                for try await event in subscription.events {
                    try Task.checkCancellation()
                    switch event {
                    case .watchAck(_, .ok), .pokeAck:
                        continue
                    case .watchAck(_, .err), .kick:
                        return
                    case .fact:
                        state.liveDue = try SeerTile(event).review
                        try Task.checkCancellation()
                        update(state)
                    }
                }
            } catch AeroError.subscribeRejected {
                return
            }
        } catch {
            guard !Task.isCancelled else { return }
            await openWeb()
        }
    }

    private static func grouped(_ stacks: SeerStacks) -> [SeerReviewGroup] {
        let capacity = min(stacks.pubs.count, stacks.reviewQueue.count)
        var indices = [StackName: Int](minimumCapacity: capacity)
        var groups: [SeerReviewGroup] = []
        groups.reserveCapacity(capacity)
        for review in stacks.reviewQueue {
            if let index = indices[review.stack] {
                groups[index].cards.append(review)
            } else {
                let title: String
                if case let .built(info)? = stacks.pubs[review.stack]?.header {
                    title = info.title
                } else {
                    title = review.stack.rawValue
                }
                indices[review.stack] = groups.count
                groups.append(SeerReviewGroup(name: review.stack, title: title, cards: [review]))
            }
        }
        return groups
    }
}
