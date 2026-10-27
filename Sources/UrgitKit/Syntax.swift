import Foundation

public enum Syntax {
    public enum Language: String, Hashable, Sendable, CaseIterable {
        case swift
        case hoon
        case javascript
        case json
        case markdown
        case shell
        case plain

        public init(fileName: String) {
            guard let dot = fileName.lastIndex(of: "."), dot != fileName.startIndex else {
                self = .plain
                return
            }
            switch fileName[fileName.index(after: dot)...].lowercased() {
            case "swift": self = .swift
            case "hoon": self = .hoon
            case "js", "jsx", "ts", "tsx", "mjs", "cjs": self = .javascript
            case "json": self = .json
            case "md", "markdown": self = .markdown
            case "sh", "bash", "zsh": self = .shell
            default: self = .plain
            }
        }

        public init(_ path: FilePath) {
            self.init(fileName: path.name)
        }
    }

    public enum Kind: String, Hashable, Sendable, CaseIterable {
        case keyword
        case type
        case string
        case comment
        case number
        case attribute
        case rune
        case punctuation
        case plain
    }

    public struct Token: Hashable, Sendable {
        public let range: Range<Int>
        public let kind: Kind

        public init(_ range: Range<Int>, _ kind: Kind) {
            self.range = range
            self.kind = kind
        }

        public func slice(_ line: String) -> Substring {
            let utf16 = line.utf16
            guard let lower = utf16.index(utf16.startIndex, offsetBy: range.lowerBound, limitedBy: utf16.endIndex),
                  let upper = utf16.index(utf16.startIndex, offsetBy: range.upperBound, limitedBy: utf16.endIndex),
                  lower <= upper
            else {
                return ""
            }
            return line[lower..<upper]
        }
    }

    public struct State: Hashable, Sendable {
        enum Quote: Hashable, Sendable {
            case double(hashes: Int)
            case single
            case backtick
        }

        enum Mode: Hashable, Sendable {
            case code
            case comment(depth: Int)
            case text(Quote)
            case fence(marker: UInt8, length: Int)
        }

        var mode: Mode

        public static let initial = State(mode: .code)
    }

    public struct Line: Hashable, Sendable {
        public let tokens: [Token]
        public let next: State
    }

    public static func tokenize(_ line: String, language: Language, state: State = .initial) -> Line {
        var copy = line
        return copy.withUTF8 { bytes in
            var scanner = Scanner(bytes: bytes)
            var mode = state.mode
            scanner.scan(language, mode: &mode)
            return Line(tokens: scanner.utf16Tokens(), next: State(mode: mode))
        }
    }

    public static func tokenize(lines: [String], language: Language) -> [[Token]] {
        var state = State.initial
        var result: [[Token]] = []
        result.reserveCapacity(lines.count)
        for line in lines {
            let scanned = tokenize(line, language: language, state: state)
            result.append(scanned.tokens)
            state = scanned.next
        }
        return result
    }
}

private struct Lookahead {
    var from = Int.max
    var found: Int?
}

private struct ByteToken {
    var start: Int
    var end: Int
    let kind: Syntax.Kind
}

private enum Byte {
    static let space = UInt8(ascii: " ")
    static let tab = UInt8(ascii: "\t")
    static let quote = UInt8(ascii: "\"")
    static let apostrophe = UInt8(ascii: "'")
    static let backtick = UInt8(ascii: "`")
    static let backslash = UInt8(ascii: "\\")
    static let slash = UInt8(ascii: "/")
    static let star = UInt8(ascii: "*")
    static let hash = UInt8(ascii: "#")
    static let at = UInt8(ascii: "@")
    static let dollar = UInt8(ascii: "$")
    static let percent = UInt8(ascii: "%")
    static let sig = UInt8(ascii: "~")
    static let colon = UInt8(ascii: ":")
    static let dot = UInt8(ascii: ".")
    static let dash = UInt8(ascii: "-")
    static let plus = UInt8(ascii: "+")
    static let equals = UInt8(ascii: "=")
    static let underscore = UInt8(ascii: "_")
    static let open = UInt8(ascii: "(")
    static let close = UInt8(ascii: ")")
    static let openSquare = UInt8(ascii: "[")
    static let closeSquare = UInt8(ascii: "]")
    static let openBrace = UInt8(ascii: "{")
    static let closeBrace = UInt8(ascii: "}")
    static let less = UInt8(ascii: "<")
    static let greater = UInt8(ascii: ">")
    static let bang = UInt8(ascii: "!")

