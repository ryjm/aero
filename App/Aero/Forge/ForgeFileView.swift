import AeroKit
import SwiftUI
import UIKit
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
    @AppStorage(ForgeCodePreferences.wrapKey) private var wrapsLines = false
    @AppStorage(ForgeCodePreferences.scaleKey) private var storedScale = 1.0
    @AppStorage(ForgeCodePreferences.blameCollapsedKey) private var blameCollapsed = false
    @GestureState private var pinch: CGFloat = 1
    @State private var viewport: CGFloat = 0
    @ScaledMetric(relativeTo: .body) private var codeSize = 15.0
    @ScaledMetric(relativeTo: .footnote) private var bandWidth = 100.0
    @ScaledMetric(relativeTo: .footnote) private var stripWidth = 12.0
    @Environment(\.dynamicTypeSize) private var typeSize

    private static let lazyAbove = 1_000
    private static let edge: CGFloat = 16

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !scrollsHeader {
                header
                    .padding(.horizontal, 20)
                    .padding(.top, 18)
                    .padding(.bottom, 14)
                ForgeRule()
            }
            content
        }
        .forgeSheet()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("forge-file")
        .task(id: ForgeBlameKey(file, attempt: attempt)) { await loadBlame() }
    }

    private var scale: Double {
        ForgeCodeScale.clamp(storedScale)
    }

    private var scrollsHeader: Bool {
        guard typeSize.isAccessibilitySize else { return false }
        if case .text? = file.body.value { return true }
        return false
    }

    private var wraps: Bool {
        wrapsLines || (typeSize.isAccessibilitySize && file.blame != .off)
    }

    private var collapsesBlame: Bool {
        blameCollapsed && file.blame != .off
    }

    private var railWidth: CGFloat {
        collapsesBlame ? stripWidth : bandWidth
    }

    private var codeFont: Font {
        .system(size: codeSize * scale, design: .monospaced)
    }

    private var header: some View {
        let large = typeSize.isAccessibilitySize
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                title
                if !large {
                    Spacer(minLength: 0)
                    controls
                }
            }
            if !file.path.parent.isRoot {
                Text(file.path.parent.segments.joined(separator: " / "))
                    .font(.footnote.monospaced())
                    .foregroundStyle(Color.primary.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
                    .accessibilityLabel("In \(file.path.parent.segments.joined(separator: ", "))")
            }
            if large {
                controls
                    .padding(.top, 12)
            }
            if let commit = file.lastCommit {
                ForgeFileCommitRow(commit: commit, age: commit.when.map { Age.describe($0, from: now()) }, openCommit: openCommit)
                    .padding(.top, 10)
            }
        }
    }

    private var title: some View {
        ViewThatFits(in: .horizontal) {
            Text(file.path.name)
                .font(.system(.title, design: .serif))
                .lineLimit(1)
            Text(file.path.name)
                .font(.system(.title3, design: .serif))
                .lineLimit(1)
            Text(file.path.name)
                .font(.system(.body, design: .serif))
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("File \(file.path.name)")
        .accessibilityAddTraits(.isHeader)
    }

    private var controls: some View {
        HStack(spacing: 8) {
            BlameToggle(file: file, toggle: toggleBlame)
            ForgeCodeOptions(wrapsLines: $wrapsLines, storedScale: $storedScale, blameCollapsed: file.blame == .off ? nil : $blameCollapsed)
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

    private var pinchGesture: some Gesture {
        MagnifyGesture()
            .updating($pinch) { value, state, _ in
                state = value.magnification
            }
            .onEnded { value in
                storedScale = ForgeCodeScale.pinched(ForgeCodeScale.clamp(storedScale), by: Double(value.magnification))
            }
    }

    private func codeStyle(lineCount: Int) -> ForgeCodeStyle {
        ForgeCodeStyle(
            font: codeFont, template: ForgeCodeGutter.template(lineCount: lineCount), wraps: wraps, highlight: file.highlight
        )
    }

    private func estimatedWidth(_ style: ForgeCodeStyle, blamed: Bool) -> CGFloat {
        let font = UIFont.monospacedSystemFont(ofSize: codeSize * scale, weight: .regular)
        let column = ("0" as NSString).size(withAttributes: [.font: font]).width
        let columns = CGFloat(style.template.count + (file.highlight?.widestLine ?? 0))
        let rail: CGFloat = blamed ? railWidth + 4 : 0
        return columns * column + 44 + rail
    }

    private func text(_ lines: [String], omitted: Int) -> some View {
        let style = codeStyle(lineCount: lines.count)
        let segments = BlameSegment.segments(file.blame, lineCount: lines.count)
        let width = style.wraps ? nil : max(viewport, estimatedWidth(style, blamed: !segments.isEmpty))
        return ScrollView(style.wraps ? .vertical : [.horizontal, .vertical]) {
            Group {
                if lines.count > Self.lazyAbove {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        rows(lines, omitted: omitted, style: style, segments: segments)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        rows(lines, omitted: omitted, style: style, segments: segments)
                    }
                }
            }
            .padding(.vertical, 12)
            .frame(minWidth: width, alignment: .leading)
            .coordinateSpace(.named("forge-code"))
            .scaleEffect(ForgeCodeScale.live(storedScale, by: Double(pinch)), anchor: .topLeading)
        }
        .scrollBounceBehavior(.basedOnSize)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { viewport = $0 }
        .padding(.leading, style.wraps ? 0 : Self.edge)
        .simultaneousGesture(pinchGesture)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("forge-file-lines")
    }

    @ViewBuilder private func rows(_ lines: [String], omitted: Int, style: ForgeCodeStyle, segments: [BlameSegment]) -> some View {
        if scrollsHeader {
            VStack(alignment: .leading, spacing: 0) {
                header
                    .padding(.leading, style.wraps ? 20 : 4)
                    .padding(.trailing, 20)
                    .padding(.bottom, 14)
                ForgeRule()
            }
            .padding(.bottom, 8)
            .modifier(ForgeCodeChrome(width: viewport, wraps: style.wraps))
        }
        if case let .failed(problem) = file.blame {
            VStack(spacing: 0) {
                ForgeProblemView(problem: problem, retry: { retryBlame() }, openWeb: openWeb)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
            .modifier(ForgeCodeChrome(width: viewport, wraps: style.wraps))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("forge-blame-problem")
        }
        if case let .loaded(display) = file.blame, let notice = display.notice(shownLines: lines.count) {
            BlameNotice(text: notice)
                .modifier(ForgeCodeChrome(width: viewport, wraps: style.wraps))
        }
        if lines.isEmpty {
            Text("Empty file")
                .font(.subheadline)
                .foregroundStyle(Color.primary.opacity(0.8))
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .modifier(ForgeCodeChrome(width: viewport, wraps: style.wraps))
        }
        if segments.isEmpty {
            ForEach(lines.indices, id: \.self) { index in
                ForgeCodeLine(number: index + 1, line: lines[index], style: style, inset: style.wraps ? 20 : 4)
            }
        } else {
            ForEach(segments) { segment in
                self.segment(segment, lines: lines, style: style)
            }
        }
        if omitted > 0 {
            Text("\(omitted) more lines not shown")
                .font(.footnote)
                .foregroundStyle(Color.primary.opacity(0.8))
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .modifier(ForgeCodeChrome(width: viewport, wraps: style.wraps))
                .accessibilityIdentifier("forge-lines-omitted")
        }
    }

    @ViewBuilder private func segment(_ segment: BlameSegment, lines: [String], style: ForgeCodeStyle) -> some View {
        if typeSize.isAccessibilitySize, !collapsesBlame {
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
                ForgeCodeLine(number: number, line: lines[number - 1], style: style, inset: style.wraps ? 20 : 4)
            }
        } else {
            bandedSegment(segment, lines: lines, style: style)
        }
    }

    private func bandedSegment(_ segment: BlameSegment, lines: [String], style: ForgeCodeStyle) -> some View {
        let lead: CGFloat = style.wraps ? 16 : 4
        return HStack(alignment: .top, spacing: 0) {
            rail(segment)
                .padding(.leading, lead)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(Color.shore)
                .modifier(ForgeSticky(active: !style.wraps))
            VStack(alignment: .leading, spacing: 0) {
                ForEach(segment.lines, id: \.self) { number in
                    ForgeCodeLine(number: number, line: lines[number - 1], style: style, inset: 8)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func rail(_ segment: BlameSegment) -> some View {
        if collapsesBlame {
            BlameStrip(segment: segment, tint: segment.band.map { tint(of: $0) } ?? 0, age: segment.band.flatMap { age(of: $0) }, width: stripWidth)
        } else if case let .band(band, continued, last) = segment.cell {
            BlameBandButton(
                band: band, segment: segment, continued: continued, last: last, tint: tint(of: band), age: age(of: band),
                width: bandWidth, openCommit: openCommit
            )
        } else {
            BlameBandColumn(segment: segment, age: nil, width: bandWidth)
        }
    }

    private func age(of band: BlameDisplay.Band) -> String? {
        band.commit.when.map { Age.describe($0, from: now()) }
    }

    private func tint(of band: BlameDisplay.Band) -> Double {
        if case let .loaded(display) = file.blame { return display.tint(of: band) }
        return 1
    }

    private var placeholderLines: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<8, id: \.self) { index in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("00")
                        .font(codeFont)
                    Text(index.isMultiple(of: 3) ? "struct Placeholder: View {" : "    let line = \"of code\"")
                        .font(codeFont)
                        .lineLimit(1)
                }
                .padding(.horizontal, 20)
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

struct ForgeCodeStyle {
    let font: Font
    let template: String
    let wraps: Bool
    let highlight: ForgeHighlight?
}

private struct ForgeCodeLine: View {
    let number: Int
    let line: String
    let style: ForgeCodeStyle
    let inset: CGFloat

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            gutter
            code
        }
        .fixedSize(horizontal: !style.wraps, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ForgeCodeSpeech.label(line))
        .accessibilityValue("line \(number)")
        .accessibilityRespondsToUserInteraction(false)
        .accessibilityIdentifier("forge-line-\(number)")
    }

    private var gutter: some View {
        ZStack(alignment: .topTrailing) {
            Text(style.template)
                .hidden()
            Text(String(number))
                .accessibilityIdentifier("forge-caption-gutter-\(number)")
        }
        .font(style.font)
        .monospacedDigit()
        .foregroundStyle(Color.primary.opacity(0.8))
        .lineLimit(1)
        .fixedSize()
        .padding(.leading, inset)
        .padding(.trailing, 10)
        .padding(.vertical, 1)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.shore)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(Color.primary.opacity(0.1))
                .frame(width: 1)
                .accessibilityHidden(true)
        }
        .modifier(ForgeSticky(active: !style.wraps))
    }

    @ViewBuilder private var code: some View {
        let text = ForgeCodeText(number: number, line: line, highlight: style.highlight).equatable()
        if style.wraps {
            text
                .font(style.font)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 10)
                .padding(.trailing, 16)
                .padding(.vertical, 1)
                .accessibilityLabel(ForgeCodeSpeech.caption(line))
                .accessibilityIdentifier("forge-code-\(number)")
        } else {
            text
                .font(style.font)
                .lineLimit(1)
                .textSelection(.enabled)
                .fixedSize()
                .padding(.leading, 10)
                .padding(.trailing, 16)
                .padding(.vertical, 1)
                .accessibilityLabel(ForgeCodeSpeech.caption(line))
                .accessibilityIdentifier("forge-code-\(number)")
        }
    }
}

