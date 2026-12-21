import AeroKit
import SwiftUI
import UrgitKit

struct ForgeDiffView: View {
    let opened: FilePath?
    let rows: [FileChangeRow]
    let openWeb: @MainActor () async -> Void
    var header: AnyView?
    var lead: AnyView?
    var identifier = "forge-diff"
    @ScaledMetric(relativeTo: .body) private var digitWidth = 8.5
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var decor: [FilePath: ForgeDiffDecor] = [:]
    @State private var tracker = ForgeHunkTracker()
    @State private var headerHeights: [FilePath: CGFloat] = [:]
    @State private var above: Set<FilePath>?
    @State private var viewport: CGFloat = 0
    @State private var width: CGFloat = 0
    @State private var contentHeight: CGFloat = 0
    @State private var finalHunkTop: CGFloat?
    @AccessibilityFocusState private var focusedHunk: ForgeHunkAnchor?

    static let splitWidth: CGFloat = 760
    private static let lazyAbove = 1_000
    private static let reachSlack: CGFloat = 28
    private static let estimatedHeader: CGFloat = 110
    nonisolated private static let contentSpace = "forge-diff-content"

    private var row: FileChangeRow? {
        guard let opened else { return nil }
        return rows.first { $0.id == opened }
    }

    private var showsPatches: Bool {
        guard opened != nil else { return true }
        if case .patch? = row?.diff { return true }
        return false
    }

    private var pins: Bool {
        !typeSize.isAccessibilitySize
    }

    private var splits: Bool {
        Self.splits(width: width, accessibilitySize: typeSize.isAccessibilitySize)
    }

    static func splits(width: CGFloat, accessibilitySize: Bool) -> Bool {
        width >= splitWidth && !accessibilitySize
    }

    var body: some View {
        Group {
            if let opened, !showsPatches {
                VStack(alignment: .leading, spacing: 0) {
                    ForgeDiffTitle(path: opened, row: row, scope: "diff")
                        .padding(.horizontal, 20)
                        .padding(.top, 18)
                        .padding(.bottom, 14)
                    ForgeRule()
                    content
                }
            } else {
                patchScreen
            }
        }
        .forgeSheet()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }

    @ViewBuilder private var content: some View {
        switch row?.diff {
        case nil, .pending?, .patch?:
            placeholderLines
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
        case let .exceeded(exceeded, oldLineCount, newLineCount)?:
            withheld("Not compared", Self.exceededMessage(exceeded, before: oldLineCount, after: newLineCount), web: true)
        }
    }

