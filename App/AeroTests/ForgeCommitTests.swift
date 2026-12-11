import Foundation
import Testing
@testable import Aero
@testable import AeroKit
@testable import UrgitKit

private func aero() throws -> RepositoryName {
    try #require(RepositoryName("aero"))
}

private func routesID() throws -> CommitID {
    .git(try #require(GitOID(ForgeFixtures.routesOID)))
}

@MainActor private func loadCommit(_ scene: ForgeScene, id: CommitID) async throws -> [Loadable<CommitDisplay>] {
    var updates: [Loadable<CommitDisplay>] = []
    await ForgeLoader.commit(client: UrgitClient(ForgeStageAccess(scene: scene)), repo: try aero(), id: id) { updates.append($0) }
    return updates
}

private func slashed(_ path: FilePath) -> String {
    path.segments.joined(separator: "/")
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeCommitPublishesPendingRowsThenTheirCounts() async throws {
    let updates = try await loadCommit(.commit, id: try routesID())
    let first = try #require(updates.first?.value)
    try checkPendingCommit(first)
    #expect(updates.count == 1)

    var last = first
    var order: [FilePath] = []
    await ForgeLoader.diffs(first.files, limits: .standard) { path, diff in
        order.append(path)
        last.set(diff, at: path)
    }
    #expect(order.map(slashed) == ["Sources/Kit/Routes.swift", "NOTES.md", ".gitignore"])
    #expect(last.files.map(\.id) == first.files.map(\.id))
    let counts = try #require(last.files[0].counts)
    #expect(counts.added == 6)
    #expect(counts.deleted == 6)
    guard case let .patch(routes) = last.files[0].diff else {
        Issue.record("Expected a patch for Routes.swift, got \(last.files[0].diff)")
        return
    }
    checkRoutesPatch(routes)
    checkRemainingDiffs(last)
}

private func checkRemainingDiffs(_ last: CommitDisplay) {
    guard case let .patch(notes) = last.files[1].diff else {
        Issue.record("Expected a patch for NOTES.md, got \(last.files[1].diff)")
        return
    }
    #expect(notes.hunks.count == 1)
    #expect(notes.hunks.first?.oldRange.isEmpty == true)
    #expect(notes.hunks.first?.newRange == 1..<5)
    #expect(notes.added == 4)
    #expect(notes.deleted == 0)
    #expect(notes.hunks.first?.header == "@@ -0,0 +1,4 @@")

    guard case let .patch(ignore) = last.files[2].diff else {
        Issue.record("Expected a patch for .gitignore, got \(last.files[2].diff)")
        return
    }
    #expect(ignore.hunks.first?.newRange.isEmpty == true)
    #expect(ignore.added == 0)
    #expect(ignore.deleted == 2)
    #expect(last.files[3].diff == .tooLarge(byteCount: 300_000))
    #expect(last.files[4].diff == .binary(oldBytes: nil, newBytes: 8))
}

private func checkPendingCommit(_ first: CommitDisplay) throws {
    let paths = first.files.map { slashed($0.id) }
    let kinds: [FileChangeRow.Kind] = [.modified, .added, .deleted, .modified, .added]
    let diffs: [DiffDisplay] = [.pending, .pending, .pending, .tooLarge(byteCount: 300_000), .binary(oldBytes: nil, newBytes: 8)]
    #expect(paths == ["Sources/Kit/Routes.swift", "NOTES.md", ".gitignore", "data/big.csv", "assets/café.png"])
    #expect(first.files.map(\.kind) == kinds)
    #expect(first.files.map(\.diff) == diffs)
    #expect(first.files.allSatisfy { $0.counts == nil })
    #expect(first.missing == 2)
    #expect(first.row.label == "0707070")
    #expect(first.row.subject == "Move the routes into one file")
    #expect(first.row.author == "Jake")
    #expect(!first.row.isMerge)
    let parent = CommitID.git(try #require(GitOID(ForgeFixtures.addRouteOID)))
    #expect(first.parents == [parent])
    #expect(first.body == "Routes.swift now builds every ship route; the notes move into NOTES.md.")
}

private func checkRoutesPatch(_ routes: LineDiff.Patch) {
    #expect(routes.hunks.count == 4)
    #expect(routes.oldLineCount == 40)
    #expect(routes.newLineCount == 40)
    #expect(!routes.endingsChanged)
    let addedFlags = routes.hunks.flatMap(\.lines).compactMap { line -> Bool? in
        if case let .added(_, _, _, missingNewline) = line { return missingNewline }
        return nil
    }
    #expect(addedFlags == [false, false, false, false, false, true])
    let deletedFlags = routes.hunks.flatMap(\.lines).compactMap { line -> Bool? in
        if case let .deleted(_, _, _, missingNewline) = line { return missingNewline }
        return nil
    }
    #expect(deletedFlags == [false, false, false, false, false, false])
    #expect(routes.hunks.last?.lines.last == .added(new: 40, text: "}", highlight: nil, missingNewline: true))
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeDiffsStopWhenCancelledBetweenFiles() async throws {
    let display = CommitDisplay(try await UrgitClient(ForgeStageAccess(scene: .commit)).commit(try aero(), try routesID()))
    var control: [FilePath] = []
    await ForgeLoader.diffs(display.files, limits: .standard) { path, _ in control.append(path) }
    #expect(control.map(slashed) == ["Sources/Kit/Routes.swift", "NOTES.md", ".gitignore"])

    let box = ForgeTaskBox()
    var landed: [(FilePath, DiffDisplay)] = []
    box.task = Task {
        await ForgeLoader.diffs(display.files, limits: .standard) { path, diff in
            landed.append((path, diff))
            box.task?.cancel()
        }
    }
    await box.task?.value
    #expect(landed.count == 1)
    #expect(landed.first.map { slashed($0.0) } == "Sources/Kit/Routes.swift")
    var resumed = display
    for (path, diff) in landed { resumed.set(diff, at: path) }
    #expect(resumed.files[0].counts != nil)
    #expect(resumed.files[1].diff == .pending)
    #expect(resumed.files[2].diff == .pending)
    var rest: [FilePath] = []
    await ForgeLoader.diffs(resumed.files, limits: .standard) { path, _ in rest.append(path) }
    #expect(rest.map(slashed) == ["NOTES.md", ".gitignore"])
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeCommitReportsGoneMismatchedAndCancelledReplies() async throws {
    #expect(try await loadCommit(.commitGone, id: try routesID()) == [.failed(.gone(message: "no such commit"))])
    let mismatched = ForgeTestAccess(responses: [ForgeTestAccess.json(ForgeFixtures.routesCommit)])
    var updates: [Loadable<CommitDisplay>] = []
    let merge = CommitID.git(try #require(GitOID(ForgeFixtures.mergeOID)))
    await ForgeLoader.commit(client: UrgitClient(mismatched), repo: try aero(), id: merge) { updates.append($0) }
    #expect(updates == [.failed(.malformed(path: "$.commit"))])
    #expect(mismatched.targets == ["/apps/urgit/api/repository/aero/commit/\(ForgeFixtures.mergeOID)"])

    let access = ForgeTestAccess(responses: [ForgeTestAccess.json(ForgeFixtures.routesCommit)], pauses: true)
    var loads = 0
    let task = Task {
        await ForgeLoader.commit(client: UrgitClient(access), repo: try aero(), id: try routesID()) { _ in loads += 1 }
    }
    await access.entered.wait()
    task.cancel()
    access.release.open()
    _ = await task.result
    #expect(loads == 0)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeCommitReadsMergeAndClayDetails() async throws {
    let mergeID = CommitID.git(try #require(GitOID(ForgeFixtures.mergeOID)))
    let mergeUpdates = try await loadCommit(.commitMerge, id: mergeID)
    let merge = try #require(mergeUpdates.first?.value)
    #expect(merge.row.isMerge)
    #expect(merge.parents.count == 2)
    #expect(merge.body == "Brings the route builder in.")
    #expect(merge.missing == 0)
    #expect(merge.files.count == 1)

    var updates: [Loadable<CommitDisplay>] = []
    let seer = try #require(RepositoryName("seer"))
    let twelve = CommitID.clay(try #require(ClayRevision(12)))
    await ForgeLoader.commit(client: UrgitClient(ForgeStageAccess(scene: .commitClay)), repo: seer, id: twelve) { updates.append($0) }
    let clay = try #require(updates.first?.value)
    #expect(clay.row.label == "r12")
    #expect(clay.row.mapped?.commit.hex == ForgeFixtures.seerHeadOID)
    #expect(clay.body.isEmpty)
    #expect(clay.parents == [.clay(try #require(ClayRevision(11)))])
    #expect(clay.files.map(\.kind) == [.modified, .added, .modified])
    #expect(clay.files.allSatisfy { $0.diff == .pending })
    #expect(updates.count == 1)
    var compared = clay
    await ForgeLoader.diffs(clay.files, limits: .standard) { path, diff in compared.set(diff, at: path) }
    #expect(compared.files.allSatisfy { $0.counts != nil })
}

@Test(.timeLimit(.minutes(1)))
func forgeCommitBodyDropsOnlyASubjectParagraph() {
    #expect(CommitDisplay.body(of: "Subject\n\nBody line one.\n\nBody line two.\n", subject: "Subject") == "Body line one.\n\nBody line two.")
    #expect(CommitDisplay.body(of: "Subject\nmore\n\nBody\n", subject: "Subject") == "Subject\nmore\n\nBody")
    #expect(CommitDisplay.body(of: "Subject", subject: "Subject") == "")
    #expect(CommitDisplay.body(of: "Subject\n", subject: "Subject") == "")
    #expect(CommitDisplay.body(of: "Other\n\nBody\n", subject: "Subject") == "Other\n\nBody")
    #expect(CommitDisplay.body(of: "", subject: "Subject") == "")
    #expect(CommitDisplay.body(of: "Subject\r\n\r\nBody line one.\r\n\r\nBody line two.\r\n", subject: "Subject") == "Body line one.\n\nBody line two.")
    #expect(CommitDisplay.body(of: "Subject\r\n", subject: "Subject") == "")
}

@Test(.timeLimit(.minutes(1))) @MainActor
func fileChangeRowClassifiesSidesWithoutDiffing() async throws {
    let placeholder = """
    {
      "repository": "aero",
      "commit": \(ForgeFixtures.historyCommit(0)),
      "tree": "f6f6f6f6f6f6f6f6f6f6f6f6f6f6f6f6f6f6f6f6",
      "message": "Add ShipRoute",
      "changedCount": 3,
      "changes": [
        {"path": "/lib/codec.hoon", "status": "modified", "oldSize": 0, "newSize": 0, "oldContent": "", "newContent": "", "truncated": true},
        {"path": "/data/old.csv", "status": "deleted", "oldSize": 300000, "newSize": 0, "oldContent": "", "newContent": "", "truncated": true},
        {"path": "/assets/a.png", "status": "modified", "oldSize": 8, "newSize": 6, "oldContent": "iVBORw0KGgo=", "newContent": "aGVsbG8K", "truncated": false}
      ]
    }
    """
    let detail = try await UrgitClient(ForgeTestAccess(responses: [ForgeTestAccess.json(placeholder)])).commit(try aero(), .git(try #require(GitOID(ForgeFixtures.addRouteOID))))
    let display = CommitDisplay(detail)
    #expect(display.files.map(\.diff) == [.notLoaded, .tooLarge(byteCount: 300_000), .binary(oldBytes: 8, newBytes: 6)])
    #expect(display.files.map(\.kind) == [.modified, .deleted, .modified])
    #expect(display.files.allSatisfy { $0.texts == nil })
    #expect(display.missing == 0)
    #expect(display.body.isEmpty)
    var updated: [FilePath] = []
    await ForgeLoader.diffs(display.files, limits: .standard) { path, _ in updated.append(path) }
    #expect(updated.isEmpty)
}

@Test(.timeLimit(.minutes(1)))
func diffDisplayMapsEveryOutcome() {
    #expect(DiffDisplay(LineDiff.compare(old: "a\nb\n", new: "a\nb\n"), old: "a\nb\n", new: "a\nb\n") == .identical(lineCount: 2))
    #expect(DiffDisplay(LineDiff.compare(old: "a\nb\n", new: "a\r\nb\r\n"), old: "a\nb\n", new: "a\r\nb\r\n") == .endingsOnly(lineCount: 2))
    let tight = LineDiff.Limits(maxLines: 1, maxBytes: 1_000, maxSteps: 1_000)
    let exceeded = DiffDisplay(LineDiff.compare(old: "a\nb\n", new: "c\n", limits: tight), old: "a\nb\n", new: "c\n")
    #expect(exceeded == .exceeded(.lines(2), oldLineCount: 2, newLineCount: 1))
    let forward = (1...30).map(String.init).joined(separator: "\n") + "\n"
    let backward = (1...30).reversed().map(String.init).joined(separator: "\n")
    let budget = LineDiff.Limits(maxLines: 1_000, maxBytes: 1_000_000, maxSteps: 1)
    let tangled = DiffDisplay(LineDiff.compare(old: forward, new: backward, limits: budget), old: forward, new: backward)
    guard case .exceeded(.steps, oldLineCount: 30, newLineCount: 30) = tangled else {
        Issue.record("Expected a step overrun carrying both line counts, got \(tangled)")
        return
    }
    guard case let .patch(patch) = DiffDisplay(LineDiff.compare(old: "a\n", new: "b\n"), old: "a\n", new: "b\n") else {
        Issue.record("Expected a patch")
        return
    }
    #expect(patch.added == 1)
    #expect(patch.deleted == 1)
}

@MainActor private final class ForgeTaskBox {
    var task: Task<Void, Never>?
}
