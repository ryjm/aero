import AeroKit
import Foundation
import Observation

struct NoteEssay: Hashable, Sendable {
    let title: String
    let cover: URL?
    let story: JSONValue
}

enum NoteDraftIssue: Error, Hashable, Sendable {
    case missingTitle
    case missingBody
    case invalidCover

    var reason: String {
        switch self {
        case .missingTitle: "Add a title"
        case .missingBody: "Write the note"
        case .invalidCover: "Use an http or https link for the cover"
        }
    }
}

struct NoteDraft: Hashable, Sendable {
    var title = ""
    var cover = ""
    var body = ""

    var isBlank: Bool {
        [title, cover, body].allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var cleanTitle: String {
        title.split(whereSeparator: { (character: Character) -> Bool in character.isNewline })
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    var issue: NoteDraftIssue? {
        if cleanTitle.isEmpty { return .missingTitle }
        if body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .missingBody }
        let link = cover.trimmingCharacters(in: .whitespacesAndNewlines)
        if !link.isEmpty && Self.coverURL(link) == nil { return .invalidCover }
        return nil
    }

    func validate() -> Result<NoteEssay, NoteDraftIssue> {
        if let issue { return .failure(issue) }
        return .success(NoteEssay(
            title: cleanTitle,
            cover: Self.coverURL(cover),
            story: GroupsNoteMarkdown.story(body)
        ))
    }

    static func coverURL(_ raw: String) -> URL? {
        let link = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard link.hasPrefix("https://") || link.hasPrefix("http://"),
              !link.contains(where: { $0.isWhitespace }),
              let url = URL(string: link),
              let host = url.host(), !host.isEmpty
        else { return nil }
        return url
    }
}

enum NoteMark: Hashable, Sendable {
    case none
    case new
    case comments(Int)

    var label: String? {
        switch self {
        case .none: nil
        case .new: "New"
        case let .comments(count): count == 1 ? "1 new comment" : "\(count.formatted()) new comments"
        }
    }
}

struct ChannelVisit: Hashable, Sendable {
    let nest: ChannelNest
    var newSince: PostID?
    var threads: [PostID: Unread]?
    var opened: Set<PostID> = []
    var read: Set<PostID> = []
    var channelRead = false

    init(nest: ChannelNest, newSince: PostID?) {
        self.nest = nest
        self.newSince = newSince
    }

    func mark(_ post: PostID) -> NoteMark {
        if let newSince, post >= newSince, !opened.contains(post) { return .new }
        if !read.contains(post), let count = threads?[post]?.count, count > 0 { return .comments(count) }
        return .none
    }

    func knownRead(_ post: PostID) -> Bool {
        if read.contains(post) { return true }
        guard let threads else { return false }
        return (threads[post]?.count ?? 0) == 0
    }
}

enum NoteMode: Hashable, Sendable {
    case write
    case preview
}

struct NoteSheet: Hashable, Sendable, Identifiable {
    let nest: ChannelNest
    let title: String
    var mode: NoteMode = .write
    var id: ChannelNest { nest }
}

enum NotePhase: Hashable, Sendable {
    case editing
    case posting
    case failed
}

@MainActor @Observable
final class GroupsNoteDesk {
    var presented: NoteSheet?
    private(set) var drafts: [ChannelNest: NoteDraft] = [:]
    private(set) var phases: [ChannelNest: NotePhase] = [:]
    @ObservationIgnored let me: Ship?
    @ObservationIgnored private let client: GroupsClient
    @ObservationIgnored private let clock: @MainActor () -> Date
    @ObservationIgnored private let landed: @MainActor (ChannelNest) async -> Void
    @ObservationIgnored private let announce: @MainActor (String) -> Void

    static let posted = "Note posted"

    init(
        client: GroupsClient,
        me: Ship?,
        clock: @escaping @MainActor () -> Date = { Date() },
        landed: @escaping @MainActor (ChannelNest) async -> Void,
        announce: @escaping @MainActor (String) -> Void = { _ in }
    ) {
        self.client = client
        self.me = me
        self.clock = clock
        self.landed = landed
        self.announce = announce
    }

