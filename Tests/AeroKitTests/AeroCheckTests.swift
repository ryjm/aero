#if os(macOS) || os(Linux)
import Foundation
import Testing

@Test func checkLocalManifestCompatibility() throws {
    #if os(macOS)
    let bundle = try #require(Bundle.allBundles.first { $0.bundleURL.pathExtension == "xctest" })
    let products = bundle.bundleURL.deletingLastPathComponent()
    #else
    let products = Bundle.main.bundleURL
    #endif
    let manifest = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Examples/Tally/desk/aero.json")

    func check(_ module: String, _ version: String, status: Int32) throws -> String {
        let process = Process()
        process.executableURL = products.appendingPathComponent("aero-check")
        process.arguments = [module, version, manifest.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        try #require(process.terminationReason == .exit)
        #expect(process.terminationStatus == status, "aero-check \(module) \(version): \(output)")
        return output
    }

    let compatible = try check("tally", "1.1.0", status: 0)
    #expect(compatible.contains("tally 1.1.0"))
    #expect(compatible.contains("1.0.0"))
    let outdated = try check("tally", "0.9.0", status: 1)
    #expect(outdated.contains("0.9.0"))
    #expect(outdated.contains("1.0.0"))
    let mismatch = try check("seer", "1.0.0", status: 1)
    #expect(mismatch.contains("tally"))
    #expect(mismatch.contains("seer"))
}
#endif
