import SwiftUI
import UIKit

enum ForgeInk {
    static let surface = Color(UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.05, green: 0.13, blue: 0.14, alpha: 1)
            : UIColor(red: 0.957, green: 0.941, blue: 0.906, alpha: 1)
    })
    static let secondary = Color.primary.opacity(0.8)
    static let hairline = Color.primary.opacity(0.1)
    static let chevron = Color.primary.opacity(0.4)
    static let wash = Color.primary.opacity(0.07)
}

enum ForgeType {
    static let display = Font.system(.title, design: .serif).weight(.medium)
    static let title = Font.system(.title3, design: .serif).weight(.medium)
    static let heading = Font.system(.headline, design: .serif)
}

struct ForgeRule: View {
    var body: some View {
        Rectangle()
            .fill(ForgeInk.hairline)
            .frame(height: 1)
            .accessibilityHidden(true)
    }
}

struct ForgeChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(ForgeInk.chevron)
            .accessibilityHidden(true)
    }
}

extension View {
    func forgeSheet() -> some View {
        let shape = RoundedRectangle(cornerRadius: 32, style: .continuous)
        return background(ForgeInk.surface)
            .clipShape(shape)
            .overlay(shape.stroke(Color.primary.opacity(0.12), lineWidth: 1))
            .shadow(color: .black.opacity(0.25), radius: 14, y: 5)
            .padding(.horizontal, 12)
            .padding(.top, 4)
            .padding(.bottom, 8)
    }
}

struct ForgeMetaLine: View {
    let facts: [String]
    let scope: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(facts, id: \.self) { fact in
                        caption(fact)
                    }
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    ForEach(facts.indices, id: \.self) { index in
                        if index > 0 {
                            Text("·")
                                .font(.footnote)
                                .foregroundStyle(ForgeInk.secondary)
                                .accessibilityHidden(true)
                        }
                        caption(facts[index])
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(facts.joined(separator: ", "))
        .accessibilityIdentifier("forge-caption-meta-\(scope)")
    }

    private func caption(_ fact: String) -> some View {
        Text(fact)
            .font(.footnote)
            .monospacedDigit()
            .foregroundStyle(ForgeInk.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension String {
    var softWrapped: String {
        var result = ""
        result.reserveCapacity(count + 4)
        var previous: Character?
        for character in self {
            if let previous, previous == "." || previous == "-" || previous == "_" || previous == "/" {
                result.append("\u{200B}")
            }
            result.append(character)
            previous = character
        }
        return result
    }
}

@MainActor enum ForgeClipboard {
    static func copy(_ text: String) {
        UIPasteboard.general.string = text
    }
}