    func open(_ nest: ChannelNest, title: String) {
        guard me != nil else { return }
        presented = NoteSheet(nest: nest, title: title)
    }

    func draft(_ nest: ChannelNest) -> NoteDraft {
        drafts[nest] ?? NoteDraft()
    }

    func setDraft(_ draft: NoteDraft, for nest: ChannelNest) {
        drafts[nest] = draft.isBlank ? nil : draft
    }

    func phase(_ nest: ChannelNest) -> NotePhase {
        phases[nest] ?? .editing
    }

    func close() {
        guard let nest = presented?.nest, phase(nest) != .posting else { return }
        presented = nil
    }

    func discard(_ nest: ChannelNest) {
        guard phase(nest) != .posting else { return }
        drafts[nest] = nil
        phases[nest] = nil
        if presented?.nest == nest { presented = nil }
    }

    func post(_ nest: ChannelNest) async {
        guard let me, phase(nest) != .posting, case let .success(essay) = draft(nest).validate() else { return }
        phases[nest] = .posting
        do {
            try await client.note(nest: nest, essay: essay, author: me, sent: clock())
        } catch {
            phases[nest] = .failed
            return
        }
        drafts[nest] = nil
        phases[nest] = nil
        if presented?.nest == nest { presented = nil }
        announce(Self.posted)
        await landed(nest)
    }

    #if DEBUG
    func stage(_ draft: NoteDraft, in sheet: NoteSheet, failed: Bool) {
        drafts[sheet.nest] = draft
        phases[sheet.nest] = failed ? .failed : nil
        presented = sheet
    }
    #endif
}

enum NoteFormat: String, CaseIterable, Identifiable, Sendable {
    case heading
    case bold
    case italic
    case quote
    case list
    case code
    case link

    var id: String { rawValue }

    var label: String {
        switch self {
        case .heading: "Heading"
        case .bold: "Bold"
        case .italic: "Italic"
        case .quote: "Quote"
        case .list: "List"
        case .code: "Code"
        case .link: "Link"
        }
    }

    var symbol: String {
        switch self {
        case .heading: "textformat.size"
        case .bold: "bold"
        case .italic: "italic"
        case .quote: "text.quote"
        case .list: "list.bullet"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .link: "link"
        }
    }

    func apply(to text: String, selection: Range<Int>?) -> NoteEdit {
        let chars = Array(text)
        guard let selection else { return append(to: chars) }
        let lower = min(max(0, selection.lowerBound), chars.count)
        let range = lower..<min(max(lower, selection.upperBound), chars.count)
        switch self {
        case .heading: return Self.prefixLine("## ", chars, range)
        case .quote: return Self.prefixLine("> ", chars, range)
        case .list: return Self.prefixLine("- ", chars, range)
        case .bold: return Self.wrap("**", "**", chars, range)
        case .italic: return Self.wrap("*", "*", chars, range)
        case .code:
            if chars[range].contains(where: { $0.isNewline }) {
                let lead = range.lowerBound > 0 && !chars[range.lowerBound - 1].isNewline ? "\n```\n" : "```\n"
                return Self.wrap(lead, "\n```", chars, range)
            }
            return Self.wrap("`", "`", chars, range)
        case .link:
            let label = String(chars[range])
            let inserted = Array("[" + label + "](https://)")
            let caret = range.isEmpty ? range.lowerBound + 1 : range.lowerBound + inserted.count - 1
            return NoteEdit(text: Self.splice(chars, range, inserted), selection: caret..<caret)
        }
    }

