import Foundation

/// `generate-learn` for the synthetic decks, with a deterministic interval-fuzz multiplier of 1.
enum SeerGradeFixture {
    static func learn(after grade: String, box: String, ease: String, interval: String) -> [String: String] {
        let oldBox = Int(box)!
        let oldEase = Float(ease.dropFirst())!
        let change: Float = switch grade {
        case "again": -0.3
        case "hard": -0.15
        case "good": 0
        case "easy": 0.15
        default: preconditionFailure("Invalid fixture grade: \(grade)")
        }
        let nextEase = oldBox < 2 ? oldEase : max(1.3, oldEase + change)
        let nextBox = grade == "again" ? 0 : (grade == "easy" && oldBox == 0 ? 2 : oldBox + 1)
        let fixed = ["~s5", "~m15", "~d1", "~d6"]
        let nextInterval: String
        if nextBox < fixed.count {
            nextInterval = fixed[nextBox]
        } else {
            let units = [Character("d"): 86_400, "h": 3_600, "m": 60, "s": 1]
            let seconds = interval.dropFirst().split(separator: ".").reduce(0) { sum, part in
                sum + units[part.first!]! * Int(part.dropFirst())!
            }
            nextInterval = "~s\(Int(Float(seconds) * nextEase))"
        }
        return ["ease": ".\(nextEase)", "box": String(nextBox), "interval": nextInterval]
    }
}
