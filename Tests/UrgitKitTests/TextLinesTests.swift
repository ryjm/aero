import Foundation
import Testing
@testable import UrgitKit

private typealias Line = TextLines.Line

@Test func textLinesSplitOnLineFeedsAndKeepEachEnding() {
    #expect(TextLines("").lines == [])
    #expect(TextLines("\n").lines == [Line(text: "", ending: .lf)])
    #expect(TextLines("a").lines == [Line(text: "a", ending: .none)])
    #expect(TextLines("a\n").lines == [Line(text: "a", ending: .lf)])
    #expect(TextLines("a\r\nb").lines == [Line(text: "a", ending: .crlf), Line(text: "b", ending: .none)])
    #expect(TextLines("a\r\n").lines == [Line(text: "a", ending: .crlf)])
    #expect(TextLines("a\r").lines == [Line(text: "a\r", ending: .none)])
    #expect(TextLines("\r").lines == [Line(text: "\r", ending: .none)])
    #expect(TextLines("\r\n").lines == [Line(text: "", ending: .crlf)])
    #expect(TextLines("😀\n").lines == [Line(text: "😀", ending: .lf)])
    #expect(TextLines("x\n\ny\n").lines == [Line(text: "x", ending: .lf), Line(text: "", ending: .lf), Line(text: "y", ending: .lf)])
    #expect(TextLines("a\nb\r\nc").lines.map(\.ending) == [.lf, .crlf, .none])
}

@Test func textLinesTextsDropTheEndings() {
    #expect(TextLines("x\n\ny\n").texts == ["x", "", "y"])
    #expect(TextLines("a\r\nb").texts == ["a", "b"])
    #expect(TextLines("").texts == [])
}

@Test(arguments: ["", "\n", "a", "a\n", "a\r\nb", "a\r\n", "a\r", "\r", "😀\n", "x\n\ny\n", "\n\n\n", "a\nb\nc"])
func textLinesCountAgreesWithTheSplit(_ text: String) {
    #expect(TextLines.count(text) == TextLines(text).lines.count)
}