    static func isSpace(_ b: UInt8) -> Bool { b == space || b == tab }
    static func isDigit(_ b: UInt8) -> Bool { b >= 0x30 && b <= 0x39 }
    static func isUpper(_ b: UInt8) -> Bool { b >= 0x41 && b <= 0x5A }
    static func isLower(_ b: UInt8) -> Bool { b >= 0x61 && b <= 0x7A }
    static func isAlpha(_ b: UInt8) -> Bool { isUpper(b) || isLower(b) }
    static func isAlnum(_ b: UInt8) -> Bool { isAlpha(b) || isDigit(b) }
    static func isWordStart(_ b: UInt8) -> Bool { isAlpha(b) || b == underscore || b >= 0x80 }
    static func isWord(_ b: UInt8) -> Bool { isWordStart(b) || isDigit(b) }
    static func isUTF16Lead(_ b: UInt8) -> Bool { b & 0xC0 != 0x80 }
}

private enum Words {
    static let swiftKeywords: Set<String> = [
        "associatedtype", "class", "deinit", "enum", "extension", "fileprivate", "func", "import", "init", "inout", "internal", "let", "open",
        "operator", "private", "precedencegroup", "protocol", "public", "rethrows", "static", "struct", "subscript", "typealias", "var", "break",
        "case", "catch", "continue", "default", "defer", "do", "else", "fallthrough", "for", "guard", "if", "in", "repeat", "return", "throw",
        "switch", "where", "while", "Any", "as", "await", "false", "is", "nil", "self", "Self", "super", "throws", "true", "try", "async",
        "some", "any", "actor", "nonisolated", "isolated", "consuming", "borrowing", "macro", "package", "mutating", "nonmutating", "override",
        "final", "lazy", "weak", "unowned", "required", "convenience", "dynamic", "optional", "indirect", "infix", "prefix", "postfix", "get",
        "set", "willSet", "didSet", "each", "sending",
    ]

    static let javascriptKeywords: Set<String> = [
        "const", "let", "var", "function", "return", "if", "else", "for", "while", "do", "switch", "case", "break", "continue", "new", "delete",
        "typeof", "instanceof", "void", "in", "of", "class", "extends", "super", "this", "import", "export", "from", "default", "async",
        "await", "yield", "try", "catch", "finally", "throw", "null", "undefined", "true", "false", "static", "get", "set", "interface",
        "type", "enum", "implements", "declare", "namespace", "readonly", "public", "private", "protected", "abstract", "as", "satisfies",
        "keyof", "with", "debugger", "module", "require", "constructor", "override", "infer", "is", "asserts",
    ]

    static let javascriptTypes: Set<String> = ["number", "string", "boolean", "any", "void", "never", "unknown", "object", "symbol", "bigint"]

    static let shellKeywords: Set<String> = [
        "if", "then", "else", "elif", "fi", "for", "in", "do", "done", "while", "until", "case", "esac", "function", "select", "time", "return",
        "exit", "break", "continue", "local", "export", "readonly", "declare", "typeset", "unset", "shift", "source", "set", "trap", "eval",
        "exec",
    ]

    static let jsonKeywords: Set<String> = ["true", "false", "null"]

    static let hoonRuneStarts: Set<UInt8> = Set("|$%:./^~;=?!+-&*<>".utf8)
    static let hoonRuneFollowers: Set<UInt8> = Set("|$%:./^~;=?!+-&*<>@_,#".utf8)
    static let hoonRuneBefore: Set<UInt8> = Set(" \t([{".utf8)
    static let hoonRuneAfter: Set<UInt8> = Set(" \t()[]".utf8)
    static let shellCommentBefore: Set<UInt8> = Set(" \t;|&(".utf8)
    static let shellBreakers: Set<UInt8> = Set(" \t\"'$#;|&(){}[]<>`=".utf8)
}