    private var patchScreen: some View {
        let files = ForgeDiffSections.files(rows, opened: opened, above: above)
        let anchors = ForgeHunkNavigation.anchors(files)
        return ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: 0) {
                if let header {
                    header
                }
                if anchors.count > 1 {
                    ForgeHunkBar(tracker: tracker, anchors: anchors) { target in
                        jump(to: target, proxy: proxy)
                    }
                    ForgeRule()
                }
                ScrollView {
                    sections(files, last: anchors.count > 1 ? anchors.last : nil)
                        .coordinateSpace(.named(Self.contentSpace))
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                        .padding(.bottom, 12 + (anchors.count > 1 ? runway(after: anchors.last) : 0))
                }
                .scrollBounceBehavior(.basedOnSize)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { viewport = $0 }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("forge-diff-lines")
            }
            .onAppear { arrive(files, proxy: proxy) }
        }
        .task(id: files.map(\.id)) { await loadDecor(files) }
    }

    private func runway(after last: ForgeHunkAnchor?) -> CGFloat {
        guard let last, let finalHunkTop else { return 0 }
        let lift = pins ? (headerHeights[last.file] ?? Self.estimatedHeader) : 0
        return ForgeHunkNavigation.runway(viewport: viewport, tail: contentHeight - finalHunkTop, lift: lift)
    }

    private func arrive(_ files: [ForgeDiffFile], proxy: ScrollViewProxy) {
        guard above == nil else { return }
        above = Set(files.prefix { !$0.isOpened }.map(\.id))
        if let opened, files.first?.isOpened == false {
            proxy.scrollTo(ForgeDiffTarget.file(opened), anchor: .top)
        }
    }

    private func jump(to target: ForgeHunkAnchor, proxy: ScrollViewProxy) {
        let lift = pins ? (headerHeights[target.file] ?? Self.estimatedHeader) : 0
        let anchor = UnitPoint(x: 0, y: viewport > 0 ? min(lift / viewport, 1) : 0)
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) {
            proxy.scrollTo(ForgeDiffTarget.hunk(target), anchor: anchor)
        }
        focusedHunk = target
    }

    private func loadDecor(_ files: [ForgeDiffFile]) async {
        let pending = files.filter { decor[$0.id] == nil }.sorted { $0.isOpened && !$1.isOpened }
        for file in pending {
            let patch = file.patch
            let language = Syntax.Language(file.id)
            let work = Task.detached(priority: .userInitiated) {
                ForgeDiffDecor.make(patch, language: language) { Task.isCancelled }
            }
            let made = await withTaskCancellationHandler {
                await work.value
            } onCancel: {
                work.cancel()
            }
            guard let made, !Task.isCancelled else { return }
            decor[file.id] = made
        }
    }

    @ViewBuilder private func sections(_ files: [ForgeDiffFile], last: ForgeHunkAnchor?) -> some View {
        let total = files.reduce(0) { sum, file in sum + file.patch.hunks.reduce(0) { $0 + $1.lines.count } }
        if total > Self.lazyAbove {
            LazyVStack(alignment: .leading, spacing: 0, pinnedViews: pins ? [.sectionHeaders] : []) {
                if let lead {
                    lead
                }
                ForEach(files) { file in
                    Section {
                        fileBody(file, last: last)
                    } header: {
                        fileHeader(file, sticky: false)
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                if let lead {
                    lead
                }
                ForEach(files) { file in
                    VStack(alignment: .leading, spacing: 0) {
                        fileHeader(file, sticky: pins)
                        fileBody(file, last: last)
                    }
                    .coordinateSpace(.named(ForgeDiffTarget.file(file.id)))
                }
            }
        }
    }

    private func fileHeader(_ file: ForgeDiffFile, sticky: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear
                .frame(height: 0)
                .id(ForgeDiffTarget.file(file.id))
                .accessibilityHidden(true)
            ForgeDiffTitle(path: file.id, row: file.row, scope: file.scope)
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 12)
            ForgeRule()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.shore)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(file.id("forge-diff-file"))
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerHeights[file.id] = $0 }
        .modifier(ForgeStickyHeader(active: sticky, space: ForgeDiffTarget.file(file.id)))
    }

    @ViewBuilder private func fileBody(_ file: ForgeDiffFile, last: ForgeHunkAnchor?) -> some View {
        let gutter = digitWidth * CGFloat(max(2, String(max(file.patch.oldLineCount, file.patch.newLineCount)).count))
        let fileDecor = self.decor[file.id]
        if file.patch.endingsChanged {
            Text("Line endings also changed")
                .font(.footnote)
                .foregroundStyle(Color.primary.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .accessibilityIdentifier(file.id("forge-diff-endings"))
        }
        ForEach(Array(file.patch.hunks.enumerated()), id: \.offset) { index, hunk in
            hunkMarker(ForgeHunkAnchor(file: file.id, hunk: index + 1), file: file)
            hunkHeader(hunk, file: file, number: index + 1, isFinal: last == ForgeHunkAnchor(file: file.id, hunk: index + 1))
                .padding(.top, 12)
            if splits {
                ForEach(ForgeSplitRows.rows(hunk), id: \.self) { split in
                    splitRow(split, hunk: hunk, index: index, file: file, gutter: gutter, decor: fileDecor)
                }
            } else {
                ForEach(Array(hunk.lines.enumerated()), id: \.offset) { offset, line in
                    let model = DiffLineModel(
                        line, tokens: fileDecor?.tokens(hunk: index, line: offset) ?? [], marks: fileDecor?.marks(hunk: index, line: offset) ?? []
                    )
                    ForgeDiffLineRow(model: model, ids: DiffLineIDs(file: file, hunk: index + 1, number: offset + 1), gutter: gutter, digitWidth: digitWidth)
                        .equatable()
                    if model.missingNewline {
                        noNewline(file: file, gutter: gutter)
                    }
                }
            }
        }
    }

    private func hunkMarker(_ anchor: ForgeHunkAnchor, file: ForgeDiffFile) -> some View {
        Color.clear
            .frame(height: 0)
            .id(ForgeDiffTarget.hunk(anchor))
            .accessibilityHidden(true)
    }

    private func hunkHeader(_ hunk: LineDiff.Hunk, file: ForgeDiffFile, number: Int, isFinal: Bool) -> some View {
        let anchor = ForgeHunkAnchor(file: file.id, hunk: number)
        let limit = (pins ? (headerHeights[file.id] ?? Self.estimatedHeader) : 0) + Self.reachSlack
        let tracker = self.tracker
        return Text(hunk.header)
            .font(.footnote.monospaced())
            .foregroundStyle(Color.primary.opacity(0.8))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.05))
            .accessibilityLabel(Self.spokenHeader(hunk, number: number))
            .accessibilityIdentifier(file.id("forge-diff-hunk", number))
            .accessibilityFocused($focusedHunk, equals: anchor)
            .onGeometryChange(for: Bool.self) { proxy in
                proxy.frame(in: .scrollView(axis: .vertical)).minY <= limit
            } action: { isReached in
                tracker.mark(anchor, reached: isReached)
            }
            .onGeometryChange(for: CGFloat?.self) { proxy in
                isFinal ? proxy.frame(in: .named(Self.contentSpace)).minY : nil
            } action: { top in
                if let top { finalHunkTop = top }
            }
    }

    @ViewBuilder private func splitRow(
        _ split: ForgeSplitRow, hunk: LineDiff.Hunk, index: Int, file: ForgeDiffFile, gutter: CGFloat, decor: ForgeDiffDecor?
    ) -> some View {
        switch split {
        case let .context(offset):
            ForgeSplitContextRow(
                model: Self.model(hunk, index: index, offset: offset, decor: decor),
                ids: DiffLineIDs(file: file, hunk: index + 1, number: offset + 1), gutter: gutter, digitWidth: digitWidth
            )
        case let .change(old, new):
            let left = old.map { ForgeSplitLine(model: Self.model(hunk, index: index, offset: $0, decor: decor), ids: DiffLineIDs(file: file, hunk: index + 1, number: $0 + 1)) }
            let right = new.map { ForgeSplitLine(model: Self.model(hunk, index: index, offset: $0, decor: decor), ids: DiffLineIDs(file: file, hunk: index + 1, number: $0 + 1)) }
            HStack(alignment: .top, spacing: 0) {
                ForgeSplitCell(line: left, gutter: gutter, digitWidth: digitWidth)
                Rectangle()
                    .fill(Color.primary.opacity(0.1))
                    .frame(width: 1)
                    .accessibilityHidden(true)
                ForgeSplitCell(line: right, gutter: gutter, digitWidth: digitWidth)
            }
            .fixedSize(horizontal: false, vertical: true)
            if left?.model.missingNewline == true || right?.model.missingNewline == true {
                noNewline(file: file, gutter: gutter)
            }
        }
    }

    private static func model(_ hunk: LineDiff.Hunk, index: Int, offset: Int, decor: ForgeDiffDecor?) -> DiffLineModel {
        DiffLineModel(hunk.lines[offset], tokens: decor?.tokens(hunk: index, line: offset) ?? [], marks: decor?.marks(hunk: index, line: offset) ?? [])
    }

    private func noNewline(file: ForgeDiffFile, gutter: CGFloat) -> some View {
        let gutters: CGFloat = splits ? gutter + 8 : gutter * 2 + 16
        let lead: CGFloat = 16 + gutters + digitWidth + 8
        return Text("No newline at end of file")
            .font(.footnote)
            .foregroundStyle(Color.primary.opacity(0.8))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.leading, lead)
            .padding(.trailing, 16)
            .padding(.vertical, 2)
            .accessibilityIdentifier(file.id("forge-diff-no-newline"))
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

    private static func exceededMessage(_ exceeded: LineDiff.Exceeded, before: Int, after: Int) -> String {
        switch exceeded {
        case let .lines(count):
            "\(lines(count)) is more than Aero compares on the phone."
        case let .bytes(count):
            "\(ByteSize.describe(count)) is more than Aero compares on the phone."
        case .steps:
            "\(lines(before)) before, \(lines(after)) after. The change is too tangled to compare on the phone."
        case .stopped:
            "The comparison was stopped before it finished."
        }
    }
}


