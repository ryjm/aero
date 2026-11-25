import AeroKit
import Foundation
@testable import Aero

extension SeerRenderedHead {
    /// The card a page names, for tests about which card was rendered rather than its text.
    var key: CardKey? {
        guard case let .card(key, _) = self else { return nil }
        return key
    }
}

func seerFixture(_ name: String) throws -> JSONValue {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/Seer/\(name)")
    return try JSONValue.parse(Data(contentsOf: url))
}
