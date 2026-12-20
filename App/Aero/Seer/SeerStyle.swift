import SwiftUI
import UIKit

extension EnvironmentValues {
    @Entry var seerPapers = SeerPapers()
}

struct SeerPapers: Equatable {
    private var palettes: [StackKey: SeerPalette] = [:]

    init(keys: [StackKey] = []) {
        var previous: SeerPalette?
        for key in keys {
            let paper = SeerPalette(key: key, avoiding: previous)
            palettes[key] = paper
            previous = paper
        }
    }

    subscript(_ key: StackKey) -> SeerPalette { palettes[key] ?? SeerPalette(key: key) }
}

struct SeerPalette: Equatable {
    let hue: Double

    init(key: StackKey, avoiding previous: SeerPalette? = nil) {
        let hash = key.address.utf8.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }
        let band = hash % 9
        hue = previous?.hue == Double(band) / 9 ? Double((band + 4) % 9) / 9 : Double(band) / 9
    }

    func paper(_ scheme: ColorScheme) -> Color {
        Color(hue: hue, saturation: scheme == .dark ? 0.48 : 0.25, brightness: scheme == .dark ? 0.32 : 0.94)
    }

    func backing(_ scheme: ColorScheme) -> Color {
        Color(hue: hue, saturation: scheme == .dark ? 0.48 : 0.25, brightness: scheme == .dark ? 0.22 : 0.76)
    }

    func ink(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? .white : .black
    }
}

/// Grade inks on the adaptive capsule fill.
enum SeerTone {
    static let danger = adaptive(light: (0xA1, 0x1B, 0x12), dark: (0xFF, 0x8A, 0x80))
    static let destructiveFill = Color(red: 161 / 255.0, green: 27 / 255.0, blue: 18 / 255.0)
    static let warn = adaptive(light: (0x66, 0x40, 0x00), dark: (0xD9, 0xA9, 0x4E))
    static let ok = adaptive(light: (0x0F, 0x5E, 0x27), dark: (0x7E, 0xC4, 0x88))

    private static func adaptive(light: (Int, Int, Int), dark: (Int, Int, Int)) -> Color {
        Color(UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(rgb.0) / 255, green: CGFloat(rgb.1) / 255, blue: CGFloat(rgb.2) / 255, alpha: 1)
        })
    }
}

struct SeerPileEdges: View {
    let count: Int
    let paper: Color
    let ink: Color

    var body: some View {
        ZStack {
            ForEach((0..<min(3, max(0, count))).reversed(), id: \.self) { layer in
                RoundedRectangle(cornerRadius: 20)
                    .fill(paper)
                    .overlay {
                        RoundedRectangle(cornerRadius: 20).strokeBorder(ink.opacity(0.18), lineWidth: 1)
                    }
                    .padding(.horizontal, CGFloat(layer + 1) * 4)
                    .offset(y: CGFloat(layer + 1) * 6)
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// A stack drawn as a pile of cards: its title, and facts such as card and due counts.
struct SeerStackPile: View {
    let key: StackKey
    let title: String
    let facts: [String]
    let depth: Int
    let due: Int
    @Environment(\.seerPapers) private var papers
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let palette = papers[key]
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.title3.weight(.semibold))
                .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                .fixedSize(horizontal: false, vertical: true)
            SeerReadingLabel(text: facts.joined(separator: " · "), textStyle: .subheadline, alignment: .left)
        }
        .foregroundStyle(palette.ink(scheme))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.vertical, due > 0 ? 20 : 14)
        .background(palette.paper(scheme), in: RoundedRectangle(cornerRadius: 20))
        .background {
            SeerPileEdges(count: depth, paper: palette.backing(scheme), ink: palette.ink(scheme))
        }
        .padding(.bottom, CGFloat(min(3, depth)) * 6)
        .contentShape(Rectangle())
    }
}