extension FileChangeRow {
    var headerFacts: [CommitFact] {
        var facts = [CommitFact(kind: .change, text: kind.title)]
        if case let .patch(patch) = diff {
            facts.append(CommitFact(
                kind: .counts, text: Self.counts(added: patch.added, deleted: patch.deleted), spoken: "\(patch.added) added, \(patch.deleted) deleted"
            ))
        }
        return facts
    }
}

enum ForgeDiffTarget: Hashable, Sendable {
    case file(FilePath)
    case hunk(ForgeHunkAnchor)
}

@MainActor @Observable final class ForgeHunkTracker {
    private(set) var reached: Set<ForgeHunkAnchor> = []

    func mark(_ anchor: ForgeHunkAnchor, reached isReached: Bool) {
        if isReached {
            if !reached.contains(anchor) { reached.insert(anchor) }
        } else if reached.contains(anchor) {
            reached.remove(anchor)
        }
    }
}

private struct ForgeHunkBar: View {
    let tracker: ForgeHunkTracker
    let anchors: [ForgeHunkAnchor]
    let jump: @MainActor (ForgeHunkAnchor) -> Void

    var body: some View {
        let previous = ForgeHunkNavigation.previous(anchors, reached: tracker.reached)
        let next = ForgeHunkNavigation.next(anchors, reached: tracker.reached)
        HStack(spacing: 0) {
            Text(ForgeHunkNavigation.position(anchors, reached: tracker.reached))
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(Color.primary.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("forge-diff-hunk-position")
            Spacer(minLength: 8)
            button("Previous hunk", systemImage: "chevron.up", id: "forge-diff-previous-hunk", target: previous)
            button("Next hunk", systemImage: "chevron.down", id: "forge-diff-next-hunk", target: next)
        }
        .padding(.leading, 20)
        .padding(.trailing, 8)
    }

    private func button(_ label: String, systemImage: String, id: String, target: ForgeHunkAnchor?) -> some View {
        Button {
            if let target { jump(target) }
        } label: {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(target == nil ? Color.primary.opacity(0.3) : Color.tide)
        .disabled(target == nil)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}

private struct ForgeStickyHeader: ViewModifier {
    let active: Bool
    let space: ForgeDiffTarget

    func body(content: Content) -> some View {
        if active {
            let space = self.space
            content
                .visualEffect { effect, proxy in
                    let top = proxy.frame(in: .scrollView(axis: .vertical)).minY
                    let room = (proxy.bounds(of: .named(space))?.height ?? 0) - proxy.size.height
                    return effect.offset(y: min(max(0, -top), max(0, room)))
                }
                .zIndex(1)
        } else {
            content
        }
    }
}

private struct ForgeDiffTitle: View {
    let path: FilePath
    let row: FileChangeRow?
    let scope: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(path.name)
                .font(.system(.title3, design: .serif))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("File \(path.name)")
                .accessibilityAddTraits(.isHeader)
            if !path.parent.isRoot {
                Text(path.parent.segments.joined(separator: " / "))
                    .font(.footnote.monospaced())
                    .foregroundStyle(Color.primary.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("In \(path.parent.segments.joined(separator: ", "))")
            }
            if let row {
                CommitFactStrip(facts: row.headerFacts, scope: scope)
            }
        }
    }
}

struct DiffLineIDs: Equatable {
    let line: String
    let sign: String
    let code: String
    let old: String
    let new: String

    init(file: ForgeDiffFile, hunk: Int, number: Int) {
        line = file.id("forge-diff-line", hunk, number)
        sign = file.id("forge-diff-sign", hunk, number)
        code = file.id("forge-diff-code", hunk, number)
        old = file.id("forge-caption-gutter-old", hunk, number)
        new = file.id("forge-caption-gutter-new", hunk, number)
    }
}

private struct ForgeDiffLineRow: View, Equatable {
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.model == rhs.model && lhs.ids == rhs.ids && lhs.gutter == rhs.gutter && lhs.digitWidth == rhs.digitWidth
    }

    let model: DiffLineModel
    let ids: DiffLineIDs
    let gutter: CGFloat
    let digitWidth: CGFloat

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            DiffGutterText(number: model.old, width: gutter)
                .accessibilityIdentifier(ids.old)
            DiffGutterText(number: model.new, width: gutter)
                .accessibilityIdentifier(ids.new)
            DiffCode(model: model, ids: ids, digitWidth: digitWidth)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 1)
        .background {
            if let role = model.role {
                ForgeDiffPalette.lineColor(role)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.spoken)
        .accessibilityValue(model.value)
        .accessibilityIdentifier(ids.line)
    }
}