    private func append(to chars: [Character]) -> NoteEdit {
        let template: String
        let word: String
        switch self {
        case .heading, .quote, .list:
            let prefix = self == .heading ? "## " : self == .quote ? "> " : "- "
            let lead = chars.isEmpty || chars.last?.isNewline == true ? "" : "\n"
            let text = String(chars) + lead + prefix
            return NoteEdit(text: text, selection: text.count..<text.count)
        case .code:
            let lead = chars.isEmpty || chars.last?.isNewline == true ? "" : "\n"
            let start = chars.count + lead.count + 4
            let text = String(chars) + lead + "```\n\n```"
            return NoteEdit(text: text, selection: start..<start)
        case .bold:
            template = "**bold**"
            word = "bold"
        case .italic:
            template = "*italic*"
            word = "italic"
        case .link:
            template = "[link](https://)"
            word = "link"
        }
        let lead = chars.isEmpty || chars.last?.isWhitespace == true ? "" : " "
        let start = chars.count + lead.count + (template.prefix { $0 == "*" || $0 == "[" }.count)
        return NoteEdit(text: String(chars) + lead + template, selection: start..<(start + word.count))
    }

    private static func prefixLine(_ prefix: String, _ chars: [Character], _ range: Range<Int>) -> NoteEdit {
        var start = range.lowerBound
        while start > 0 && !chars[start - 1].isNewline { start -= 1 }
        let marks = Array(prefix)
        if chars[start...].starts(with: marks) {
            let text = Self.splice(chars, start..<(start + marks.count), [])
            let lower = max(start, range.lowerBound - marks.count)
            let upper = max(lower, range.upperBound - marks.count)
            return NoteEdit(text: text, selection: lower..<upper)
        }
        let text = Self.splice(chars, start..<start, marks)
        return NoteEdit(text: text, selection: (range.lowerBound + marks.count)..<(range.upperBound + marks.count))
    }

    private static func wrap(_ open: String, _ close: String, _ chars: [Character], _ range: Range<Int>) -> NoteEdit {
        let left = Array(open)
        let right = Array(close)
        if range.lowerBound >= left.count, range.upperBound + right.count <= chars.count,
           Array(chars[(range.lowerBound - left.count)..<range.lowerBound]) == left,
           Array(chars[range.upperBound..<(range.upperBound + right.count)]) == right,
           open != "*" || italicized(chars, range) {
            let text = Self.splice(chars, (range.lowerBound - left.count)..<(range.upperBound + right.count), Array(chars[range]))
            return NoteEdit(text: text, selection: (range.lowerBound - left.count)..<(range.upperBound - left.count))
        }
        let text = Self.splice(chars, range, left + Array(chars[range]) + right)
        return NoteEdit(text: text, selection: (range.lowerBound + left.count)..<(range.upperBound + left.count))
    }

    /// Two marks on both sides are bold's; one or three include italic's own.
    private static func italicized(_ chars: [Character], _ range: Range<Int>) -> Bool {
        let before = chars[..<range.lowerBound].reversed().prefix { $0 == "*" }.count
        let after = chars[range.upperBound...].prefix { $0 == "*" }.count
        return min(before, after) != 2
    }

    private static func splice(_ chars: [Character], _ range: Range<Int>, _ insert: [Character]) -> String {
        var out = Array(chars[..<range.lowerBound])
        out.append(contentsOf: insert)
        out.append(contentsOf: chars[range.upperBound...])
        return String(out)
    }
}

struct NoteEdit: Hashable, Sendable {
    let text: String
    let selection: Range<Int>
}

enum NoteOffsets {
    static func offsets(_ range: Range<String.Index>, in text: String) -> Range<Int>? {
        guard range.lowerBound >= text.startIndex, range.upperBound <= text.endIndex else { return nil }
        let lower = text.distance(from: text.startIndex, to: range.lowerBound)
        let upper = text.distance(from: text.startIndex, to: range.upperBound)
        return lower..<max(lower, upper)
    }

    static func indices(_ range: Range<Int>, in text: String) -> Range<String.Index> {
        let count = text.count
        let lower = text.index(text.startIndex, offsetBy: min(max(0, range.lowerBound), count))
        let upper = text.index(text.startIndex, offsetBy: min(max(range.lowerBound, range.upperBound), count))
        return lower..<upper
    }
}
