import AeroKit
import Foundation

func seerFixture(_ name: String) throws -> JSONValue {
    let url = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/Seer/\(name)")
    return try JSONValue.parse(Data(contentsOf: url))
}
