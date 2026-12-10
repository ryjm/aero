import Foundation
import Testing
@testable import UrgitKit

private typealias Kind = Syntax.Kind

private struct Span: Equatable, CustomStringConvertible {
    let text: String
    let kind: Kind

    init(_ text: String, _ kind: Kind) {
        self.text = text
        self.kind = kind
    }

    var description: String { "(\(text.debugDescription), .\(kind.rawValue))" }
}

private func spans(_ line: String, _ language: Syntax.Language, from state: Syntax.State = .initial) -> [Span] {
    let tokens = Syntax.tokenize(line, language: language, state: state).tokens
    checkCoverage(line, tokens)
    return tokens.map { Span(String($0.slice(line)), $0.kind) }
}

private func next(_ line: String, _ language: Syntax.Language, from state: Syntax.State = .initial) -> Syntax.State {
    Syntax.tokenize(line, language: language, state: state).next
}

private func checkCoverage(_ line: String, _ tokens: [Syntax.Token], sourceLocation: SourceLocation = #_sourceLocation) {
    let units = Array(line.utf16)
    guard !units.isEmpty else {
        #expect(tokens.isEmpty, "an empty line has no tokens", sourceLocation: sourceLocation)
        return
    }
    #expect(tokens.first?.range.lowerBound == 0, "tokens start at 0 for \(line)", sourceLocation: sourceLocation)
    #expect(tokens.last?.range.upperBound == units.count, "tokens cover \(line)", sourceLocation: sourceLocation)
    for (index, token) in tokens.enumerated() {
        #expect(!token.range.isEmpty, "empty token at \(index) in \(line)", sourceLocation: sourceLocation)
        if index > 0 {
            #expect(tokens[index - 1].range.upperBound == token.range.lowerBound, "gap before token \(index) in \(line)", sourceLocation: sourceLocation)
            #expect(tokens[index - 1].kind != token.kind, "unmerged \(token.kind) run at \(index) in \(line)", sourceLocation: sourceLocation)
        }
        for boundary in [token.range.lowerBound, token.range.upperBound] where boundary < units.count {
            #expect(!(0xDC00...0xDFFF).contains(units[boundary]), "token boundary \(boundary) splits a surrogate pair in \(line)", sourceLocation: sourceLocation)
        }
    }
}

@Test func languageComesFromTheFileExtension() throws {
    let cases: [(String, Syntax.Language)] = [
        ("Main.swift", .swift), ("Package.SWIFT", .swift), ("seer.hoon", .hoon), ("app.js", .javascript), ("App.jsx", .javascript),
        ("index.ts", .javascript), ("View.tsx", .javascript), ("tool.mjs", .javascript), ("package.json", .json), ("README.md", .markdown),
        ("notes.markdown", .markdown), ("build.sh", .shell), ("env.bash", .shell), ("rc.zsh", .shell), ("Makefile", .plain), ("notes.txt", .plain),
        ("archive.tar.gz", .plain), (".gitignore", .plain), ("swift", .plain), ("a.", .plain), ("desk.bill", .plain),
    ]
    for (name, language) in cases {
        #expect(Syntax.Language(fileName: name) == language, "\(name)")
    }
    #expect(Syntax.Language(try #require(FilePath("Sources/App/Main.swift"))) == .swift)
    #expect(Syntax.Language(try #require(FilePath("app/seer.hoon"))) == .hoon)
    #expect(Syntax.Language(try #require(FilePath("docs/Read Me.md"))) == .markdown)
}