private struct Scanner {
    let bytes: UnsafeBufferPointer<UInt8>
    var index = 0
    var tokens: [ByteToken] = []
    var closeSquare = Lookahead()
    var closeParen = Lookahead()
    var closeAngle = Lookahead()
    var backtick = Lookahead()

    init(bytes: UnsafeBufferPointer<UInt8>) {
        self.bytes = bytes
    }

    var count: Int { bytes.count }
    var atEnd: Bool { index >= bytes.count }

    func byte(_ at: Int) -> UInt8? {
        at >= 0 && at < bytes.count ? bytes[at] : nil
    }

    func has(_ ascii: StaticString, at position: Int) -> Bool {
        let length = ascii.utf8CodeUnitCount
        guard position >= 0, position + length <= bytes.count else { return false }
        let start = ascii.utf8Start
        for offset in 0..<length where bytes[position + offset] != start[offset] {
            return false
        }
        return true
    }

    func has(_ pattern: [UInt8], at position: Int) -> Bool {
        guard position >= 0, position + pattern.count <= bytes.count else { return false }
        for (offset, unit) in pattern.enumerated() where bytes[position + offset] != unit {
            return false
        }
        return true
    }

    mutating func emit(_ start: Int, _ end: Int, _ kind: Syntax.Kind) {
        guard end > start else { return }
        if var last = tokens.last, last.kind == kind, last.end == start {
            last.end = end
            tokens[tokens.count - 1] = last
        } else {
            tokens.append(ByteToken(start: start, end: end, kind: kind))
        }
    }

    mutating func emit(from start: Int, _ kind: Syntax.Kind) {
        emit(start, index, kind)
    }

    mutating func emitRest(_ kind: Syntax.Kind) {
        emit(index, count, kind)
        index = count
    }

    mutating func emitOne(_ kind: Syntax.Kind) {
        emit(index, index + 1, kind)
        index += 1
    }

    mutating func skipSpaces() -> Bool {
        let start = index
        while index < count, Byte.isSpace(bytes[index]) { index += 1 }
        emit(from: start, .plain)
        return index > start
    }

    mutating func skip(while predicate: (UInt8) -> Bool) {
        while index < count, predicate(bytes[index]) { index += 1 }
    }

    func word(_ start: Int, _ end: Int) -> String? {
        guard end - start <= 24 else { return nil }
        return String(decoding: UnsafeBufferPointer(rebasing: bytes[start..<end]), as: UTF8.self)
    }

    func escapeLength(at position: Int, hashes: Int?) -> Int? {
        guard let hashes, bytes[position] == Byte.backslash, self.hashes(at: position + 1) >= hashes else { return nil }
        return min(count - position, 2 + hashes)
    }

    mutating func scanQuoted(_ quote: UInt8, escape: Int?, closingHashes: Int = 0) {
        index += 1
        while index < count {
            let b = bytes[index]
            if let length = escapeLength(at: index, hashes: escape) {
                index += length
                continue
            }
            if b == quote, closingHashes == 0 || hashes(at: index + 1) >= closingHashes {
                index += 1 + closingHashes
                return
            }
            index += 1
        }
    }

    func hashes(at position: Int) -> Int {
        var length = 0
        while position + length < count, bytes[position + length] == Byte.hash { length += 1 }
        return length
    }

    mutating func scanUntil(_ terminator: [UInt8], escape: Int?, from start: Int) -> Bool {
        while index < count {
            if let length = escapeLength(at: index, hashes: escape) {
                index += length
                continue
            }
            if has(terminator, at: index) {
                index += terminator.count
                emit(from: start, .string)
                return true
            }
            index += 1
        }
        emit(from: start, .string)
        return false
    }

