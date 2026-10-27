import Foundation
import Testing
@testable import Aero
@testable import AeroKit
@testable import UrgitKit

private let readmeBlame = """
{
  "repository": "aero",
  "head": "refs/heads/main",
  "path": "/README.md",
  "historyKind": "git",
  "lineCount": 5,
  "sourceCount": 2,
  "truncated": false,
  "sources": [\(ForgeFixtures.addRoute), \(ForgeFixtures.initial)],
  "lines": [
    { "line": 1, "source": 0 },
    { "line": 2, "source": 0 },
    { "line": 3, "source": 1 },
    { "line": 4, "source": 1 },
    { "line": 5, "source": 0 }
  ]
}
"""

private let timelessInTheMiddle = """
{
  "repository": "aero",
  "head": "refs/heads/main",
  "path": "/README.md",
  "historyKind": "git",
  "lineCount": 3,
  "sourceCount": 3,
  "truncated": false,
  "sources": [\(ForgeFixtures.initial), \(ForgeFixtures.addRoute), \(ForgeFixtures.firstScreens)],
  "lines": [
    { "line": 1, "source": 0 },
    { "line": 2, "source": 1 },
    { "line": 3, "source": 2 }
  ]
}
"""

private func aero() throws -> RepositoryName {
    try #require(RepositoryName("aero"))
}

private func mainSwift() throws -> FilePath {
    try #require(FilePath("Sources/App/Main.swift"))
}

private func revision() throws -> GitRevision {
    .ref(try #require(RefName.branch("main")))
}

@MainActor private func decode(_ json: String, path: String = "README.md") async throws -> Blame {
    try await UrgitClient(ForgeTestAccess(responses: [ForgeTestAccess.json(json)])).blame(try aero(), try #require(FilePath(path)), at: .git(try revision()))
}

@MainActor private func loadBlame(_ scene: ForgeScene, shownLines: Int = 60, omitted: Int = 0) async throws -> BlameState {
    var state: BlameState?
    await ForgeLoader.blame(
        client: UrgitClient(ForgeStageAccess(scene: scene)), repo: try aero(), path: try mainSwift(), at: try revision(),
        shownLines: shownLines, omitted: omitted
    ) { state = $0 }
    return try #require(state)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func blameDisplayRanksBandsNewestFirst() async throws {
    let display = BlameDisplay(try await decode(readmeBlame), shownLines: 5, omitted: 0)
    #expect(display.bands.map(\.lines) == [1...2, 3...4, 5...5])
    #expect(display.bands.map(\.rank) == [0, 1, 0])
    #expect(display.bands.map(\.id) == [1, 3, 5])
    #expect(display.bands.map { $0.commit.label } == ["a1a1a1a", "e5e5e5e", "a1a1a1a"])
    #expect(display.bands[0].commit.subject == "Add ShipRoute")
    #expect(display.bands[0].commit.author == "Jake")
    #expect(display.bands[1].commit.when == nil)
    #expect(display.isComplete)
    #expect(display.shown == .all)

    let timeless = BlameDisplay(try await decode(timelessInTheMiddle), shownLines: 3, omitted: 0)
    #expect(timeless.bands.map(\.rank) == [2, 0, 1])
    #expect(timeless.bands.map { $0.commit.label } == ["e5e5e5e", "a1a1a1a", "9b9b9b9"])
}

@Test(.timeLimit(.minutes(1))) @MainActor
func blameLoadsTheMainSwiftBandsAndTruncation() async throws {
    let loaded = try await loadBlame(.blame)
    guard case let .loaded(display) = loaded else {
        Issue.record("Expected a blame, got \(loaded)")
        return
    }
    #expect(display.bands.count == 9)
    #expect(display.bands.first?.lines == 1...3)
    #expect(display.bands.first?.commit.label == "a1a1a1a")
    #expect(display.bands.first?.commit.subject == "Add ShipRoute")
    #expect(display.bands.first?.commit.author == "Jake")
    #expect(display.bands.last?.lines == 51...60)
    #expect(display.bands.map(\.rank) == [0, 1, 0, 2, 3, 2, 1, 0, 1])
    #expect(display.isComplete)
    #expect(display.shown == .all)

    let truncated = try await loadBlame(.blameTruncated)
    guard case let .loaded(partial) = truncated else {
        Issue.record("Expected a truncated blame, got \(truncated)")
        return
    }
    #expect(!partial.isComplete)
    #expect(partial.shown == .all)
    #expect(partial.bands == display.bands)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func blameReportsMismatchedAndClippedLineCounts() async throws {
    let longer = try await loadBlame(.blameMismatched)
    guard case let .loaded(seventy) = longer else {
        Issue.record("Expected a mismatched blame, got \(longer)")
        return
    }
    #expect(seventy.shown == .mismatched(blamed: 70, shown: 60))
    #expect(seventy.bands.count == 9)
    #expect(seventy.bands.last?.lines == 51...60)
    #expect(seventy.isComplete)

    let fifty = BlameDisplay(try await decode(ForgeFixtures.mainSwiftBlame(lineCount: 50), path: "Sources/App/Main.swift"), shownLines: 60, omitted: 0)
    #expect(fifty.shown == .mismatched(blamed: 50, shown: 60))
    #expect(fifty.bands.count == 8)
    #expect(fifty.bands.last?.lines == 46...50)

    let capped = BlameDisplay(try await decode(ForgeFixtures.mainSwiftBlame(lineCount: 20_060), path: "Sources/App/Main.swift"), shownLines: 20_000, omitted: 60)
    #expect(capped.shown == .clippedAtCap(blamed: 20_060))
    #expect(capped.bands.count == 9)
    #expect(capped.bands.last?.lines == 51...20_000)

    let short = BlameDisplay(try await decode(ForgeFixtures.mainSwiftBlame(lineCount: 60), path: "Sources/App/Main.swift"), shownLines: 20_000, omitted: 40)
    #expect(short.shown == .mismatched(blamed: 60, shown: 20_000))
}

@Test(.timeLimit(.minutes(1))) @MainActor
func blameReportsAFailingShipAndStopsWhenCancelled() async throws {
    #expect(try await loadBlame(.blameFailed) == .failed(.notUrgit(status: 500)))
    let access = ForgeTestAccess(responses: [ForgeTestAccess.json(ForgeFixtures.mainSwiftBlame())], pauses: true)
    var loads = 0
    let task = Task {
        await ForgeLoader.blame(client: UrgitClient(access), repo: try aero(), path: try mainSwift(), at: try revision(), shownLines: 60, omitted: 0) { _ in
            loads += 1
        }
    }
    await access.entered.wait()
    task.cancel()
    access.release.open()
    _ = await task.result
    #expect(loads == 0)
    #expect(access.targets == ["/apps/urgit/api/repository/aero/file-blame/Sources/App/Main.swift?ref=refs%2Fheads%2Fmain"])
}