@Test func swiftLinesTokenize() {
    #expect(spans("let count: Int = 0x1F // note", .swift) == [
        Span("let", .keyword), Span(" count", .plain), Span(":", .punctuation), Span(" ", .plain), Span("Int", .type), Span(" = ", .plain),
        Span("0x1F", .number), Span(" ", .plain), Span("// note", .comment),
    ])
    #expect(spans("@State private var shell = \"a\\\"b\"", .swift) == [
        Span("@State", .attribute), Span(" ", .plain), Span("private", .keyword), Span(" ", .plain), Span("var", .keyword),
        Span(" shell = ", .plain), Span("\"a\\\"b\"", .string),
    ])
    #expect(spans("struct Foo: View {", .swift) == [
        Span("struct", .keyword), Span(" ", .plain), Span("Foo", .type), Span(":", .punctuation), Span(" ", .plain), Span("View", .type),
        Span(" ", .plain), Span("{", .punctuation),
    ])
    #expect(spans("[1, 2.5, 0b1010, 1_000e-3]", .swift) == [
        Span("[", .punctuation), Span("1", .number), Span(",", .punctuation), Span(" ", .plain), Span("2.5", .number), Span(",", .punctuation),
        Span(" ", .plain), Span("0b1010", .number), Span(",", .punctuation), Span(" ", .plain), Span("1_000e-3", .number), Span("]", .punctuation),
    ])
    #expect(spans("#if DEBUG", .swift) == [Span("#if", .attribute), Span(" ", .plain), Span("DEBUG", .type)])
    #expect(spans("let raw = #\"a \"b\" c\"#", .swift) == [Span("let", .keyword), Span(" raw = ", .plain), Span("#\"a \"b\" c\"#", .string)])
    #expect(spans("items.map { $0.name }", .swift) == [
        Span("items.map ", .plain), Span("{", .punctuation), Span(" $0.name ", .plain), Span("}", .punctuation),
    ])
    #expect(spans("    return try await self.load()", .swift) == [
        Span("    ", .plain), Span("return", .keyword), Span(" ", .plain), Span("try", .keyword), Span(" ", .plain), Span("await", .keyword),
        Span(" ", .plain), Span("self", .keyword), Span(".load", .plain), Span("()", .punctuation),
    ])
    #expect(spans("let `default` = nil", .swift) == [Span("let", .keyword), Span(" `default` = ", .plain), Span("nil", .keyword)])
    #expect(spans("let s = \"unterminated", .swift) == [Span("let", .keyword), Span(" s = ", .plain), Span("\"unterminated", .string)])
    #expect(next("let s = \"unterminated", .swift) == .initial)
    #expect(spans("precedencegroup precedencegroups", .swift) == [Span("precedencegroup", .keyword), Span(" precedencegroups", .plain)])
}

@Test func swiftBlockCommentsNestAndCarryAcrossLines() {
    let opened = Syntax.tokenize("/* start", language: .swift)
    #expect(opened.tokens.map(\.kind) == [.comment])
    #expect(opened.next != .initial)
    #expect(spans("still */ let x", .swift, from: opened.next) == [
        Span("still */", .comment), Span(" ", .plain), Span("let", .keyword), Span(" x", .plain),
    ])
    #expect(next("still */ let x", .swift, from: opened.next) == .initial)
    #expect(spans("/* a /* b */ c */ let", .swift) == [Span("/* a /* b */ c */", .comment), Span(" ", .plain), Span("let", .keyword)])
    let nested = next("/* a /* b */", .swift)
    #expect(nested != .initial)
    #expect(spans("c */ let", .swift, from: nested) == [Span("c */", .comment), Span(" ", .plain), Span("let", .keyword)])
    #expect(next("c */ let", .swift, from: nested) == .initial)
    #expect(spans("", .swift, from: nested) == [])
    #expect(next("", .swift, from: nested) == nested)
}

@Test func swiftMultilineStringsCarryAcrossLines() {
    let opened = Syntax.tokenize("let s = \"\"\"", language: .swift)
    #expect(opened.tokens.map { Span(String($0.slice("let s = \"\"\"")), $0.kind) } == [
        Span("let", .keyword), Span(" s = ", .plain), Span("\"\"\"", .string),
    ])
    #expect(opened.next != .initial)
    #expect(spans("hello \"quoted\" // not a comment", .swift, from: opened.next) == [Span("hello \"quoted\" // not a comment", .string)])
    #expect(next("hello \"quoted\" // not a comment", .swift, from: opened.next) == opened.next)
    #expect(spans("    \"\"\" + more", .swift, from: opened.next) == [Span("    \"\"\"", .string), Span(" + more", .plain)])
    #expect(next("    \"\"\" + more", .swift, from: opened.next) == .initial)
    let raw = next("let r = #\"\"\"", .swift)
    #expect(raw != .initial)
    #expect(raw != opened.next)
    #expect(spans("\"\"\" not closed", .swift, from: raw) == [Span("\"\"\" not closed", .string)])
    #expect(next("\"\"\"#", .swift, from: raw) == .initial)
    let twoHashes = next("let r = ##\"\"\"", .swift)
    #expect(next("\"\"\"#", .swift, from: twoHashes) == twoHashes)
    #expect(spans("\"\"\"### let", .swift, from: twoHashes) == [Span("\"\"\"##", .string), Span("# ", .plain), Span("let", .keyword)])
}

