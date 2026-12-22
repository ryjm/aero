import SwiftUI
import UIKit

enum SeerInk {
    static let desk = pair(0xEFEAE0, 0x14120F)
    static let card = pair(0xFFFDF8, 0x201D18)
    static let recess = pair(0xE6E0D3, 0x2A261F)
    static let ink = pair(0x211E19, 0xEFE9DC)
    static let muted = pair(0x5D574C, 0xB0A897)
    private static let lightEdge: UInt32 = 0x8A8272
    private static let darkEdge: UInt32 = 0x7D7566
    static let edge = pair(lightEdge, darkEdge)
    static let accent = pair(0x2B41B8, 0x9AABFF)
    static let onAccent = pair(0xFFFDF8, 0x10142B)
    static let accentWash = pair(0xE8EAFA, 0x23263A)
    static let danger = pair(0xA5291C, 0xFF9285)
    static let ok = pair(0x1F6B35, 0x86C795)
    static let warn = pair(0x7A4D00, 0xDCAE58)

    static let line = Color(UIColor { traits in
        let dark = traits.userInterfaceStyle == .dark
        if traits.accessibilityContrast == .high { return rgb(dark ? darkEdge : lightEdge) }
        return rgb(dark ? 0x3A352C : 0xD6CFBF)
    })

