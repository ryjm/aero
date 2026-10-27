import Foundation
import Testing
@testable import Aero
@testable import AeroKit
@testable import UrgitKit

private func patch(_ old: String, _ new: String) throws -> LineDiff.Patch {
    guard case let .changed(patch) = LineDiff.compare(old: old, new: new) else {
        Issue.record("expected a change")
        throw CancellationError()
    }
    return patch
}

private func slice(_ line: String, _ ranges: [Range<Int>]) -> [String] {
    let units = Array(line.utf16)
    return ranges.map { String(decoding: units[$0], as: UTF16.self) }
}

private func text(_ line: LineDiff.Line) -> String {
    switch line {
    case let .context(_, _, text), let .deleted(_, text, _, _), let .added(_, text, _, _): text
    }
}

@MainActor private func multiFiles() async throws -> (files: [FileChangeRow], paths: [FilePath]) {
    let state = await ForgeStage.initialState(.diffMulti)
    let files = try #require(state.stack.commit?.detail.value?.files)
    return (files, files.map(\.id))
}

@Test func forgeDiffRunsSplitSyntaxRunsAtWordMarks() {
    let line = "let x = 50"
    let tokens = Syntax.tokenize(line, language: .swift).tokens
    #expect(ForgeDiffText.runs(line, tokens: tokens, marks: []) == [
        ForgeDiffRun(text: "let", kind: .keyword, marked: false),
        ForgeDiffRun(text: " x = ", kind: .plain, marked: false),
        ForgeDiffRun(text: "50", kind: .number, marked: false),
    ])
    #expect(ForgeDiffText.runs(line, tokens: tokens, marks: [5..<9]) == [
        ForgeDiffRun(text: "let", kind: .keyword, marked: false),
        ForgeDiffRun(text: " x", kind: .plain, marked: false),
        ForgeDiffRun(text: " = ", kind: .plain, marked: true),
        ForgeDiffRun(text: "5", kind: .number, marked: true),
        ForgeDiffRun(text: "0", kind: .number, marked: false),
    ])
}

@Test func forgeDiffRunsMarkPlainTextAndKeepGraphemes() {
    #expect(ForgeDiffText.runs("a😀b", tokens: [], marks: [1..<3]) == [
        ForgeDiffRun(text: "a", kind: .plain, marked: false),
        ForgeDiffRun(text: "😀", kind: .plain, marked: true),
        ForgeDiffRun(text: "b", kind: .plain, marked: false),
    ])
    #expect(ForgeDiffText.runs("", tokens: [], marks: []) == [])
}

@Test func forgeDiffEmphasisesOnlyPartOfALine() {
    #expect(ForgeDiffText.emphasises([2..<4], in: "abcdef"))
    #expect(!ForgeDiffText.emphasises([], in: "abcdef"))
    #expect(!ForgeDiffText.emphasises([0..<6], in: "abcdef"))
    #expect(!ForgeDiffText.emphasises([0..<2], in: ""))
}

@Test func forgeDiffDecorMarksTheRoutesFixtureByWord() throws {
    let routes = try patch(ForgeFixtures.routesOldText, ForgeFixtures.routesNewText)
    let decor = try #require(ForgeDiffDecor.make(routes, language: .swift))
    let first = routes.hunks[0]
    #expect(text(first.lines[3]) == "    static let pageLimit = 50")
    #expect(slice(text(first.lines[3]), decor.marks(hunk: 0, line: 3)) == ["50"])
    #expect(slice(text(first.lines[4]), decor.marks(hunk: 0, line: 4)) == ["100"])
    #expect(decor.marks(hunk: 0, line: 0).isEmpty)
    #expect(decor.tokens(hunk: 0, line: 0).first?.kind == .keyword)
    #expect(decor.marks(hunk: 9, line: 0).isEmpty)
    #expect(decor.tokens(hunk: 0, line: 99).isEmpty)
}