@Test func swiftRawStringsHonourHashedEscapes() {
    #expect(spans("let r = #\"a \\#\"# b\"#", .swift) == [Span("let", .keyword), Span(" r = ", .plain), Span("#\"a \\#\"# b\"#", .string)])
    #expect(spans("let r = #\"\\#(name) \\\"#.count", .swift) == [
        Span("let", .keyword), Span(" r = ", .plain), Span("#\"\\#(name) \\\"#", .string), Span(".count", .plain),
    ])
    #expect(spans("let r = ##\"a \\#\"## b", .swift) == [
        Span("let", .keyword), Span(" r = ", .plain), Span("##\"a \\#\"##", .string), Span(" b", .plain),
    ], "one hash is not an escape inside a two-hash string")
    let raw = next("let r = #\"\"\"", .swift)
    #expect(spans("a \\#\"\"\"# b", .swift, from: raw) == [Span("a \\#\"\"\"# b", .string)])
    #expect(next("a \\#\"\"\"# b", .swift, from: raw) == raw, "an escaped quote does not start the closing delimiter")
    #expect(spans("\\\"\"\"#", .swift, from: raw) == [Span("\\\"\"\"#", .string)])
    #expect(next("\\\"\"\"#", .swift, from: raw) == .initial, "a bare backslash is not an escape in a raw string")
}

@Test func hoonLinesTokenize() {
    #expect(spans("|=  [a=@ud b=tape]", .hoon) == [
        Span("|=", .rune), Span("  ", .plain), Span("[", .punctuation), Span("a=", .plain), Span("@ud", .type), Span(" b=tape", .plain),
        Span("]", .punctuation),
    ])
    #expect(spans("  ::  a comment", .hoon) == [Span("  ", .plain), Span("::  a comment", .comment)])
    #expect(spans("?~  x  %none  !!", .hoon) == [
        Span("?~", .rune), Span("  x  ", .plain), Span("%none", .attribute), Span("  ", .plain), Span("!!", .rune),
    ])
    #expect(spans("++  grab", .hoon) == [Span("++", .rune), Span("  ", .plain), Span("grab", .type)])
    #expect(spans("+$  card  card:agent:gall", .hoon) == [Span("+$", .rune), Span("  ", .plain), Span("card", .type), Span("  card:agent:gall", .plain)])
    #expect(spans("==", .hoon) == [Span("==", .rune)])
    #expect(spans("--", .hoon) == [Span("--", .rune)])
    #expect(spans("=/  n=@  (add 1 0x1f.5a)", .hoon) == [
        Span("=/", .rune), Span("  n=", .plain), Span("@", .type), Span("  ", .plain), Span("(", .punctuation), Span("add ", .plain),
        Span("1", .number), Span(" ", .plain), Span("0x1f.5a", .number), Span(")", .punctuation),
    ])
    #expect(spans("~&  >  \"it's {<n>}\"  'cord'", .hoon) == [
        Span("~&", .rune), Span("  >  ", .plain), Span("\"it's {<n>}\"", .string), Span("  ", .plain), Span("'cord'", .string),
    ])
    #expect(spans("[~zod ~2026.10.20..09.05.00 1.000 0v1.abcde]", .hoon) == [
        Span("[", .punctuation), Span("~zod ", .plain), Span("~2026.10.20..09.05.00", .number), Span(" ", .plain), Span("1.000", .number),
        Span(" ", .plain), Span("0v1.abcde", .number), Span("]", .punctuation),
    ])
    #expect(spans("?:(=(a b) %yes %no)", .hoon) == [
        Span("?:", .rune), Span("(", .punctuation), Span("=", .plain), Span("(", .punctuation), Span("a b", .plain), Span(")", .punctuation),
        Span(" ", .plain), Span("%yes", .attribute), Span(" ", .plain), Span("%no", .attribute), Span(")", .punctuation),
    ])
    #expect(spans("-:a  +.b  p.q.r", .hoon) == [Span("-:a  +.b  p.q.r", .plain)])
    #expect(spans("%+  turn  ~[1 2]", .hoon) == [
        Span("%+", .rune), Span("  turn  ~", .plain), Span("[", .punctuation), Span("1", .number), Span(" ", .plain), Span("2", .number),
        Span("]", .punctuation),
    ])
    #expect(spans("'it''s", .hoon) == [Span("'it''s", .string)], "a closed cord and an open one merge into one string run")
    #expect(next("'unterminated", .hoon) == .initial)
}