    static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? rgb(dark) : rgb(light) })
    }

    private static func rgb(_ hex: UInt32) -> UIColor {
        UIColor(red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

enum SeerRadius {
    static let card: CGFloat = 14
    static let panel: CGFloat = 10
    static let control: CGFloat = 10
}

enum SeerEdgeInk: Int, CaseIterable {
    case moss, indigo, plum, ochre, teal, brick

    init(_ key: StackKey) {
        let hash = key.address.utf8.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }
        self = Self.allCases[Int(hash % 6)]
    }

    var color: Color {
        switch self {
        case .moss: SeerInk.pair(0x6B7D4F, 0x8FA36D)
        case .indigo: SeerInk.pair(0x4A5590, 0x8590CC)
        case .plum: SeerInk.pair(0x7A4F6E, 0xB285A6)
        case .ochre: SeerInk.pair(0xA87D2E, 0xD1A65A)
        case .teal: SeerInk.pair(0x3F7A78, 0x6FB0AD)
        case .brick: SeerInk.pair(0x9C4F3C, 0xCF826D)
        }
    }
}

enum SeerType {
    static let prompt = Font.system(.title2, design: .serif)
    static let answer = Font.system(.title3, design: .serif)
    static let title = Font.system(.title3, design: .serif).weight(.semibold)
    static let heading = Font.system(.title2, design: .serif).weight(.semibold)
}

extension View {
    func seerCardLift() -> some View {
        shadow(color: .black.opacity(0.06), radius: 1, y: 1)
            .shadow(color: .black.opacity(0.08), radius: 12, y: 6)
    }

    func seerSectionHeading() -> some View {
        font(SeerType.heading)
            .foregroundStyle(SeerInk.ink)
            .textCase(nil)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .accessibilityAddTraits(.isHeader)
    }

    func seerPanel() -> some View {
        let panel = RoundedRectangle(cornerRadius: SeerRadius.panel)
        return background(SeerInk.card, in: panel)
            .overlay { panel.strokeBorder(SeerInk.line, lineWidth: 1) }
    }
}

enum SeerTone {
    static let danger = SeerInk.danger
    static let ok = SeerInk.ok
    static let warn = SeerInk.warn
}

struct SeerPileEdges: View {
    let count: Int
    let key: StackKey?

    var body: some View {
        let color = key.map { SeerEdgeInk($0).color } ?? SeerInk.line
        let edge = RoundedRectangle(cornerRadius: SeerRadius.card)
        ZStack {
            ForEach((0..<min(3, max(0, count))).reversed(), id: \.self) { layer in
                edge.fill(color)
                    .overlay { edge.strokeBorder(SeerInk.ink.opacity(0.18), lineWidth: 1) }
                    .padding(.horizontal, CGFloat(layer + 1) * 4)
                    .offset(y: CGFloat(layer + 1) * 6)
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

struct SeerStackPile: View {
    let key: StackKey?
    let title: String
    let facts: Text
    let depth: Int
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(SeerType.title)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                .fixedSize(horizontal: false, vertical: true)
            facts
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(SeerInk.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(SeerInk.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.vertical, 20)
        .background(SeerInk.card, in: RoundedRectangle(cornerRadius: SeerRadius.card))
        .background { SeerPileEdges(count: depth, key: key) }
        .padding(.bottom, CGFloat(min(3, depth)) * 6)
        .contentShape(Rectangle())
    }
}

struct SeerButtonStyle: ButtonStyle {
    enum Kind {
        case primary, quiet, destructive
    }

    let kind: Kind
    @Environment(\.isEnabled) private var enabled
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ kind: Kind) {
        self.kind = kind
    }

    private var colors: (fill: Color, text: Color) {
        guard enabled else { return (kind == .quiet ? .clear : SeerInk.recess, SeerInk.muted) }
        switch kind {
        case .primary: return (SeerInk.accent, SeerInk.onAccent)
        case .quiet: return (.clear, SeerInk.ink)
        case .destructive: return (SeerInk.danger, SeerInk.card)
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: SeerRadius.control)
        configuration.label
            .font(kind == .quiet ? .body.weight(.medium) : .headline)
            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(colors.text)
            .padding(.horizontal, kind == .quiet ? 0 : 12)
            .padding(.vertical, 6)
            .frame(maxWidth: kind == .quiet ? nil : .infinity, minHeight: kind == .quiet ? 44 : 56)
            .background(colors.fill, in: shape)
            .contentShape(shape)
            .modifier(SeerButtonPress(pressed: configuration.isPressed))
    }
}

struct SeerGradeKeyStyle: ButtonStyle {
    let grade: SeerGrade
    let highlighted: Bool
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: SeerRadius.control)
        let good = grade == .good
        configuration.label
            .font(.headline)
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(good ? SeerInk.onAccent : SeerInk.ink)
            .padding(.horizontal, 4)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(good ? SeerInk.accent : SeerInk.card, in: shape)
            .overlay {
                if !good { shape.strokeBorder(SeerInk.line, lineWidth: 1) }
                if highlighted { shape.inset(by: -3).stroke(SeerInk.accent, lineWidth: 2) }
            }
            .contentShape(shape)
            .opacity(enabled || highlighted ? 1 : 0.45)
            .modifier(SeerButtonPress(pressed: configuration.isPressed))
    }
}

private struct SeerButtonPress: ViewModifier {
    let pressed: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(pressed ? 0.75 : 1)
            .scaleEffect(pressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: pressed)
    }
}

struct SeerStateScroll<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @State private var places = SeerReadingPlaces()

    var body: some View {
        GeometryReader { viewport in
            ScrollViewReader { reader in
                ScrollView {
                    SeerStateLayout(viewport: viewport.size.height) {
                        Group(content: content).modifier(SeerOffTheWindowWhenHidden())
                    }
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
                    .modifier(SeerKeepsReadingPlace(places, page: 0, reader: reader))
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollIndicatorsFlash(onAppear: true)
            }
        }
        .padding(.vertical, 8)
    }
}

struct SeerOffTheWindowWhenHidden: ViewModifier {
    @Environment(\.seerWindowBottom) private var windowBottom

    func body(content: Content) -> some View {
        let windowBottom = windowBottom
        return content.visualEffect { content, proxy in
            guard let visible = proxy.bounds(of: .scrollView) else { return content.offset(y: 0) }
            let top = proxy.frame(in: .global).minY + visible.minY
            let bottom = proxy.frame(in: .global).minY + visible.maxY
            if visible.minY >= proxy.size.height {
                return content.offset(y: -(max(0, top) + 1))
            }
            if visible.maxY <= 0, let windowBottom {
                return content.offset(y: max(0, windowBottom - bottom) + 1)
            }
            return content.offset(y: 0)
        }
    }
}

private struct SeerWindowBottomKey: EnvironmentKey {
    static let defaultValue: CGFloat? = nil
}

extension EnvironmentValues {
    var seerWindowBottom: CGFloat? {
        get { self[SeerWindowBottomKey.self] }
        set { self[SeerWindowBottomKey.self] = newValue }
    }
}

private struct SeerStateActionKey: LayoutValueKey {
    static let defaultValue = false
}

private struct SeerStateLayout: Layout {
    let viewport: CGFloat
    private let spacing: CGFloat = 16
    private let margin: CGFloat = 12

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        return CGSize(width: width, height: tops(width: width, subviews: subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = ProposedViewSize(width: bounds.width, height: nil)
        for (subview, top) in zip(subviews, tops(width: bounds.width, subviews: subviews).tops) {
            subview.place(at: CGPoint(x: bounds.midX, y: bounds.minY + top), anchor: .top, proposal: width)
        }
    }

    private func tops(width: CGFloat, subviews: Subviews) -> (tops: [CGFloat], height: CGFloat) {
        let heights = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        var tops: [CGFloat] = []
        var y = margin
        for height in heights {
            tops.append(y)
            y += height + spacing
        }
        let natural = y - (heights.isEmpty ? 0 : spacing) + margin
        guard natural > viewport else {
            let center = (viewport - natural) / 2
            return (tops.map { $0 + center }, viewport)
        }
        let actions = subviews.indices.filter { subviews[$0][SeerStateActionKey.self] }
        let first = actions.first ?? subviews.count
        let end = natural - viewport
        func straddles(_ room: CGFloat) -> Bool {
            actions.contains { tops[$0] + room < viewport && tops[$0] + room + heights[$0] > viewport }
        }
        let pushes = actions.map { viewport - tops[$0] }
        var room: CGFloat?
        for k in 0..<first where room == nil {
            let lowest = max(0, tops[k] - spacing - end), highest = tops[k] - end
            room = ([tops[k] - margin - end] + ([lowest] + pushes).sorted()).first {
                $0 >= lowest && $0 <= highest && !straddles($0)
            }
        }
        if room == nil, first < tops.count, end <= tops[first] - margin {
            let lowest = max(0, tops[first] - spacing - end) + spacing / 2
            room = ([lowest] + pushes).sorted().first { $0 >= lowest && !straddles($0) }
        }
        let gap = room ?? (straddles(0) ? viewport - tops[first] : 0)
        return (tops.indices.map { tops[$0] + ($0 >= first ? gap : 0) }, natural + gap)
    }
}

enum SeerReadingPlace: Equatable {
    case top
    case section(String, order: Int, fraction: CGFloat)
    case end
}

@MainActor final class SeerReadingPlaces {
    private var places: [AnyHashable: SeerReadingPlace] = [:]

    subscript(page: AnyHashable) -> SeerReadingPlace? {
        get { places[page] }
        set { places[page] = newValue }
    }

    func keep(only pages: Set<AnyHashable>) {
        places = places.filter { pages.contains($0.key) }
    }
}

private enum SeerReadingMarker: Hashable {
    case top, end, section(String)
}

private enum SeerReadingSpace {
    static let name = "seer-reading-content"
}

private struct SeerReadingGeometry: Equatable {
    var typeSize: DynamicTypeSize
    var lead: String?
    var visible: CGRect
    var height: CGFloat
}

@MainActor @Observable final class SeerReadingScroll {
    private struct Section {
        let frame: CGRect
        let order: Int
    }

    @ObservationIgnored private let places: SeerReadingPlaces
    @ObservationIgnored private var page: AnyHashable
    @ObservationIgnored private var sections: [String: Section] = [:]
    @ObservationIgnored private var layout: (typeSize: DynamicTypeSize, width: CGFloat)?
    @ObservationIgnored private var lead: String?
    @ObservationIgnored private var top: CGFloat?
    @ObservationIgnored private var restoring = false
    @ObservationIgnored private var reader: ScrollViewProxy?
    private var mark: (section: String, fraction: CGFloat)?

    init(places: SeerReadingPlaces, page: AnyHashable) {
        self.places = places
        self.page = page
        if case let .section(id, _, fraction) = places[page] { mark = (id, fraction) }
    }

    func changePage(to page: AnyHashable) {
        guard self.page != page else { return }
        let current = places[self.page] ?? .top
        places[self.page] = current
        self.page = page
        guard let saved = places[page] else {
            places[page] = current
            return
        }
        if case let .section(id, _, fraction) = saved { mark = (id, fraction) } else { mark = nil }
        restoring = true
        Task { [weak self] in self?.restore() }
    }

    func fraction(of id: String) -> CGFloat {
        guard let mark, mark.section == id else { return 0 }
        return mark.fraction
    }

    func locate(_ id: String, order: Int, at frame: CGRect) {
        sections[id] = Section(frame: frame, order: order)
    }

    func remove(_ id: String) {
        sections[id] = nil
    }

    fileprivate func update(_ geometry: SeerReadingGeometry, reader: ScrollViewProxy) {
        self.reader = reader
        let resized = layout.map { $0.typeSize != geometry.typeSize || $0.width != geometry.visible.width } ?? true
        let led = geometry.lead != nil && geometry.lead != lead
        layout = (geometry.typeSize, geometry.visible.width)
        lead = geometry.lead
        let previous = top
        top = geometry.visible.minY
        if resized || led {
            guard !restoring else { return }
            restoring = true
            Task { [weak self] in self?.restore() }
            return
        }
        guard !restoring, let previous, geometry.visible.minY != previous else { return }
        record(geometry)
    }

    private func restore() {
        restoring = false
        guard let reader else { return }
        if let lead {
            reader.scrollTo(lead, anchor: .top)
            return
        }
        switch places[page] {
        case nil:
            break
        case .top:
            reader.scrollTo(SeerReadingMarker.top, anchor: .top)
        case .end:
            reader.scrollTo(SeerReadingMarker.end, anchor: .bottom)
        case let .section(id, order, fraction):
            if sections[id] != nil {
                mark = (id, fraction)
                reader.scrollTo(SeerReadingMarker.section(id), anchor: .top)
            } else if let next = sections.filter({ $0.value.order > order }).min(by: { $0.value.order < $1.value.order }) {
                reader.scrollTo(SeerReadingMarker.section(next.key), anchor: .top)
            } else {
                reader.scrollTo(SeerReadingMarker.end, anchor: .bottom)
            }
        }
    }

    private func record(_ geometry: SeerReadingGeometry) {
        let top = geometry.visible.minY
        let place: SeerReadingPlace
        if top <= 0.5 {
            place = .top
        } else if let next = sections.filter({ $0.value.frame.maxY > top }).min(by: { $0.value.frame.minY < $1.value.frame.minY }) {
            let frame = next.value.frame
            place = .section(next.key, order: next.value.order, fraction: max(0, (top - frame.minY) / max(frame.height, 1)))
        } else {
            place = .end
        }
        if geometry.visible.maxY >= geometry.height - 0.5, let saved = places[page], offset(of: saved, height: geometry.height) > top + 0.5 {
            return
        }
        places[page] = place
    }

    private func offset(of place: SeerReadingPlace, height: CGFloat) -> CGFloat {
        switch place {
        case .top: 0
        case .end: height
        case let .section(id, _, fraction): sections[id].map { $0.frame.minY + fraction * $0.frame.height } ?? height
        }
    }
}

private struct SeerReadingKey: EnvironmentKey {
    static let defaultValue: SeerReadingScroll? = nil
}

extension EnvironmentValues {
    var seerReading: SeerReadingScroll? {
        get { self[SeerReadingKey.self] }
        set { self[SeerReadingKey.self] = newValue }
    }
}

struct SeerKeepsReadingPlace: ViewModifier {
    let page: AnyHashable
    let lead: String?
    let reader: ScrollViewProxy
    @State private var scroll: SeerReadingScroll
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ places: SeerReadingPlaces, page: some Hashable, lead: String? = nil, reader: ScrollViewProxy) {
        self.page = AnyHashable(page)
        self.lead = lead
        self.reader = reader
        _scroll = State(initialValue: SeerReadingScroll(places: places, page: AnyHashable(page)))
    }

    func body(content: Content) -> some View {
        let scroll = scroll, reader = reader, typeSize = typeSize, lead = lead
        content
            .background(alignment: .top) { Color.clear.frame(height: 1).id(SeerReadingMarker.top) }
            .background(alignment: .bottom) { Color.clear.frame(height: 1).id(SeerReadingMarker.end) }
            .coordinateSpace(.named(SeerReadingSpace.name))
            .environment(\.seerReading, scroll)
            .onChange(of: page) { _, page in scroll.changePage(to: page) }
            .onGeometryChange(for: SeerReadingGeometry.self) { proxy in
                SeerReadingGeometry(typeSize: typeSize, lead: lead, visible: proxy.bounds(of: .scrollView) ?? .zero,
                                    height: proxy.size.height)
            } action: { geometry in
                scroll.update(geometry, reader: reader)
            }
    }
}

private struct SeerReadingSection: ViewModifier {
    let id: String
    let order: Int
    @Environment(\.seerReading) private var scroll

    func body(content: Content) -> some View {
        if let scroll {
            content
                .background(alignment: .topLeading) {
                    SeerReadingMark(fraction: scroll.fraction(of: id)) {
                        Color.clear.id(SeerReadingMarker.section(id))
                    }
                    .accessibilityHidden(true)
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(SeerReadingSpace.name)) } action: { frame in
                    scroll.locate(id, order: order, at: frame)
                }
                .onDisappear { scroll.remove(id) }
        } else {
            content
        }
    }
}

