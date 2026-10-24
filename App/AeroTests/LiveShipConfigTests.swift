import Foundation
import Testing

private let code = "lidlut-tabwed-pillex-ridrup"

struct LiveShipConfigTests {
    @Test func fullEnvironmentWinsOverFile() throws {
        let file = try Self.file("AERO_SHIP_URL=https://file.example\nAERO_SHIP_CODE=sampel-sampel\n")
        let environment = ["AERO_SHIP_URL": "https://env.example", "AERO_SHIP_CODE": code]
        let config = try #require(LiveShipConfig.load(environment: environment, file: file))
        #expect(config.url.host() == "env.example")
        #expect(config.code == code)
    }

    @Test func partialEnvironmentFallsBackToTheWholeFile() throws {
        let file = try Self.file("AERO_SHIP_URL=https://file.example\nAERO_SHIP_CODE=\(code)\n")
        let config = try #require(LiveShipConfig.load(environment: ["AERO_SHIP_URL": "https://env.example"], file: file))
        #expect(config.url.host() == "file.example")
        #expect(config.code == code)
        let partial = try Self.file("AERO_SHIP_URL=https://file.example\n")
        #expect(LiveShipConfig.load(environment: ["AERO_SHIP_CODE": code], file: partial) == nil)
    }

    @Test func missingFileGivesNil() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        #expect(LiveShipConfig.load(environment: [:], file: file) == nil)
    }

    @Test func parsesCommentsBlanksWhitespaceUnknownKeysAndDuplicates() {
        let text = [
            "# AERO_SHIP_CODE=commented",
            "",
            "  AERO_SHIP_URL = https://first.example  ",
            "OTHER=1",
            "\tAERO_SHIP_URL=https://ship.example/a=b",
            "AERO_SHIP_CODE=\(code)"
        ].joined(separator: "\n")
        #expect(LiveShipConfig.values(text) == ["AERO_SHIP_URL": "https://ship.example/a=b", "AERO_SHIP_CODE": code])
    }

    @Test(arguments: ["ship.example", "https://", "ftp://ship.example", "file:///tmp/ship"])
    func rejectsURLsWithoutAnHTTPSchemeOrHost(url: String) {
        #expect(LiveShipConfig(url: url, code: code) == nil)
    }

    @Test func rejectsAnEmptyCode() {
        #expect(LiveShipConfig(url: "https://ship.example", code: "") == nil)
        #expect(LiveShipConfig(url: "https://ship.example", code: nil) == nil)
    }

    @Test func descriptionsDoNotContainTheCode() throws {
        let config = try #require(LiveShipConfig(url: "https://ship.example", code: code))
        var dumped = ""
        dump(config, to: &dumped)
        for text in [String(describing: config), String(reflecting: config), dumped] {
            #expect(!text.contains(code))
            #expect(text.contains("ship.example"))
        }
    }

    @Test func fileSitsAtTheRepoRoot() {
        #expect(LiveShipConfig.file.lastPathComponent == ".aero-ship.env")
        let package = LiveShipConfig.file.deletingLastPathComponent().appendingPathComponent("Package.swift")
        #expect(FileManager.default.fileExists(atPath: package.path))
    }

    private static func file(_ text: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data(text.utf8).write(to: url)
        return url
    }
}
