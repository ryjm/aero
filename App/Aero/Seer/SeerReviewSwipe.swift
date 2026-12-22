import SwiftUI

enum SeerReviewSwipe: Equatable {
    case idle, cancelled
    case tracking(presentation: Int, translation: CGSize)

    static let threshold: CGFloat = 64
    private static let goodSlope: CGFloat = 0.8

    func moved(_ translation: CGSize, on presentation: Int) -> Self {
        switch self {
        case .idle: break
        case .cancelled: return .cancelled
        case let .tracking(original, _):
            guard original == presentation else { return .cancelled }
        }
        guard abs(translation.height) <= abs(translation.width) * 1.35 else { return .cancelled }
        return .tracking(presentation: presentation, translation: translation)
    }

    private var translation: CGSize {
        guard case let .tracking(_, translation) = self else { return .zero }
        return translation
    }

    var distance: CGFloat { translation.width }

    var reachedThreshold: Bool { abs(distance) >= Self.threshold }

    var lift: CGFloat { min(1, abs(distance) / Self.threshold) }

    var offset: CGSize {
        let travel = abs(distance)
        let extra = max(0, travel - 88)
        let resisted = min(travel, 88) + 44 * extra / (extra + 44)
        let vertical = 27 * translation.height / (abs(translation.height) + 56)
        return CGSize(width: distance < 0 ? -resisted : resisted, height: vertical)
    }

    var rotation: Double {
        Double(offset.width * 0.018 + offset.height * 0.235)
    }

    var departure: CGVector {
        guard grade != nil else { return .zero }
        return CGVector(dx: distance > 0 ? 1 : -1, dy: 0.42 * translation.height / abs(distance))
    }

    var grade: SeerGrade? {
        guard reachedThreshold else { return nil }
        if distance < 0 { return .again }
        let center = distance * Self.goodSlope
        if translation.height < -center { return .hard }
        if translation.height > center { return .easy }
        return .good
    }

    func gradeOnRelease(_ translation: CGSize, on presentation: Int) -> SeerGrade? {
        guard let grade else { return nil }
        let end = moved(translation, on: presentation)
        guard end.reachedThreshold, end.distance.sign == distance.sign else { return nil }
        return grade
    }
}

struct SeerPaperMotion: ViewModifier {
    let swipe: SeerReviewSwipe
    let released: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let drag = reduceMotion ? SeerReviewSwipe.idle : swipe
        let departure = released ? drag.departure : .zero
        let lift = drag.lift
        let offset = drag.offset
        let angle = drag.rotation * (released ? 1.65 : 1)
        content
            .background {
                RoundedRectangle(cornerRadius: 20)
                    .fill(.black)
                    .shadow(color: .black.opacity(0.22), radius: 12, y: 7)
                    .opacity(lift)
            }
            .visualEffect { sheet, proxy in
                let travel = proxy.size.width + 0.25 * proxy.size.height + 36
                let tilt = angle * min(1, 350 / max(1, proxy.size.width))
                return sheet
                    .rotationEffect(.degrees(tilt), anchor: UnitPoint(x: 0.68, y: 0.5))
                    .offset(x: offset.width + travel * departure.dx, y: offset.height + travel * departure.dy)
            }
            .animation(reduceMotion || (lift > 0 && !released) ? nil : .smooth(duration: released ? 0.4 : 0.28),
                       value: drag)
            .animation(reduceMotion ? nil : .smooth(duration: 0.4), value: released)
    }
}

struct SeerSwipeHints: View {
    let swipe: SeerReviewSwipe
    let released: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let right = swipe.distance > 0
        if abs(swipe.distance) >= 12 {
            VStack(spacing: 7) {
                if right {
                    pill(.hard, arrow: "arrow.up.right", row: -1)
                    pill(.good, arrow: "arrow.right", row: 0)
                    pill(.easy, arrow: "arrow.down.right", row: 1)
                } else {
                    pill(.again, arrow: "arrow.left", row: 0)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .offset(x: released ? 0 : (right ? 9 : -9), y: reduceMotion || released ? 0 : swipe.offset.height * 0.4)
            .frame(maxWidth: .infinity, alignment: released ? .center : (right ? .leading : .trailing))
            .animation(.smooth(duration: 0.32), value: released)
            .environment(\.layoutDirection, .leftToRight)
            .opacity(min(1, abs(swipe.distance) / 36))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: 0.12))))
        }
    }

    private func pill(_ grade: SeerGrade, arrow: String, row: CGFloat) -> some View {
        let active = swipe.grade == grade
        let spread = reduceMotion ? 1 : swipe.lift
        let direction: CGFloat = swipe.distance > 0 ? 1 : -1
        return HStack(spacing: 6) {
            Image(systemName: arrow).font(.subheadline.bold())
            Text(grade.title).font(.subheadline.weight(.semibold))
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 13)
        .padding(.vertical, 9)
        .foregroundStyle(active ? Color(uiColor: .systemBackground) : Color.primary)
        .background(active ? Color.primary : Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
        .overlay { Capsule().strokeBorder(.primary.opacity(0.13), lineWidth: 1) }
        .shadow(color: .black.opacity(active ? 0.14 : 0.06), radius: 4, y: 2)
        .transaction { $0.animation = nil }
        .scaleEffect(reduceMotion ? 1 : (active ? 1.04 : 0.91))
        .offset(x: active && !reduceMotion && !released ? 7 * direction : 0)
        .animation(reduceMotion ? nil : .smooth(duration: 0.16), value: active)
        .opacity(released && !active ? 0 : 1)
        .animation(.easeOut(duration: 0.12), value: released)
        .visualEffect { [released] pill, proxy in
            pill.offset(y: released ? -row * (proxy.size.height + 7) : 0)
        }
        .offset(x: direction * (spread - 1) * 21, y: row * (spread - 1) * 24)
    }
}
