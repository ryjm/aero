import AeroKit
import SwiftUI
import UrgitKit

struct ForgeFileView: View {
    let file: FileState
    let attempt: Int
    let now: @MainActor () -> Date
    let toggleBlame: @MainActor () -> Void
    let retryBlame: @MainActor () -> Void
    let loadBlame: @MainActor () async -> Void
    let openCommit: @MainActor (CommitID) -> Void
    let retry: @MainActor () -> Void
    let openWeb: @MainActor () async -> Void
    @ScaledMetric(relativeTo: .body) private var digitWidth = 8.5
    @ScaledMetric(relativeTo: .footnote) private var bandWidth = 100.0
    @Environment(\.dynamicTypeSize) private var typeSize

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
        .accessibilityIdentifier("forge-file")
        .task(id: ForgeBlameKey(file, attempt: attempt)) { await loadBlame() }
    }

    private var header: some View {
        let large = typeSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(file.path.name)
                    .font(.system(.title3, design: .serif))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("File \(file.path.name)")
                    .accessibilityAddTraits(.isHeader)
                if !large {
                    Spacer(minLength: 0)
                    BlameToggle(file: file, toggle: toggleBlame)
                }
            }
            if !file.path.parent.isRoot {
                Text(file.path.parent.segments.joined(separator: " / "))
                    .font(.footnote.monospaced())
                    .foregroundStyle(Color.primary.opacity(0.8))
                    .lineLimit(2)
                    .truncationMode(.head)
                    .accessibilityLabel("In \(file.path.parent.segments.joined(separator: ", "))")
            }
            if large {
                BlameToggle(file: file, toggle: toggleBlame)
                    .padding(.top, 4)
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch file.body {
        case .loading:
            placeholderLines
        case let .failed(problem):
            ScrollView {
                ForgeProblemView(problem: problem, retry: { retry() }, openWeb: openWeb)
                    .padding(16)
            }
            .scrollBounceBehavior(.basedOnSize)
        case let .loaded(display), let .refreshing(display):
            switch display {
            case let .text(lines, omitted):
                text(lines, omitted: omitted)
            case let .binary(byteCount):
                withheld("Binary file", "\(ByteSize.describe(byteCount)). Open on web to download it.", web: true)
            case let .tooLarge(byteCount):
                withheld("Too large to show", "\(ByteSize.describe(byteCount)) is more than the ship sends inline.", web: true)
            case .notLoaded:
                withheld("Contents not sent", "The ship left this file out of its reply.", web: false)
            }
        }
    }

    private static let lazyAbove = 1_000

    private func text(_ lines: [String], omitted: Int) -> some View {
        let gutter = digitWidth * CGFloat(max(2, String(lines.count).count))
        let segments = BlameSegment.segments(file.blame, lineCount: lines.count)
        return ScrollView {
            if lines.count > Self.lazyAbove {
                LazyVStack(alignment: .leading, spacing: 0) {
                    rows(lines, omitted: omitted, gutter: gutter, segments: segments)
                }
                .padding(.vertical, 12)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    rows(lines, omitted: omitted, gutter: gutter, segments: segments)
                }
                .padding(.vertical, 12)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("forge-file-lines")
    }

    @ViewBuilder private func rows(_ lines: [String], omitted: Int, gutter: CGFloat, segments: [BlameSegment]) -> some View {
        if case let .failed(problem) = file.blame {
            VStack(spacing: 0) {
                ForgeProblemView(problem: problem, retry: { retryBlame() }, openWeb: openWeb)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("forge-blame-problem")
        }
        if case let .loaded(display) = file.blame, let notice = display.notice(shownLines: lines.count) {
            BlameNotice(text: notice)
        }
        if lines.isEmpty {
            Text("Empty file")
                .font(.subheadline)
                .foregroundStyle(Color.primary.opacity(0.8))
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
        }
        if segments.isEmpty {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                lineRow(index + 1, line, gutter: gutter, inset: 16)
            }
        } else {
            ForEach(segments) { segment in
                self.segment(segment, lines: lines, gutter: gutter)
            }
        }
        if omitted > 0 {
            Text("\(omitted) more lines not shown")
                .font(.footnote)
                .foregroundStyle(Color.primary.opacity(0.8))
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .accessibilityIdentifier("forge-lines-omitted")
        }
    }

    @ViewBuilder private func segment(_ segment: BlameSegment, lines: [String], gutter: CGFloat) -> some View {
        if typeSize.isAccessibilitySize {
            switch segment.cell {
            case .none:
                EmptyView()
            case .placeholder:
                BlameLoadingRow()
            case let .band(band, continued, _):
                if !continued {
                    BlameBandHeader(band: band, tint: tint(of: band), age: age(of: band), openCommit: openCommit)
                }
            }
            ForEach(segment.lines, id: \.self) { number in
                lineRow(number, lines[number - 1], gutter: gutter, inset: 16)
            }
        } else {
            HStack(alignment: .top, spacing: 0) {
                BlameBandColumn(segment: segment, age: age(of: segment), width: bandWidth)
                    .padding(.leading, 16)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(segment.lines, id: \.self) { number in
                        lineRow(number, lines[number - 1], gutter: gutter, inset: 8)
                    }
                }
            }
            .overlay(alignment: .topLeading) {
                if case let .band(band, continued, last) = segment.cell {
                    BlameBandButton(
                        band: band, segment: segment, continued: continued, last: last, tint: tint(of: band), age: age(of: band),
                        width: bandWidth, openCommit: openCommit
                    )
                    .padding(.leading, 16)
                }
            }
            .accessibilityElement(children: .contain)
        }
    }

    private func age(of segment: BlameSegment) -> String? {
        if case let .band(band, _, _) = segment.cell { return age(of: band) }
        return nil
    }

    private func age(of band: BlameDisplay.Band) -> String? {
        band.commit.when.map { Age.describe($0, from: now()) }
    }

    private func tint(of band: BlameDisplay.Band) -> Double {
        if case let .loaded(display) = file.blame { return display.tint(of: band) }
        return 1
    }

    private func lineRow(_ number: Int, _ line: String, gutter: CGFloat, inset: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(String(number))
                .font(.footnote.monospaced())
                .monospacedDigit()
                .foregroundStyle(Color.primary.opacity(0.8))
                .frame(width: gutter, alignment: .trailing)
                .accessibilityIdentifier("forge-caption-gutter-\(number)")
            Text(line.isEmpty ? " " : line)
                .font(.body.monospaced())
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityHidden(true)
        }
        .padding(.leading, inset)
        .padding(.trailing, 16)
        .padding(.vertical, 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(line.isEmpty ? "Blank line" : line)
        .accessibilityValue("line \(number)")
        .accessibilityIdentifier("forge-line-\(number)")
    }

    private var placeholderLines: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<8, id: \.self) { index in
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(String(index + 1))
                        .font(.footnote.monospaced())
                        .frame(width: digitWidth * 2, alignment: .trailing)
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
        .accessibilityLabel("Loading file")
    }

    private func withheld(_ title: String, _ message: String, web: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Text(title)
                    .font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(Color.primary.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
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
            .accessibilityIdentifier("forge-withheld")
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

private struct ForgeBlameKey: Equatable {
    let route: ForgeRoute
    let phase: BlameState.Phase
    let canBlame: Bool
    let attempt: Int

    init(_ file: FileState, attempt: Int) {
        route = .file(file.repository, file.path)
        phase = file.blame.phase
        canBlame = file.canBlame
        self.attempt = attempt
    }
}