@Test func hoonTripleQuotesCarryAcrossLines() {
    let cord = Syntax.tokenize("=/  text  '''", language: .hoon)
    #expect(cord.tokens.map(\.kind) == [.rune, .plain, .string])
    #expect(cord.next != .initial)
    #expect(spans("::  not a comment inside", .hoon, from: cord.next) == [Span("::  not a comment inside", .string)])
    #expect(spans("'''", .hoon, from: cord.next) == [Span("'''", .string)])
    #expect(next("'''", .hoon, from: cord.next) == .initial)
    let tape = next("\"\"\"", .hoon)
    #expect(tape != .initial)
    #expect(tape != cord.next)
    #expect(spans("'''", .hoon, from: tape) == [Span("'''", .string)])
    #expect(next("'''", .hoon, from: tape) == tape)
    #expect(spans("\"\"\"  ==", .hoon, from: tape) == [Span("\"\"\"", .string), Span("  ", .plain), Span("==", .rune)])
}

@Test func javascriptLinesTokenize() {
    #expect(spans("const x = await fetch(`/api/${id}`); // go", .javascript) == [
        Span("const", .keyword), Span(" x = ", .plain), Span("await", .keyword), Span(" fetch", .plain), Span("(", .punctuation),
        Span("`/api/${id}`", .string), Span(");", .punctuation), Span(" ", .plain), Span("// go", .comment),
    ])
    #expect(spans("export default class Foo extends Bar {", .javascript) == [
        Span("export", .keyword), Span(" ", .plain), Span("default", .keyword), Span(" ", .plain), Span("class", .keyword), Span(" ", .plain),
        Span("Foo", .type), Span(" ", .plain), Span("extends", .keyword), Span(" ", .plain), Span("Bar", .type), Span(" ", .plain),
        Span("{", .punctuation),
    ])
    #expect(spans("@Component({ selector: 'app' })", .javascript) == [
        Span("@Component", .attribute), Span("({", .punctuation), Span(" selector", .plain), Span(":", .punctuation),
        Span(" ", .plain), Span("'app'", .string), Span(" ", .plain), Span("})", .punctuation),
    ])
    #expect(spans("interface Props { count: number; label?: string }", .javascript) == [
        Span("interface", .keyword), Span(" ", .plain), Span("Props", .type), Span(" ", .plain), Span("{", .punctuation), Span(" count", .plain),
        Span(":", .punctuation), Span(" ", .plain), Span("number", .type), Span(";", .punctuation), Span(" label?", .plain), Span(":", .punctuation),
        Span(" ", .plain), Span("string", .type), Span(" ", .plain), Span("}", .punctuation),
    ])
    #expect(spans("return x === null ? 1e3 : 0xff;", .javascript) == [
        Span("return", .keyword), Span(" x === ", .plain), Span("null", .keyword), Span(" ? ", .plain), Span("1e3", .number), Span(" ", .plain),
        Span(":", .punctuation), Span(" ", .plain), Span("0xff", .number), Span(";", .punctuation),
    ])
    #expect(spans("const s = \"a\\\"b\" + 'c\\'d'", .javascript) == [
        Span("const", .keyword), Span(" s = ", .plain), Span("\"a\\\"b\"", .string), Span(" + ", .plain), Span("'c\\'d'", .string),
    ])
}