    mutating func scanBlockComment(from start: Int, depth: inout Int, nesting: Bool) -> Bool {
        while index < count {
            if has("*/", at: index) {
                depth -= 1
                index += 2
                if depth == 0 {
                    emit(from: start, .comment)
                    return true
                }
                continue
            }
            if nesting, has("/*", at: index) {
                depth += 1
                index += 2
                continue
            }
            index += 1
        }
        emit(from: start, .comment)
        return false
    }

    mutating func scanNumber() {
        let start = index
        let hex = has("0x", at: index) || has("0X", at: index)
        index += 1
        while index < count {
            let b = bytes[index]
            if Byte.isWord(b) {
                index += 1
            } else if b == Byte.dot, let next = byte(index + 1), Byte.isDigit(next) {
                index += 1
            } else if !hex, b == Byte.plus || b == Byte.dash, let previous = byte(index - 1), previous == UInt8(ascii: "e") || previous == UInt8(ascii: "E") {
                index += 1
            } else {
                break
            }
        }
        emit(from: start, .number)
    }

    mutating func scanWord() -> Range<Int> {
        let start = index
        skip(while: Byte.isWord)
        return start..<index
    }

    mutating func scan(_ language: Syntax.Language, mode: inout Syntax.State.Mode) {
        guard count > 0 else { return }
        if language == .markdown {
            markdown(&mode)
            return
        }
        resume(language, mode: &mode)
        guard mode == .code else { return }
        switch language {
        case .swift: swift(&mode)
        case .hoon: hoon(&mode)
        case .javascript: javascript(&mode)
        case .json: json()
        case .shell: shell(&mode)
        case .plain, .markdown: emitRest(.plain)
        }
    }

    private mutating func resume(_ language: Syntax.Language, mode: inout Syntax.State.Mode) {
        switch (language, mode) {
        case (_, .code):
            return
        case let (.swift, .comment(depth)):
            closeComment(depth: depth, nesting: true, mode: &mode)
        case let (.javascript, .comment(depth)):
            closeComment(depth: depth, nesting: false, mode: &mode)
        case let (.swift, .text(.double(hashes))):
            let terminator = Array("\"\"\"".utf8) + Array(repeating: Byte.hash, count: hashes)
            if scanUntil(terminator, escape: hashes, from: 0) { mode = .code }
        case (.javascript, .text(.backtick)):
            if scanUntil([Byte.backtick], escape: 0, from: 0) { mode = .code }
        case (.hoon, .text(.single)):
            if scanUntil(Array("'''".utf8), escape: nil, from: 0) { mode = .code }
        case (.hoon, .text(.double)):
            if scanUntil(Array("\"\"\"".utf8), escape: nil, from: 0) { mode = .code }
        case (.shell, .text(.single)):
            if scanUntil([Byte.apostrophe], escape: nil, from: 0) { mode = .code }
        case (.shell, .text(.double)):
            if scanUntil([Byte.quote], escape: 0, from: 0) { mode = .code }
        default:
            mode = .code
        }
    }

    private mutating func closeComment(depth: Int, nesting: Bool, mode: inout Syntax.State.Mode) {
        var remaining = depth
        if scanBlockComment(from: 0, depth: &remaining, nesting: nesting) {
            mode = .code
        } else {
            mode = .comment(depth: remaining)
        }
    }