/// Seer's capsule buttons: the prominent one is ink on paper, the others a card-coloured capsule with a hairline edge, so a tone label keeps its contrast.
struct SeerCapsuleStyle: ButtonStyle {
    var prominent = false
    var tone: Color = .primary
    var dimWhenDisabled = true
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(prominent ? Color(uiColor: .systemBackground) : tone)
            .frame(maxWidth: .infinity, minHeight: 50)
            .padding(.horizontal, 12)
            .background {
                Capsule().fill(prominent ? Color.primary : Color(uiColor: .secondarySystemGroupedBackground))
            }
            .overlay {
                if !prominent {
                    Capsule().strokeBorder(Color.primary.opacity(contrast == .increased ? 0.6 : 0.14), lineWidth: 1)
                }
            }
            .opacity(enabled || !dimWhenDisabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
            .contentShape(Capsule())
    }
}

/// A state page: a heading, its explanation and its actions, centered while they fit.
///
/// The page stops short of the navigation bar and the home indicator instead of scrolling under
/// them: under the indicator, a text size change returned a reader at the end about one inset
/// short of it. A text size change brings the reader back to the paragraph or action they last
/// scrolled to, on every supported iOS. A paragraph scrolled wholly out of the page moves just past
/// the window's edge (`SeerOffTheWindowWhenHidden`).
struct SeerStateScroll<Content: View>: View {
    @ViewBuilder let content: () -> Content
    /// Where the reader last scrolled to on this page.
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

/// Clipping hides a child scrolled wholly out of its page but leaves its frame on screen: above the
/// page, between the window's top and the page's, under the navigation bar (and on the card page
/// under the tally too); below it, between the page's bottom and the window's, over the home
/// indicator. The system audit then measures whatever is drawn there as that child's text. Such a
/// child moves out by that distance and one point more, which takes its frame just past the window's
/// edge and nothing else: every child on one side moves by the same distance, so their order holds,
/// and a frame stays within that distance of where the page would scroll it into view, which is what
/// VoiceOver does when it moves there. A child the page shows, even in part, keeps its frame.
struct SeerOffTheWindowWhenHidden: ViewModifier {
    @Environment(\.seerWindowBottom) private var windowBottom

    func body(content: Content) -> some View {
        let windowBottom = windowBottom
        return content.visualEffect { content, proxy in
            guard let visible = proxy.bounds(of: .scrollView) else { return content.offset(y: 0) }
            // The page's edges in window coordinates.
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
    /// The window's bottom edge in window coordinates, which `SeerOffTheWindowWhenHidden` moves a child
    /// scrolled wholly below its page past. Unset, such a child keeps its frame.
    var seerWindowBottom: CGFloat? {
        get { self[SeerWindowBottomKey.self] }
        set { self[SeerWindowBottomKey.self] = newValue }
    }
}

private struct SeerStateActionKey: LayoutValueKey {
    static let defaultValue = false
}

/// Stacks a state page. When it scrolls, room opens above the actions so that the end of the page
/// starts on a whole paragraph, or on the first action when the paragraph before it and the actions
/// are more than a screen, and no action straddles the edge of the first screen.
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
        // On the first screen, each action lies wholly above its bottom edge or wholly below it.
        func straddles(_ room: CGFloat) -> Bool {
            actions.contains { tops[$0] + room < viewport && tops[$0] + room + heights[$0] > viewport }
        }
        // At the end, the page's top edge sits at `end + room`. Put it between two paragraphs,
        // preferably with the lower one at the top margin.
        let pushes = actions.map { viewport - tops[$0] }
        var room: CGFloat?
        for k in 0..<first where room == nil {
            let lowest = max(0, tops[k] - spacing - end), highest = tops[k] - end
            room = ([tops[k] - margin - end] + ([lowest] + pushes).sorted()).first {
                $0 >= lowest && $0 <= highest && !straddles($0)
            }
        }
        // The end starts on the first action, a little below the bottom of the paragraph above it,
        // when the actions fit on a screen but no paragraph boundary above them can be the end's top.
        if room == nil, first < tops.count, end <= tops[first] - margin {
            let lowest = max(0, tops[first] - spacing - end) + spacing / 2
            room = ([lowest] + pushes).sorted().first { $0 >= lowest && !straddles($0) }
        }
        let gap = room ?? (straddles(0) ? viewport - tops[first] : 0)
        return (tops.indices.map { tops[$0] + ($0 >= first ? gap : 0) }, natural + gap)
    }
}

/// Where a reader stopped in a scrolling page: at its top, part way into one of its sections, or at
/// its end. A text size change rewraps every section, so the place is a section and a fraction of
/// its height: the same paragraph comes back, where a point offset or a fraction of the whole page
/// drifts. `order` ranks the section in reading order, for a layout that lacks it.
enum SeerReadingPlace: Equatable {
    case top
    case section(String, order: Int, fraction: CGFloat)
    case end
}

/// The places a reader left on the pages of one screen, such as each side of a card. A scroll view
/// that shows such a page again, as when a text size change swaps the card's layout, starts there.
@MainActor final class SeerReadingPlaces {
    private var places: [AnyHashable: SeerReadingPlace] = [:]

