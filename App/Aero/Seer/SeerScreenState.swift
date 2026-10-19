import Foundation
import AeroKit

struct SeerReviewGroup: Equatable, Sendable {
    let name: StackName
    let title: String
    var cards: [SeerReview]
}

struct SeerScreenState: Equatable, Sendable {
    var isLoading = true
    var groups: [SeerReviewGroup] = []
    var liveDue: Int?

    var due: Int { liveDue ?? groups.reduce(0) { $0 + $1.cards.count } }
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
