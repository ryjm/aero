import AeroKit
import SwiftUI
import UIKit
import UrgitKit

struct ForgeHistoryView: View {
    let header: AnyView
    let history: HistoryState
    let repository: Repository
    let route: ForgeRoute
    let attempt: Int
    let revision: GitRevision
    let revisionName: String
    let now: @MainActor () -> Date
    let openCommit: @MainActor (CommitID) -> Void
    let loadHistory: @MainActor () async -> Void
    let loadMore: @MainActor () -> Void
    let retry: @MainActor () -> Void
    let openWeb: @MainActor () async -> Void
    @Environment(\.calendar) private var calendar

    static let pageCap = 10_000
    private static let lazyAbove = 1_000
    nonisolated private static let space = "forge-history-scroll"

    var body: some View {
        VStack(spacing: 0) {
            switch history {
            case .idle, .loading:
                ScrollView {
                    VStack(spacing: 0) {
                        header
                        placeholderRows
                    }
                    .forgeHistoryContent()
                }
                .scrollBounceBehavior(.basedOnSize)
            case .empty:
                ScrollView {
                    VStack(spacing: 0) {
                        header
                        Text("No commits on \(revisionName)")
                            .font(.subheadline)
                            .foregroundStyle(Color.primary.opacity(0.8))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(20)
                            .accessibilityIdentifier("forge-history-empty")
                    }
                    .forgeHistoryContent()
                }
                .scrollBounceBehavior(.basedOnSize)
            case let .failed(problem):
                ScrollView {
                    VStack(spacing: 0) {
                        header
                        ForgeProblemView(problem: problem, retry: { retry() }, openWeb: openWeb)
                            .padding(16)
                    }
                    .forgeHistoryContent()
                }
                .scrollBounceBehavior(.basedOnSize)
            case let .loaded(rows, total, more, _):
                list(rows, total: total, more: more)
            }
        }
        .task(id: HistoryLoadKey(route: route, revision: revision, attempt: attempt, history: history)) { await loadHistory() }
    }