private struct ForgeSticky: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        if active {
            content
                .visualEffect { effect, proxy in
                    let scrolled = proxy.frame(in: .named("forge-code")).minX - proxy.frame(in: .scrollView(axis: .horizontal)).minX
                    return effect.offset(x: max(0, scrolled))
                }
                .zIndex(1)
        } else {
            content
        }
    }
}

private struct ForgeCodeChrome: ViewModifier {
    let width: CGFloat
    let wraps: Bool

    func body(content: Content) -> some View {
        if wraps || width <= 0 {
            content
        } else {
            content
                .frame(width: width, alignment: .leading)
                .modifier(ForgeSticky(active: true))
        }
    }
}

private struct ForgeCodeOptions: View {
    @Binding var wrapsLines: Bool
    @Binding var storedScale: Double
    let blameCollapsed: Binding<Bool>?

    var body: some View {
        Menu {
            Toggle("Wrap lines", isOn: $wrapsLines)
            if let blameCollapsed {
                Toggle("Collapse blame", isOn: blameCollapsed)
            }
            if storedScale != 1 {
                Button("Reset text size") { storedScale = 1 }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.primary.opacity(0.8))
                .frame(minWidth: 44, minHeight: 44)
                .background(Capsule().fill(Color.primary.opacity(0.07)))
                .contentShape(Capsule())
        }
        .accessibilityLabel("Code options")
        .accessibilityIdentifier("forge-code-options")
    }
}

private struct ForgeFileCommitRow: View {
    let commit: CommitRow
    let age: String?
    let openCommit: @MainActor (CommitID) -> Void

    private var facts: [CommitFact] {
        var facts: [CommitFact] = []
        if let author = commit.author { facts.append(CommitFact(kind: .author, text: author)) }
        if let age { facts.append(CommitFact(kind: .age, text: age)) }
        return facts
    }

    var body: some View {
        Button { openCommit(commit.id) } label: {
            rowLabel
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken)
        .accessibilityHint("Opens the commit")
        .accessibilityIdentifier("forge-file-commit")
    }

    private var spoken: String {
        let parts: [String] = ["Last change", commit.subject] + facts.map(\.spoken)
        return parts.joined(separator: ", ")
    }

    private var rowLabel: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(commit.subject)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                if !facts.isEmpty {
                    CommitFactStrip(facts: facts, scope: "file")
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.primary.opacity(0.4))
                .accessibilityHidden(true)
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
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
