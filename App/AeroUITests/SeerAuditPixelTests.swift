import UIKit
import XCTest

/// These fixtures render real glyphs and pass them through the same Vision
/// request and contrast decision as an issue. No supplied OCR boxes or ratios.
@MainActor
final class SeerAuditPixelTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 360, height: 200)
    private let target = CGRect(x: 8, y: 12, width: 240, height: 54)
    private let grey = UIColor(white: 0.65, alpha: 1)
    private let scale: CGFloat = 3

    private func fixture(_ draw: (CGContext) -> Void) throws -> ScreenPixels {
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = scale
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

    /// A two-line label showing `line` at the top of `readable`; lines are one 34 pt pitch apart.
    private func twoLineFrame(line: Int, readable: CGRect) -> CGRect {
        CGRect(x: readable.minX, y: readable.minY - 34 * CGFloat(line), width: readable.width, height: 88)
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
        let top = twoLineFrame(line: 0, readable: target), below = twoLineFrame(line: 1, readable: target)
        let first = try exposure("Clear stable", ambiguous: false)
        reading.observe([first], frame: top, readable: target, scale: scale, actionable: false)
        gap.observe([try exposure("Clear stable", ambiguous: true)], frame: top, readable: target, scale: scale, actionable: false)
        XCTAssertEqual(reading.count, 2)
        XCTAssertEqual(gap.count, 1)

        let second = try exposure("stable answer", ambiguous: true)
        XCTAssertTrue(second.readsEntire("stable answer"))
        XCTAssertNil(second.words.first?.ink, "Two solid inks in one word must not supply a ratio")
        reading.observe([second], frame: below, readable: target, scale: scale, actionable: false)
        gap.observe([second], frame: below, readable: target, scale: scale, actionable: false)
        XCTAssertTrue(reading.finished)
        XCTAssertTrue(reading.issues.isEmpty)
        XCTAssertFalse(gap.finished, "The middle word has never been measured")
        let clean = try exposure("stable answer", ambiguous: false)
        var unmoved = gap
        unmoved.observe([clean], frame: top.offsetBy(dx: 0, dy: -1), readable: target, scale: scale, actionable: false)
        XCTAssertFalse(unmoved.finished, "A line where one was already read does not continue it")
        gap.observe([clean], frame: below, readable: target, scale: scale, actionable: false)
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
        let later = target.offsetBy(dx: 0, dy: 94)
        reading.observe([try XCTUnwrap(pixels.read(target))], frame: twoLineFrame(line: 0, readable: target), readable: target,
                        scale: scale, actionable: false)
        reading.observe([try XCTUnwrap(pixels.read(later))], frame: twoLineFrame(line: 1, readable: later), readable: later,
                        scale: scale, actionable: false)
        XCTAssertTrue(reading.finished)
        XCTAssertFalse(reading.issues.isEmpty, "A high-contrast second exposure must not erase the grey first exposure")
    }

    /// Vision's report of a crop: one row per 40 pt line, every word measured black on white.
    private func reading(_ lines: [String], heights: [CGFloat]? = nil) throws -> ScreenPixels.Crop {
        var words: [ScreenPixels.Word] = []
        var y: CGFloat = 0
        for (row, line) in lines.enumerated() {
            let height = heights?[row] ?? 30
            for (column, token) in ScreenPixels.tokens(line).enumerated() {
                words.append(ScreenPixels.Word(text: token, box: CGRect(x: 10 + 90 * CGFloat(column), y: y, width: 80, height: height),
                                               ink: ScreenPixels.Ink(fill: 0xFFFFFF, foreground: 0, contrast: 21)))
            }
            y += height + 10
        }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }
        return ScreenPixels.Crop(image: try XCTUnwrap(image.cgImage), words: words)
    }

    private func progress(_ label: String, action: Bool = false) -> SeerRecoveryAudit.Progress {
        let element = action ? XCUIApplication().buttons[label] : XCUIApplication().staticTexts[label]
        return SeerRecoveryAudit.Progress(SeerRecoveryAudit.Text(label: label, element: element, action: action))
    }

    func testOnlyTheLabelInItsOrderCertifiesIt() throws {
        let expected = "Clear stable answer"
        let whole = CGRect(x: 0, y: 0, width: 400, height: 120)
        // Clipped above and below, where an edge line may be other text.
        let clipped = (CGRect(x: 0, y: -10, width: 400, height: 200), CGRect(x: 0, y: 0, width: 400, height: 120))
        var ordered = progress(expected)
        ordered.observe([try reading([expected])], frame: whole, readable: whole, scale: 1, actionable: false)
        XCTAssertTrue(ordered.finished)
        var wrapped = progress(expected)
        wrapped.observe([try reading(["Clear stable", "answer"])], frame: whole, readable: whole, scale: 1, actionable: false)
        XCTAssertTrue(wrapped.finished)

        for shown in [["stable answer Clear"], ["Clear not stable answer"], ["stable answer", "Clear"], ["Clear", "not", "stable answer"]] {
            for (frame, readable) in [(whole, whole), clipped] {
                // Both recognizers read the same pixels, in a second frame too.
                var item = progress(expected)
                let crop = try reading(shown)
                item.observe([crop, crop], frame: frame, readable: readable, scale: 1, actionable: false)
                item.observe([crop, crop], frame: frame, readable: readable, scale: 1, actionable: false)
                XCTAssertFalse(item.finished, "\(shown) in \(readable) of \(frame) certified '\(expected)'")
            }
        }
    }

    func testTwoReadingsOfOneFrameNeverCombine() throws {
        let parts = [try reading(["Clear"]), try reading(["stable answer"])]
        let line = CGRect(x: 0, y: 0, width: 400, height: 40)
        for (frame, readable) in [(line, line), (CGRect(x: 0, y: -10, width: 400, height: 60), line)] {
            for readings in [parts, Array(parts.reversed())] {
                var item = progress("Clear stable answer")
                item.observe(readings, frame: frame, readable: readable, scale: 1, actionable: false)
                item.observe(readings, frame: frame, readable: readable, scale: 1, actionable: false)
                XCTAssertFalse(item.finished, "Readings \(readings.map { $0.words.map(\.text) }) of one frame combined")
            }
        }
    }

    func testAContinuationMustStartDirectlyBelowTheLastLineRead() throws {
        let frame = CGRect(x: 0, y: 0, width: 400, height: 160)
        let readable = CGRect(x: 0, y: 0, width: 400, height: 40)
        var item = progress("Clear stable answer")
        item.observe([try reading(["Clear stable"])], frame: frame, readable: readable, scale: 1, actionable: false)
        XCTAssertEqual(item.count, 2)
        // The next exposure starts two lines down: what lay between is unread.
        var skipped = item
        skipped.observe([try reading(["answer"])], frame: frame.offsetBy(dx: 0, dy: -80), readable: readable, scale: 1, actionable: false)
        XCTAssertFalse(skipped.finished)
        item.observe([try reading(["answer"])], frame: frame.offsetBy(dx: 0, dy: -40), readable: readable, scale: 1, actionable: false)
        XCTAssertTrue(item.finished)
    }

    func testGrowthIsJudgedByTheSmallestLine() throws {
        let expected = "Clear stable answer"
        func height(_ heights: [CGFloat]) throws -> CGFloat {
            var item = progress(expected)
            let whole = CGRect(x: 0, y: 0, width: 400, height: 200)
            item.observe([try reading(["Clear stable", "answer"], heights: heights)], frame: whole, readable: whole, scale: 1, actionable: false)
            XCTAssertTrue(item.finished)
            return try XCTUnwrap(item.minimumHeight)
        }
        let regular = [expected: try height([30, 30])]
        XCTAssertEqual(SeerRecoveryAudit.ungrown(regular: regular, large: [expected: try height([60, 30])]), [expected],
                       "An unscaled later line must fail the growth check")
        XCTAssertEqual(SeerRecoveryAudit.ungrown(regular: regular, large: [expected: try height([30, 60])]), [expected])
        XCTAssertEqual(SeerRecoveryAudit.ungrown(regular: regular, large: [expected: try height([60, 60])]), [])
        XCTAssertEqual(SeerRecoveryAudit.ungrown(regular: regular, large: [:]), [expected], "Text not read at AX5 did not grow")
        XCTAssertEqual(SeerRecoveryAudit.ungrown(regular: [:], large: [expected: 60]), [expected], "Text not read at regular size has no baseline")
    }

    func testAnActionCountsOnlyUnderItsNameWhileEnabled() throws {
        XCTAssertNil(SeerRecoveryAudit.actionProblem(label: "Check result", enabled: true, expected: "Check result"))
        XCTAssertNotNil(SeerRecoveryAudit.actionProblem(label: "Check result", enabled: false, expected: "Check result"))
        XCTAssertNotNil(SeerRecoveryAudit.actionProblem(label: "Saving answer", enabled: true, expected: "Check result"))
        XCTAssertNotNil(SeerRecoveryAudit.actionProblem(label: "", enabled: true, expected: "Check result"))
        let whole = CGRect(x: 0, y: 0, width: 400, height: 40)
        let crop = try reading(["Check result"])
        var refused = progress("Check result", action: true)
        refused.observe([crop], frame: whole, readable: whole, scale: 1, actionable: false)
        XCTAssertEqual(refused.count, 2)
        XCTAssertFalse(refused.finished, "A disabled or mislabelled action was recorded as reached")
        var reached = progress("Check result", action: true)
        reached.observe([crop], frame: whole, readable: whole, scale: 1, actionable: true)
        XCTAssertTrue(reached.finished)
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
