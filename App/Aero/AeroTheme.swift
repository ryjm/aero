import SwiftUI
import UIKit

extension Color {
    static let shore = Color(UIColor { traits in
        let shore = traits.userInterfaceStyle == .dark ? DocketColor.shoreDark : DocketColor.shoreLight
        return UIColor(red: shore.red, green: shore.green, blue: shore.blue, alpha: 1)
    })

    static let shoreLight = Color(
        red: DocketColor.shoreLight.red,
        green: DocketColor.shoreLight.green,
        blue: DocketColor.shoreLight.blue
    )

    static let tide = Color(UIColor { traits in
        let tide = traits.userInterfaceStyle == .dark ? DocketColor.tideDark : DocketColor.tideLight
        return UIColor(red: tide.red, green: tide.green, blue: tide.blue, alpha: 1)
    })
}

enum AeroTypography {
    static let sectionTitle = Font.system(.title3, design: .serif)
    static let control = Font.subheadline.weight(.semibold)
}

enum HomeStyle {
    static let panelRadius: CGFloat = 28
    static let dockRadius: CGFloat = 34
}

struct HomeSurface<S: InsettableShape>: View {
    let shape: S
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        shape
            .fill(Color.shore)
            .overlay {
                shape.strokeBorder(Color.primary.opacity(contrast == .increased ? 1 : 0.12), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.24), radius: 14, y: 6)
            .accessibilityHidden(true)
    }
}
