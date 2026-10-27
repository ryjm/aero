import AeroKit
import SwiftUI
import UrgitKit

struct BlameSegment: Equatable, Identifiable {
    enum Cell: Equatable {
        case none
        case placeholder
        case band(BlameDisplay.Band, continued: Bool, last: Bool)
    }

    let lines: ClosedRange<Int>
    let cell: Cell

    var id: Int { lines.lowerBound }

    var band: BlameDisplay.Band? {
        if case let .band(band, _, _) = cell { return band }
        return nil
    }

    static let chunk = 100

    static func segments(_ blame: BlameState, lineCount: Int) -> [BlameSegment] {
        guard lineCount > 0 else { return [] }
        switch blame {
        case .off, .failed:
            return []
        case .loading:
            return chunks(1...lineCount) { start in start == 1 ? .placeholder : .none }
        case let .loaded(display):
            var segments: [BlameSegment] = []
            var next = 1
            for band in display.bands where band.lines.lowerBound >= next {
                let upper = min(band.lines.upperBound, lineCount)
                guard band.lines.lowerBound <= upper else { continue }
                if band.lines.lowerBound > next {
                    segments += chunks(next...(band.lines.lowerBound - 1)) { _ in .none }
                }
                segments += chunks(band.lines.lowerBound...upper) { start in
                    .band(band, continued: start > band.lines.lowerBound, last: start + chunk > upper)
                }
                next = upper + 1
            }
            if next <= lineCount {
                segments += chunks(next...lineCount) { _ in .none }
            }
            return segments
        }
    }

    private static func chunks(_ lines: ClosedRange<Int>, cell: (Int) -> Cell) -> [BlameSegment] {
        stride(from: lines.lowerBound, through: lines.upperBound, by: chunk).map { start in
            BlameSegment(lines: start...min(start + chunk - 1, lines.upperBound), cell: cell(start))
        }
    }
}

extension BlameDisplay.Band {
    func facts(age: String?) -> [CommitFact] {
        var facts: [CommitFact] = []
        if let author = commit.author { facts.append(CommitFact(kind: .author, text: author)) }
        if let age { facts.append(CommitFact(kind: .age, text: age)) }
        return facts
    }

    func factLine(age: String?) -> String? {
        let facts = facts(age: age)
        return facts.isEmpty ? nil : facts.map(\.text).joined(separator: " · ")
    }

    func spoken(age: String?) -> String {
        ([commit.subject] + facts(age: age).map(\.text)).joined(separator: ", ")
    }

    var spokenLines: String {
        lines.count == 1 ? "line \(lines.lowerBound)" : "lines \(lines.lowerBound) to \(lines.upperBound)"
    }
}

extension BlameDisplay {
    func tint(of band: Band) -> Double {
        let span = max(1, bands.map(\.rank).max() ?? 0)
        return 1 - 0.65 * Double(band.rank) / Double(span)
    }

    func notice(shownLines: Int) -> String? {
        var sentences: [String] = []
        if !isComplete {
            sentences.append("Blame stopped early; later lines may be attributed to the wrong commit.")
        }
        switch shown {
        case .all:
            break
        case .clippedAtCap:
            sentences.append("Blame continues past the \(ForgeHistoryView.grouped(shownLines)) lines shown.")
        case let .mismatched(blamed, shown):
            sentences.append(
                "The ship blamed \(ForgeHistoryView.grouped(blamed)) lines but \(ForgeHistoryView.grouped(shown)) are shown, "
                    + "so bands may not line up with the code."
            )
        }
        return sentences.isEmpty ? nil : sentences.joined(separator: " ")
    }
}

struct BlameToggle: View {
    let file: FileState
    let toggle: @MainActor () -> Void

    private var isOn: Bool { file.blame != .off }

    private var hint: String {
        guard file.canBlame else { return "Available for text files" }
        return isOn ? "Hides who last changed each line" : "Shows who last changed each line"
    }

    var body: some View {
        Button { toggle() } label: {
            Text("Blame")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isOn ? Color.shore : Color.primary.opacity(file.canBlame ? 0.8 : 0.6))
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .frame(minHeight: 44)
                .background(Capsule().fill(isOn ? Color.tide : Color.primary.opacity(0.07)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!file.canBlame)
        .accessibilityLabel("Blame")
        .accessibilityHint(hint)
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier("forge-blame-toggle")
    }
}

struct BlameRule: View {
    let tint: Double
    let width: CGFloat

    var body: some View {
        RoundedRectangle(cornerRadius: 1, style: .continuous)
            .fill(Color.tide.opacity(tint))
            .frame(width: width)
            .accessibilityHidden(true)
    }
}

struct BlameBandColumn: View {
    let segment: BlameSegment
    let age: String?
    let width: CGFloat

    var body: some View {
        switch segment.cell {
        case .none:
            Color.clear.frame(width: width, height: 0)
        case .placeholder:
            placeholder
        case let .band(band, continued, _):
            if continued {
                Color.clear.frame(width: width, height: 0)
            } else {
                text(band)
            }
        }
    }

