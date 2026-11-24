import UIKit
import Vision

/// Geometry is in screen points until a crop is taken. Vision's word boxes
/// and all reported ink samples are then relative to that one crop, in pixels.
struct ScreenPixels {
    struct Word {
        let text: String
        let box: CGRect
        let ink: Ink?
    }

    struct Ink {
        let fill: UInt32
        let foreground: UInt32
        let contrast: Double
    }

    struct Crop {
        let image: CGImage
        let words: [Word]

        func readsEntire(_ label: String) -> Bool {
            !words.isEmpty && ScreenPixels.tokens(label) == words.map(\.text)
        }

        var minimumContrast: Double? {
            guard !words.isEmpty, words.allSatisfy({ $0.ink != nil }) else { return nil }
            return words.compactMap { $0.ink?.contrast }.min()
        }

        var report: String {
            words.map { word in
                guard let ink = word.ink else { return "\(word.text) \(word.box): unmeasured" }
                return String(format: "%@ %@ ink #%06X / fill #%06X, %.2f:1",
                              word.text, NSCoder.string(for: word.box), ink.foreground, ink.fill, ink.contrast)
            }.joined(separator: "\n")
        }
    }

    let image: CGImage
    let bounds: CGRect
    let scale: CGFloat

    init?(image: CGImage, bounds: CGRect) {
        guard !bounds.isEmpty else { return nil }
        let scale = CGFloat(image.width) / bounds.width
        guard abs(CGFloat(image.height) / bounds.height - scale) < 0.01 else { return nil }
        self.image = image
        self.bounds = bounds
        self.scale = scale
    }

    static func tokens(_ text: String) -> [String] {
        text.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
    }

    func contrastEvidence(for label: String, frame: CGRect, viewport: CGRect) throws -> Crop? {
        guard viewport.contains(frame), let crop = try read(frame), crop.readsEntire(label),
              let ratio = crop.minimumContrast, ratio >= 4.5 else { return nil }
        return crop
    }

    func read(_ frame: CGRect) throws -> Crop? {
        guard !frame.isEmpty, bounds.contains(frame) else { return nil }
        let rect = frame.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
            .applying(CGAffineTransform(scaleX: scale, y: scale))
        // Round inward. A fractional boundary must not import a neighbour's ink.
        let region = CGRect(x: ceil(rect.minX), y: ceil(rect.minY), width: floor(rect.maxX) - ceil(rect.minX),
                            height: floor(rect.maxY) - ceil(rect.minY))
        guard region.width > 0, region.height > 0, let image = image.cropping(to: region) else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        var words: [Word] = []
        let w = CGFloat(image.width), h = CGFloat(image.height)
        func pixelBox(_ b: CGRect) -> CGRect {
            CGRect(x: b.minX * w, y: (1 - b.maxY) * h, width: b.width * w, height: b.height * h)
        }
        for row in (request.results ?? []).sorted(by: { $0.boundingBox.midY > $1.boundingBox.midY }) {
            guard let text = row.topCandidates(1).first, text.confidence >= 0.5 else {
                // This gap rejects a complete-label match without discarding
                // readable lines above/below a partially scrolled line.
                words.append(Word(text: "", box: pixelBox(row.boundingBox), ink: nil))
                continue
            }
            for token in text.string.split(whereSeparator: \.isWhitespace) {
                guard let observation = try text.boundingBox(for: token.startIndex..<token.endIndex) else {
                    words.append(Word(text: token.lowercased(), box: .null, ink: nil))
                    continue
                }
                let box = pixelBox(observation.boundingBox)
                words.append(Word(text: token.lowercased(), box: box, ink: Self.measureWord(in: image, box: box)))
            }
        }
        return Crop(image: image, words: words)
    }

    /// Establish a flat backing at the word's perimeter. Measure only interior
    /// pixels of this OCR word, never the rest of the element or even the line.
    private static func measureWord(in image: CGImage, box: CGRect) -> Ink? {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let outer = box.integral.insetBy(dx: -2, dy: -2).intersection(bounds)
        let inner = box.insetBy(dx: max(1, box.width * 0.025), dy: max(1, box.height * 0.08))
        guard inner.width >= 2, inner.height >= 2, let tile = image.cropping(to: outer),
              let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let w = tile.width, h = tile.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                          bytesPerRow: w * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.draw(tile, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        var edge: [UInt32: Int] = [:], glyph: [UInt32: Int] = [:]
        for y in 0..<h {
            for x in 0..<w {
                let i = 4 * (y * w + x)
                let rgb = UInt32(bytes[i]) << 16 | UInt32(bytes[i + 1]) << 8 | UInt32(bytes[i + 2])
                if y == 0 || y == h - 1 || x == 0 || x == w - 1 {
                    edge[rgb, default: 0] += 1
                } else if inner.contains(CGPoint(x: outer.minX + CGFloat(x) + 0.5, y: outer.minY + CGFloat(y) + 0.5)) {
                    glyph[rgb, default: 0] += 1
                }
            }
        }
        guard let fill = edge.max(by: { $0.value < $1.value }), fill.value * 2 > edge.values.reduce(0, +) else { return nil }
        glyph.removeValue(forKey: fill.key)
        guard let ink = glyph.max(by: { $0.value < $1.value }) else { return nil }
        let count = glyph.values.reduce(0, +)
        guard ink.value >= 6, ink.value * 4 >= count else { return nil }
        // Two flat inks inside one supposed word (a rule crossing grey
        // letters, for example) have no defensible single foreground.
        for (colour, frequency) in glyph where colour != ink.key && frequency >= 3 {
            var distinct = false
            for shift in stride(from: 0, through: 16, by: 8) {
                let channel = Int((colour >> shift) & 255)
                let start = Int((fill.key >> shift) & 255), end = Int((ink.key >> shift) & 255)
                if channel < min(start, end) - 3 || channel > max(start, end) + 3 { return nil }
                if abs(channel - end) > 12 { distinct = true }
            }
            if distinct && frequency * 5 >= count { return nil }
        }
        let base = relativeLuminance(fill.key)
        func ratio(_ rgb: UInt32) -> Double {
            let luminance = relativeLuminance(rgb)
            return (max(base, luminance) + 0.05) / (min(base, luminance) + 0.05)
        }
        // A dark rule or noise cannot raise a grey word's score. The most
        // frequent ink AND the median non-backing sample must both pass.
        var accumulated = 0
        let ordered = glyph.map { (contrast: ratio($0.key), count: $0.value) }.sorted { $0.contrast < $1.contrast }
        for sample in ordered {
            accumulated += sample.count
            if accumulated * 2 >= count {
                return Ink(fill: fill.key, foreground: ink.key, contrast: min(ratio(ink.key), sample.contrast))
            }
        }
        return nil
    }

    private static func relativeLuminance(_ colour: UInt32) -> Double {
        func channel(_ value: UInt32) -> Double {
            let fraction = Double(value & 0xFF) / 255
            return fraction <= 0.04045 ? fraction / 12.92 : pow((fraction + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(colour >> 16) + 0.7152 * channel(colour >> 8) + 0.0722 * channel(colour)
    }
}
