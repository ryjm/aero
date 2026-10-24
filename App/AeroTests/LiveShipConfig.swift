import Foundation

struct LiveShipConfig: Sendable, CustomStringConvertible, CustomReflectable {
    let url: URL
    let code: String

    static let file = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent(".aero-ship.env")

    static func load(environment: [String: String] = ProcessInfo.processInfo.environment,
                     file: URL = LiveShipConfig.file) -> LiveShipConfig? {
        let url = environment["AERO_SHIP_URL"] ?? ""
        let code = environment["AERO_SHIP_CODE"] ?? ""
        if !url.isEmpty && !code.isEmpty { return LiveShipConfig(url: url, code: code) }
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        let pairs = values(text)
        return LiveShipConfig(url: pairs["AERO_SHIP_URL"], code: pairs["AERO_SHIP_CODE"])
    }

    static func values(_ text: String) -> [String: String] {
        var pairs: [String: String] = [:]
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#"), let split = line.firstIndex(of: "=") else { continue }
            let key = line[..<split].trimmingCharacters(in: .whitespaces)
            guard key == "AERO_SHIP_URL" || key == "AERO_SHIP_CODE" else { continue }
            pairs[key] = line[line.index(after: split)...].trimmingCharacters(in: .whitespaces)
        }
        return pairs
    }

    init?(url: String?, code: String?) {
        guard let url, let parsed = URL(string: url),
              let scheme = parsed.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = parsed.host(), !host.isEmpty,
              let code, !code.isEmpty
        else { return nil }
        self.url = parsed
        self.code = code
    }

    var description: String { "LiveShipConfig(\(url.host() ?? ""))" }
    var customMirror: Mirror { Mirror(self, children: ["url": url], displayStyle: .struct) }
}