@Test func javascriptCommentsAndTemplatesCarryAcrossLines() {
    let comment = next("/* open", .javascript)
    #expect(comment != .initial)
    #expect(spans("/* nested is ignored", .javascript, from: comment) == [Span("/* nested is ignored", .comment)])
    #expect(spans("done */ let", .javascript, from: comment) == [Span("done */", .comment), Span(" ", .plain), Span("let", .keyword)])
    #expect(next("done */ let", .javascript, from: comment) == .initial)
    let template = next("const html = `<p>", .javascript)
    #expect(template != .initial)
    #expect(template != comment)
    #expect(spans("  ${name} // still text", .javascript, from: template) == [Span("  ${name} // still text", .string)])
    #expect(spans("</p>`;", .javascript, from: template) == [Span("</p>`", .string), Span(";", .punctuation)])
    #expect(next("</p>`;", .javascript, from: template) == .initial)
    #expect(next("const s = 'single", .javascript) == .initial)
}

@Test func jsonLinesTokenize() {
    #expect(spans("{\"name\": \"aero\", \"count\": 3, \"ok\": true, \"none\": null}", .json) == [
        Span("{", .punctuation), Span("\"name\"", .attribute), Span(":", .punctuation), Span(" ", .plain), Span("\"aero\"", .string),
        Span(",", .punctuation), Span(" ", .plain), Span("\"count\"", .attribute), Span(":", .punctuation), Span(" ", .plain), Span("3", .number),
        Span(",", .punctuation), Span(" ", .plain), Span("\"ok\"", .attribute), Span(":", .punctuation), Span(" ", .plain), Span("true", .keyword),
        Span(",", .punctuation), Span(" ", .plain), Span("\"none\"", .attribute), Span(":", .punctuation), Span(" ", .plain), Span("null", .keyword),
        Span("}", .punctuation),
    ])
    #expect(spans("  \"values\" : [-1.5e3, \"a:b\", false],", .json) == [
        Span("  ", .plain), Span("\"values\"", .attribute), Span(" ", .plain), Span(":", .punctuation), Span(" ", .plain), Span("[", .punctuation),
        Span("-1.5e3", .number), Span(",", .punctuation), Span(" ", .plain), Span("\"a:b\"", .string), Span(",", .punctuation), Span(" ", .plain),
        Span("false", .keyword), Span("],", .punctuation),
    ])
    #expect(spans("\"esc\\\"aped\": \"\\u00e9\"", .json) == [
        Span("\"esc\\\"aped\"", .attribute), Span(":", .punctuation), Span(" ", .plain), Span("\"\\u00e9\"", .string),
    ])
    #expect(next("\"open", .json) == .initial)
}

@Test func markdownLinesTokenize() {
    #expect(spans("# Title", .markdown) == [Span("# Title", .keyword)])
    #expect(spans("### Sub heading", .markdown) == [Span("### Sub heading", .keyword)])
    #expect(spans("#hashtag is not a heading", .markdown) == [Span("#hashtag is not a heading", .plain)])
    #expect(spans("- item with `code` inside", .markdown) == [
        Span("- ", .punctuation), Span("item with ", .plain), Span("`code`", .string), Span(" inside", .plain),
    ])
    #expect(spans("  * nested", .markdown) == [Span("  ", .plain), Span("* ", .punctuation), Span("nested", .plain)])
    #expect(spans("1. first", .markdown) == [Span("1. ", .punctuation), Span("first", .plain)])
    #expect(spans("> quoted", .markdown) == [Span("> quoted", .comment)])
    #expect(spans("See [Aero](https://example.com/aero) now", .markdown) == [
        Span("See [Aero]", .plain), Span("(https://example.com/aero)", .comment), Span(" now", .plain),
    ])
    #expect(spans("---", .markdown) == [Span("---", .punctuation)])
    #expect(spans("a `tick without end", .markdown) == [Span("a `tick without end", .plain)])
    #expect(spans("plain 2 * 3 words", .markdown) == [Span("plain 2 * 3 words", .plain)])
}