    private mutating func swift(_ mode: inout Syntax.State.Mode) {
        while index < count {
            if skipSpaces() { continue }
            let b = bytes[index]
            let next = byte(index + 1)
            if b == Byte.slash, next == Byte.slash {
                emitRest(.comment)
            } else if b == Byte.slash, next == Byte.star {
                let start = index
                index += 2
                var depth = 1
                if !scanBlockComment(from: start, depth: &depth, nesting: true) {
                    mode = .comment(depth: depth)
                }
            } else if has("\"\"\"", at: index) {
                let start = index
                index += 3
                if !scanUntil(Array("\"\"\"".utf8), escape: 0, from: start) {
                    mode = .text(.double(hashes: 0))
                }
            } else if b == Byte.quote {
                let start = index
                scanQuoted(Byte.quote, escape: 0)
                emit(from: start, .string)
            } else if b == Byte.hash {
                swiftHash(&mode)
            } else if b == Byte.at {
                let start = index
                index += 1
                skip(while: Byte.isWord)
                emit(from: start, .attribute)
            } else if b == Byte.backtick {
                let start = index
                index += 1
                skip(while: { $0 != Byte.backtick })
                if index < count { index += 1 }
                emit(from: start, .plain)
            } else if b == Byte.dollar, let next, Byte.isDigit(next) {
                let start = index
                index += 1
                skip(while: Byte.isDigit)
                emit(from: start, .plain)
            } else if Byte.isWordStart(b) {
                let range = scanWord()
                if let text = word(range.lowerBound, range.upperBound), Words.swiftKeywords.contains(text) {
                    emit(range.lowerBound, range.upperBound, .keyword)
                } else {
                    emit(range.lowerBound, range.upperBound, Byte.isUpper(b) ? .type : .plain)
                }
            } else if Byte.isDigit(b) {
                scanNumber()
            } else {
                emitOne(Self.isCPunctuation(b) ? .punctuation : .plain)
            }
        }
    }

    private mutating func swiftHash(_ mode: inout Syntax.State.Mode) {
        let start = index
        let hashes = hashes(at: index)
        let after = index + hashes
        if has("\"\"\"", at: after) {
            index = after + 3
            let terminator = Array("\"\"\"".utf8) + Array(repeating: Byte.hash, count: hashes)
            if !scanUntil(terminator, escape: hashes, from: start) {
                mode = .text(.double(hashes: hashes))
            }
        } else if byte(after) == Byte.quote {
            index = after
            scanQuoted(Byte.quote, escape: hashes, closingHashes: hashes)
            emit(from: start, .string)
        } else if let next = byte(after), hashes == 1, Byte.isWordStart(next) {
            index = after
            skip(while: Byte.isWord)
            emit(from: start, .attribute)
        } else {
            index = after
            emit(from: start, .plain)
        }
    }

    private mutating func javascript(_ mode: inout Syntax.State.Mode) {
        while index < count {
            if skipSpaces() { continue }
            let b = bytes[index]
            let next = byte(index + 1)
            if b == Byte.slash, next == Byte.slash {
                emitRest(.comment)
            } else if b == Byte.slash, next == Byte.star {
                let start = index
                index += 2
                var depth = 1
                if !scanBlockComment(from: start, depth: &depth, nesting: false) {
                    mode = .comment(depth: 1)
                }
            } else if b == Byte.quote || b == Byte.apostrophe {
                let start = index
                scanQuoted(b, escape: 0)
                emit(from: start, .string)
            } else if b == Byte.backtick {
                let start = index
                index += 1
                if !scanUntil([Byte.backtick], escape: 0, from: start) {
                    mode = .text(.backtick)
                }
            } else if b == Byte.at, let next, Byte.isWordStart(next) {
                let start = index
                index += 1
                skip(while: Byte.isWord)
                emit(from: start, .attribute)
            } else if Byte.isWordStart(b) {
                let range = scanWord()
                let text = word(range.lowerBound, range.upperBound)
                if let text, Words.javascriptKeywords.contains(text) {
                    emit(range.lowerBound, range.upperBound, .keyword)
                } else if let text, Words.javascriptTypes.contains(text) {
                    emit(range.lowerBound, range.upperBound, .type)
                } else {
                    emit(range.lowerBound, range.upperBound, Byte.isUpper(b) ? .type : .plain)
                }
            } else if Byte.isDigit(b) {
                scanNumber()
            } else {
                emitOne(Self.isCPunctuation(b) ? .punctuation : .plain)
            }
        }
    }

