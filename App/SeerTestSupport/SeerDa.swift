import Foundation

/// `scot %da` of a whole-second instant, as both fake ships print a copied card's dates: `~2026.09.11..22.56.04`, or
/// the bare date at midnight. Every field after the year has two digits (`y-co` in hoon.hoon's `%da` printer).
enum SeerDa {
    static func text(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let day = String(format: "~%d.%02d.%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        let (hour, minute, second) = (parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
        if hour == 0, minute == 0, second == 0 { return day }
        return day + String(format: "..%02d.%02d.%02d", hour, minute, second)
    }
}
