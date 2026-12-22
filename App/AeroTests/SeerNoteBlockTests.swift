import Foundation
import Testing
@testable import Aero

@Test func seerFencesKeepCodeVerbatimBetweenMarkdownParagraphs() {
    let code = "  |=  a=@ud  \n\n\t(add a 1)\n**literal**  %noun"
    let body = "**Before**\n```hoon\n\(code)\n```\nAfter `code`."
    #expect(SeerNoteBlock.split(body) == [.prose("**Before**"), .code(code), .prose("After `code`.")])
}

@Test func seerFencesRequireMatchingMarkersAndKeepUnclosedCode() {
    let body = "````\n```\n~~~\n````\n~~~hoon\n  |=  b=@ud\n  (dec b)"
    #expect(SeerNoteBlock.split(body) == [.code("```\n~~~"), .code("  |=  b=@ud\n  (dec b)")])
    #expect(SeerNoteBlock.split("```\r\n a\r\n b\r\n```") == [.code(" a\r\n b")])
}

@Test func seerWholeRuneLinesAndIndentedBodiesStayTogether() {
    let code = "|=  a=@ud\n=+  b=1\n  (add a b)"
    #expect(SeerNoteBlock.split("Gate\n\(code)\nEnd") == [.prose("Gate"), .code(code), .prose("End")])
    #expect(SeerNoteBlock.split("`|=  a=@ud  (add a 1)`") == [.code("|=  a=@ud  (add a 1)")])
}

@Test func seerInlineMarkdownAndRunesRemainInProse() {
    let body = "Use `|=` or ?: here.\n`|=  a=@ud  (add a 1)` adds one.\n|= is a rune.\n`ordinary`\n**Bold**"
    #expect(SeerNoteBlock.split(body) == [.prose(body)])
}
