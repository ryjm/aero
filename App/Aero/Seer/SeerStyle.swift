import SwiftUI
import UIKit

/// Each stack keeps one hue, hashed from its name, across the home piles, the stack page and the review card.
struct SeerPalette {
    let hue: Double

    init(name: String) {
        let hash = name.utf8.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }
        hue = Double(hash % 360) / 360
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
    let name: String
    let title: String
    let facts: [String]
    let depth: Int
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let palette = SeerPalette(name: name)
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.title3.weight(.semibold))
                .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                .fixedSize(horizontal: false, vertical: true)
            SeerReadingLabel(text: facts.joined(separator: " · "), textStyle: .subheadline, alignment: .left)
        }
        .foregroundStyle(palette.ink(scheme))
        .frame(maxWidth: .infinity, minHeight: 88, alignment: .leading)
        .padding(24)
        .background(palette.paper(scheme), in: RoundedRectangle(cornerRadius: 20))
        .background {
            SeerPileEdges(count: depth, paper: palette.backing(scheme), ink: palette.ink(scheme))
        }
        .padding(.bottom, 18)
        .contentShape(Rectangle())
    }
}

struct SeerChip: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption.weight(.medium))
            .monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .overlay {
                RoundedRectangle(cornerRadius: 10).strokeBorder(lineWidth: 1)
            }
    }
}

/// Seer's capsule buttons: the prominent one is ink on paper, the others a card-coloured capsule with a hairline edge, so a tone label keeps its contrast.
struct SeerCapsuleStyle: ButtonStyle {
    var prominent = false
    var tone: Color = .primary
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
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
            .contentShape(Capsule())
    }
}

/// A state page: a heading, its explanation and its actions, centered while they fit.
///
/// The page stops short of the navigation bar and the home indicator instead of scrolling under
/// them: under the indicator, a text size change returned a reader at the end about one inset
/// short of it. A paragraph scrolled wholly out of view moves off screen, so the accessibility
/// tree never places clipped text under the bar.
struct SeerStateScroll<Content: View>: View {
    @ViewBuilder let content: () -> Content
    /// Where the reader last stopped scrolling, from 0 (top) to 1 (end).
    @State private var progress = 0.0

    var body: some View {
        GeometryReader { viewport in
            ScrollView {
                SeerStateLayout(viewport: viewport.size.height) {
                    Group(content: content).modifier(SeerOffscreenWhenHidden())
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicatorsFlash(onAppear: true)
            .keepingReadingPosition($progress)
        }
        .padding(.vertical, 8)
    }
}

private struct SeerStateActionKey: LayoutValueKey {
    static let defaultValue = false
}

/// Stacks a state page. When it scrolls, room opens above the actions so that the end of the page
/// starts on a whole paragraph, and no action straddles the edge of the first screen.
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
        let gap = room ?? (straddles(0) ? viewport - tops[first] : 0)
        return (tops.indices.map { tops[$0] + ($0 >= first ? gap : 0) }, natural + gap)
    }
}

/// Clipping hides a scrolled-away view but leaves its frame on screen, under the navigation bar.
/// Move a view that is wholly out of view off screen, where the accessibility tree then reports it.
struct SeerOffscreenWhenHidden: ViewModifier {
    func body(content: Content) -> some View {
        content.visualEffect { content, proxy in
            let visible = proxy.bounds(of: .scrollView) ?? CGRect(origin: .zero, size: proxy.size)
            let shift: CGFloat = visible.minY >= proxy.size.height ? -10_000 : visible.maxY <= 0 ? 10_000 : 0
            return content.offset(y: shift)
        }
    }
}

extension View {
    /// A text size change otherwise keeps the offset in points, and drops a reader at
    /// the end back to the top whenever the smaller text fits. Hold the place they chose,
    /// also when the change replaces the scroll view and a new one starts at that place.
    @ViewBuilder func keepingReadingPosition(_ progress: Binding<Double>) -> some View {
        if #available(iOS 18, *) {
            defaultScrollAnchor(UnitPoint(x: 0.5, y: progress.wrappedValue), for: .initialOffset)
                .defaultScrollAnchor(UnitPoint(x: 0.5, y: progress.wrappedValue), for: .sizeChanges)
                .onScrollPhaseChange { old, phase, context in
                    // Only the reader's own scrolling settles here; a size change does not. A new
                    // scroll view also reports idle to idle, at the top, before its anchor applies.
                    guard phase == .idle, old != .idle else { return }
                    let g = context.geometry
                    let range = g.contentSize.height + g.contentInsets.top + g.contentInsets.bottom - g.containerSize.height
                    progress.wrappedValue = range > 1 ? min(max((g.contentOffset.y + g.contentInsets.top) / range, 0), 1) : 0
                }
        } else {
            self
        }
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
