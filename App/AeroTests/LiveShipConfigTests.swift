import AeroKit
import Foundation
import Testing

private let code = "test-code"
private let environment = ["AERO_SHIP_URL": "https://env.example", "AERO_SHIP_CODE": code, "AERO_SHIP_NAME": "~zod"]

struct LiveShipConfigTests {
    @Test func fullEnvironmentWinsOverFile() throws {
        let file = try Self.file()
        defer { try? FileManager.default.removeItem(at: file) }
        let config = try #require(LiveShipConfig.load(environment: environment, file: file))
        #expect(config.url.host() == "env.example")
        #expect(config.code == code)
        #expect(config.expectedShip.name == "~zod")
    }

    @Test func partialEnvironmentFallsBackToTheWholeFile() throws {
        let file = try Self.file()
        defer { try? FileManager.default.removeItem(at: file) }
        let partial = ["AERO_SHIP_URL": "https://env.example", "AERO_SHIP_CODE": code]
        let config = try #require(LiveShipConfig.load(environment: partial, file: file))
        #expect(config.url.host() == "file.example")
        #expect(config.code == "file-code")
        #expect(config.expectedShip.name == "~nec")
    }

    @Test func missingIdentityCannotBeFilledFromAnotherSource() throws {
        let file = try Self.file("AERO_SHIP_URL=https://file.example\nAERO_SHIP_CODE=file-code\n")
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(LiveShipConfig.load(environment: ["AERO_SHIP_NAME": "~zod"], file: file) == nil)
    }

    @Test func invalidEnvironmentIdentityDoesNotSelectAnotherShip() throws {
        let file = try Self.file()
        defer { try? FileManager.default.removeItem(at: file) }
        var invalid = environment
        invalid["AERO_SHIP_NAME"] = "zod"
        #expect(LiveShipConfig.load(environment: invalid, file: file) == nil)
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
            "AERO_SHIP_CODE=\(code)",
            " AERO_SHIP_NAME = ~zod "
        ].joined(separator: "\n")
        #expect(LiveShipConfig.values(text) == ["AERO_SHIP_URL": "https://ship.example/a=b", "AERO_SHIP_CODE": code, "AERO_SHIP_NAME": "~zod"])
    }

    @Test(arguments: ["ship.example", "https://", "ftp://ship.example", "file:///tmp/ship"])
    func rejectsURLsWithoutAnHTTPSchemeOrHost(url: String) {
        var invalid = environment
        invalid["AERO_SHIP_URL"] = url
        #expect(LiveShipConfig(invalid) == nil)
    }

    @Test(arguments: ["AERO_SHIP_CODE", "AERO_SHIP_NAME"])
    func rejectsAnEmptyOrMissingCredentialOrIdentity(key: String) {
        var invalid = environment
        invalid[key] = ""
        #expect(LiveShipConfig(invalid) == nil)
        invalid[key] = nil
        #expect(LiveShipConfig(invalid) == nil)
    }

    @Test func descriptionsDoNotContainTheCode() throws {
        let config = try #require(LiveShipConfig(environment))
        var dumped = ""
        dump(config, to: &dumped)
        for text in [String(describing: config), String(reflecting: config), dumped] {
            #expect(!text.contains(code))
            #expect(text.contains("env.example"))
        }
    }

    @Test func fileSitsAtTheRepoRoot() {
        #expect(LiveShipConfig.file.lastPathComponent == ".aero-ship.env")
        let package = LiveShipConfig.file.deletingLastPathComponent().appendingPathComponent("Package.swift")
        #expect(FileManager.default.fileExists(atPath: package.path))
    }

    private static func file(_ text: String = """
        AERO_SHIP_URL=https://file.example
        AERO_SHIP_CODE=file-code
        AERO_SHIP_NAME=~nec
        """) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data(text.utf8).write(to: url)
        return url
    }
}
