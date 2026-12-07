#if os(macOS)
import Foundation
import Testing

/// Runs scripts/check-uitests.sh, the UI-test lints and their unit tests, so `swift test` enforces them.
@Test func uiTestLintsPass() throws {
    let root = try repositoryRoot()
    for tool in ["bash", "python3"] {
        let found = try run(["/usr/bin/env", tool, "--version"], in: root)
        try #require(found.status == 0, "\(tool) is not on PATH through /usr/bin/env; the UI-test lints need it:\n\(found.output)")
    }
    let lints = try run(["/usr/bin/env", "bash", "scripts/check-uitests.sh"], in: root)
    #expect(lints.status == 0, "scripts/check-uitests.sh exited \(lints.status):\n\(lints.output)")
}

/// The nearest directory above this file that holds Package.swift.
private func repositoryRoot() throws -> URL {
    var directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    while !FileManager.default.fileExists(atPath: directory.appendingPathComponent("Package.swift").path) {
        let parent = directory.deletingLastPathComponent()
        try #require(parent.path != directory.path, "No Package.swift above \(#filePath)")
        directory = parent
    }
    return directory
}

/// Runs `arguments` in `directory` and returns the exit status with stdout and stderr combined.
private func run(_ arguments: [String], in directory: URL) throws -> (status: Int32, output: String) {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: arguments[0])
    process.arguments = Array(arguments.dropFirst())
    process.currentDirectoryURL = directory
    // Keep Python from leaving __pycache__ directories in the checkout.
    process.environment = ProcessInfo.processInfo.environment.merging(["PYTHONDONTWRITEBYTECODE": "1"]) { $1 }
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let data = try pipe.fileHandleForReading.readToEnd() ?? Data()
    process.waitUntilExit()
    return (process.terminationStatus, String(decoding: data, as: UTF8.self))
}
#endif