private struct DiffCode: View {
    let model: DiffLineModel
    let ids: DiffLineIDs?
    let digitWidth: CGFloat

    var body: some View {
        Text(model.sign)
            .font(.body.monospaced())
            .frame(width: digitWidth, alignment: .center)
            .accessibilityIdentifier(ids?.sign ?? "")
        Text(model.attributed)
            .font(.body.monospaced())
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier(ids?.code ?? "")
    }
}

private struct DiffGutterText: View {
    let number: Int?
    let width: CGFloat

    var body: some View {
        Text(number.map { String($0) } ?? "")
            .font(.footnote.monospaced())
            .monospacedDigit()
            .foregroundStyle(Color.primary.opacity(0.8))
            .frame(width: width, alignment: .trailing)
    }
}

private struct ForgeSplitLine {
    let model: DiffLineModel
    let ids: DiffLineIDs
}

private struct ForgeSplitContextRow: View {
    let model: DiffLineModel
    let ids: DiffLineIDs
    let gutter: CGFloat
    let digitWidth: CGFloat

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            side(number: model.old, ids: nil)
            Rectangle()
                .fill(Color.primary.opacity(0.1))
                .frame(width: 1)
                .accessibilityHidden(true)
            side(number: model.new, ids: ids)
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.spoken)
        .accessibilityValue(model.value)
        .accessibilityIdentifier(ids.line)
    }

    private func side(number: Int?, ids: DiffLineIDs?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            DiffGutterText(number: number, width: gutter)
                .accessibilityIdentifier(ids?.new ?? "")
            DiffCode(model: model, ids: ids, digitWidth: digitWidth)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 1)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

