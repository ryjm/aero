import SwiftUI
import UIKit

enum LogbookMotion {
    static let collapse = 0.18
    static let boardingGrace = 0.25
    static let fadeDuration = 0.24
    static let island = Animation.spring(duration: collapse, bounce: 0)
    static let roll = Animation.easeInOut(duration: 0.28)
    static let flip = Animation.easeInOut(duration: 0.28)
    static let flipOut = Animation.easeInOut(duration: 0.14)
    static let fade = Animation.easeInOut(duration: fadeDuration)

    static var turnover: AnyTransition {
        .asymmetric(
            insertion: .offset(y: 14).combined(with: .opacity).combined(with: .modifier(active: RollBlur(radius: 2), identity: RollBlur(radius: 0))),
            removal: .offset(y: -14).combined(with: .opacity).combined(with: .modifier(active: RollBlur(radius: 2), identity: RollBlur(radius: 0)))
        )
    }
}

private struct RollBlur: ViewModifier {
    let radius: CGFloat

    func body(content: Content) -> some View { content.blur(radius: radius) }
}

struct LogbookRoll: View {
    let text: String
    var immediateBoarding = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var previous: String?

    var body: some View {
        Text(text)
            .fixedSize(horizontal: false, vertical: true)
            .mask { Color.clear.accessibilityHidden(true) }
            .overlay(alignment: .leading) {
                Text(text)
                    .fixedSize(horizontal: false, vertical: true)
                    .id(text)
                    .transition(reduceMotion ? .opacity : LogbookMotion.turnover)
                    .accessibilityHidden(true)
            }
            .clipped()
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
            .transaction { transaction in
                if immediateBoarding, text == "Boarding…" || previous == "Boarding…" {
                    transaction.animation = nil
                    transaction.disablesAnimations = true
                }
            }
            .onAppear { previous = text }
            .onChange(of: text) { _, next in previous = next }
    }
}

struct ShipNameRoll: View {
    let text: String
    var room: CGFloat = .infinity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var from: String
    @State private var to: String
    @State private var progress = 1.0
    @State private var rolling = false

    init(text: String, room: CGFloat = .infinity) {
        self.text = text
        self.room = room
        _from = State(initialValue: text)
        _to = State(initialValue: text)
    }

    var body: some View {
        Group {
            if reduceMotion || typeSize.isAccessibilitySize || !(fits(from, to) && fits(to, text)) {
                LogbookRoll(text: text)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    .animation(reduceMotion ? LogbookMotion.fade : LogbookMotion.roll, value: text)
            } else {
                ZStack(alignment: .leading) {
                    if rolling {
                        characters
                            .fixedSize(horizontal: true, vertical: false)
                            .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.easeInOut(duration: 0.09))))
                    } else {
                        Text(to)
                            .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                            .transition(.asymmetric(insertion: .opacity.animation(.easeInOut(duration: 0.09)), removal: .identity))
                    }
                }
            }
        }
        .accessibilityHidden(true)
        .task(id: text) { await roll() }
    }

    private var font: UIFont {
        let base = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: UITraitCollection(preferredContentSizeCategory: typeSize.contentSizeCategory))
        return UIFont.systemFont(ofSize: base.pointSize, weight: .semibold)
    }

    private func fits(_ old: String, _ new: String) -> Bool {
        let font = font
        let a = advances(old, font: font).map(\.1)
        let b = advances(new, font: font).map(\.1)
        let widest = (0..<max(a.count, b.count)).reduce(CGFloat.zero) { sum, index in
            sum + max(a.indices.contains(index) ? a[index] : 0, b.indices.contains(index) ? b[index] : 0)
        }
        return widest <= room
    }

    private var characters: some View {
        let font = font
        let old = advances(from, font: font)
        let new = advances(to, font: font)
        let count = max(old.count, new.count)
        let pairs = Array(zip(
            old + Array(repeating: ("", CGFloat.zero), count: count - old.count),
            new + Array(repeating: ("", CGFloat.zero), count: count - new.count)
        ))
        return HStack(spacing: 0) {
            ForEach(Array(pairs.enumerated()), id: \.offset) { index, pair in
                ShipRollCell(
                    old: pair.0.0, new: pair.1.0,
                    oldWidth: pair.0.1, newWidth: pair.1.1,
                    index: index, count: count, progress: progress
                )
            }
        }
    }

    private func advances(_ string: String, font: UIFont) -> [(String, CGFloat)] {
        let glyphs = string.map { String($0) }
        let widths = glyphs.map { ($0 as NSString).size(withAttributes: [.font: font]).width }
        let total = widths.reduce(0, +)
        let width = (string as NSString).size(withAttributes: [.font: font]).width
        let scale = total > 0 ? width / total : 0
        return zip(glyphs, widths).map { ($0.0, $0.1 * scale) }
    }

    private func roll() async {
        var reset = Transaction(animation: nil)
        reset.disablesAnimations = true
        guard !reduceMotion, !typeSize.isAccessibilitySize, fits(to, text) else {
            withTransaction(reset) {
                from = text
                to = text
                progress = 1
                rolling = false
            }
            return
        }
        guard to != text else {
            withTransaction(reset) {
                from = to
                progress = 1
                rolling = false
            }
            return
        }
        withTransaction(reset) {
            from = to
            to = text
            progress = 0
            rolling = true
        }
        do {
            try await Task.sleep(for: .milliseconds(16))
        } catch { return }
        guard !Task.isCancelled else { return }
        let duration = 0.28 + 0.018 * Double(max(0, max(from.count, to.count) - 1)) + 0.12
        withAnimation(.linear(duration: duration)) { progress = 1 }
        do {
            try await Task.sleep(for: .seconds(duration))
        } catch { return }
        guard !Task.isCancelled else { return }
        withTransaction(Transaction(animation: nil)) {
            rolling = false
            from = to
        }
    }
}