    private func list(_ rows: [CommitRow], total: HistoryCount, more: HistoryState.More) -> some View {
        GeometryReader { viewport in
            ScrollView {
                if rows.count > Self.lazyAbove {
                    LazyVStack(spacing: 0) {
                        header
                        listRows(rows, total: total, more: more, viewportHeight: viewport.size.height)
                    }
                    .forgeHistoryContent()
                } else {
                    VStack(spacing: 0) {
                        header
                        listRows(rows, total: total, more: more, viewportHeight: viewport.size.height)
                    }
                    .forgeHistoryContent()
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .coordinateSpace(.named(Self.space))
        }
    }

    @ViewBuilder private func listRows(_ rows: [CommitRow], total: HistoryCount, more: HistoryState.More, viewportHeight: CGFloat) -> some View {
        let refs = CommitRef.byCommit(in: repository)
        let today = now()
        Color.clear.frame(height: 6)
        ForEach(HistoryEntry.list(rows)) { entry in
            let day = HistoryDay.header(for: entry.row, after: entry.previous, now: today, calendar: calendar)
            commitRow(entry.row, header: day, refs: refs[entry.id] ?? [])
        }
        footer(more, total: total, viewportHeight: viewportHeight)
        Color.clear.frame(height: 6)
    }

    private func commitRow(_ row: CommitRow, header: String?, refs: [CommitRef]) -> some View {
        ForgeCommitRowView(row: row, header: header, refs: refs, age: row.when.map { Age.describe($0, from: now()) }, open: openCommit)
    }

    @ViewBuilder private func footer(_ more: HistoryState.More, total: HistoryCount, viewportHeight: CGFloat) -> some View {
        switch more {
        case let .available(cursor):
            loadingRow
                .onGeometryChange(for: Bool.self) { proxy in
                    proxy.frame(in: .named(Self.space)).minY < viewportHeight
                } action: { visible in
                    if visible { loadMore() }
                }
                .id(cursor)
        case .loading:
            loadingRow
        case let .failed(_, problem):
            VStack(spacing: 0) {
                ForgeProblemView(problem: problem, retry: { loadMore() }, openWeb: openWeb)
            }
            .padding(16)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("forge-history-more-failed")
        case .end:
            Text(Self.describe(total))
                .font(.footnote)
                .fontWeight(.medium)
                .monospacedDigit()
                .foregroundStyle(Color.primary.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .accessibilityIdentifier("forge-history-end")
        case let .capped(beyond):
            VStack(alignment: .leading, spacing: 6) {
                Text(Self.describe(total, shown: beyond))
                    .font(.footnote)
                    .fontWeight(.medium)
                    .monospacedDigit()
                    .foregroundStyle(Color.primary.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
                Text("The ship pages \(Self.grouped(Self.pageCap)) commits; open on web for the rest.")
                    .font(.footnote)
                    .foregroundStyle(Color.primary.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
                OpenOnWebButton(openWeb: openWeb)
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .padding(.top, 4)
                    .accessibilityIdentifier("forge-history-capped-web")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("forge-history-capped")
        }
    }

    private var loadingRow: some View {
        placeholderRow
            .redacted(reason: .placeholder)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Loading more commits")
            .accessibilityIdentifier("forge-history-more")
    }

    private var placeholderRows: some View {
        VStack(spacing: 0) {
            ForEach(0..<6, id: \.self) { _ in
                placeholderRow
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .redacted(reason: .placeholder)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading history")
    }

    private var placeholderRow: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Commit subject of an average length").font(.body)
            Text("Author · 3 h · 0a1b2c3").font(.footnote)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
    }

    static func describe(_ total: HistoryCount) -> String {
        switch total {
        case let .exact(count): count == 1 ? "1 commit" : "\(grouped(count)) commits"
        case let .atLeast(count): "At least \(grouped(count)) commits"
        }
    }

    static func describe(_ total: HistoryCount, shown: Int) -> String {
        switch total {
        case let .exact(count): "\(grouped(shown)) of \(grouped(count)) commits"
        case let .atLeast(count): "\(grouped(shown)) of at least \(grouped(count)) commits"
        }
    }

    nonisolated static func grouped(_ count: Int) -> String {
        let digits = String(count)
        let length = digits.utf8.count
        var text = ""
        for (index, digit) in digits.enumerated() {
            if index > 0, (length - index).isMultiple(of: 3) {
                text.append("\u{202F}")
            }
            text.append(digit)
        }
        return text
    }
}

struct ForgeCommitRowView: View {
    let row: CommitRow
    let header: String?
    let refs: [CommitRef]
    let age: String?
    let open: @MainActor (CommitID) -> Void
    @ScaledMetric(relativeTo: .body) private var nodeY = 21.0

    var body: some View {
        let gutter = HistoryLanes.width
        return VStack(alignment: .leading, spacing: 0) {
            if let header {
                dayHeader(header, row: row, gutter: gutter)
            }
            VStack(spacing: 0) {
                Button { open(row.id) } label: {
                    rowLabel(row, age: age, refs: refs, gutter: gutter)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button(row.copyTitle, systemImage: "doc.on.doc") { Self.copy(row) }
                }
                .accessibilityLabel(row.spoken(age: age, refs: refs))
                .accessibilityHint("Opens the commit")
                .accessibilityAction(named: row.copyTitle) { Self.copy(row) }
                .accessibilityIdentifier("forge-commit-row-\(row.label)")
                ForgeRule().padding(.leading, gutter)
            }
            .background(alignment: .leading) {
                if let cell = row.cell {
                    HistoryGraph(cell: cell, ring: row.isMerge || refs.contains(.head), nodeY: nodeY)
                        .frame(width: gutter)
                }
            }
        }
    }

    private func dayHeader(_ title: String, row: CommitRow, gutter: CGFloat) -> some View {
        Text(title)
            .font(AeroTypography.sectionTitle)
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, gutter)
            .padding(.trailing, 20)
            .padding(.top, 18)
            .padding(.bottom, 4)
            .background(alignment: .leading) {
                if let cell = row.cell {
                    HistoryGraph(through: cell)
                        .frame(width: gutter)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(title))
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("forge-history-day-\(row.label)")
    }

    private func rowLabel(_ row: CommitRow, age: String?, refs: [CommitRef], gutter: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(CommitSubject.shortened(row.subject))
                    .font(.body)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("forge-subject-commit-\(row.label)")
                HStack(alignment: .top, spacing: 6) {
                    if let author = row.author {
                        AuthorTile(name: author)
                    }
                    CommitFactStrip(row: row, age: age)
                }
                if !refs.isEmpty {
                    ForgeFlow(spacing: 6) {
                        ForEach(Array(refs.enumerated()), id: \.offset) { _, ref in
                            RefChip(ref: ref, scope: "commit-\(row.label)")
                        }
                    }
                    .padding(.top, 2)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.primary.opacity(0.4))
                .padding(.top, 4)
                .accessibilityHidden(true)
        }
        .padding(.leading, gutter)
        .padding(.trailing, 20)
        .padding(.vertical, 10)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private static func copy(_ row: CommitRow) {
        UIPasteboard.general.string = row.copyText
    }
}

struct CommitFactStrip: View {
    let facts: [CommitFact]
    let scope: String
    @Environment(\.dynamicTypeSize) private var typeSize

    init(row: CommitRow, age: String?) {
        self.init(facts: row.facts(age: age), scope: "commit-\(row.label)")
    }

    init(facts: [CommitFact], scope: String) {
        self.facts = facts
        self.scope = scope
    }

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(facts) { fact in
                    caption(fact)
                }
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                ForEach(facts.indices, id: \.self) { index in
                    if index > 0 {
                        Text("·")
                            .font(.footnote)
                            .foregroundStyle(Color.primary.opacity(0.8))
                            .accessibilityHidden(true)
                    }
                    caption(facts[index])
                }
            }
        }
    }

    private func caption(_ fact: CommitFact) -> some View {
        Text(fact.text)
            .font(fact.kind.isMonospaced ? .footnote.monospaced() : .footnote)
            .fontWeight(fact.kind.isEmphasised ? .medium : .regular)
            .monospacedDigit()
            .fixedSize(horizontal: fact.kind != .author, vertical: true)
            .foregroundStyle(Color.primary.opacity(0.8))
            .accessibilityLabel(fact.spoken)
            .accessibilityIdentifier("forge-caption-\(fact.kind.rawValue)-\(scope)")
    }
}

struct CommitFact: Identifiable {
    enum Kind: String {
        case author
        case age
        case label
        case merge
        case change
        case counts

        var isMonospaced: Bool {
            switch self {
            case .label, .counts: true
            case .author, .age, .merge, .change: false
            }
        }

        var isEmphasised: Bool {
            switch self {
            case .age, .label, .counts: true
            case .author, .merge, .change: false
            }
        }
    }

    let kind: Kind
    let text: String
    let spoken: String

    init(kind: Kind, text: String, spoken: String? = nil) {
        self.kind = kind
        self.text = text
        self.spoken = spoken ?? text
    }

    var id: Kind { kind }
}

private struct HistoryEntry: Identifiable {
    let row: CommitRow
    let previous: CommitRow?

    var id: CommitID { row.id }

    static func list(_ rows: [CommitRow]) -> [HistoryEntry] {
        rows.indices.map { index in
            HistoryEntry(row: rows[index], previous: index > 0 ? rows[index - 1] : nil)
        }
    }
}

extension CommitRow {
    func facts(age: String?) -> [CommitFact] {
        var facts: [CommitFact] = []
        if let author { facts.append(CommitFact(kind: .author, text: author)) }
        if let age { facts.append(CommitFact(kind: .age, text: age)) }
        facts.append(CommitFact(kind: .label, text: label))
        if isMerge { facts.append(CommitFact(kind: .merge, text: "merge")) }
        return facts
    }

    func spoken(age: String?, refs: [CommitRef]) -> String {
        ([CommitSubject.shortened(subject)] + facts(age: age).map(\.text) + refs.map(\.spoken)).joined(separator: ", ")
    }
}

enum HistoryLanes {
    static let spacing: CGFloat = 12
    static let margin: CGFloat = 14

    static let width = x(HistoryState.laneLimit) + margin

    static func x(_ lane: Int) -> CGFloat {
        margin + CGFloat(lane) * spacing
    }
}

enum HistoryInk {
    static let muted = [0.78, 0.66]
    static let increasedMuted = [0.9, 0.8]

    static func tone(_ lane: Int, dark: Bool, increased: Bool) -> DocketColor {
        let tide = dark ? DocketColor.tideDark : DocketColor.tideLight
        guard lane > 0 else { return tide }
        let opacities = increased ? increasedMuted : muted
        return blend(tide, opacities[(lane - 1) % opacities.count], over: dark ? .shoreDark : .shoreLight)
    }

    static func blend(_ top: DocketColor, _ opacity: Double, over base: DocketColor) -> DocketColor {
        DocketColor(
            red: base.red + (top.red - base.red) * opacity,
            green: base.green + (top.green - base.green) * opacity,
            blue: base.blue + (top.blue - base.blue) * opacity
        )
    }

    static func color(_ lane: Int, increased: Bool) -> Color {
        let lanes = increased ? increasedLanes : standardLanes
        return lanes[min(max(lane, 0), lanes.count - 1)]
    }

    private static let standardLanes = palette(increased: false)
    private static let increasedLanes = palette(increased: true)

    private static func palette(increased: Bool) -> [Color] {
        (0...HistoryState.laneLimit).map { lane in
            let light = tone(lane, dark: false, increased: increased)
            let dark = tone(lane, dark: true, increased: increased)
            return Color(UIColor { traits in
                let ink = traits.userInterfaceStyle == .dark ? dark : light
                return UIColor(red: ink.red, green: ink.green, blue: ink.blue, alpha: 1)
            })
        }
    }
}

struct HistoryGraph: View {
    private let cell: CommitGraph<CommitID>.Row
    private let ring: Bool
    private let nodeY: CGFloat
    private let isThrough: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    init(cell: CommitGraph<CommitID>.Row, ring: Bool, nodeY: CGFloat) {
        self.cell = cell
        self.ring = ring
        self.nodeY = nodeY
        isThrough = false
    }

    init(through cell: CommitGraph<CommitID>.Row) {
        self.cell = cell
        ring = false
        nodeY = 0
        isThrough = true
    }

    var body: some View {
        let cell = cell
        let ring = ring
        let isThrough = isThrough
        let nodeY = nodeY
        let increased = contrast == .increased
        return Canvas { context, size in
            let draw = HistoryPen(context: context, height: size.height, nodeY: min(nodeY, size.height / 2), increased: increased)
            if isThrough {
                draw.through(cell)
            } else {
                draw.row(cell, ring: ring)
            }
        }
        .accessibilityHidden(true)
    }
}

private struct HistoryPen {
    let context: GraphicsContext
    let height: CGFloat
    let nodeY: CGFloat
    let increased: Bool

    private static let overflow = HistoryState.laneLimit

    func color(_ lane: Int) -> Color {
        HistoryInk.color(lane, increased: increased)
    }

    func style(_ lane: Int) -> StrokeStyle {
        lane >= Self.overflow
            ? StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [2, 3])
            : StrokeStyle(lineWidth: 2, lineCap: .round)
    }

    func through(_ cell: CommitGraph<CommitID>.Row) {
        var lanes = cell.passing.map(\.from)
        if cell.enters { lanes.append(cell.lane) }
        for lane in Set(lanes) {
            line(lane, from: 0, to: height)
        }
    }

    func row(_ cell: CommitGraph<CommitID>.Row, ring: Bool) {
        for edge in cell.passing {
            if edge.from == edge.to {
                line(edge.from, from: 0, to: height)
            } else {
                curve(from: CGPoint(x: HistoryLanes.x(edge.from), y: 0), to: CGPoint(x: HistoryLanes.x(edge.to), y: height), lane: max(edge.from, edge.to))
            }
        }
        if cell.enters {
            line(cell.lane, from: 0, to: nodeY)
        }
        let center = CGPoint(x: HistoryLanes.x(cell.lane), y: nodeY)
        for edge in cell.exits {
            if edge.from == edge.to {
                line(edge.from, from: nodeY, to: height)
            } else {
                curve(from: center, to: CGPoint(x: HistoryLanes.x(edge.to), y: height), lane: max(edge.from, edge.to))
            }
        }
        node(center, lane: cell.lane, ring: ring)
    }

    private func line(_ lane: Int, from top: CGFloat, to bottom: CGFloat) {
        var path = Path()
        path.move(to: CGPoint(x: HistoryLanes.x(lane), y: top))
        path.addLine(to: CGPoint(x: HistoryLanes.x(lane), y: bottom))
        context.stroke(path, with: .color(color(lane)), style: style(lane))
    }

    private func curve(from start: CGPoint, to end: CGPoint, lane: Int) {
        let span = end.y - start.y
        var path = Path()
        path.move(to: start)
        path.addCurve(
            to: end,
            control1: CGPoint(x: start.x, y: start.y + span * 0.6),
            control2: CGPoint(x: end.x, y: start.y + span * 0.4)
        )
        context.stroke(path, with: .color(color(lane)), style: style(lane))
    }

    private func node(_ center: CGPoint, lane: Int, ring: Bool) {
        let radius: CGFloat = ring ? 4.5 : 4
        let bounds = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        if ring {
            context.fill(Path(ellipseIn: bounds), with: .color(Color.shore))
            context.stroke(Path(ellipseIn: bounds), with: .color(color(lane)), lineWidth: 2)
        } else {
            context.fill(Path(ellipseIn: bounds), with: .color(color(lane)))
        }
    }
}

struct AuthorTile: View {
    let name: String
    @ScaledMetric(relativeTo: .footnote) private var side = 15.0

    var body: some View {
        let cells = AuthorGlyph.cells(for: name)
        Canvas { context, size in
            let count = CGFloat(AuthorGlyph.side + 1)
            let step = size.width / count
            let inset = step / 2
            for index in cells.indices where cells[index] {
                let row = index / AuthorGlyph.side
                let column = index % AuthorGlyph.side
                let rect = CGRect(x: inset + CGFloat(column) * step, y: inset + CGFloat(row) * step, width: step, height: step)
                context.fill(Path(rect), with: .color(Color.primary.opacity(0.75)))
            }
        }
        .frame(width: side, height: side)
        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 3.5, style: .continuous))
        .padding(.top, 1)
        .accessibilityHidden(true)
    }
}

struct RefChip: View {
    let ref: CommitRef
    let scope: String

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            if case .tag = ref {
                Image(systemName: "tag")
                    .font(.caption2.weight(.semibold))
                    .accessibilityHidden(true)
            }
            Text(ref.text)
                .font(.caption.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background {
            switch ref {
            case .head: shape.strokeBorder(Color.tide, lineWidth: 1)
            case .branch: shape.fill(Color.tide)
            case .tag: shape.fill(Color.primary.opacity(0.08))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(ref.spoken)
        .accessibilityIdentifier("forge-ref-\(ref.id)-\(scope)")
    }

    private var foreground: Color {
        switch ref {
        case .head: Color.tide
        case .branch: Color.shore
        case .tag: Color.primary
        }
    }
}

struct ForgeFlow: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = arrange(subviews, width: proposal.width ?? .infinity)
        let width = frames.map(\.maxX).max() ?? 0
        let height = frames.map(\.maxY).max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = arrange(subviews, width: bounds.width)
        for (subview, frame) in zip(subviews, frames) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(width: frame.width, height: frame.height)
            )
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        var frames: [CGRect] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var line: CGFloat = 0
        for subview in subviews {
            let ideal = subview.sizeThatFits(.unspecified)
            let size = ideal.width <= width ? ideal : subview.sizeThatFits(ProposedViewSize(width: width, height: nil))
            if x > 0, x + size.width > width {
                x = 0
                y += line + spacing
                line = 0
            }
            frames.append(CGRect(x: x, y: y, width: min(size.width, width), height: size.height))
            x += size.width + spacing
            line = max(line, size.height)
        }
        return frames
    }
}

private extension View {
    func forgeHistoryContent() -> some View {
        accessibilityElement(children: .contain)
            .accessibilityIdentifier("forge-history")
    }
}