    private func text(_ band: BlameDisplay.Band) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if band.lines.count >= 2 {
                Text(band.commit.subject)
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("forge-subject-blame-\(band.id)")
                if let facts = band.factLine(age: age) {
                    Text(facts)
                        .font(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(Color.primary.opacity(0.8))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("forge-caption-facts-blame-\(band.id)")
                }
            } else {
                Text(band.commit.label)
                    .font(.footnote.monospaced())
                    .fontWeight(.medium)
                    .foregroundStyle(Color.primary.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("forge-caption-label-blame-\(band.id)")
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.vertical, 3)
        .frame(width: width, alignment: .topLeading)
    }

    private var placeholder: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Commit subject").font(.footnote)
            Text("Author · 3 h").font(.footnote)
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .padding(.vertical, 3)
        .frame(width: width, alignment: .topLeading)
        .redacted(reason: .placeholder)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading blame")
        .accessibilityIdentifier("forge-blame-loading")
    }
}

struct BlameBandButton: View {
    let band: BlameDisplay.Band
    let segment: BlameSegment
    let continued: Bool
    let last: Bool
    let tint: Double
    let age: String?
    let width: CGFloat
    let openCommit: @MainActor (CommitID) -> Void

    var body: some View {
        Button { openCommit(band.commit.id) } label: {
            BlameBandColumn(segment: segment, age: age, width: width)
                .frame(width: width)
                .frame(maxHeight: .infinity, alignment: .top)
                .overlay(alignment: .leading) {
                    BlameRule(tint: tint, width: 2)
                        .padding(.top, continued ? 0 : 3)
                        .padding(.bottom, last ? 3 : 0)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(continued ? "\(band.spoken(age: age)), continued" : band.spoken(age: age))
        .accessibilityValue(band.spokenLines)
        .accessibilityHint("Opens the commit")
        .accessibilitySortPriority(1)
        .accessibilityIdentifier(continued ? "forge-blame-band-\(band.id)-from-\(segment.id)" : "forge-blame-band-\(band.id)")
    }
}

struct BlameStrip: View {
    let segment: BlameSegment
    let tint: Double
    let age: String?
    let width: CGFloat

    var body: some View {
        switch segment.cell {
        case .none:
            Color.clear.frame(width: width, height: 0)
        case .placeholder:
            strip(Color.primary.opacity(0.1), continued: false, last: true)
                .accessibilityElement()
                .accessibilityLabel("Loading blame")
                .accessibilityIdentifier("forge-blame-loading")
        case let .band(band, continued, last):
            strip(Color.tide.opacity(tint), continued: continued, last: last)
                .accessibilityElement()
                .accessibilityLabel(continued ? "\(band.spoken(age: age)), continued" : band.spoken(age: age))
                .accessibilityValue(band.spokenLines)
                .accessibilitySortPriority(1)
                .accessibilityIdentifier(continued ? "forge-blame-band-\(band.id)-from-\(segment.id)" : "forge-blame-band-\(band.id)")
        }
    }

    private func strip(_ fill: Color, continued: Bool, last: Bool) -> some View {
        RoundedRectangle(cornerRadius: 2, style: .continuous)
            .fill(fill)
            .frame(width: 4)
            .padding(.top, continued ? 0 : 3)
            .padding(.bottom, last ? 3 : 0)
            .frame(width: width)
            .frame(maxHeight: .infinity)
    }
}

struct BlameBandHeader: View {
    let band: BlameDisplay.Band
    let tint: Double
    let age: String?
    let openCommit: @MainActor (CommitID) -> Void

    var body: some View {
        Button { openCommit(band.commit.id) } label: {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(band.commit.subject)
                        .font(.footnote)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("forge-subject-blame-\(band.id)")
                    CommitFactStrip(facts: band.facts(age: age), scope: "blame-\(band.id)")
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.primary.opacity(0.4))
                    .padding(.top, 4)
                    .accessibilityHidden(true)
            }
            .padding(.leading, 31)
            .padding(.trailing, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(alignment: .leading) {
                BlameRule(tint: tint, width: 3)
                    .padding(.leading, 16)
                    .padding(.vertical, 6)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(band.spoken(age: age))
        .accessibilityValue(band.spokenLines)
        .accessibilityHint("Opens the commit")
        .accessibilityIdentifier("forge-blame-band-\(band.id)")
    }
}

struct BlameLoadingRow: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Commit subject of an average length").font(.footnote)
            Text("Author").font(.footnote)
            Text("3 h").font(.footnote)
        }
        .padding(.leading, 31)
        .padding(.trailing, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .redacted(reason: .placeholder)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading blame")
        .accessibilityIdentifier("forge-blame-loading")
    }
}

struct BlameNotice: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.footnote)
            .foregroundStyle(Color.primary.opacity(0.8))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 4)
            .accessibilityIdentifier("forge-blame-notice")
    }
}