private struct SeerReadingMark: Layout {
    let fraction: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews {
            subview.place(at: CGPoint(x: bounds.minX, y: bounds.minY + bounds.height * fraction), proposal: ProposedViewSize(width: 1, height: 1))
        }
    }
}

extension View {
    func seerReadingSection(_ id: String, order: Int = 0) -> some View {
        modifier(SeerReadingSection(id: id, order: order))
    }
}

struct SeerStateHeading: View {
    let title: String
    let id: String

    var body: some View {
        Text(title)
            .font(SeerType.heading)
            .foregroundStyle(SeerInk.ink)
            .lineLimit(nil)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier(id)
            .seerReadingSection(id)
    }
}

struct SeerStateDescription: View {
    private let sentences: [String]
    let id: String

    init(text: String, id: String) {
        var parts: [String] = []
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: .bySentences) { sentence, _, _, _ in
            if let sentence { parts.append(sentence.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
        sentences = parts.isEmpty ? [text] : parts
        self.id = id
    }

    var body: some View {
        ForEach(sentences.indices, id: \.self) { index in
            Text(sentences[index])
                .font(.body)
                .foregroundStyle(SeerInk.ink)
                .lineLimit(nil)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier(index == 0 ? id : "\(id)-\(index + 1)")
                .seerReadingSection(index == 0 ? id : "\(id)-\(index + 1)")
        }
    }
}

struct SeerReadingLabel: UIViewRepresentable {
    let text: String
    var id: String? = nil
    var heading = false
    var textStyle: UIFont.TextStyle = .body
    var alignment: NSTextAlignment = .center
    var ink: UIColor = .label
    var monospaced = false

    func makeUIView(context: Context) -> UILabel {
        let label = UILabel()
        label.numberOfLines = 0
        label.adjustsFontForContentSizeCategory = true
        return label
    }

    func updateUIView(_ label: UILabel, context: Context) {
        label.text = text
        label.textAlignment = alignment
        label.textColor = ink
        let font = UIFont.preferredFont(forTextStyle: heading ? .title2 : textStyle, compatibleWith: label.traitCollection)
        if heading, let bold = font.fontDescriptor.withSymbolicTraits(.traitBold) {
            label.font = UIFont(descriptor: bold, size: 0)
        } else if monospaced, let mono = font.fontDescriptor.withDesign(.monospaced) {
            label.font = UIFont(descriptor: mono, size: 0)
        } else {
            label.font = font
        }
        label.accessibilityTraits = heading ? [.staticText, .header] : .staticText
        label.accessibilityIdentifier = id
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UILabel, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else { return nil }
        let height = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return CGSize(width: width, height: ceil(height))
    }
}

struct SeerStateButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(title, action: action)
            .buttonStyle(SeerButtonStyle(.quiet))
            .seerReadingSection(title)
            .layoutValue(key: SeerStateActionKey.self, value: true)
    }
}

struct SeerCodeFrames: PreferenceKey {
    static let defaultValue: [CGRect] = []

    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) {
        value.append(contentsOf: nextValue())
    }
}

struct SeerNoteText: View {
    let note: SeerNote
    var font: Font = .title3

    var body: some View {
        let text = VStack(alignment: .leading, spacing: 12) {
            ForEach(note.blocks.indices, id: \.self) { index in
                switch note.blocks[index] {
                case let .prose(prose):
                    Text(prose)
                        .font(font)
                        .lineSpacing(6)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                case let .code(code):
                    ScrollView(.horizontal) {
                        Text(verbatim: code)
                            .font(.body.monospaced())
                            .fixedSize()
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .padding(12)
                    .background(SeerInk.recess, in: RoundedRectangle(cornerRadius: SeerRadius.panel))
                    .background {
                        GeometryReader { proxy in
                            Color.clear.preference(key: SeerCodeFrames.self, value: [proxy.frame(in: .global)])
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(note.plainText)
        if note.hasJoinedRunes {
            text.contextMenu {
                Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = note.plainText }
            }
        } else {
            text.textSelection(.enabled)
        }
    }
}
