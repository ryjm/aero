import SwiftUI
import UIKit
import UrgitKit

final class ForgeHighlight: Equatable, Sendable {
    let language: Syntax.Language
    let widestLine: Int
    private let lines: [[Syntax.Token]]

    private init(language: Syntax.Language, widestLine: Int, lines: [[Syntax.Token]]) {
        self.language = language
        self.widestLine = widestLine
        self.lines = lines
    }

    static func make(lines: [String], language: Syntax.Language, isCancelled: () -> Bool = { false }) -> ForgeHighlight? {
        var widest = 0
        var tokens: [[Syntax.Token]] = []
        var state = Syntax.State.initial
        if language != .plain { tokens.reserveCapacity(lines.count) }
        for (index, line) in lines.enumerated() {
            if index.isMultiple(of: 256), isCancelled() { return nil }
            widest = max(widest, line.utf16.count)
            guard language != .plain else { continue }
            let scanned = Syntax.tokenize(line, language: language, state: state)
            tokens.append(scanned.tokens)
            state = scanned.next
        }
        return ForgeHighlight(language: language, widestLine: widest, lines: tokens)
    }

    func tokens(line number: Int) -> [Syntax.Token] {
        lines.indices.contains(number - 1) ? lines[number - 1] : []
    }

    static func == (lhs: ForgeHighlight, rhs: ForgeHighlight) -> Bool {
        lhs === rhs
    }
}

struct ForgeCodeRun: Equatable {
    let text: String
    let kind: Syntax.Kind
}

enum ForgeCodeRuns {
    static func runs(_ line: String, _ tokens: [Syntax.Token]) -> [ForgeCodeRun] {
        let utf16 = line.utf16
        var runs: [ForgeCodeRun] = []
        var cursor = utf16.startIndex
        var offset = 0
        for token in tokens where token.range.lowerBound >= offset {
            guard cursor < utf16.endIndex else { break }
            if token.range.lowerBound > offset {
                let start = utf16.index(cursor, offsetBy: token.range.lowerBound - offset, limitedBy: utf16.endIndex) ?? utf16.endIndex
                runs.append(ForgeCodeRun(text: String(line.unicodeScalars[cursor..<start]), kind: .plain))
                cursor = start
                offset = token.range.lowerBound
            }
            let end = utf16.index(cursor, offsetBy: token.range.count, limitedBy: utf16.endIndex) ?? utf16.endIndex
            if end > cursor {
                runs.append(ForgeCodeRun(text: String(line.unicodeScalars[cursor..<end]), kind: token.kind))
            }
            cursor = end
            offset = token.range.upperBound
        }
        if cursor < utf16.endIndex {
            runs.append(ForgeCodeRun(text: String(line.unicodeScalars[cursor...]), kind: .plain))
        }
        return runs
    }

    static func attributed(_ line: String, _ tokens: [Syntax.Token]) -> AttributedString {
        var text = AttributedString()
        for run in runs(line, tokens) {
            var piece = AttributedString(run.text)
            piece.foregroundColor = ForgeCodePalette.color(run.kind)
            text.append(piece)
        }
        return text
    }
}

enum ForgeCodePalette {
    static func ink(_ kind: Syntax.Kind, dark: Bool) -> DocketColor {
        let hex: (light: UInt32, dark: UInt32)
        switch kind {
        case .keyword: hex = (0x8F_1F70, 0xF4_8FC8)
        case .type: hex = (0x0C_5863, 0x7F_D6CC)
        case .string: hex = (0x8C_320F, 0xF2_A47E)
        case .comment: hex = (0x48_524E, 0x9D_AFA9)
        case .number: hex = (0x24_49A8, 0xA3_BCFF)
        case .attribute: hex = (0x72_4500, 0xE7_C27C)
        case .rune: hex = (0x62_2FB4, 0xC7_A8FF)
        case .punctuation: hex = (0x3D_4845, 0xB9_C6C2)
        case .plain: hex = (0x1C_2422, 0xE6_EEEB)
        }
        let value = dark ? hex.dark : hex.light
        return DocketColor(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }

    private static let colors: [Syntax.Kind: Color] = Dictionary(uniqueKeysWithValues: Syntax.Kind.allCases.map { kind in
        let light = ink(kind, dark: false)
        let dark = ink(kind, dark: true)
        return (kind, Color(UIColor { traits in
            let chosen = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: chosen.red, green: chosen.green, blue: chosen.blue, alpha: 1)
        }))
    })

    static func color(_ kind: Syntax.Kind) -> Color {
        colors[kind] ?? .primary
    }
}

enum ForgeCodeScale {
    static let range: ClosedRange<Double> = 0.7...2.0

    static func clamp(_ scale: Double) -> Double {
        guard !scale.isNaN else { return 1 }
        return min(max(scale, range.lowerBound), range.upperBound)
    }

    static func pinched(_ scale: Double, by magnification: Double) -> Double {
        guard !magnification.isNaN else { return clamp(scale) }
        return clamp(scale * magnification)
    }

    static func live(_ stored: Double, by magnification: Double) -> Double {
        let base = clamp(stored)
        return pinched(base, by: magnification) / base
    }
}

enum ForgeCodeSpeech {
    static func label(_ line: String) -> String {
        line.allSatisfy(\.isWhitespace) ? "Blank line" : line.trimmingCharacters(in: .whitespaces)
    }

    static func caption(_ line: String) -> String {
        line.allSatisfy(\.isWhitespace) ? " " : line.trimmingCharacters(in: .whitespaces)
    }
}

struct ForgeCodeText: View, Equatable {
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.number == rhs.number && lhs.highlight == rhs.highlight && lhs.line == rhs.line
    }

    let number: Int
    let line: String
    let highlight: ForgeHighlight?

    var body: some View {
        Text(line.isEmpty ? AttributedString(" ") : ForgeCodeRuns.attributed(line, highlight?.tokens(line: number) ?? []))
    }
}

enum ForgeCodePreferences {
    static let wrapKey = "ryjm.aero.forge.wrap-lines"
    static let scaleKey = "ryjm.aero.forge.code-scale"
    static let blameCollapsedKey = "ryjm.aero.forge.blame-collapsed"
}

enum ForgeCodeGutter {
    static func template(lineCount: Int) -> String {
        String(repeating: "0", count: max(2, String(max(0, lineCount)).count))
    }
}