@Test func markdownFencesCarryAcrossLines() {
    let fence = Syntax.tokenize("```swift", language: .markdown)
    #expect(fence.tokens.map(\.kind) == [.punctuation])
    #expect(fence.next != .initial)
    #expect(spans("# not a heading", .markdown, from: fence.next) == [Span("# not a heading", .plain)])
    #expect(spans("let x = `1`", .markdown, from: fence.next) == [Span("let x = `1`", .plain)])
    #expect(next("let x = `1`", .markdown, from: fence.next) == fence.next)
    #expect(spans("```", .markdown, from: fence.next) == [Span("```", .punctuation)])
    #expect(next("```", .markdown, from: fence.next) == .initial)
    #expect(next("~~~", .markdown) != .initial)
    #expect(next("~~~", .markdown, from: next("~~~", .markdown)) == .initial)
}

@Test func markdownFencesCloseOnlyOnTheirOwnMarker() {
    let backticks = next("```swift", .markdown)
    #expect(spans("~~~", .markdown, from: backticks) == [Span("~~~", .plain)])
    #expect(next("~~~", .markdown, from: backticks) == backticks, "tildes do not close a backtick fence")
    #expect(next("``` not a close", .markdown, from: backticks) == backticks, "a closing fence has no info string")
    #expect(next("  ````  ", .markdown, from: backticks) == .initial, "a longer run closes the fence")
    let four = next("````", .markdown)
    #expect(next("```", .markdown, from: four) == four, "three backticks do not close a four-backtick fence")
    #expect(spans("```", .markdown, from: four) == [Span("```", .plain)])
    #expect(next("````", .markdown, from: four) == .initial)
    let tildes = next("~~~~ text", .markdown)
    #expect(next("```", .markdown, from: tildes) == tildes)
    #expect(next("~~~", .markdown, from: tildes) == tildes)
    #expect(next("~~~~~", .markdown, from: tildes) == .initial)
    #expect(next("``` a ` b", .markdown) == .initial, "a backtick info string with a backtick is not a fence")
    #expect(next("``", .markdown) == .initial)
}

@Test func adversarialMarkdownLinesStayLinear() {
    for (fragment, repetitions, suffix) in [
        ("[", 40_000, "]"),
        ("[a](", 20_000, ""),
        ("<http", 20_000, ""),
        ("[a]x", 20_000, "("),
    ] {
        let small = String(repeating: fragment, count: repetitions / 4) + suffix
        let large = String(repeating: fragment, count: repetitions) + suffix
        let baseline = fastestOfThree { Syntax.tokenize(small, language: .markdown).tokens }
        let full = fastestOfThree { Syntax.tokenize(large, language: .markdown).tokens }
        checkCoverage(large, full.result)
        let growth = full.elapsed / baseline.elapsed
        #expect(growth < 9, "4× as many '\(fragment)' fragments took \(growth)× as long")
    }
    #expect(spans("[a] [b](c) [d]", .markdown) == [Span("[a] [b]", .plain), Span("(c)", .comment), Span(" [d]", .plain)])
    #expect(spans("<http://a> <httpx", .markdown) == [Span("<http://a>", .comment), Span(" <httpx", .plain)])
}

@Test func shellLinesTokenize() {
    #expect(spans("#!/bin/sh", .shell) == [Span("#!/bin/sh", .comment)])
    #expect(spans("if [ -z \"$NAME\" ]; then", .shell) == [
        Span("if", .keyword), Span(" ", .plain), Span("[", .punctuation), Span(" -z ", .plain), Span("\"$NAME\"", .string), Span(" ", .plain),
        Span("];", .punctuation), Span(" ", .plain), Span("then", .keyword),
    ])
    #expect(spans("echo 'hi' # trailing", .shell) == [
        Span("echo ", .plain), Span("'hi'", .string), Span(" ", .plain), Span("# trailing", .comment),
    ])
    #expect(spans("export PATH=$HOME/bin:$PATH", .shell) == [
        Span("export", .keyword), Span(" PATH=", .plain), Span("$HOME", .attribute), Span("/bin:", .plain), Span("$PATH", .attribute),
    ])
    #expect(spans("count=42 ; a#b ${X:-1} $1 $@", .shell) == [
        Span("count=", .plain), Span("42", .number), Span(" ", .plain), Span(";", .punctuation), Span(" a#b ", .plain), Span("${X:-1}", .attribute),
        Span(" ", .plain), Span("$1", .attribute), Span(" ", .plain), Span("$@", .attribute),
    ])
    #expect(spans("for f in *.swift; do", .shell) == [
        Span("for", .keyword), Span(" f ", .plain), Span("in", .keyword), Span(" *.swift", .plain), Span(";", .punctuation), Span(" ", .plain),
        Span("do", .keyword),
    ])
    #expect(spans("out=$(ls | wc -l)", .shell) == [
        Span("out=", .plain), Span("$", .attribute), Span("(", .punctuation), Span("ls ", .plain), Span("|", .punctuation), Span(" wc -l", .plain),
        Span(")", .punctuation),
    ])
}

