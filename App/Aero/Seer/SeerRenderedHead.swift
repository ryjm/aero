import Foundation
import AeroKit

/// The text a review render shows for its card, decoded from the page: the article's label (the card
/// title), its origin and box pill, and the prompt and answer as the desk's `body-text`
/// (index.hoon:4749–4778).
struct SeerRenderedText: Equatable, Sendable {
    let title: String
    let origin: String
    let box: String
    let front: String
    let back: String
}

/// Reads the small identity-bearing part of Seer's generated HTML, without executing or fetching anything.
/// This is deliberately not an HTML recovery parser: an ambiguous page supplies no proof of a render.
enum SeerRenderedHead: Equatable, Sendable {
    case empty, missing
    case card(CardKey, SeerRenderedText)

    /// True only when this render is `face` as the learner reads it: the same key, title, origin, box, prompt
    /// and answer. The desk prints the origin as the stack title, followed by ` · ~owner` for a followed stack.
    func shows(_ face: SeerReviewFace) -> Bool {
        let content = face.item.content
        let origin = face.followedOwner.map { "\(face.stackTitle) · \($0.name)" } ?? face.stackTitle
        return self == .card(face.key, SeerRenderedText(title: content.title, origin: origin,
                                                        box: "box \(Self.decimal(face.item.learn.box))",
                                                        front: SeerBody.text(content.front), back: SeerBody.text(content.back)))
    }

    /// An atom as Hoon prints `@ud`: groups of three digits joined by dots (`1.000`).
    static func decimal(_ value: Int) -> String {
        var digits = String(value)
        var groups: [Substring] = []
        while digits.count > 3 {
            groups.insert(digits.suffix(3), at: 0)
            digits.removeLast(3)
        }
        groups.insert(Substring(digits), at: 0)
        return groups.joined(separator: ".")
    }

    private static let invalid = SeerDecodeError(path: "/apps/seer/review", reason: "unrecognized review page")
    // Markup delimiters are ASCII bytes, not Swift Characters (a quote can precede a combining mark).
    private typealias Bytes = Substring.UTF8View
    private static let whitespace: Set<UInt8> = [9, 10, 12, 13, 32]
    private static let voidTags: Set<String> = ["area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr"]
    private static let textTags: Set<String> = ["script", "style", "textarea", "title", "iframe", "xmp", "noembed", "noframes"]
    private static let containers: Set<String> = ["html", "body", "main", "div"]

