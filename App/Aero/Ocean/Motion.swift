import SwiftUI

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

enum OceanSpring {
    static let press = Animation.spring(duration: 0.35, bounce: 0.35)
    static let morph = Animation.spring(duration: 0.3, bounce: 0)
    static let fade = Animation.easeOut(duration: 0.2)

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
