import AeroKit
import SwiftUI

struct ShipSigil: View {
    let ship: Ship
    let color: DocketColor?

    nonisolated static func symbols(for ship: Ship) -> [String] {
        switch ship.clan {
        case .galaxy: return [ship.bare]
        case .star, .planet, .moon:
            return ship.name.dropFirst().split(separator: "-").suffix(2).flatMap { pair in
                [String(pair.prefix(3)), String(pair.suffix(3))]
            }
        case .comet: return []
        }
    }

    var body: some View {
        let symbols = Self.symbols(for: ship)
        let background = color?.backgroundColor ?? (symbols.isEmpty ? Color.black : Color.white)
        let foreground = color?.contrastingColor ?? Color.black
        Canvas { context, size in
            guard size.width > 0 else { return }
            let scale = size.width * 0.75 / 256
            let stroke = max(4, 256 / size.width)
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: symbols.count == 1 ? -64 : -128, y: symbols.count < 4 ? -64 : -128)
            for (index, symbol) in symbols.enumerated() {
                var cell = context
                cell.translateBy(x: CGFloat(index % 2) * 128, y: CGFloat(index / 2) * 128)
                for layer in SigilLayer.symbols[symbol]! {
                    layer.draw(in: cell, foreground: foreground, background: background, width: stroke)
                }
            }
        }
        .background(background)
    }
}

struct SigilLayer: Decodable, Sendable {
    static let symbols: [String: [SigilLayer]] = {
        let url = Bundle.main.url(forResource: "SigilSymbols", withExtension: "json")!
        return try! JSONDecoder().decode([String: [SigilLayer]].self, from: Data(contentsOf: url))
    }()

    private enum Paint: String, Decodable { case foreground, background }
    private let path: SigilPath
    private let fill: Paint?
    private let stroke: Paint?
    private let square: Bool?
    private let evenOdd: Bool?

    func draw(in context: GraphicsContext, foreground: Color, background: Color, width: CGFloat) {
        var context = context
        if let transform = path.transform { context.concatenate(transform) }
        if let fill {
            context.fill(path.shape, with: .color(fill == .foreground ? foreground : background),
                         style: FillStyle(eoFill: evenOdd == true))
        }
        if let stroke {
            context.stroke(path.shape, with: .color(stroke == .foreground ? foreground : background),
                           style: StrokeStyle(lineWidth: width, lineCap: square == true ? .square : .butt, miterLimit: 4))
        }
    }
}

private struct SigilPath: Decodable, Sendable {
    private enum Command: String, Decodable { case M, L, H, V, C, Z, circle, rect, matrix }
    let shape: Path
    let transform: CGAffineTransform?

    init(from decoder: any Decoder) throws {
        var values = try decoder.unkeyedContainer()
        func number() throws -> CGFloat { try values.decode(CGFloat.self) }
        func point() throws -> CGPoint { try CGPoint(x: number(), y: number()) }
        var path = Path()
        var matrix: CGAffineTransform?
        while !values.isAtEnd {
            switch try values.decode(Command.self) {
            case .M: path.move(to: try point())
            case .L: path.addLine(to: try point())
            case .H: path.addLine(to: CGPoint(x: try number(), y: path.currentPoint!.y))
            case .V: path.addLine(to: CGPoint(x: path.currentPoint!.x, y: try number()))
            case .C:
                let first = try point()
                let second = try point()
                path.addCurve(to: try point(), control1: first, control2: second)
            case .Z: path.closeSubpath()
            case .circle:
                let center = try point()
                let radius = try number()
                path.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius))
            case .rect:
                path.addRect(try CGRect(x: 0, y: 0, width: number(), height: number()))
            case .matrix:
                matrix = try CGAffineTransform(a: number(), b: number(), c: number(), d: number(), tx: number(), ty: number())
            }
        }
        shape = path
        transform = matrix
    }
}