private struct ForgeSplitCell: View {
    let line: ForgeSplitLine?
    let gutter: CGFloat
    let digitWidth: CGFloat

    var body: some View {
        if let line {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                DiffGutterText(number: line.model.old ?? line.model.new, width: gutter)
                    .accessibilityIdentifier(line.model.old == nil ? line.ids.new : line.ids.old)
                DiffCode(model: line.model, ids: line.ids, digitWidth: digitWidth)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 1)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background {
                if let role = line.model.role {
                    ForgeDiffPalette.lineColor(role)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(line.model.spoken)
            .accessibilityValue(line.model.value)
            .accessibilityIdentifier(line.ids.line)
        } else {
            Color.primary.opacity(0.03)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityHidden(true)
        }
    }
}

private struct DiffLineModel: Equatable {
    let old: Int?
    let new: Int?
    let text: String
    let missingNewline: Bool
    let role: ForgeDiffPalette.Role?
    let sign: String
    let tokens: [Syntax.Token]
    let marks: [Range<Int>]

    init(_ line: LineDiff.Line, tokens: [Syntax.Token], marks: [Range<Int>]) {
        self.tokens = tokens
        self.marks = marks
        switch line {
        case let .context(old, new, text):
            self.old = old
            self.new = new
            self.text = text
            missingNewline = false
            role = nil
            sign = " "
        case let .deleted(old, text, _, missingNewline):
            self.old = old
            new = nil
            self.text = text
            self.missingNewline = missingNewline
            role = .deleted
            sign = "−"
        case let .added(new, text, _, missingNewline):
            old = nil
            self.new = new
            self.text = text
            self.missingNewline = missingNewline
            role = .added
            sign = "+"
        }
    }

    var attributed: AttributedString {
        ForgeDiffText.attributed(text, tokens: tokens, marks: marks, role: role)
    }

    var spoken: String {
        [role?.spoken, text.isEmpty ? "Blank line" : text, missingNewline ? "No newline at end of file" : nil]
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
