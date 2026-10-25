import SwiftUI

struct TideCapsule: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.body.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(Color.shore)
            .background(Color.tide, in: Capsule())
    }
}
