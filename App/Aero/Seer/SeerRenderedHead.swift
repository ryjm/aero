import Foundation
import AeroKit

/// Reads the small identity-bearing part of Seer's generated HTML, without executing or fetching anything.
/// This is deliberately not an HTML recovery parser: an ambiguous page supplies no proof of a render.
enum SeerRenderedHead {
    private static let invalid = SeerDecodeError(path: "/apps/seer/review", reason: "unrecognized review page")
    private static let whitespace: Set<Character> = [" ", "\n", "\r", "\r\n", "\t", "\u{C}"]
    private static let voidTags: Set<Substring> = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"]
    private static let textTags: Set<Substring> = ["script", "style", "textarea", "title", "iframe", "xmp", "noembed", "noframes"]
    private static let containers: Set<Substring> = ["html", "body", "main", "div"]

    static func read(_ data: Data) throws -> CardKey? {
        guard let html = String(data: data, encoding: .utf8) else { throw invalid }
        var source = html[...]
        var stack: [Substring] = []
        var sectionDepth: Int?
        var empty: Bool?
        var head: CardKey?

        while let open = source.firstIndex(of: "<") {
            source = source[source.index(after: open)...]
            if take("!--", from: &source) {
                guard !source.hasPrefix(">"), !source.hasPrefix("->"), let end = source.range(of: "--"),
                      source[end.upperBound...].first == ">" else { throw invalid }
                source = source[source.index(after: end.upperBound)...]
                continue
            }
            if take("!DOCTYPE html>", from: &source) || take("!doctype html>", from: &source) { continue }
            let closing = take("/", from: &source)
            let tag = name(in: &source)
            guard !tag.isEmpty else { throw invalid }
            if closing {
                spaces(&source)
                guard take(">", from: &source) else { throw invalid }
                if voidTags.contains(tag) { continue }
                guard stack.last == tag else { throw invalid }
                if sectionDepth == stack.count { sectionDepth = nil }
                stack.removeLast()
                continue
            }
            // Do not guess where inert/foreign content or legacy script escapes end.
            if ["template", "noscript", "plaintext", "svg", "math"].contains(tag) { throw invalid }
            var attrs: [Substring: Substring] = [:]
            while !source.isEmpty, source.first != ">", source.first != "/" {
                guard source.first.map(whitespace.contains) == true else { throw invalid }
                spaces(&source)
                if source.first == ">" || source.first == "/" { break }
                let attr = name(in: &source)
                guard !attr.isEmpty else { throw invalid }
                let value: Substring
                if take("=", from: &source) {
                    if let quote = source.first, quote == "\"" || quote == "'" {
                        source.removeFirst()
                        guard let end = source.firstIndex(of: quote) else { throw invalid }
                        value = source[..<end]
                        source = source[source.index(after: end)...]
                    } else {
                        value = source.prefix { !whitespace.contains($0) && $0 != ">" }
                        guard !value.isEmpty, !value.contains(where: { "'\"<=`".contains($0) }) else { throw invalid }
                        source = source[value.endIndex...]
                    }
                } else { value = "" }
                if tag == "article" || tag == "section" {
                    guard attrs.updateValue(value, forKey: attr) == nil else { throw invalid }
                }
            }
            let selfClosing = take("/", from: &source)
            guard take(">", from: &source) else { throw invalid }
            if voidTags.contains(tag) { continue }
            guard !selfClosing else { throw invalid }
            if textTags.contains(tag) {
                let endTag = "</\(tag)"
                guard let close = source.range(of: endTag, options: .caseInsensitive),
                      source[close].utf8.elementsEqual(endTag.utf8),
                      tag != "script" || !source[..<close.lowerBound].contains("<!--") else { throw invalid }
                source = source[close.upperBound...]
                spaces(&source)
                guard take(">", from: &source) else { throw invalid }
                continue
            }
            if tag == "section", attrs["data-review"] != nil {
                guard empty == nil, stack.allSatisfy(containers.contains), let count = attrs["data-remaining"],
                      let first = count.first, count == "0" || ("1"..."9").contains(first),
                      count.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }) else { throw invalid }
                empty = count == "0"
                sectionDepth = stack.count + 1
            }
            if tag == "article", attrs["data-review-card"] != nil {
                guard let sectionDepth, stack[sectionDepth...].allSatisfy({ $0 == "div" }),
                      empty == false, head == nil, let key = attrs["data-key-item"] else { throw invalid }
                let parts = key.split(separator: "|", omittingEmptySubsequences: false)
                guard parts.count == 4, parts[0] == "review", let owner = Ship(String(parts[1])) else { throw invalid }
                head = try CardKey(owner: owner, stack: StackName(String(parts[2])), item: ItemName(String(parts[3])))
            }
            stack.append(tag)
        }
        guard stack.isEmpty, let empty, empty == (head == nil) else { throw invalid }
        return head
    }

    private static func name(in source: inout Substring) -> Substring {
        let name = source.prefix { $0.isASCII && (($0 >= "a" && $0 <= "z") || $0.isNumber || "-_:.".contains($0)) }
        source = source[name.endIndex...]
        return name
    }

    private static func take(_ prefix: String, from source: inout Substring) -> Bool {
        guard source.hasPrefix(prefix) else { return false }
        source.removeFirst(prefix.count)
        return true
    }

    private static func spaces(_ source: inout Substring) { source = source.drop(while: whitespace.contains) }
}
