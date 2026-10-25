import os

enum Trace {
    static let signposter = OSSignposter(subsystem: "ryjm.aero", category: "perf")

    @MainActor
    static func span<T>(_ name: StaticString, _ work: () async throws -> T) async rethrows -> T {
        let state = signposter.beginInterval(name, id: signposter.makeSignpostID())
        defer { signposter.endInterval(name, state) }
        return try await work()
    }
}
