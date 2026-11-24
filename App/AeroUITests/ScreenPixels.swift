import XCTest

/// Measures the ink against the dominant backing in one on-screen text frame.
@MainActor
struct ScreenPixels {
    let image: CGImage
    let scale: CGFloat

    init?(screenshot: XCUIScreenshot, pointWidth: CGFloat, pointHeight: CGFloat) {
        guard pointWidth > 0, pointHeight > 0, let image = screenshot.image.cgImage else { return nil }
        let scale = CGFloat(image.width) / pointWidth
        guard abs(CGFloat(image.height) / pointHeight - scale) < 0.01 else { return nil }
        self.image = image
        self.scale = scale
    }

    func contrast(in frame: CGRect) -> Double? {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let crop = frame.applying(CGAffineTransform(scaleX: scale, y: scale)).integral.insetBy(dx: 1, dy: 1).intersection(bounds)
        guard !crop.isEmpty, let cropped = image.cropping(to: crop), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let width = cropped.width
        let height = cropped.height
        guard width > 0, height > 0 else { return nil }
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = rgba.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(cropped, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        var counts: [UInt32: Int] = [:]
        for offset in stride(from: 0, to: rgba.count, by: 4) {
            let colour = UInt32(rgba[offset]) << 16 | UInt32(rgba[offset + 1]) << 8 | UInt32(rgba[offset + 2])
            counts[colour, default: 0] += 1
        }
        guard let background = counts.max(by: { $0.value < $1.value })?.key else { return nil }
        let foreground = counts.filter { $0.key != background }.map { (luminance: Self.relativeLuminance(of: $0.key), count: $0.value) }
        let sorted = foreground.sorted { $0.luminance < $1.luminance }
        // A single extreme pixel can be noise. Use the 12th pixel at each end of the distribution.
        guard let darkest = Self.luminance(atRank: 12, in: sorted),
              let lightest = Self.luminance(atRank: 12, in: sorted.reversed()) else { return nil }
        let base = Self.relativeLuminance(of: background)
        return max((lightest + 0.05) / (base + 0.05), (base + 0.05) / (darkest + 0.05))
    }

    private static func luminance(atRank rank: Int, in pixels: some Sequence<(luminance: Double, count: Int)>) -> Double? {
        var remaining = rank
        for pixel in pixels {
            remaining -= pixel.count
            if remaining <= 0 { return pixel.luminance }
        }
        return nil
    }

    private static func relativeLuminance(of colour: UInt32) -> Double {
        func channel(_ value: UInt32) -> Double {
            let fraction = Double(value & 0xFF) / 255
            return fraction <= 0.04045 ? fraction / 12.92 : pow((fraction + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(colour >> 16) + 0.7152 * channel(colour >> 8) + 0.0722 * channel(colour)
    }
}
