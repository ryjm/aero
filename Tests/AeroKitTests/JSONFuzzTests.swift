import Foundation
import FuzzSupport
import Testing
@testable import AeroKit

@Suite(.enabled(if: Fuzz.enabled)) struct JSONFuzzTests {
    @Test func valuesSurviveTheWire() {
        let report = Fuzz.run("json-round-trip", cases: 60_000) { random in
            let value = random.json(depth: 5)
            let text = value.jsonText()
            let parsed = try JSONValue.parse(Data(text.utf8))
            try checkEqual(parsed, value, "parsed value")
            try checkEqual(Array(parsed.jsonText().utf8), Array(text.utf8), "canonical text")
            if text.unicodeScalars.contains("\u{FEFF}") { return }
            let foreign = try JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed)
            try check(agrees(value, foreign), "Foundation reads \(text) as \(foreign)")
        }
        #expect(report.failures.isEmpty)
    }

    @Test func mutatedTextParsesTheWayFoundationDoes() {
        let report = Fuzz.run("json-differential", cases: 120_000) { random in
            let bytes = random.mutated(Array(random.json(depth: 3).jsonText().utf8), tokens: jsonTokens)
            let mine = try? JSONValue.parse(Data(bytes))
            guard let text = String(data: Data(bytes), encoding: .utf8), !text.utf8.contains(0),
                  !bytes.contains(Array("\u{FEFF}".utf8)) else { return }
            let foreign = try? JSONSerialization.jsonObject(with: Data(bytes), options: .fragmentsAllowed)
            guard let mine else {
                try check(foreign == nil || isDeliberatelyRejected(text), "only Foundation accepts \(text)")
                return
            }
            guard let foreign else {
                try check(hasLongNumber(text), "only JSONValue accepts \(text)")
                return
            }
            try check(repeatsAKey(text) || agrees(mine, foreign), "\(text) reads as \(mine) here and \(foreign) in Foundation")
        }
        #expect(report.failures.isEmpty)
    }

    @Test func keysAreTheirBytes() {
        let report = Fuzz.run("json-keys", cases: 40_000) { random in
            var fields = JSONObject(), model: [[UInt8]: JSONValue] = [:]
            for step in 0..<(1 + random.below(16)) {
                let key = (0..<(1 + random.below(2))).map { _ in random.pick(lookAlikes) }.joined()
                let value = random.oneIn(4) ? nil : JSONValue.int(Int64(step))
                fields[key] = value
                model[Array(key.utf8)] = value
                try checkEqual(fields[key], value, "field \(key.debugDescription)")
            }
            try checkEqual(fields.count, model.count, "count")
            for (key, value) in fields { try checkEqual(value, model[Array(key.utf8)], "field \(key.debugDescription)") }
            let text = JSONValue.object(fields).jsonText()
            let parsed = try JSONValue.parse(Data(text.utf8))
            try checkEqual(parsed, .object(fields), text)
            try checkEqual(parsed.hashValue, JSONValue.object(fields).hashValue, "hash of \(text)")
            let foreign = try JSONSerialization.jsonObject(with: Data(text.utf8))
            try check(agrees(parsed, foreign), "Foundation reads \(text) as \(foreign)")
        }
        #expect(report.failures.isEmpty)
    }

    @Test func stringsAreEscapedOneScalarAtATime() {
        let report = Fuzz.run("json-strings", cases: 80_000) { random in
            let text = random.text(upTo: 60, alphabet: random.oneIn(2) ? controls : FuzzRandom.awkward)
            let want = "\"" + text.unicodeScalars.map(escaped).joined() + "\""
            try checkEqual(Array(JSONValue.string(text).utf8()), Array(want.utf8), "bytes")
            try checkEqual(Array(JSONValue.object([text: .null]).jsonText().utf8), Array("{\(want):null}".utf8), "key")
        }
        #expect(report.failures.isEmpty)
    }

    @Test func nestingNeverOverflowsTheStack() {
        let report = Fuzz.run("json-nesting", cases: 200) { random in
            let depth = 1 << (4 + random.below(16))
            let (open, close) = random.pick([("[", "]"), ("{\"a\":", "}"), ("[[{\"b\":[", "]}]]")])
            let ends = random.oneIn(2)
            let text = String(repeating: open, count: depth) + "1" + (ends ? String(repeating: close, count: depth) : "")
            guard let value = try? JSONValue.parse(Data(text.utf8)) else { return }
            try check(ends, "accepted an unterminated value")
            try checkEqual(value.jsonText().utf8.count, text.utf8.count, "re-encoded length")
            try checkEqual(value.hashValue, value.hashValue, "hash")
        }
        #expect(report.failures.isEmpty)
    }
}

