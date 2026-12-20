import SwiftUI

enum SeerReviewSwipe: Equatable {
    case idle, cancelled
    case tracking(presentation: Int, translation: CGSize)

    static let threshold: CGFloat = 64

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

    var distance: CGFloat {
        guard case let .tracking(_, translation) = self else { return 0 }
        return translation.width
    }

    var offset: CGFloat {
        let travel = abs(distance)
        let extra = max(0, travel - 88)
        let resisted = min(travel, 88) + 44 * extra / (extra + 66)
        return distance < 0 ? -resisted : resisted
    }

    var grade: SeerGrade? {
        guard case let .tracking(_, translation) = self, abs(distance) >= Self.threshold else { return nil }
        if distance < 0 { return .again }
        let center = distance * 0.42
        if translation.height < -center { return .hard }
        if translation.height > center { return .easy }
        return .good
    }
}

struct SeerSwipeHints: View {
    let swipe: SeerReviewSwipe
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if abs(swipe.distance) >= 12 {
            VStack(spacing: 7) {
                if swipe.distance > 0 {
                    pill(.hard, arrow: "arrow.up.right")
                    pill(.good, arrow: "arrow.right")
                    pill(.easy, arrow: "arrow.down.right")
                } else {
                    pill(.again, arrow: "arrow.left")
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .frame(maxWidth: .infinity, alignment: swipe.distance > 0 ? .leading : .trailing)
            .environment(\.layoutDirection, .leftToRight)
            .opacity(min(1, abs(swipe.distance) / 32))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func pill(_ grade: SeerGrade, arrow: String) -> some View {
        let active = swipe.grade == grade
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
        .shadow(color: .black.opacity(active ? 0.12 : 0.06), radius: 4, y: 2)
        .scaleEffect(active || reduceMotion ? 1 : 0.94)
        .animation(reduceMotion ? nil : .snappy(duration: 0.14), value: active)
    }
}
