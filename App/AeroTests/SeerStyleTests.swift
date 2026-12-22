import AeroKit
import SwiftUI
import Testing
import UIKit
@testable import Aero

@Test func seerEdgeInkMatchesFNV1aOfTheFullStackAddressInAnyOrder() throws {
    let vectors: [(String, String, SeerEdgeInk)] = [
        ("~zod", "alpha", .ochre),
        ("~zod", "bravo", .brick),
        ("~zod", "charlie", .indigo),
        ("~zod", "delta", .indigo),
        ("~zod", "echo", .plum),
        ("~zod", "alpha-two", .moss),
        ("~nec", "alpha", .teal)
    ]
    for (ship, name, expected) in vectors + vectors.reversed() {
        let owner = try #require(Ship(ship))
        let key = StackKey(owner: owner, name: try StackName(name))
        #expect(SeerEdgeInk(key) == expected)
    }
}

@Test @MainActor func seerEdgeInksStandOutAgainstTheDeskInBothAppearances() throws {
    for style in [UIUserInterfaceStyle.light, .dark] {
        let traits = UITraitCollection { $0.userInterfaceStyle = style }
        let desk = try seerRGB(SeerInk.desk, traits)
        for edge in SeerEdgeInk.allCases {
            let ink = try seerRGB(edge.color, traits)
            #expect(ink.contrast(with: desk) >= 3, "\(edge) on \(style)")
        }
    }
}

@Test @MainActor func seerLineUsesEdgeWithIncreasedContrastInBothAppearances() throws {
    for style in [UIUserInterfaceStyle.light, .dark] {
        let normal = UITraitCollection {
            $0.userInterfaceStyle = style
            $0.accessibilityContrast = .normal
        }
        let high = normal.modifyingTraits { $0.accessibilityContrast = .high }
        let line = try seerRGB(SeerInk.line, normal)
        let stronger = try seerRGB(SeerInk.line, high)
        let edge = try seerRGB(SeerInk.edge, high)
        #expect(line == DocketColor(hex: style == .light ? "#D6CFBF" : "#3A352C"))
        #expect(stronger == edge)
        #expect(edge == DocketColor(hex: style == .light ? "#8A8272" : "#7D7566"))
    }
}

@MainActor private func seerRGB(_ color: Color, _ traits: UITraitCollection) throws -> DocketColor {
    let resolved = UIColor(color).resolvedColor(with: traits)
    var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
    let converted = resolved.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
    try #require(converted)
    #expect(alpha == 1)
    func channel(_ value: CGFloat) -> Double { (Double(value) * 255).rounded() / 255 }
    return DocketColor(red: channel(red), green: channel(green), blue: channel(blue))
}