    private mutating func json() {
        while index < count {
            if skipSpaces() { continue }
            let b = bytes[index]
            if b == Byte.quote {
                let start = index
                scanQuoted(Byte.quote, escape: 0)
                var look = index
                while look < count, Byte.isSpace(bytes[look]) { look += 1 }
                emit(from: start, byte(look) == Byte.colon ? .attribute : .string)
            } else if Byte.isDigit(b) || (b == Byte.dash && byte(index + 1).map(Byte.isDigit) == true) {
                let start = index
                index += 1
                skip(while: { Byte.isAlnum($0) || $0 == Byte.dot || $0 == Byte.plus || $0 == Byte.dash })
                emit(from: start, .number)
            } else if Byte.isWordStart(b) {
                let range = scanWord()
                if let text = word(range.lowerBound, range.upperBound), Words.jsonKeywords.contains(text) {
                    emit(range.lowerBound, range.upperBound, .keyword)
                } else {
                    emit(range.lowerBound, range.upperBound, .plain)
                }
            } else {
                emitOne(Self.isJSONPunctuation(b) ? .punctuation : .plain)
            }
        }
    }

    private mutating func shell(_ mode: inout Syntax.State.Mode) {
        while index < count {
            if skipSpaces() { continue }
            let b = bytes[index]
            let previous = byte(index - 1)
            if b == Byte.hash, previous == nil || Words.shellCommentBefore.contains(previous ?? 0) {
                emitRest(.comment)
            } else if b == Byte.apostrophe {
                let start = index
                index += 1
                if !scanUntil([Byte.apostrophe], escape: nil, from: start) {
                    mode = .text(.single)
                }
            } else if b == Byte.quote {
                let start = index
                index += 1
                if !scanUntil([Byte.quote], escape: 0, from: start) {
                    mode = .text(.double(hashes: 0))
                }
            } else if b == Byte.backtick {
                let start = index
                scanQuoted(Byte.backtick, escape: 0)
                emit(from: start, .string)
            } else if b == Byte.dollar {
                shellVariable()
            } else if Words.shellBreakers.contains(b) {
                emitOne(Self.isShellPunctuation(b) ? .punctuation : .plain)
            } else {
                let start = index
                shellWord()
                let text = word(start, index)
                if let text, Words.shellKeywords.contains(text) {
                    emit(from: start, .keyword)
                } else if bytes[start..<index].allSatisfy(Byte.isDigit) {
                    emit(from: start, .number)
                } else {
                    emit(from: start, .plain)
                }
            }
        }
    }

    private mutating func shellWord() {
        while index < count {
            let b = bytes[index]
            if b == Byte.backslash {
                index = min(count, index + 2)
            } else if Words.shellBreakers.contains(b) {
                return
            } else {
                index += 1
            }
        }
    }

    private mutating func shellVariable() {
        let start = index
        index += 1
        guard let next = byte(index) else {
            emit(from: start, .attribute)
            return
        }
        if next == Byte.openBrace {
            skip(while: { $0 != Byte.closeBrace })
            if index < count { index += 1 }
        } else if Byte.isWordStart(next) {
            skip(while: Byte.isWord)
        } else if next != Byte.open, !Byte.isSpace(next) {
            index += 1
        }
        emit(from: start, .attribute)
    }

    private mutating func hoon(_ mode: inout Syntax.State.Mode) {
        var armNamePending = false
        while index < count {
            if skipSpaces() { continue }
            let b = bytes[index]
            let next = byte(index + 1)
            let wasPending = armNamePending
            armNamePending = false
            if has("::", at: index) {
                emitRest(.comment)
            } else if has("'''", at: index) {
                let start = index
                index += 3
                if !scanUntil(Array("'''".utf8), escape: nil, from: start) {
                    mode = .text(.single)
                }
            } else if has("\"\"\"", at: index) {
                let start = index
                index += 3
                if !scanUntil(Array("\"\"\"".utf8), escape: nil, from: start) {
                    mode = .text(.double(hashes: 0))
                }
            } else if b == Byte.apostrophe || b == Byte.quote {
                let start = index
                scanQuoted(b, escape: 0)
                emit(from: start, .string)
            } else if b == Byte.percent, let next, Byte.isLower(next) || Byte.isDigit(next) {
                let start = index
                index += 1
                skip(while: { Byte.isLower($0) || Byte.isDigit($0) || $0 == Byte.dash })
                emit(from: start, .attribute)
            } else if b == Byte.at {
                let start = index
                index += 1
                skip(while: Byte.isAlnum)
                emit(from: start, .type)
            } else if b == Byte.sig, let next, Byte.isDigit(next) {
                index += 1
                scanHoonNumber(from: index - 1)
            } else if b == Byte.sig, let next, Byte.isLower(next) {
                let start = index
                index += 1
                skip(while: { Byte.isLower($0) || $0 == Byte.dash })
                emit(from: start, .plain)
            } else if isHoonRune(at: index) {
                let start = index
                index += 2
                emit(from: start, .rune)
                armNamePending = has("++", at: start) || has("+$", at: start) || has("+*", at: start)
            } else if Byte.isWordStart(b) {
                let start = index
                scanHoonName()
                emit(from: start, wasPending ? .type : .plain)
            } else if Byte.isDigit(b) {
                scanHoonNumber(from: index)
            } else {
                emitOne(Self.isHoonPunctuation(b) ? .punctuation : .plain)
            }
        }
    }

