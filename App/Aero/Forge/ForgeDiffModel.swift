import SwiftUI
import UIKit
import UrgitKit

struct ForgeDiffRun: Equatable {
    let text: String
    let kind: Syntax.Kind
    let marked: Bool
}

enum ForgeDiffText {
    static func runs(_ line: String, tokens: [Syntax.Token], marks: [Range<Int>]) -> [ForgeDiffRun] {
        var runs: [ForgeDiffRun] = []
        var offset = 0
        for run in ForgeCodeRuns.runs(line, tokens) {
            let width = run.text.utf16.count
            let span = offset..<(offset + width)
            var cuts = [span.lowerBound, span.upperBound]
            for mark in marks where mark.overlaps(span) {
                cuts.append(max(mark.lowerBound, span.lowerBound))
                cuts.append(min(mark.upperBound, span.upperBound))
            }
            let bounds = Array(Set(cuts)).sorted()
            for (lower, upper) in zip(bounds, bounds.dropFirst()) {
                let marked = marks.contains { $0.lowerBound <= lower && upper <= $0.upperBound }
                let piece = slice(run.text, from: lower - offset, to: upper - offset)
                if let last = runs.last, last.kind == run.kind, last.marked == marked {
                    runs[runs.count - 1] = ForgeDiffRun(text: last.text + piece, kind: run.kind, marked: marked)
                } else {
                    runs.append(ForgeDiffRun(text: piece, kind: run.kind, marked: marked))
                }
            }
            offset += width
        }
        return runs
    }

    static func emphasises(_ marks: [Range<Int>], in line: String) -> Bool {
        guard !marks.isEmpty, !line.isEmpty else { return false }
        return marks != [0..<line.utf16.count]
    }

    static func attributed(_ line: String, tokens: [Syntax.Token], marks: [Range<Int>], role: ForgeDiffPalette.Role?) -> AttributedString {
        guard !line.isEmpty else { return AttributedString(" ") }
        let emphasised = role != nil && emphasises(marks, in: line)
        var text = AttributedString()
        for run in runs(line, tokens: tokens, marks: emphasised ? marks : []) {
            var piece = AttributedString(run.text)
            piece.foregroundColor = ForgeCodePalette.color(run.kind)
            if run.marked, let role {
                piece[AttributeScopes.SwiftUIAttributes.BackgroundColorAttribute.self] = ForgeDiffPalette.markColor(role)
                piece[AttributeScopes.SwiftUIAttributes.UnderlineStyleAttribute.self] = Text.LineStyle.single
            }
            text.append(piece)
        }
        return text
    }

    private static func slice(_ text: String, from lower: Int, to upper: Int) -> String {
        let utf16 = text.utf16
        let start = utf16.index(utf16.startIndex, offsetBy: lower, limitedBy: utf16.endIndex) ?? utf16.endIndex
        let end = utf16.index(utf16.startIndex, offsetBy: upper, limitedBy: utf16.endIndex) ?? utf16.endIndex
        guard start < end else { return "" }
        return String(text.unicodeScalars[start..<end])
    }
}

enum ForgeDiffPalette {
    enum Role: Sendable, CaseIterable {
        case deleted
        case added

        var spoken: String {
            switch self {
            case .deleted: "deleted"
            case .added: "added"
            }
        }
    }

    static func tint(_ role: Role, dark: Bool) -> DocketColor {
        switch (role, dark) {
        case (.deleted, false): DocketColor(red: 1, green: 0.231, blue: 0.188)
        case (.deleted, true): DocketColor(red: 0.85, green: 0.2, blue: 0.2)
        case (.added, false): DocketColor(red: 0.204, green: 0.78, blue: 0.349)
        case (.added, true): DocketColor(red: 0.12, green: 0.55, blue: 0.25)
        }
    }

    static func line(_ role: Role, dark: Bool) -> DocketColor {
        blend(dark ? .shoreDark : .shoreLight, toward: tint(role, dark: dark), by: 0.14)
    }

    static func mark(_ role: Role, dark: Bool) -> DocketColor {
        blend(line(role, dark: dark), toward: tint(role, dark: dark), by: 0.2)
    }

    private static let lines: [Role: Color] = Dictionary(uniqueKeysWithValues: Role.allCases.map { ($0, dynamic(line($0, dark: false), line($0, dark: true))) })
    private static let marks: [Role: Color] = Dictionary(uniqueKeysWithValues: Role.allCases.map { ($0, dynamic(mark($0, dark: false), mark($0, dark: true))) })

    static func lineColor(_ role: Role) -> Color {
        lines[role] ?? .clear
    }

    static func markColor(_ role: Role) -> Color {
        marks[role] ?? .clear
    }

    private static func blend(_ base: DocketColor, toward tint: DocketColor, by amount: Double) -> DocketColor {
        DocketColor(
            red: base.red + (tint.red - base.red) * amount,
            green: base.green + (tint.green - base.green) * amount,
            blue: base.blue + (tint.blue - base.blue) * amount
        )
    }

    private static func dynamic(_ light: DocketColor, _ dark: DocketColor) -> Color {
        Color(UIColor { traits in
            let chosen = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: chosen.red, green: chosen.green, blue: chosen.blue, alpha: 1)
        })
    }
}

final class ForgeDiffDecor: Equatable, Sendable {
    private let marks: [[[Range<Int>]]]
    private let tokens: [[[Syntax.Token]]]

    private init(marks: [[[Range<Int>]]], tokens: [[[Syntax.Token]]]) {
        self.marks = marks
        self.tokens = tokens
    }

