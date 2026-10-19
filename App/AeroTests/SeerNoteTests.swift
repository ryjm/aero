import Foundation
import Testing
@testable import Aero

@Test func seerNoteReadsMasterFaces() throws {
    let stacks = try SeerStacks(seerFixture("stacks-master.json"))
    let card = try #require(stacks.reviewQueue.first { $0.item.name.rawValue == "canary" }).item.content
    #expect(SeerNote(card.front).body == "What does check-ship-alignment.mjs verify?")
    #expect(SeerNote(card.back).body == "Read-only release canary: all 48 entries of seer-tool-contract.json (names, exact schemas, no unknown seer/* tools), orientation (32 KiB), a library read (4 KiB), watermark resume, and an unknown-operation receipt.\nExit 0 aligned, 1 drift, 2 config/connectivity. ensureToolCoverage at startup checks only the 31 required names, not stale extras.")
}

@Test func seerNotePreservesUnwrappedText() {
    let text = "\n  A question\n\nAn answer  \n"
    #expect(SeerNote(text).body == text)
    #expect(SeerNote("An ordinary note\n;>\nKeep this").body == "An ordinary note\n;>\nKeep this")
}

@Test func seerNotePreservesMalformedFrontmatter() {
    let text = ":-  :~\n  [%title 'Question']\n    ==\nNo terminator"
    #expect(SeerNote(text).body == text)
    #expect(SeerNote(":-  :~\n;> not a delimiter\nBody").body == ":-  :~\n;> not a delimiter\nBody")
}

@Test func seerNoteTrimsOnlyBodyBlankLines() {
    #expect(SeerNote(":-  :~\n    ==\n;>\n\n  indented\n\nnext  \n \n").body == "  indented\n\nnext  ")
    #expect(SeerNote(":-  :~\r\n    ==\r\n;>\r\n\r\nBody\r\n").body == "Body")
    #expect(SeerNote(":-  :~\n;>\n\n").body == "")
}

@Test func seerNoteRendersInlineCodeAndAccessibleText() {
    let note = SeerNote("Run `seer/read` with **care**.\nKeep _spacing_.")
    #expect(note.body == "Run `seer/read` with **care**.\nKeep _spacing_.")
    #expect(String(note.markdown.characters) == "Run seer/read with care.\nKeep spacing.")
    #expect(note.accessibilityLabel == "Run seer/read with care.\nKeep spacing.")
    #expect(note.markdown.runs.contains { $0.inlinePresentationIntent?.contains(.code) == true })
}
