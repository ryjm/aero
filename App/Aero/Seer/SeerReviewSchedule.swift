import Foundation

struct SeerGradePreview: Equatable {
    let interval: String
    let spoken: String

    static func preview(_ grade: SeerGrade, _ learn: SeerLearn, rwkv: SeerRwkvStatus) -> Self? {
        guard !rwkv.usesPredictions else { return nil }
        let next: Int
        switch grade {
        case .again: next = 0
        case .easy where learn.box == 0: next = 2
        default:
            guard learn.box < 3 else { return nil }
            next = learn.box + 1
        }
        return switch next {
        case 0: Self(interval: "5 sec", spoken: "5 seconds")
        case 1: Self(interval: "15 min", spoken: "15 minutes")
        case 2: Self(interval: "1 day", spoken: "1 day")
        case 3: Self(interval: "6 days", spoken: "6 days")
        default: nil
        }
    }
}

extension SeerRwkvStatus {
    var usesPredictions: Bool { enabled && fresh }
}

extension SeerItem {
    var nextReview: Date? {
        guard let lastReview, learn.intervalSeconds > 0 else { return nil }
        return lastReview.addingTimeInterval(learn.intervalSeconds)
    }
}

extension SeerLibrary {
    func nextReview(after now: Date) -> Date? {
        var next: Date?
        for stack in own.values {
            for card in stack.cards {
                guard let due = card.nextReview else { continue }
                if due > now, due < (next ?? .distantFuture) { next = due }
            }
        }
        return next
    }
}