    private func isHoonRune(at position: Int) -> Bool {
        guard let first = byte(position), let second = byte(position + 1),
              Words.hoonRuneStarts.contains(first), Words.hoonRuneFollowers.contains(second)
        else {
            return false
        }
        if let before = byte(position - 1), !Words.hoonRuneBefore.contains(before) { return false }
        if let after = byte(position + 2), !Words.hoonRuneAfter.contains(after) { return false }
        return true
    }

    private mutating func scanHoonName() {
        while index < count {
            let b = bytes[index]
            if Byte.isAlnum(b) || b == Byte.dash || b == Byte.underscore || b >= 0x80 {
                index += 1
            } else if b == Byte.dot || b == Byte.colon, let next = byte(index + 1), Byte.isWordStart(next) || Byte.isDigit(next) {
                index += 1
            } else {
                break
            }
        }
    }

    private mutating func scanHoonNumber(from start: Int) {
        index += 1
        while index < count {
            let b = bytes[index]
            if Byte.isAlnum(b) {
                index += 1
            } else if b == Byte.dot {
                var look = index
                while look < count, bytes[look] == Byte.dot { look += 1 }
                guard look - index <= 2, let after = byte(look), Byte.isAlnum(after) else { break }
                index = look
            } else {
                break
            }
        }
        emit(from: start, .number)
    }

    private mutating func markdown(_ mode: inout Syntax.State.Mode) {
        var look = 0
        while look < count, Byte.isSpace(bytes[look]) { look += 1 }
        if case let .fence(marker, length) = mode {
            if let run = fence(at: look), run.marker == marker, run.length >= length, (look + run.length..<count).allSatisfy({ Byte.isSpace(bytes[$0]) }) {
                emitRest(.punctuation)
                mode = .code
            } else {
                emitRest(.plain)
            }
            return
        }
        _ = skipSpaces()
        guard index < count else { return }
        let b = bytes[index]
        if let run = fence(at: index), run.marker == Byte.sig || !(index + run.length..<count).contains(where: { bytes[$0] == Byte.backtick }) {
            emitRest(.punctuation)
            mode = .fence(marker: run.marker, length: run.length)
            return
        }
        if b == Byte.hash {
            let hashes = hashes(at: index)
            if hashes <= 6, byte(index + hashes).map(Byte.isSpace) ?? true {
                emitRest(.keyword)
                return
            }
        }
        if b == Byte.greater {
            emitRest(.comment)
            return
        }
        if isMarkdownRule() {
            emitRest(.punctuation)
            return
        }
        if (b == Byte.dash || b == Byte.star || b == Byte.plus), byte(index + 1).map(Byte.isSpace) == true {
            let start = index
            index += 2
            emit(from: start, .punctuation)
        } else if Byte.isDigit(b) {
            var end = index
            while end < count, Byte.isDigit(bytes[end]) { end += 1 }
            if let mark = byte(end), mark == Byte.dot || mark == Byte.close, byte(end + 1).map(Byte.isSpace) == true {
                let start = index
                index = end + 2
                emit(from: start, .punctuation)
            }
        }
        markdownInline()
    }

