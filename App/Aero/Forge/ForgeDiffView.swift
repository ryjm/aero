import AeroKit
import SwiftUI
import UrgitKit

struct ForgeDiffView: View {
    let diff: DiffState
    let row: FileChangeRow?
    let openWeb: @MainActor () async -> Void
    @ScaledMetric(relativeTo: .body) private var digitWidth = 8.5

    private static let lazyAbove = 1_000

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 14)
            ForgeRule()
            content
        }
        .forgeSheet()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("forge-diff")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(diff.path.name)
                .font(.system(.title3, design: .serif))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("File \(diff.path.name)")
                .accessibilityAddTraits(.isHeader)
            if !diff.path.parent.isRoot {
                Text(diff.path.parent.segments.joined(separator: " / "))
                    .font(.footnote.monospaced())
                    .foregroundStyle(Color.primary.opacity(0.8))
                    .lineLimit(2)
                    .truncationMode(.head)
                    .accessibilityLabel("In \(diff.path.parent.segments.joined(separator: ", "))")
            }
            if let row {
                facts(row)
            }
        }
    }

    private func facts(_ row: FileChangeRow) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(row.kind.title)
                .font(.footnote)
            if case let .patch(patch) = row.diff {
                Text("·")
                    .font(.footnote)
                Text(FileChangeRow.counts(added: patch.added, deleted: patch.deleted))
                    .font(.footnote.monospaced())
                    .fontWeight(.medium)
                    .monospacedDigit()
            }
        }
        .foregroundStyle(Color.primary.opacity(0.8))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(row.kind.title), \(row.spokenOutcome)")
        .accessibilityIdentifier("forge-diff-facts")
    }

    @ViewBuilder private var content: some View {
        switch row?.diff {
        case nil, .pending?:
            placeholderLines
        case let .patch(patch)?:
            hunks(patch)
        case let .identical(lineCount)?:
            withheld("No changes", Self.identicalMessage(lineCount), web: false)
        case let .endingsOnly(lineCount)?:
            withheld("Line endings changed", Self.endingsMessage(lineCount), web: false)
        case let .binary(oldBytes, newBytes)?:
            withheld("Binary file", Self.binaryMessage(old: oldBytes, new: newBytes), web: true)
        case let .tooLarge(byteCount)?:
            withheld("Too large to compare", "\(ByteSize.describe(byteCount)) is more than the ship sends inline.", web: true)
        case .notLoaded?:
            withheld("Contents not sent", "The ship left this file out of its reply.", web: false)
        case let .exceeded(exceeded)?:
            withheld("Not compared", exceededMessage(exceeded), web: true)
        }
    }

    private func hunks(_ patch: LineDiff.Patch) -> some View {
        let digits = String(max(patch.oldLineCount, patch.newLineCount)).count
        let gutter = digitWidth * CGFloat(max(2, digits))
        let total = patch.hunks.reduce(0) { $0 + $1.lines.count }
        return ScrollView {
            if total > Self.lazyAbove {
                LazyVStack(alignment: .leading, spacing: 0) {
                    rows(patch, gutter: gutter)
                }
                .padding(.vertical, 12)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    rows(patch, gutter: gutter)
                }
                .padding(.vertical, 12)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    @ViewBuilder private func rows(_ patch: LineDiff.Patch, gutter: CGFloat) -> some View {
        if patch.endingsChanged {
            Text("Line endings also changed")
                .font(.footnote)
                .foregroundStyle(Color.primary.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 20)
                .padding(.bottom, 10)
                .accessibilityIdentifier("forge-diff-endings")
        }
        ForEach(Array(patch.hunks.enumerated()), id: \.offset) { index, hunk in
            hunkHeader(hunk, number: index + 1)
                .padding(.top, index > 0 ? 12 : 0)
            ForEach(Array(hunk.lines.enumerated()), id: \.offset) { offset, line in
                let model = DiffLineModel(line)
                lineRow(model, hunk: index + 1, number: offset + 1, gutter: gutter)
                if model.missingNewline {
                    noNewline(gutter: gutter)
                }
            }
        }
    }

    private func hunkHeader(_ hunk: LineDiff.Hunk, number: Int) -> some View {
        Text(hunk.header)
            .font(.footnote.monospaced())
            .foregroundStyle(Color.primary.opacity(0.8))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.05))
            .accessibilityLabel(Self.spokenHeader(hunk, number: number))
            .accessibilityIdentifier("forge-diff-hunk-\(number)")
    }

    private func lineRow(_ model: DiffLineModel, hunk: Int, number: Int, gutter: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            gutterText(model.old, width: gutter)
                .accessibilityIdentifier("forge-caption-gutter-old-\(hunk)-\(number)")
            gutterText(model.new, width: gutter)
                .accessibilityIdentifier("forge-caption-gutter-new-\(hunk)-\(number)")
            Text(model.sign)
                .font(.body.monospaced())
                .frame(width: digitWidth, alignment: .center)
            Text(model.attributed)
                .font(.body.monospaced())
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 1)
        .background {
            if let tint = model.tint {
                tint.opacity(0.14)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.spoken)
        .accessibilityValue(model.value)
        .accessibilityIdentifier("forge-diff-line-\(hunk)-\(number)")
    }

    private func gutterText(_ number: Int?, width: CGFloat) -> some View {
        Text(number.map { String($0) } ?? "")
            .font(.footnote.monospaced())
            .monospacedDigit()
            .foregroundStyle(Color.primary.opacity(0.8))
            .frame(width: width, alignment: .trailing)
    }

    private func noNewline(gutter: CGFloat) -> some View {
        Text("No newline at end of file")
            .font(.footnote)
            .foregroundStyle(Color.primary.opacity(0.8))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, 16 + gutter * 2 + digitWidth + 24)
            .padding(.trailing, 16)
            .padding(.vertical, 2)
            .accessibilityIdentifier("forge-diff-no-newline")
    }

    private var placeholderLines: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<8, id: \.self) { index in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(String(index + 1))
                        .font(.footnote.monospaced())
                        .frame(width: digitWidth * 2, alignment: .trailing)
                    Text(String(index + 1))
                        .font(.footnote.monospaced())
                        .frame(width: digitWidth * 2, alignment: .trailing)
                    Text(index.isMultiple(of: 3) ? "+" : " ")
                        .font(.body.monospaced())
                        .frame(width: digitWidth, alignment: .center)
                    Text(index.isMultiple(of: 3) ? "struct Placeholder: View {" : "    let line = \"of code\"")
                        .font(.body.monospaced())
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 1)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
        .redacted(reason: .placeholder)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Comparing")
        .accessibilityIdentifier("forge-diff-pending")
    }

    private func withheld(_ title: String, _ message: String, web: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("forge-diff-withheld-title")
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(Color.primary.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("forge-diff-withheld-message")
                if web {
                    OpenOnWebButton(openWeb: openWeb)
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(20)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("forge-diff-withheld")
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private static func spokenHeader(_ hunk: LineDiff.Hunk, number: Int) -> String {
        "Hunk \(number), \(spoken(hunk.oldRange, side: "old")), \(spoken(hunk.newRange, side: "new"))"
    }

    private static func spoken(_ range: Range<Int>, side: String) -> String {
        guard !range.isEmpty else { return "no \(side) lines" }
        if range.count == 1 { return "\(side) line \(range.lowerBound)" }
        return "\(side) lines \(range.lowerBound) to \(range.upperBound - 1)"
    }

    private static func lines(_ count: Int) -> String {
        count == 1 ? "1 line" : "\(ForgeHistoryView.grouped(count)) lines"
    }

    private static func identicalMessage(_ lineCount: Int) -> String {
        switch lineCount {
        case 0: "Both sides are empty."
        case 1: "Both sides hold the same single line."
        default: "Both sides hold the same \(lines(lineCount))."
        }
    }

    private static func endingsMessage(_ lineCount: Int) -> String {
        lineCount == 1
            ? "The single line reads the same; only its line ending differs."
            : "All \(lines(lineCount)) read the same; only their line endings differ."
    }

    private static func binaryMessage(old: Int?, new: Int?) -> String {
        switch (old, new) {
        case let (old?, new?): "\(ByteSize.describe(old)) before, \(ByteSize.describe(new)) after. Open on web to see it."
        case let (nil, new?): "Added, \(ByteSize.describe(new)). Open on web to see it."
        case let (old?, nil): "Deleted, \(ByteSize.describe(old)) before. Open on web to see it."
        case (nil, nil): "Open on web to see it."
        }
    }

    private func exceededMessage(_ exceeded: LineDiff.Exceeded) -> String {
        switch exceeded {
        case let .lines(count):
            return "\(Self.lines(count)) is more than Aero compares on the phone."
        case let .bytes(count):
            return "\(ByteSize.describe(count)) is more than Aero compares on the phone."
        case .steps:
            guard let texts = row?.texts else { return "The change is too tangled to compare on the phone." }
            let before = Self.lines(TextLines(texts.old).lines.count)
            let after = Self.lines(TextLines(texts.new).lines.count)
            return "\(before) before, \(after) after. The change is too tangled to compare on the phone."
        case .stopped:
            return "The comparison was stopped before it finished."
        }
    }
}

private struct DiffLineModel {
    let old: Int?
    let new: Int?
    let text: String
    let highlight: Range<Int>?
    let missingNewline: Bool
    let role: String?
    let sign: String
    let tint: Color?

    init(_ line: LineDiff.Line) {
        switch line {
        case let .context(old, new, text):
            self.old = old
            self.new = new
            self.text = text
            highlight = nil
            missingNewline = false
            role = nil
            sign = " "
            tint = nil
        case let .deleted(old, text, highlight, missingNewline):
            self.old = old
            new = nil
            self.text = text
            self.highlight = highlight
            self.missingNewline = missingNewline
            role = "deleted"
            sign = "−"
            tint = .red
        case let .added(new, text, highlight, missingNewline):
            old = nil
            self.new = new
            self.text = text
            self.highlight = highlight
            self.missingNewline = missingNewline
            role = "added"
            sign = "+"
            tint = .green
        }
    }

    var attributed: AttributedString {
        guard !text.isEmpty else { return AttributedString(" ") }
        guard let highlight, let tint, !highlight.isEmpty,
              let lower = text.utf8.index(text.utf8.startIndex, offsetBy: highlight.lowerBound, limitedBy: text.utf8.endIndex),
              let upper = text.utf8.index(text.utf8.startIndex, offsetBy: highlight.upperBound, limitedBy: text.utf8.endIndex),
              lower <= upper
        else {
            return AttributedString(text)
        }
        var marked = AttributedString(String(text[lower..<upper]))
        marked[AttributeScopes.SwiftUIAttributes.BackgroundColorAttribute.self] = tint.opacity(0.32)
        return AttributedString(String(text[..<lower])) + marked + AttributedString(String(text[upper...]))
    }

    var spoken: String {
        [role, text.isEmpty ? "Blank line" : text, missingNewline ? "No newline at end of file" : nil]
            .compactMap { $0 }
            .joined(separator: ", ")
    }

    var value: String {
        switch (old, new) {
        case let (old?, new?): "old \(old), new \(new)"
        case let (old?, nil): "old \(old)"
        case let (nil, new?): "new \(new)"
        case (nil, nil): ""
        }
    }
}