@Test func shellBackslashesEscapeTheNextCharacter() {
    #expect(spans("echo \\\"hello", .shell) == [Span("echo \\\"hello", .plain)])
    #expect(next("echo \\\"hello", .shell) == .initial, "an escaped quote does not open a string")
    #expect(next("echo \\'s", .shell) == .initial)
    #expect(spans("echo a\\ \\#b # note", .shell) == [Span("echo a\\ \\#b ", .plain), Span("# note", .comment)])
    #expect(spans("echo \\$HOME $HOME", .shell) == [Span("echo \\$HOME ", .plain), Span("$HOME", .attribute)])
    #expect(spans("ls \\", .shell) == [Span("ls \\", .plain)])
}

@Test func shellQuotesCarryAcrossLines() {
    let single = next("msg='first", .shell)
    #expect(single != .initial)
    #expect(spans("second \"still\" # single", .shell, from: single) == [Span("second \"still\" # single", .string)])
    #expect(spans("end' # comment", .shell, from: single) == [Span("end'", .string), Span(" ", .plain), Span("# comment", .comment)])
    #expect(next("end' # comment", .shell, from: single) == .initial)
    let double = next("msg=\"first", .shell)
    #expect(double != .initial)
    #expect(double != single)
    #expect(spans("it's \\\" not the end", .shell, from: double) == [Span("it's \\\" not the end", .string)])
    #expect(spans("end\"; echo", .shell, from: double) == [Span("end\"", .string), Span(";", .punctuation), Span(" echo", .plain)])
}

@Test func plainFilesAreOnePlainTokenPerLine() {
    #expect(spans("anything // here \"q\" 12", .plain) == [Span("anything // here \"q\" 12", .plain)])
    #expect(spans("   ", .plain) == [Span("   ", .plain)])
    #expect(next("x", .plain) == .initial)
}

@Test(arguments: Syntax.Language.allCases)
func emptyAndBlankLinesTokenizeForEveryLanguage(_ language: Syntax.Language) {
    #expect(spans("", language) == [])
    #expect(next("", language) == .initial)
    #expect(spans("   ", language) == [Span("   ", .plain)])
    #expect(spans("\t", language) == [Span("\t", .plain)])
}

@Test func unicodeLinesKeepRangesOnCharacterBoundaries() {
    #expect(spans("let café = \"héllo 😀\" // ✓", .swift) == [
        Span("let", .keyword), Span(" café = ", .plain), Span("\"héllo 😀\"", .string), Span(" ", .plain), Span("// ✓", .comment),
    ])
    #expect(spans("~&  '🚀 launch'  %café", .hoon) == [
        Span("~&", .rune), Span("  ", .plain), Span("'🚀 launch'", .string), Span("  ", .plain), Span("%caf", .attribute), Span("é", .plain),
    ])
    #expect(spans("😀😀😀", .swift) == [Span("😀😀😀", .plain)])
    #expect(spans("日本語 = 1", .javascript) == [Span("日本語 = ", .plain), Span("1", .number)])
    #expect(spans("{\"ключ\": \"значение 🎉\"}", .json) == [
        Span("{", .punctuation), Span("\"ключ\"", .attribute), Span(":", .punctuation), Span(" ", .plain), Span("\"значение 🎉\"", .string),
        Span("}", .punctuation),
    ])
    #expect(spans("# Título 🇺🇸", .markdown) == [Span("# Título 🇺🇸", .keyword)])
    #expect(spans("echo \"naïve\" # 👍", .shell) == [Span("echo ", .plain), Span("\"naïve\"", .string), Span(" ", .plain), Span("# 👍", .comment)])
    let mixed = "let x = \"\u{1F600}\" + \"\u{E9}\" // \u{1F468}\u{200D}\u{1F469}"
    for language in Syntax.Language.allCases {
        checkCoverage(mixed, Syntax.tokenize(mixed, language: language).tokens)
    }
}

