import AeroKit
import Foundation
import Testing
@testable import Aero

@Test func seerNoteReadsMasterFaces() throws {
    let library = try SeerLibrary(seerFixture("stacks-master.json"), our: try #require(Ship("~master-littel-wolfur")))
    let canary = try #require(library.queue.first { $0.item.rawValue == "canary" })
    let card = try #require(library.item(canary)).content
    #expect(SeerNote(card.front).body == "What does check-ship-alignment.mjs verify?")
    #expect(SeerNote(card.back).body == "Read-only release canary: all 48 entries of seer-tool-contract.json (names, exact schemas, no unknown seer/* tools), orientation (32 KiB), a library read (4 KiB), watermark resume, and an unknown-operation receipt.\nExit 0 aligned, 1 drift, 2 config/connectivity. ensureToolCoverage at startup checks only the 31 required names, not stale extras.")
}

@Test func seerNoteStripsThroughTheFirstMarkerLikeTheWeb() {
    let text = "\n  A question\n\nAn answer  \n"
    #expect(SeerNote(text).body == text)
    #expect(SeerNote("An ordinary note\n;>\nKeep this").body == "Keep this")
    #expect(SeerNote(":-  :~\n  [%title 'Question']\n    ==\nNo terminator").body == ":-  :~\n  [%title 'Question']\n    ==\nNo terminator")
    #expect(SeerNote(":-  :~\n;> not a delimiter\nBody").body == "not a delimiter\nBody")
}

@Test func seerNoteRendersInlineCodeAndAccessibleText() {
    let note = SeerNote("Run `seer/read` with **care**.\nKeep _spacing_.")
    #expect(note.body == "Run `seer/read` with **care**.\nKeep _spacing_.")
    #expect(String(note.markdown.characters) == "Run seer/read with care.\nKeep spacing.")
    #expect(note.plainText == "Run seer/read with care.\nKeep spacing.")
    #expect(note.markdown.runs.contains { $0.inlinePresentationIntent?.contains(.code) == true })
}

@Test func seerNoteStylesHoonTokensWithoutChangingAccessibleText() {
    let text = "Use %noun, %foo-bar2 and @ud with (@tas). Not 50%, x%hidden, name@example.com, _@hidden, 9%hidden or %Upper."
    let note = SeerNote(text)
    let code = note.markdown.runs.filter { $0.inlinePresentationIntent?.contains(.code) == true }
        .map { String(note.markdown[$0.range].characters) }
    #expect(code == ["%noun", "%foo-bar2", "@ud", "@tas"])
    #expect(note.body == text)
    #expect(note.plainText == text)
}

@Test func seerNoteDoesNotRewrapBacktickSpans() {
    let note = SeerNote("`%foo @bar` and ``%baz ` @qux`` then %outside.")
    let code = note.markdown.runs.filter { $0.inlinePresentationIntent?.contains(.code) == true }
        .map { String(note.markdown[$0.range].characters) }
    #expect(code == ["%foo @bar", "%baz ` @qux", "%outside"])
    #expect(note.plainText == "%foo @bar and %baz ` @qux then %outside.")
}

@Test func seerRunesStayTogetherWithoutChangingSpokenOrCopiedText() {
    let note = SeerNote("か: use `|=` or ?: here; see <https://example.com/a>.")
    #expect(String(note.markdown.characters) == "か: use |\u{2060}= or ?\u{2060}: here; see https://example.com/a.")
    #expect(note.plainText == "か: use |= or ?: here; see https://example.com/a.")
}

@Test func seerMasterFacesNeverExposeFrontmatterToAccessibility() throws {
    let library = try SeerLibrary(seerFixture("stacks-master.json"), our: try #require(Ship("~master-littel-wolfur")))
    for stack in library.own.values {
        for item in stack.cards {
            for face in [item.content.front, item.content.back] {
                let note = SeerNote(face)
                #expect(!note.plainText.contains("[%author"))
                #expect(!note.plainText.contains(";>"))
            }
        }
    }
}

@Test func seerApprovalShowsHiddenDestinationsAndFormattingChanges() {
    let original = SeerNote(body: "[Study](https://old.example)")
    let replacement = SeerNote(body: "[Study](https://new.example)")
    #expect(original.preview().spoken == original.body)
    #expect(String(replacement.preview(comparedTo: original).display.characters) == replacement.body)
    let strong = SeerNote(body: "**Bold**")
    let plain = SeerNote(body: "Bold")
    #expect(strong.preview(comparedTo: plain).spoken == "**Bold**")
    let code = SeerNote(body: "Use `|=` here. ;> verbatim")
    #expect(code.preview().spoken == "Use |= here. ;> verbatim")
    #expect(code.preview().display.runs.contains { $0.inlinePresentationIntent?.contains(.code) == true })
}

@Test func seerNoteParsesOnlyTheProseAroundVerbatimCode() throws {
    let code = "|=  a=@ud  (add a 1)\n  **literal**  %foo"
    let note = SeerNote("Use `add`\n```hoon\n\(code)\n```\n**Done**")
    try #require(note.blocks.count == 3)
    guard case let .prose(intro) = note.blocks[0], case let .prose(end) = note.blocks[2] else {
        Issue.record("Expected prose around the code")
        return
    }
    #expect(intro.runs.contains { $0.inlinePresentationIntent?.contains(.code) == true })
    #expect(note.blocks[1] == .code(code))
    #expect(end.runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })
    #expect(note.plainText == "Use add\n\(code)\nDone")
    #expect(!note.hasJoinedRunes)
}