    subscript(page: AnyHashable) -> SeerReadingPlace? {
        get { places[page] }
        set { places[page] = newValue }
    }

    /// Forgets every page but these, such as the sides of a card that was graded.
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

/// One scroll view's part in keeping its page's place: where the page's sections lie, and when to
/// restore the place. It restores it when the view first lays out and whenever the text size or the
/// width changes; while `lead`, the id of a view the reader must see, is set, that view comes first.
/// Only a new scroll position records a place, and the end of a page now too short to reach the
/// saved place does not replace it. The saved section carries a marker at the saved fraction, so a
/// `ScrollViewReader` restores the offset inside the section, also on iOS 17. The marker moves to
/// the place being restored as the scroll is requested, so it never lies where the page was before.
@MainActor @Observable final class SeerReadingScroll {
    private struct Section {
        let frame: CGRect
        let order: Int
    }

    @ObservationIgnored private let places: SeerReadingPlaces
    @ObservationIgnored private let page: AnyHashable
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

    /// How far into section `id` its marker lies, as a fraction of its height.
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
            // Once every section has reported its frame in this layout pass. The markers are already
            // laid out at the saved fractions of the new section heights.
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
                // This layout lacks the section, such as the card's grades below the accessibility sizes.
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
        // At the end of a page now too short to reach the saved place, the reader is still there.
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

/// Keeps the reader's place in the scroll view whose content this modifies; see `SeerReadingScroll`.
struct SeerKeepsReadingPlace: ViewModifier {
    let lead: String?
    let reader: ScrollViewProxy
    @State private var scroll: SeerReadingScroll
    @Environment(\.dynamicTypeSize) private var typeSize

    init(_ places: SeerReadingPlaces, page: some Hashable, lead: String? = nil, reader: ScrollViewProxy) {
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

/// Places its one point marker `fraction` of the way down the section it backs. A scroll to a marker
/// padded down inside a `GeometryReader` landed on the section's top, whatever the fraction.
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
    /// A section of a scrolling page that a reader's place can lie in. `order` ranks it in reading
    /// order across layouts that show different sections.
    func seerReadingSection(_ id: String, order: Int = 0) -> some View {
        modifier(SeerReadingSection(id: id, order: order))
    }
}

struct SeerStateHeading: View {
    let title: String
    let id: String

    var body: some View {
        Text(title)
            .font(.title2.bold())
            .foregroundStyle(Color(uiColor: .label))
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
                .foregroundStyle(Color(uiColor: .label))
                .lineLimit(nil)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier(index == 0 ? id : "\(id)-\(index + 1)")
                .seerReadingSection(index == 0 ? id : "\(id)-\(index + 1)")
        }
    }
}

/// Use the same native glyph bounds for self-sizing, scrolling and VoiceOver.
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
        Button(action: action) {
            Text(title)
                .lineLimit(nil)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .font(.body)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .frame(minHeight: 36)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.roundedRectangle(radius: 10))
        .tint(.primary)
        .foregroundStyle(Color(uiColor: .label))
        .seerReadingSection(title)
        .layoutValue(key: SeerStateActionKey.self, value: true)
    }
}

struct SeerSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body)
            .lineLimit(nil)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(minHeight: 44)
            .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 12))
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.65)
    }
}

/// A card's text with Hoon terms set as code, as the review and stack pages show it.
struct SeerNoteText: View {
    let note: SeerNote
    var font: Font = .title3

    var body: some View {
        let text = Text(note.markdown)
            .font(font)
            .lineSpacing(6)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel(note.plainText)
        if note.hasJoinedRunes {
            // Native text selection would copy the invisible layout characters too.
            text.contextMenu {
                Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = note.plainText }
            }
        } else {
            text.textSelection(.enabled)
        }
    }
}