@Test func forgeDiffDecorOfPlainTextKeepsMarksWithoutTokens() throws {
    let notes = try patch("Pages hold 50 commits.\n", "Pages hold 200 commits.\n")
    let decor = try #require(ForgeDiffDecor.make(notes, language: .plain))
    #expect(decor.tokens(hunk: 0, line: 0).isEmpty)
    #expect(slice("Pages hold 200 commits.", decor.marks(hunk: 0, line: 1)) == ["200"])
}

@Test func forgeDiffDecorStopsWhenCancelled() throws {
    let old = (1...600).map { "let value\($0) = \($0)\n" }.joined()
    let new = (1...600).map { "let value\($0) = \($0 + 1)\n" }.joined()
    let big = try patch(old, new)
    var asked = 0
    let stopped = ForgeDiffDecor.make(big, language: .swift) {
        asked += 1
        return asked > 1
    }
    #expect(stopped == nil)
}

@Test func forgeSplitRowsPairChangesInOrderAndSpanContext() {
    let hunk = LineDiff.Hunk(oldRange: 1..<5, newRange: 1..<5, lines: [
        .context(old: 1, new: 1, text: "a"),
        .deleted(old: 2, text: "b", highlight: nil, missingNewline: false),
        .deleted(old: 3, text: "c", highlight: nil, missingNewline: false),
        .added(new: 2, text: "B", highlight: nil, missingNewline: false),
        .context(old: 4, new: 3, text: "d"),
        .added(new: 4, text: "e", highlight: nil, missingNewline: false),
    ])
    #expect(ForgeSplitRows.rows(hunk) == [
        .context(0), .change(old: 1, new: 3), .change(old: 2, new: nil), .context(4), .change(old: nil, new: 5),
    ])
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeStageOpensTheMultiFileDiff() async throws {
    let aero = try #require(RepositoryName("aero"))
    let paging = CommitID.git(try #require(GitOID(ForgeFixtures.pagingOID)))
    let pagingPath = try #require(FilePath("Sources/Kit/Paging.swift"))
    let state = await ForgeStage.initialState(.diffMulti)
    #expect(state.stack.routes == [.repo(aero), .commit(aero, paging), .diff(aero, paging, pagingPath)])
    let files = try #require(state.stack.commit?.detail.value?.files)
    #expect(files.map { $0.id.segments.joined(separator: "/") } == ["Sources/Kit/Paging.swift", "Sources/App/HistoryScreen.swift", "docs/paging.md"])
    guard case let .patch(pagingPatch) = files[0].diff else {
        Issue.record("Expected a patch for Paging.swift, got \(files[0].diff)")
        return
    }
    #expect(pagingPatch.hunks.count == 3, "hunk navigation needs several hunks in the opened file")
    #expect(files.allSatisfy { $0.counts != nil })

    let decor = try #require(ForgeDiffDecor.make(pagingPatch, language: .swift))
    let number = pagingPatch.hunks[0]
    #expect(slice(text(number.lines[3]), decor.marks(hunk: 0, line: 3)) == ["50"])
    #expect(slice(text(number.lines[4]), decor.marks(hunk: 0, line: 4)) == ["200"])
    let renamed = pagingPatch.hunks[1]
    #expect(text(renamed.lines[3]) == "    func next(after offset: Int) -> Int {")
    #expect(slice(text(renamed.lines[3]), decor.marks(hunk: 1, line: 3)) == ["offset"])
    #expect(slice(text(renamed.lines[5]), decor.marks(hunk: 1, line: 5)) == ["cursor"])
    #expect(slice(text(renamed.lines[6]), decor.marks(hunk: 1, line: 6)) == ["cursor"])
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeDiffSectionsListPatchesInCommitOrderWithScopedIdentifiers() async throws {
    let (files, paths) = try await multiFiles()
    let opened = ForgeDiffSections.files(files, opened: paths[0], above: nil)
    #expect(opened.map(\.id) == paths)
    #expect(opened.map(\.isOpened) == [true, false, false])
    #expect(opened[0].id("forge-diff-line", 1, 4) == "forge-diff-line-1-4")
    #expect(opened[1].id("forge-diff-line", 1, 4) == "forge-diff-line-f2-1-4")
    #expect(opened[0].id("forge-diff-hunk", 2) == "forge-diff-hunk-2")
    #expect(opened[2].id("forge-diff-hunk", 1) == "forge-diff-hunk-f3-1")
    #expect(opened[0].scope == "diff")
    #expect(opened[1].scope == "diff-f2")

    let middle = ForgeDiffSections.files(files, opened: paths[1], above: [])
    #expect(middle.map(\.id) == [paths[1], paths[2]], "files above the opened one that were not ready on arrival stay out")
    let kept = ForgeDiffSections.files(files, opened: paths[1], above: [paths[0]])
    #expect(kept.map(\.id) == paths)
    #expect(kept[1].id("forge-diff-line", 1, 1) == "forge-diff-line-1-1")
    #expect(kept[0].id("forge-diff-line", 1, 1) == "forge-diff-line-f1-1-1")
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeDiffSectionsWithoutAnOpenedFileListEveryPatchOfACompare() async throws {
    let repository = try await UrgitClient(ForgeStageAccess(scene: .compare)).repository(try #require(RepositoryName("aero")))
    let loaded = await ForgeLoader.compare(
        client: UrgitClient(ForgeStageAccess(scene: .compare)), pages: ForgeCommitPages(), repo: repository.name,
        base: repository.head, head: try #require(RefName(ForgeFixtures.wakeBranch))
    )
    var display = try #require(loaded.display)
    #expect(ForgeDiffSections.files(display.files, opened: nil, above: nil).isEmpty, "nothing is listed before it is compared")
    await ForgeLoader.diffs(display.files, limits: .standard) { path, diff in display.set(diff, at: path) }
    let sections = ForgeDiffSections.files(display.files, opened: nil, above: [])
    #expect(sections.map { $0.id.segments.joined(separator: "/") } == ["Sources/Kit/Client.swift", "Sources/Kit/Routes.swift", "docs/reconnect.md"])
    #expect(sections.allSatisfy { !$0.isOpened })
    #expect(sections.map { $0.id("forge-diff-file") } == ["forge-diff-file-f1", "forge-diff-file-f2", "forge-diff-file-f3"])
    #expect(ForgeHunkNavigation.anchors(sections).count >= 3)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeDiffSectionsSkipFilesWithoutAPatch() async throws {
    let display = CommitDisplay(try await UrgitClient(ForgeStageAccess(scene: .commit)).commit(
        try #require(RepositoryName("aero")), .git(try #require(GitOID(ForgeFixtures.routesOID)))
    ))
    var compared = display
    await ForgeLoader.diffs(display.files, limits: .standard) { path, diff in compared.set(diff, at: path) }
    let sections = ForgeDiffSections.files(compared.files, opened: compared.files[0].id, above: nil)
    #expect(sections.map { $0.id.segments.joined(separator: "/") } == ["Sources/Kit/Routes.swift", "NOTES.md", ".gitignore"])
    #expect(ForgeDiffSections.files(display.files, opened: display.files[0].id, above: nil).isEmpty)
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeHunkNavigationStepsFromTheLastReachedHeader() async throws {
    let (files, paths) = try await multiFiles()
    let sections = ForgeDiffSections.files(files, opened: paths[0], above: nil)
    let anchors = ForgeHunkNavigation.anchors(sections)
    #expect(anchors == [
        ForgeHunkAnchor(file: paths[0], hunk: 1), ForgeHunkAnchor(file: paths[0], hunk: 2), ForgeHunkAnchor(file: paths[0], hunk: 3),
        ForgeHunkAnchor(file: paths[1], hunk: 1), ForgeHunkAnchor(file: paths[2], hunk: 1),
    ])
    #expect(ForgeHunkNavigation.current(anchors, reached: []) == nil)
    #expect(ForgeHunkNavigation.next(anchors, reached: []) == anchors[0])
    #expect(ForgeHunkNavigation.previous(anchors, reached: []) == nil)
    #expect(ForgeHunkNavigation.current(anchors, reached: [anchors[0]]) == 0)
    #expect(ForgeHunkNavigation.next(anchors, reached: [anchors[0]]) == anchors[1])
    #expect(ForgeHunkNavigation.previous(anchors, reached: [anchors[0]]) == nil)
    let three = Set(anchors.prefix(3))
    #expect(ForgeHunkNavigation.current(anchors, reached: three) == 2)
    #expect(ForgeHunkNavigation.next(anchors, reached: three) == anchors[3])
    #expect(ForgeHunkNavigation.previous(anchors, reached: three) == anchors[1])
    #expect(ForgeHunkNavigation.next(anchors, reached: Set(anchors)) == nil)
    #expect(ForgeHunkNavigation.position(anchors, reached: []) == "Hunk 1 of 5")
    #expect(ForgeHunkNavigation.position(anchors, reached: three) == "Hunk 3 of 5")
}

@Test(.timeLimit(.minutes(1))) @MainActor
func forgeStageCollapsesBlameOnlyForTheCollapsedScene() async throws {
    #expect(ForgeStage.collapsesBlame(.blameCollapsed))
    #expect(!ForgeStage.collapsesBlame(.blame))
    #expect(ForgeCodePreferences.blameCollapsedKey != ForgeCodePreferences.wrapKey)
    #expect(ForgeCodePreferences.blameCollapsedKey != ForgeCodePreferences.scaleKey)
    let collapsed = await ForgeStage.initialState(.blameCollapsed)
    let expanded = await ForgeStage.initialState(.blame)
    #expect(collapsed == expanded)
}

@Test(arguments: [ForgeDiffPalette.Role.deleted, .added])
func forgeDiffPaletteKeepsEveryInkLegibleOnLineAndWordBackgrounds(_ role: ForgeDiffPalette.Role) {
    for dark in [false, true] {
        let shore = dark ? DocketColor.shoreDark : DocketColor.shoreLight
        let line = ForgeDiffPalette.line(role, dark: dark)
        let mark = ForgeDiffPalette.mark(role, dark: dark)
        for kind in Syntax.Kind.allCases {
            let ink = ForgeCodePalette.ink(kind, dark: dark)
            #expect(ink.contrast(with: line) >= 4.5, "\(kind) on the \(role) line is \(ink.contrast(with: line)):1 in \(dark ? "dark" : "light")")
            #expect(ink.contrast(with: mark) >= 4.5, "\(kind) on a \(role) word is \(ink.contrast(with: mark)):1 in \(dark ? "dark" : "light")")
        }
        #expect(line.contrast(with: shore) > 1.05, "the \(role) line must stand off the shore")
        #expect(mark.contrast(with: line) > 1.1, "a changed \(role) word must stand off its line")
    }
}

@Test func forgeHunkRunwayLetsTheFinalHeaderReachTheTop() {
    #expect(ForgeHunkNavigation.runway(viewport: 600, tail: 200, lift: 100) == 300)
    #expect(ForgeHunkNavigation.runway(viewport: 600, tail: 800, lift: 100) == 0, "a final hunk taller than the screen needs no runway")
    #expect(ForgeHunkNavigation.runway(viewport: 600, tail: 200, lift: 0) == 400)
    #expect(ForgeHunkNavigation.runway(viewport: 0, tail: 200, lift: 100) == 0, "nothing is added before the screen is measured")
    #expect(ForgeHunkNavigation.runway(viewport: 600, tail: .nan, lift: 100) == 0)
}