    static func read(_ data: Data) throws -> Self {
        guard let html = String(data: data, encoding: .utf8) else { throw invalid }
        var source = html[...].utf8
        var stack: [String] = []
        var sectionDepth: Int?
        var empty: Bool?
        var head: Self?
        var card: (key: CardKey, title: String)?
        var cardDepth: Int?
        var front: String?
        var back: String?
        var origin: String?
        var box: String?

        while let open = source.firstIndex(of: UInt8(ascii: "<")) {
            source = source[source.index(after: open)...]
            if take("!--", from: &source) {
                guard !source.starts(with: ">".utf8), !source.starts(with: "->".utf8), let end = find("--", in: source),
                      source[end.upperBound...].first == UInt8(ascii: ">") else { throw invalid }
                source = source[source.index(after: end.upperBound)...]
                continue
            }
            if take("!DOCTYPE html>", from: &source) || take("!doctype html>", from: &source) { continue }
            let closing = take("/", from: &source)
            let tag = String(decoding: name(in: &source), as: UTF8.self)
            guard !tag.isEmpty else { throw invalid }
            if closing {
                spaces(&source)
                guard take(">", from: &source) else { throw invalid }
                if voidTags.contains(tag) { continue }
                guard stack.last == tag else { throw invalid }
                if sectionDepth == stack.count { sectionDepth = nil }
                if cardDepth == stack.count { cardDepth = nil }
                stack.removeLast()
                continue
            }
            // Do not guess where inert/foreign content or legacy script escapes end.
            if ["template", "noscript", "plaintext", "svg", "math", "frameset", "frame"].contains(tag) { throw invalid }
            var attrs: [String: String] = [:]
            while !source.isEmpty, source.first != UInt8(ascii: ">"), source.first != UInt8(ascii: "/") {
                guard source.first.map(whitespace.contains) == true else { throw invalid }
                spaces(&source)
                if source.first == UInt8(ascii: ">") || source.first == UInt8(ascii: "/") { break }
                let attr = name(in: &source)
                guard !attr.isEmpty else { throw invalid }
                let value: Bytes
                if take("=", from: &source) {
                    if let quote = source.first, quote == UInt8(ascii: "\"") || quote == UInt8(ascii: "'") {
                        source = source.dropFirst()
                        guard let end = source.firstIndex(of: quote) else { throw invalid }
                        value = source[..<end]
                        source = source[source.index(after: end)...]
                    } else {
                        value = source.prefix { !whitespace.contains($0) && $0 != UInt8(ascii: ">") }
                        guard !value.isEmpty, !value.contains(where: { "'\"<=`".utf8.contains($0) }) else { throw invalid }
                        source = source[value.endIndex...]
                    }
                } else { value = source.prefix(0) }
                if ((tag == "article" || tag == "section") && attr.starts(with: "data-".utf8))
                    || (tag == "article" && attr.elementsEqual("aria-label".utf8))
                    || (tag == "div" && (sectionDepth == stack.count || cardDepth != nil) && attr.elementsEqual("class".utf8))
                    || (tag == "span" && cardDepth != nil && attr.elementsEqual("class".utf8)) {
                    guard attrs.updateValue(String(decoding: value, as: UTF8.self), forKey: String(decoding: attr, as: UTF8.self)) == nil else { throw invalid }
                }
            }
            let selfClosing = take("/", from: &source)
            guard take(">", from: &source) else { throw invalid }
            if voidTags.contains(tag) { continue }
            guard !selfClosing else { throw invalid }
            if textTags.contains(tag) {
                guard let close = find("</\(tag)", in: source, foldingASCII: true),
                      tag != "script" || find("<!--", in: source[..<close.lowerBound]) == nil else { throw invalid }
                source = source[close.upperBound...]
                spaces(&source)
                guard take(">", from: &source) else { throw invalid }
                continue
            }
            if tag == "div", cardDepth != nil, let part = attrs["class"], part == "review-prompt" || part == "review-answer" {
                // Sail writes each as one escaped text node (index.hoon:4766, 4774); anything else is not this page.
                let content = source.prefix { $0 != UInt8(ascii: "<") }
                guard source[content.endIndex...].starts(with: "</div>".utf8) else { throw invalid }
                let value = try text(content)
                if part == "review-prompt" {
                    guard front == nil else { throw invalid }
                    front = value
                } else {
                    guard back == nil else { throw invalid }
                    back = value
                }
            }
            if tag == "span", cardDepth != nil, let part = attrs["class"], part == "review-stack" || part == "pill" {
                // The origin and the box pill are one escaped text node each too (index.hoon:4762, 4764).
                let content = source.prefix { $0 != UInt8(ascii: "<") }
                guard source[content.endIndex...].starts(with: "</span>".utf8) else { throw invalid }
                let value = try text(content)
                if part == "review-stack" {
                    guard origin == nil else { throw invalid }
                    origin = value
                } else {
                    guard box == nil else { throw invalid }
                    box = value
                }
            }
            if tag == "section", attrs["data-review"] != nil {
                guard empty == nil, stack.allSatisfy(containers.contains), let count = attrs["data-remaining"],
                      let first = count.first, count == "0" || ("1"..."9").contains(first),
                      count.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }) else { throw invalid }
                empty = count == "0"
                sectionDepth = stack.count + 1
            }
            if tag == "div", sectionDepth == stack.count, attrs["class"] == "empty" {
                guard empty == false, head == nil, card == nil,
                      source.starts(with: "This review points to a card that is no longer available.</div>".utf8)
                        || source.starts(with: "This review points to a stack that is no longer available.</div>".utf8)
                else { throw invalid }
                head = .missing
            }
            if tag == "article", attrs["data-review-card"] != nil {
                guard let sectionDepth, stack[sectionDepth...].allSatisfy({ $0 == "div" }), empty == false, head == nil,
                      card == nil, let key = attrs["data-key-item"], let label = attrs["aria-label"] else { throw invalid }
                let parts = key.split(separator: "|", omittingEmptySubsequences: false)
                guard parts.count == 4, parts[0] == "review", let owner = Ship(String(parts[1])) else { throw invalid }
                card = (try CardKey(owner: owner, stack: StackName(stored: String(parts[2])), item: ItemName(stored: String(parts[3]))),
                        try text(label[...].utf8))
                cardDepth = stack.count + 1
            }
            stack.append(tag)
        }
        guard stack.isEmpty, let empty else { throw invalid }
        if let card {
            guard !empty, let front, let back, let origin, let box else { throw invalid }
            return .card(card.key, SeerRenderedText(title: card.title, origin: origin, box: box, front: front, back: back))
        }
        guard empty == (head == nil) else { throw invalid }
        return head ?? .empty
    }

    private static let references: [(name: String, byte: UInt8)] = [
        ("&amp;", UInt8(ascii: "&")), ("&lt;", UInt8(ascii: "<")), ("&gt;", UInt8(ascii: ">")),
        ("&quot;", UInt8(ascii: "\"")), ("&#39;", UInt8(ascii: "'")),
    ]

    /// Text as Sail's `en-xml` escapes it: these five references and nothing else.
    private static func text(_ raw: Bytes) throws -> String {
        var bytes: [UInt8] = []
        var rest = raw
        while let amp = rest.firstIndex(of: UInt8(ascii: "&")) {
            bytes.append(contentsOf: rest[..<amp])
            rest = rest[amp...]
            guard let reference = references.first(where: { rest.starts(with: $0.name.utf8) }) else { throw invalid }
            bytes.append(reference.byte)
            rest = rest.dropFirst(reference.name.utf8.count)
        }
        bytes.append(contentsOf: rest)
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func name(in source: inout Bytes) -> Bytes {
        let name = source.prefix { (97...122).contains($0) || (48...57).contains($0) || "-_:.".utf8.contains($0) }
        source = source[name.endIndex...]
        return name
    }

    private static func take(_ prefix: String, from source: inout Bytes) -> Bool {
        guard source.starts(with: prefix.utf8) else { return false }
        source = source.dropFirst(prefix.utf8.count)
        return true
    }

    private static func spaces(_ source: inout Bytes) { source = source.drop(while: whitespace.contains) }

    /// Every search starts with '<' or '-'. Only end-tag names permit ASCII case folding.
    private static func find(_ text: String, in bytes: Bytes, foldingASCII: Bool = false) -> Range<Bytes.Index>? {
        let needle = text.utf8
        guard let first = needle.first else { return nil }
        var remaining = bytes
        while let start = remaining.firstIndex(of: first) {
            let tail = remaining[start...]
            if tail.starts(with: needle, by: { byte, expected in
                (foldingASCII && (65...90).contains(byte) ? byte + 32 : byte) == expected
            }) {
                return start..<tail.index(start, offsetBy: needle.count)
            }
            remaining = tail.dropFirst()
        }
        return nil
    }
}