private let lookAlikes = ["", "e", "\u{301}", "\u{E9}", "e\u{301}", "\u{212A}", "K", ";", "\u{37E}", "\u{1E69}", "s\u{323}\u{307}", "s\u{307}\u{323}"]

private let controls = (UInt8(0)..<0x20).map { String(Unicode.Scalar($0)) } + ["\"", "\\", "\u{7F}", "é", "漢"]

private func escaped(_ scalar: Unicode.Scalar) -> String {
    switch scalar {
    case "\"": "\\\""
    case "\\": "\\\\"
    case "\n": "\\n"
    case "\r": "\\r"
    case "\t": "\\t"
    case "\0"..<" ": String(format: "\\u%04x", scalar.value)
    default: String(scalar)
    }
}

private let jsonTokens = ["\\u0000", "\\ud83d\\ude00", "\\ud83d", "\\udc00", "1e999", "-0", "00", "1.", ".5", "1E+2", "9223372036854775808", "-9223372036854775808", ",", ",,", "]", "}", "[", "{\"\":", "null", "true", "nul", "+1", "\t", "\u{0B}", "\u{A0}", "/*", "NaN"]

/// `JSONValue` refuses integers outside `Int64`, lone surrogates, trailing commas and `NaN`; Foundation reads them all.
private func isDeliberatelyRejected(_ text: String) -> Bool {
    let compact = String(String.UnicodeScalarView(text.unicodeScalars.filter { !" \n\r\t".unicodeScalars.contains($0) }))
    return ["\\u", ",]", ",}", "NaN"].contains { compact.utf8.contains(Array($0.utf8)) } || hasLongNumber(text)
}

/// `Double` rounds a long or tiny decimal that Foundation refuses, and neither reads an integer past `Int64`.
private func hasLongNumber(_ text: String) -> Bool {
    text.split { !"0123456789+-.eE".contains($0) }.contains { $0.utf8.count >= 5 && $0.contains { $0.isNumber } }
}

private func repeatsAKey(_ text: String) -> Bool {
    let keys = Array(text.utf8).split(separator: UInt8(ascii: "\""), omittingEmptySubsequences: false)
    return Set(keys).count < keys.count
}

private func agrees(_ mine: JSONValue, _ foreign: Any) -> Bool {
    switch mine {
    case .null: return foreign is NSNull
    case let .bool(value): return (foreign as? Bool) == value
    case let .int(value): return (foreign as? NSNumber)?.int64Value == value
    case let .double(value):
        guard let other = (foreign as? NSNumber)?.doubleValue else { return false }
        return other == value || abs(other - value) <= abs(value) * 1e-12 || abs(value) < 1e-290
    case let .string(value): return (foreign as? String).map { $0.utf8.elementsEqual(value.utf8) } ?? false
    case let .array(values):
        guard let others = foreign as? [Any], others.count == values.count else { return false }
        return zip(values, others).allSatisfy(agrees)
    case let .object(fields):
        #if canImport(Darwin)
        let others = foreign as? NSDictionary
        #else
        guard Set(fields.keys).count == fields.count else { return true }
        let others = foreign as? [String: Any]
        #endif
        guard let others, others.count == fields.count else { return false }
        return fields.allSatisfy { key, value in others[key].map { agrees(value, $0) } ?? false }
    }
}