    private func fence(at position: Int) -> (marker: UInt8, length: Int)? {
        guard let marker = byte(position), marker == Byte.backtick || marker == Byte.sig else { return nil }
        var length = 0
        while position + length < count, bytes[position + length] == marker { length += 1 }
        return length >= 3 ? (marker, length) : nil
    }

    private func isMarkdownRule() -> Bool {
        var marks = 0
        for position in index..<count {
            let b = bytes[position]
            if b == Byte.dash || b == Byte.star || b == Byte.underscore || b == Byte.equals {
                marks += 1
            } else if !Byte.isSpace(b) {
                return false
            }
        }
        return marks >= 3
    }

    private mutating func markdownInline() {
        while index < count {
            let b = bytes[index]
            if b == Byte.backtick, let close = Self.position(of: Byte.backtick, from: index + 1, in: bytes, memo: &backtick) {
                emit(index, close + 1, .string)
                index = close + 1
            } else if b == Byte.openSquare, let close = Self.position(of: Byte.closeSquare, from: index + 1, in: bytes, memo: &closeSquare),
                      byte(close + 1) == Byte.open, let end = Self.position(of: Byte.close, from: close + 2, in: bytes, memo: &closeParen) {
                emit(index, close + 1, .plain)
                emit(close + 1, end + 1, .comment)
                index = end + 1
            } else if b == Byte.less, has("http", at: index + 1),
                      let close = Self.position(of: Byte.greater, from: index + 1, in: bytes, memo: &closeAngle) {
                emit(index, close + 1, .comment)
                index = close + 1
            } else {
                emitOne(.plain)
            }
        }
    }

    private static func position(of unit: UInt8, from start: Int, in bytes: UnsafeBufferPointer<UInt8>, memo: inout Lookahead) -> Int? {
        if memo.from <= start, memo.found.map({ $0 >= start }) ?? true {
            return memo.found
        }
        var look = start
        while look < bytes.count, bytes[look] != unit { look += 1 }
        memo = Lookahead(from: start, found: look < bytes.count ? look : nil)
        return memo.found
    }

    private static func isCPunctuation(_ b: UInt8) -> Bool {
        switch b {
        case Byte.open, Byte.close, Byte.openSquare, Byte.closeSquare, Byte.openBrace, Byte.closeBrace, UInt8(ascii: ","), UInt8(ascii: ";"), Byte.colon:
            true
        default:
            false
        }
    }

    private static func isJSONPunctuation(_ b: UInt8) -> Bool {
        switch b {
        case Byte.openSquare, Byte.closeSquare, Byte.openBrace, Byte.closeBrace, UInt8(ascii: ","), Byte.colon: true
        default: false
        }
    }

    private static func isShellPunctuation(_ b: UInt8) -> Bool {
        switch b {
        case Byte.open, Byte.close, Byte.openSquare, Byte.closeSquare, Byte.openBrace, Byte.closeBrace, UInt8(ascii: ";"), UInt8(ascii: "|"),
             UInt8(ascii: "&"), Byte.less, Byte.greater:
            true
        default:
            false
        }
    }

    private static func isHoonPunctuation(_ b: UInt8) -> Bool {
        switch b {
        case Byte.open, Byte.close, Byte.openSquare, Byte.closeSquare, Byte.openBrace, Byte.closeBrace, UInt8(ascii: ","): true
        default: false
        }
    }

    func utf16Tokens() -> [Syntax.Token] {
        var result: [Syntax.Token] = []
        result.reserveCapacity(tokens.count)
        if !bytes.contains(where: { $0 >= 0x80 }) {
            for token in tokens {
                result.append(Syntax.Token(token.start..<token.end, token.kind))
            }
            return result
        }
        var cursor = 0
        var units = 0
        func advance(to position: Int) -> Int {
            while cursor < position {
                let b = bytes[cursor]
                if Byte.isUTF16Lead(b) { units += b >= 0xF0 ? 2 : 1 }
                cursor += 1
            }
            return units
        }
        for token in tokens {
            let lower = advance(to: token.start)
            let upper = advance(to: token.end)
            result.append(Syntax.Token(lower..<upper, token.kind))
        }
        return result
    }
}
