import AeroKit

/// The count Tally shows: the highest one read, or nothing while the subscription is interrupted.
struct TallyCount: Equatable, Sendable {
    private var latest: Int64 = 0
    private(set) var shown: Int64?

    mutating func interrupt() { shown = nil }

    /// False, with nothing changed, unless `value` is a whole number of at least zero.
    mutating func read(_ value: JSONValue) -> Bool {
        guard case let .int(number) = value, number >= 0 else { return false }
        latest = max(latest, number)
        shown = latest
        return true
    }
}