    static func make(_ patch: LineDiff.Patch, language: Syntax.Language, isCancelled: () -> Bool = { false }) -> ForgeDiffDecor? {
        if isCancelled() { return nil }
        var tokens: [[[Syntax.Token]]] = []
        if language != .plain {
            tokens.reserveCapacity(patch.hunks.count)
            var scanned = 0
            for hunk in patch.hunks {
                var old = Syntax.State.initial
                var new = Syntax.State.initial
                var lines: [[Syntax.Token]] = []
                lines.reserveCapacity(hunk.lines.count)
                for line in hunk.lines {
                    scanned += 1
                    if scanned.isMultiple(of: 256), isCancelled() { return nil }
                    switch line {
                    case let .context(_, _, text):
                        let result = Syntax.tokenize(text, language: language, state: new)
                        old = old == new ? result.next : Syntax.tokenize(text, language: language, state: old).next
                        new = result.next
                        lines.append(result.tokens)
                    case let .deleted(_, text, _, _):
                        let result = Syntax.tokenize(text, language: language, state: old)
                        old = result.next
                        lines.append(result.tokens)
                    case let .added(_, text, _, _):
                        let result = Syntax.tokenize(text, language: language, state: new)
                        new = result.next
                        lines.append(result.tokens)
                    }
                }
                tokens.append(lines)
            }
        }
        if isCancelled() { return nil }
        let marks = WordDiff.marks(in: patch.hunks)
        if isCancelled() { return nil }
        return ForgeDiffDecor(marks: marks, tokens: tokens)
    }

    func marks(hunk: Int, line: Int) -> [Range<Int>] {
        guard marks.indices.contains(hunk), marks[hunk].indices.contains(line) else { return [] }
        return marks[hunk][line]
    }

    func tokens(hunk: Int, line: Int) -> [Syntax.Token] {
        guard tokens.indices.contains(hunk), tokens[hunk].indices.contains(line) else { return [] }
        return tokens[hunk][line]
    }

    static func == (lhs: ForgeDiffDecor, rhs: ForgeDiffDecor) -> Bool {
        lhs === rhs
    }
}

enum ForgeSplitRow: Equatable, Hashable {
    case context(Int)
    case change(old: Int?, new: Int?)
}

enum ForgeSplitRows {
    static func rows(_ hunk: LineDiff.Hunk) -> [ForgeSplitRow] {
        var rows: [ForgeSplitRow] = []
        var deleted: [Int] = []
        var added: [Int] = []
        func flush() {
            for index in 0..<max(deleted.count, added.count) {
                rows.append(.change(old: deleted.indices.contains(index) ? deleted[index] : nil, new: added.indices.contains(index) ? added[index] : nil))
            }
            deleted = []
            added = []
        }
        for (offset, line) in hunk.lines.enumerated() {
            switch line {
            case .context:
                flush()
                rows.append(.context(offset))
            case .deleted:
                deleted.append(offset)
            case .added:
                added.append(offset)
            }
        }
        flush()
        return rows
    }
}

struct ForgeDiffFile: Identifiable {
    let row: FileChangeRow
    let patch: LineDiff.Patch
    let ordinal: Int
    let isOpened: Bool

    var id: FilePath { row.id }

    var scope: String {
        isOpened ? "diff" : "diff-f\(ordinal)"
    }

    func id(_ prefix: String, _ parts: Int...) -> String {
        let tag = isOpened ? [] : ["f\(ordinal)"]
        return ([prefix] + tag + parts.map { String($0) }).joined(separator: "-")
    }
}

enum ForgeDiffSections {
    static func files(_ rows: [FileChangeRow], opened: FilePath?, above: Set<FilePath>?) -> [ForgeDiffFile] {
        let openedIndex = opened.flatMap { path in rows.firstIndex { $0.id == path } } ?? 0
        return rows.enumerated().compactMap { index, row in
            guard case let .patch(patch) = row.diff else { return nil }
            if index < openedIndex, let above, !above.contains(row.id) { return nil }
            return ForgeDiffFile(row: row, patch: patch, ordinal: index + 1, isOpened: row.id == opened)
        }
    }
}

struct ForgeHunkAnchor: Hashable, Sendable {
    let file: FilePath
    let hunk: Int
}

enum ForgeHunkNavigation {
    static func anchors(_ files: [ForgeDiffFile]) -> [ForgeHunkAnchor] {
        files.flatMap { file in
            file.patch.hunks.indices.map { ForgeHunkAnchor(file: file.id, hunk: $0 + 1) }
        }
    }

    static func current(_ anchors: [ForgeHunkAnchor], reached: Set<ForgeHunkAnchor>) -> Int? {
        anchors.lastIndex { reached.contains($0) }
    }

    static func next(_ anchors: [ForgeHunkAnchor], reached: Set<ForgeHunkAnchor>) -> ForgeHunkAnchor? {
        let index = (current(anchors, reached: reached) ?? -1) + 1
        return anchors.indices.contains(index) ? anchors[index] : nil
    }

    static func previous(_ anchors: [ForgeHunkAnchor], reached: Set<ForgeHunkAnchor>) -> ForgeHunkAnchor? {
        guard let index = current(anchors, reached: reached), index > 0 else { return nil }
        return anchors[index - 1]
    }

    static func runway(viewport: CGFloat, tail: CGFloat, lift: CGFloat) -> CGFloat {
        let room = viewport - lift - tail
        guard room.isFinite, viewport > 0 else { return 0 }
        return max(0, room)
    }

    static func position(_ anchors: [ForgeHunkAnchor], reached: Set<ForgeHunkAnchor>) -> String {
        "Hunk \((current(anchors, reached: reached) ?? 0) + 1) of \(anchors.count)"
    }
}
