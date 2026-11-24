import UIKit
import XCTest

/// These fixtures render real glyphs and pass them through the same Vision
/// request and contrast decision as an issue. No supplied OCR boxes or ratios.
@MainActor
final class SeerAuditPixelTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 360, height: 200)
    private let target = CGRect(x: 8, y: 12, width: 240, height: 54)
    private let grey = UIColor(white: 0.65, alpha: 1)

    private func fixture(_ draw: (CGContext) -> Void) throws -> ScreenPixels {
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = 3
        let image = UIGraphicsImageRenderer(bounds: screen, format: format).image { renderer in
            renderer.cgContext.setFillColor(UIColor.white.cgColor)
            renderer.cgContext.fill(screen)
            draw(renderer.cgContext)
        }
        return try XCTUnwrap(ScreenPixels(image: try XCTUnwrap(image.cgImage), bounds: screen))
    }

    private func text(_ string: String, x: CGFloat, y: CGFloat, ink: UIColor) {
        (string as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: UIFont.systemFont(ofSize: 29, weight: .semibold), .foregroundColor: ink])
    }

    func testTallyOnSubtlyVaryingGroupedFillMeasuresItsOwnInk() throws {
        let frame = CGRect(x: 8, y: 12, width: 57, height: 23)
        for lightInk in [false, true] {
            let pixels = try fixture { context in
                // The native grouped backing varies by a few 8-bit levels
                // within each word; no one backing RGB is a majority.
                for x in 0..<Int(frame.width * 3) {
                    let level = CGFloat(242 - x % 4)
                    context.setFillColor(UIColor(red: level / 255, green: level / 255, blue: (level + 5) / 255, alpha: 1).cgColor)
                    context.fill(CGRect(x: frame.minX + CGFloat(x) / 3, y: frame.minY, width: 1.0 / 3, height: frame.height))
                }
                ("1 to go" as NSString).draw(at: CGPoint(x: frame.minX + 1, y: frame.minY + 2), withAttributes: [
                    .font: UIFont.monospacedDigitSystemFont(ofSize: 15, weight: .semibold),
                    .foregroundColor: lightInk ? grey : UIColor.black,
                ])
            }
            let crop = try XCTUnwrap(pixels.read(frame))
            XCTAssertTrue(crop.readsEntire("1 to go"))
            for word in crop.words {
                let ratio = try XCTUnwrap(word.ink?.contrast, "\(word.text): \(crop.report)")
                if lightInk { XCTAssertLessThan(ratio, 4.5) }
                else { XCTAssertGreaterThan(ratio, 7) }
            }
            XCTAssertEqual(try pixels.contrastEvidence(for: "1 to go", frame: frame, viewport: screen) != nil, !lightInk)
        }
    }

    func testHighContrastRequiresTheWholeLabelInItsOwnViewport() throws {
        let pixels = try fixture { _ in text("Quiet target", x: 20, y: 18, ink: .black) }
        let good = try XCTUnwrap(pixels.contrastEvidence(for: "Quiet target", frame: target, viewport: screen))
        XCTAssertEqual(good.words.map(\.text), ["quiet", "target"])
        XCTAssertGreaterThan(try XCTUnwrap(good.minimumContrast), 7)
        XCTAssertNil(try pixels.contrastEvidence(for: "Quiet", frame: target, viewport: screen))
        XCTAssertNil(try pixels.contrastEvidence(for: "Quiet target", frame: target, viewport: target.insetBy(dx: 0, dy: 1)))
    }

    func testGreyWordCannotBorrowBlackTextOrCapsuleInk() throws {
        let pixels = try fixture { context in
            text("Quiet", x: 20, y: 18, ink: grey)
            text("target", x: 104, y: 18, ink: .black)
            context.setStrokeColor(UIColor.black.cgColor)
            context.setLineWidth(2)
            context.stroke(target.insetBy(dx: 2, dy: 2))
            context.setFillColor(UIColor.black.cgColor)
            context.fillEllipse(in: CGRect(x: 212, y: 23, width: 24, height: 24))
        }
        // Also inspect just the letters: failure cannot depend on Vision
        // recognizing the adjacent dark dot as a third word.
        let letters = CGRect(x: 16, y: 15, width: 185, height: 46)
        let crop = try XCTUnwrap(pixels.read(letters))
        XCTAssertTrue(crop.readsEntire("Quiet target"))
        XCTAssertLessThan(try XCTUnwrap(crop.words.first?.ink?.contrast), 4.5)
        XCTAssertGreaterThan(try XCTUnwrap(crop.words.last?.ink?.contrast), 7)
        XCTAssertNil(try pixels.contrastEvidence(for: "Quiet target", frame: letters, viewport: screen))
        XCTAssertNil(try pixels.contrastEvidence(for: "Quiet target", frame: target, viewport: screen))
    }

    func testOpaqueGradeControlInTheTallyFrameCannotSupplyItsInk() throws {
        let pixels = try fixture { context in
            text("1 to go", x: 20, y: 18, ink: .black)
            context.setFillColor(UIColor.black.cgColor)
            context.fill(target)
            text("Good", x: 20, y: 18, ink: .white)
        }
        XCTAssertTrue(try XCTUnwrap(pixels.read(target)).readsEntire("Good"))
        XCTAssertNil(try pixels.contrastEvidence(for: "1 to go", frame: target, viewport: screen))
    }

    func testIdenticalReadableLabelOutsideTheFlaggedFrameCannotRescueGreyText() throws {
        let pixels = try fixture { _ in
            text("Quiet target", x: 20, y: 18, ink: grey)
            text("Quiet target", x: 20, y: 112, ink: .black)
        }
        XCTAssertTrue(try XCTUnwrap(pixels.read(target)).readsEntire("Quiet target"))
        XCTAssertNil(try pixels.contrastEvidence(for: "Quiet target", frame: target, viewport: screen))
        XCTAssertNotNil(try pixels.contrastEvidence(for: "Quiet target", frame: target.offsetBy(dx: 0, dy: 94), viewport: screen))
    }

    func testScrollOverlapRetainsMeasuredWordsButNeverBridgesAnUnmeasuredGap() throws {
        let label = SeerRecoveryAudit.Text(label: "Clear stable answer", element: XCUIApplication().staticTexts["Clear stable answer"])
        var reading = SeerRecoveryAudit.Progress(label)
        var gap = SeerRecoveryAudit.Progress(label)
        @MainActor func exposure(_ words: String, ambiguous: Bool) throws -> ScreenPixels.Crop {
            let pixels = try fixture { _ in
                let title = NSMutableAttributedString(string: words, attributes: [
                    .font: UIFont.systemFont(ofSize: 29, weight: .semibold), .foregroundColor: UIColor.black,
                ])
                if ambiguous {
                    let overlap = (words as NSString).range(of: "stable")
                    title.addAttribute(.foregroundColor, value: grey, range: NSRange(location: overlap.location, length: 3))
                }
                title.draw(at: CGPoint(x: 20, y: 18))
            }
            return try XCTUnwrap(pixels.read(target))
        }
        let first = try exposure("Clear stable", ambiguous: false)
        reading.observe(first, hittable: true)
        gap.observe(try exposure("Clear stable", ambiguous: true), hittable: true)
        XCTAssertEqual(reading.count, 2)
        XCTAssertEqual(gap.count, 1)

        let second = try exposure("stable answer", ambiguous: true)
        XCTAssertTrue(second.readsEntire("stable answer"))
        XCTAssertNil(second.words.first?.ink, "Two solid inks in one word must not supply a ratio")
        reading.observe(second, hittable: true)
        gap.observe(second, hittable: true)
        XCTAssertTrue(reading.finished)
        XCTAssertTrue(reading.issues.isEmpty)
        XCTAssertFalse(gap.finished, "The middle word has never been measured")
        gap.observe(try exposure("stable answer", ambiguous: false), hittable: true)
        XCTAssertTrue(gap.finished)
    }

    func testScrollOverlapCannotEraseAMeasuredContrastFailure() throws {
        let pixels = try fixture { _ in
            text("Clear", x: 20, y: 18, ink: .black)
            text("stable", x: 104, y: 18, ink: grey)
            text("stable answer", x: 20, y: 112, ink: .black)
        }
        let label = SeerRecoveryAudit.Text(label: "Clear stable answer", element: XCUIApplication().staticTexts["Clear stable answer"])
        var reading = SeerRecoveryAudit.Progress(label)
        reading.observe(try XCTUnwrap(pixels.read(target)), hittable: true)
        reading.observe(try XCTUnwrap(pixels.read(target.offsetBy(dx: 0, dy: 94))), hittable: true)
        XCTAssertTrue(reading.finished)
        XCTAssertFalse(reading.issues.isEmpty, "A high-contrast second exposure must not erase the grey first exposure")
    }

    func testIdenticalLabelElsewhereDoesNotRescueMissingOrOccludedText() throws {
        for coverFirstWord in [false, true] {
            let pixels = try fixture { context in
                if coverFirstWord {
                    text("Quiet target", x: 20, y: 18, ink: .black)
                    context.setFillColor(UIColor.white.cgColor)
                    context.fill(CGRect(x: 8, y: 12, width: 86, height: 54))
                }
                text("Quiet target", x: 20, y: 112, ink: .black)
            }
            XCTAssertNil(try pixels.contrastEvidence(for: "Quiet target", frame: target, viewport: screen))
            XCTAssertNotNil(try pixels.contrastEvidence(for: "Quiet target", frame: target.offsetBy(dx: 0, dy: 94), viewport: screen))
        }
    }
}
