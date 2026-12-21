import AeroKit
import Foundation

struct LiveShipConfig: Sendable, CustomStringConvertible, CustomReflectable {
    let url: URL
    let code: String
    let expectedShip: Ship

    private static let keys = ["AERO_SHIP_URL", "AERO_SHIP_CODE", "AERO_SHIP_NAME"]

    static let file = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent(".aero-ship.env")

    static func load(environment: [String: String] = ProcessInfo.processInfo.environment,
                     file: URL = LiveShipConfig.file) -> LiveShipConfig? {
        if keys.allSatisfy({ environment[$0]?.isEmpty == false }) {
            return LiveShipConfig(environment)
        }
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        return LiveShipConfig(values(text))
    }

    static func values(_ text: String) -> [String: String] {
        var pairs: [String: String] = [:]
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#"), let split = line.firstIndex(of: "=") else { continue }
            let key = line[..<split].trimmingCharacters(in: .whitespaces)
            guard keys.contains(key) else { continue }
            pairs[key] = line[line.index(after: split)...].trimmingCharacters(in: .whitespaces)
        }
        return pairs
    }

    init?(_ values: [String: String]) {
        guard let url = values["AERO_SHIP_URL"], let parsed = URL(string: url),
              let scheme = parsed.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = parsed.host(), !host.isEmpty,
              let code = values["AERO_SHIP_CODE"], !code.isEmpty,
              let name = values["AERO_SHIP_NAME"], let ship = Ship(name)
        else { return nil }
        self.url = parsed
        self.code = code
        self.expectedShip = ship
    }

    var description: String { "LiveShipConfig(\(url.host() ?? ""))" }
    var customMirror: Mirror { Mirror(self, children: ["url": url], displayStyle: .struct) }
}