private extension DynamicTypeSize {
    var contentSizeCategory: UIContentSizeCategory {
        switch self {
        case .xSmall: .extraSmall
        case .small: .small
        case .medium: .medium
        case .large: .large
        case .xLarge: .extraLarge
        case .xxLarge: .extraExtraLarge
        case .xxxLarge: .extraExtraExtraLarge
        case .accessibility1: .accessibilityMedium
        case .accessibility2: .accessibilityLarge
        case .accessibility3: .accessibilityExtraLarge
        case .accessibility4: .accessibilityExtraExtraLarge
        case .accessibility5: .accessibilityExtraExtraExtraLarge
        @unknown default: .large
        }
    }
}

private struct ShipRollCell: View, Animatable {
    let old: String
    let new: String
    let oldWidth: CGFloat
    let newWidth: CGFloat
    let index: Int
    let count: Int
    var progress: Double

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    private var amount: Double {
        let rollEnd = 0.28 + 0.018 * Double(max(0, count - 1))
        let elapsed = progress * (rollEnd + 0.12)
        let local = (elapsed - 0.018 * Double(index)) / 0.28
        let clamped = min(1, max(0, local))
        return clamped * clamped * (3 - 2 * clamped)
    }

    var body: some View {
        Text("Ag").fixedSize().hidden()
            .frame(width: oldWidth + (newWidth - oldWidth) * amount, alignment: .leading)
            .overlay(alignment: .leading) {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        if old == new {
                            Text(new).fixedSize()
                        } else {
                            Text(old)
                                .fixedSize()
                                .blur(radius: sin(.pi * amount) * 0.6)
                                .offset(y: -proxy.size.height * amount)
                            Text(new)
                                .fixedSize()
                                .blur(radius: sin(.pi * amount) * 0.6)
                                .offset(y: proxy.size.height * (1 - amount))
                        }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height, alignment: .leading)
                }
            }
            .clipped()
            .accessibilityHidden(true)
    }
}

enum OceanSpring {
    static let sweep = Animation.interpolatingSpring(mass: 0.5, stiffness: 400, damping: 35)
    static let press = Animation.spring(duration: 0.35, bounce: 0.35)
    static let morph = Animation.spring(duration: 0.3, bounce: 0)
    static let fade = Animation.easeOut(duration: 0.2)
    static let staggerStep = 0.04
    static let staggerLead = 0.1

    static func revealDuration(characters: Int) -> Double {
        min(0.2 + 0.02 * Double(characters), 0.9)
    }

    static func revealAmount(progress: Double, index: Int, count: Int) -> Double {
        guard count > 0 else { return 1 }
        let spread = 0.55
        let start = count > 1 ? spread * Double(index) / Double(count - 1) : 0
        let local = min(max((progress - start) / (1 - spread), 0), 1)
        return 1 - pow(1 - local, 3)
    }
}

@available(iOS 18.0, *)
struct RevealRenderer: TextRenderer, Animatable {
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        let slices = layout.flatMap { line in line.flatMap { run in run } }
        for (index, slice) in slices.enumerated() {
            let amount = OceanSpring.revealAmount(progress: progress, index: index, count: slices.count)
            var copy = context
            copy.opacity = amount
            copy.translateBy(x: 0, y: (1 - amount) * 6)
            if amount < 1 {
                copy.addFilter(.blur(radius: (1 - amount) * 2))
            }
            copy.draw(slice)
        }
    }
}

struct RevealText: View {
    let text: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        Group {
            if #available(iOS 18.0, *), !reduceMotion {
                Text(text).textRenderer(RevealRenderer(progress: shown ? 1 : 0))
            } else {
                Text(text).mask {
                    Rectangle().opacity(shown ? 1 : 0).accessibilityHidden(true)
                }
            }
        }
        .onAppear {
            let animation = reduceMotion ? OceanSpring.fade : .linear(duration: OceanSpring.revealDuration(characters: text.count))
            withAnimation(animation) { shown = true }
        }
    }
}

struct SweepIn: ViewModifier {
    let index: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .mask {
                Rectangle().opacity(shown ? 1 : 0).accessibilityHidden(true)
            }
            .offset(x: shown || reduceMotion ? 0 : 10, y: shown || reduceMotion ? 0 : 15)
            .rotationEffect(.degrees(shown || reduceMotion ? 0 : 1), anchor: .bottomTrailing)
            .onAppear {
                let animation = reduceMotion
                    ? OceanSpring.fade
                    : OceanSpring.sweep.delay(OceanSpring.staggerLead + OceanSpring.staggerStep * Double(index))
                withAnimation(animation) { shown = true }
            }
    }
}

struct TactilePress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .offset(y: configuration.isPressed && !reduceMotion ? 1 : 0)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(reduceMotion ? OceanSpring.fade : OceanSpring.press, value: configuration.isPressed)
    }
}
