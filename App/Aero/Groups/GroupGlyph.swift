import SwiftUI
import UIKit

enum Lantern {
    static let color = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1.0, green: 0.71, blue: 0.36, alpha: 1)
            : UIColor(red: 0.80, green: 0.45, blue: 0.10, alpha: 1)
    })

    static let wash = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 1.0, green: 0.66, blue: 0.30, alpha: 1)
            : UIColor(red: 1.0, green: 0.72, blue: 0.35, alpha: 1)
    })

    static func warmth(of date: Date?, now: Date) -> Double {
        guard let date else { return 0.15 }
        let minutes = max(0, now.timeIntervalSince(date) / 60)
        return max(0.15, 1 - minutes / 180)
    }
}

struct GroupGlyph: View {
    let seed: String
    var size: CGFloat = 36
    var cornerRadius: CGFloat?

    var body: some View {
        let bits = Self.hash(seed)
        let lit = Int(bits >> 60) % 4
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius ?? size * 0.26, style: .continuous)
                .fill(Color(.tertiarySystemFill))
            Canvas { context, canvas in
                let inset = canvas.width * 0.18
                let cell = (canvas.width - inset * 2) / 2
                for index in 0..<4 {
                    let shape = Int((bits >> UInt64(index * 4)) & 3)
                    let corner = Int((bits >> UInt64(index * 4 + 2)) & 3)
                    let origin = CGPoint(x: inset + CGFloat(index % 2) * cell, y: inset + CGFloat(index / 2) * cell)
                    let rect = CGRect(origin: origin, size: CGSize(width: cell, height: cell))
                    let color: Color = index == lit ? Lantern.color : Color.primary.opacity(0.78)
                    context.fill(Self.cell(shape: shape, corner: corner, in: rect), with: .color(color))
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    static func hash(_ seed: String) -> UInt64 {
        var value: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in seed.utf8 {
            value ^= UInt64(byte)
            value = value &* 0x0000_0100_0000_01b3
        }
        return value
    }

    private static func cell(shape: Int, corner: Int, in rect: CGRect) -> Path {
        let corners = [
            CGPoint(x: rect.minX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.maxY),
        ]
        switch shape {
        case 0:
            return Path(ellipseIn: rect.insetBy(dx: rect.width * 0.08, dy: rect.width * 0.08))
        case 1:
            let center = corners[corner]
            let start = Double(corner) * 90
            return Path { path in
                path.move(to: center)
                path.addArc(center: center, radius: rect.width, startAngle: .degrees(start), endAngle: .degrees(start + 90), clockwise: false)
                path.closeSubpath()
            }
        case 2:
            return Path { path in
                path.move(to: corners[corner])
                path.addLine(to: corners[(corner + 1) % 4])
                path.addLine(to: corners[(corner + 3) % 4])
                path.closeSubpath()
            }
        default:
            return Path(rect.insetBy(dx: rect.width * 0.16, dy: rect.width * 0.16))
        }
    }
}

struct UnreadMark: View {
    let unread: Unread

    var body: some View {
        switch unread.tone {
        case .unlit:
            EmptyView()
        case .notify:
            Text(unread.count, format: .number)
                .font(.footnote.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 7)
                .frame(minWidth: 22, minHeight: 22)
                .background(Capsule().fill(Color.red))
                .accessibilityLabel(Self.label(unread))
        case .quiet:
            Text(unread.count, format: .number)
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .accessibilityLabel(Self.label(unread))
        }
    }

    static func label(_ unread: Unread) -> String {
        switch unread.tone {
        case .unlit: ""
        case .quiet: "\(unread.count) unread"
        case .notify: "\(unread.count) unread, notifying"
        }
    }
}

struct LanternPool: View {
    let strength: Double

    var body: some View {
        Color(.secondarySystemGroupedBackground)
            .overlay {
                LinearGradient(
                    colors: [Lantern.wash.opacity(0.28 * strength), .clear],
                    startPoint: .leading,
                    endPoint: UnitPoint(x: 0.55, y: 0.5)
                )
            }
    }
}