@Test func veryLongLinesTokenizeCompletely() {
    let code = String(repeating: "let x = 10; ", count: 20_000)
    let tokens = Syntax.tokenize(code, language: .swift).tokens
    checkCoverage(code, tokens)
    #expect(tokens.count == 20_000 * 5)
    #expect(tokens.filter { $0.kind == .number }.count == 20_000)
    let text = "\"" + String(repeating: "é", count: 100_000) + "\""
    let string = Syntax.tokenize(text, language: .javascript).tokens
    checkCoverage(text, string)
    #expect(string == [Syntax.Token(0..<100_002, .string)])
    let hoon = String(repeating: "?:  =(a b)  %yes  %no  ", count: 10_000)
    checkCoverage(hoon, Syntax.tokenize(hoon, language: .hoon).tokens)
}

@Test func tenThousandLinesTokenizeInsideTheTimeBound() {
    let swiftLines = [
        "import AeroKit", "", "/// Loads the thing.", "struct Loader: Sendable {", "    @State private var count: Int = 0x1F",
        "    let text = \"héllo \\(name) 😀\" // trailing", "    func load() async throws -> [Item] {",
        "        guard let url = URL(string: \"https://example.com\") else { return [] }", "        /* block", "           comment */",
        "        return try await client.fetch(url, limit: 1_000)", "    }", "}",
    ]
    let hoonLines = [
        "|%", "+$  card  card:agent:gall", "++  grab", "  |=  [who=@p when=@da text=tape]", "  ^-  (list card)",
        "  ::  emit a fact to every subscriber", "  ?~  text  ~", "  =/  msg=@t  (crip text)", "  :~  [%give %fact ~[/updates] %seer-update !>([%note who when msg])]",
        "  ==", "--",
    ]
    let swift = (0..<10_000).map { swiftLines[$0 % swiftLines.count] }
    let hoon = (0..<10_000).map { hoonLines[$0 % hoonLines.count] }
    let clock = ContinuousClock()
    var swiftTokens: [[Syntax.Token]] = []
    let swiftTime = clock.measure { swiftTokens = Syntax.tokenize(lines: swift, language: .swift) }
    var hoonTokens: [[Syntax.Token]] = []
    let hoonTime = clock.measure { hoonTokens = Syntax.tokenize(lines: hoon, language: .hoon) }
    #expect(swiftTokens.count == 10_000)
    #expect(hoonTokens.count == 10_000)
    #expect(swiftTokens[1].isEmpty)
    #expect(swiftTokens[3].first?.kind == .keyword)
    #expect(swiftTokens[9] == [Syntax.Token(0..<swiftLines[9].utf16.count, .comment)], "the block comment carries into the next line")
    #expect(swiftTokens[10].first?.kind == .plain, "the block comment closes before the return")
    #expect(hoonTokens[2].map(\.kind) == [.rune, .plain, .type])
    for (line, tokens) in zip(swift, swiftTokens) {
        #expect((tokens.last?.range.upperBound ?? 0) == line.utf16.count)
    }
    #if DEBUG
    let bound = Duration.seconds(5)
    #else
    let bound = Duration.seconds(1)
    #endif
    #expect(swiftTime < bound, "10k Swift lines took \(swiftTime)")
    #expect(hoonTime < bound, "10k Hoon lines took \(hoonTime)")
}

@Test func lineConvenienceCarriesStateThroughTheWholeFile() {
    let lines = ["let a = \"\"\"", "text", "\"\"\"", "/* c", "*/ let b = 1"]
    let tokens = Syntax.tokenize(lines: lines, language: .swift)
    #expect(tokens.map { $0.map(\.kind) } == [
        [.keyword, .plain, .string], [.string], [.string], [.comment], [.comment, .plain, .keyword, .plain, .number],
    ])
    #expect(Syntax.tokenize(lines: [], language: .swift).isEmpty)
    #expect(Syntax.Token(0..<3, .keyword).slice("let x") == "let")
    #expect(Syntax.Token(2..<9, .plain).slice("ab") == "")
}
