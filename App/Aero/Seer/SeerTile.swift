import Foundation
import AeroKit

struct SeerTile: Equatable, Sendable {
    let review: Int

    init(_ json: JSONValue) throws(SeerDecodeError) {
        let count = try SeerCursor(json).field("review")
        let integer = try count.integer()
        guard let value = Int(exactly: integer), value >= 0 else {
            throw count.error("expected non-negative review count within Int range")
        }
        review = value
    }

    init(_ event: ChannelEvent) throws(SeerDecodeError) {
        guard case let .fact(_, json, _) = event else {
            throw SeerDecodeError(path: "$", reason: "expected channel fact")
        }
        try self.init(json)
    }
}
