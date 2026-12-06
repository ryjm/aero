import UIKit
import XCTest

/// Raster tests render real glyphs and pass them through the same Vision
/// request and contrast decision as an issue; they supply no OCR boxes or
/// ratios. Decision fixtures (`crop`, `row`, `reading`, `Node` values) supply
/// recognized words, boxes and ratios by hand: they test only how the reading
/// journey places, advances, ends, grows and discovers, not measurement.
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

    /// The viewport of the raster journey: two 36 pt lines.
    private let window = CGRect(x: 8, y: 12, width: 240, height: 74)

    /// Raster: one persistent label of 36 pt lines (`Clear` / `stable` / `answer`), scrolled up
    /// `offset` points under `window`. Its frame ends where `window` does after one line.
    private func label(_ rows: [String] = ["Clear", "stable", "answer"], scrolled offset: CGFloat,
                       stable: UIColor = .black, splitStable: Bool = false) throws -> (crop: ScreenPixels.Crop, frame: CGRect) {
        let frame = CGRect(x: window.minX, y: window.minY - offset, width: window.width, height: 110)
        let pixels = try fixture { _ in
            for (row, word) in rows.enumerated() {
                let line = NSMutableAttributedString(string: word, attributes: [
                    .font: UIFont.systemFont(ofSize: 29, weight: .semibold), .foregroundColor: word == "stable" ? stable : UIColor.black,
                ])
                if word == "stable" && splitStable {
                    line.addAttribute(.foregroundColor, value: grey, range: NSRange(location: 0, length: 3))
                }
                line.draw(at: CGPoint(x: 20, y: frame.minY + 6 + 36 * CGFloat(row)))
            }
        }
        return (try XCTUnwrap(pixels.read(window)), frame)
    }

    func testScrollOverlapRetainsMeasuredWordsButNeverBridgesAnUnmeasuredGap() throws {
        var reading = progress("Clear stable answer")
        var gap = reading
        let first = try label(scrolled: 0), split = try label(scrolled: 0, splitStable: true)
        reading.observe([first.crop], frame: first.frame, readable: window, scale: scale)
        gap.observe([split.crop], frame: split.frame, readable: window, scale: scale)
        XCTAssertEqual(reading.count, 2)
        XCTAssertEqual(gap.count, 1)

        // One line later the same `stable` glyphs sit at the same place in the label.
        let second = try label(scrolled: 36, splitStable: true)
        XCTAssertTrue(second.crop.readsEntire("stable answer"))
        XCTAssertNil(second.crop.words.first?.ink, "Two solid inks in one word must not supply a ratio")
        reading.observe([second.crop], frame: second.frame, readable: window, scale: scale)
        gap.observe([second.crop], frame: second.frame, readable: window, scale: scale)
        XCTAssertTrue(reading.finished, "`stable`, read again where it was read, carries the reading on to `answer`")
        XCTAssertTrue(reading.issues.isEmpty)
        XCTAssertFalse(gap.finished, "The middle word has never been measured")
        var unmoved = gap
        let misplaced = try label(["stable", "answer"], scrolled: 1)
        unmoved.observe([misplaced.crop], frame: misplaced.frame, readable: window, scale: scale)
        XCTAssertFalse(unmoved.finished, "A line where one was already read does not continue it")
        let clean = try label(scrolled: 36)
        gap.observe([clean.crop], frame: clean.frame, readable: window, scale: scale)
        XCTAssertTrue(gap.finished)
    }

    func testScrollOverlapCannotEraseAMeasuredContrastFailure() throws {
        var reading = progress("Clear stable answer")
        let dim = try label(scrolled: 0, stable: grey), later = try label(scrolled: 36)
        reading.observe([dim.crop], frame: dim.frame, readable: window, scale: scale)
        reading.observe([later.crop], frame: later.frame, readable: window, scale: scale)
        XCTAssertTrue(reading.finished)
        XCTAssertTrue(reading.issues.contains { $0.contains("stable measures") },
                      "A high-contrast second exposure must not erase the grey first exposure: \(reading.issues)")
    }

    /// Raster: one label of three 36 pt lines drawn once, read through two windows of that same image,
    /// overlapping by its middle line, as a scroll shows it: nothing between the crops changes.
    func testTwoCropsOfOneUnchangedRasterReadTheLabel() throws {
        let frame = CGRect(x: window.minX, y: window.minY, width: window.width, height: 110)
        let pixels = try fixture { _ in
            for (row, word) in ["Clear", "stable", "answer"].enumerated() {
                text(word, x: 20, y: frame.minY + 6 + 36 * CGFloat(row), ink: .black)
            }
        }
        var item = progress("Clear stable answer")
        var counts: [Int] = []
        for readable in [window, window.offsetBy(dx: 0, dy: 36)] {
            item.observe([try XCTUnwrap(pixels.read(readable))], frame: frame, readable: readable, scale: scale)
            counts.append(item.count)
        }
        XCTAssertEqual(counts, [2, 3])
        XCTAssertTrue(item.finished, "`stable`, read again where it was read, carries the reading on to `answer`")
        XCTAssertTrue(item.issues.isEmpty, "\(item.issues)")
    }

    /// Decision: a crop as Vision might report it, supplied by hand (boxes in crop pixels, measured ratios).
    private func crop(_ words: [(String, CGRect, Double)]) throws -> ScreenPixels.Crop {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }
        return ScreenPixels.Crop(image: try XCTUnwrap(image.cgImage), words: words.map { word in
            ScreenPixels.Word(text: word.0, box: word.1, ink: ScreenPixels.Ink(fill: 0xFFFFFF, foreground: 0, contrast: word.2))
        })
    }

    /// Decision: one 30 pt row at `y`, a 90 pt column per word starting at `column`, each measured `contrast`.
    private func row(_ line: String, y: CGFloat = 0, column: Int = 0, contrast: Double = 21) -> [(String, CGRect, Double)] {
        ScreenPixels.tokens(line).enumerated().map { pair -> (String, CGRect, Double) in
            (pair.element, CGRect(x: 10 + 90 * CGFloat(column + pair.offset), y: y, width: 80, height: 30), contrast)
        }
    }

    /// Decision: one row per line, 10 pt apart, every word measured black on white.
    private func reading(_ lines: [String], heights: [CGFloat]? = nil) throws -> ScreenPixels.Crop {
        var words: [(String, CGRect, Double)] = []
        var y: CGFloat = 0
        for (index, line) in lines.enumerated() {
            let height = heights?[index] ?? 30
            for (column, token) in ScreenPixels.tokens(line).enumerated() {
                words.append((token, CGRect(x: 10 + 90 * CGFloat(column), y: y, width: 80, height: height), 21))
            }
            y += height + 10
        }
        return try crop(words)
    }

    private func progress(_ label: String, action: Bool = false, parts: [String] = []) -> SeerRecoveryAudit.Progress {
        let element = action ? XCUIApplication().buttons[label] : XCUIApplication().staticTexts[label]
        return SeerRecoveryAudit.Progress(SeerRecoveryAudit.Text(label: label, element: element, action: action, parts: parts))
    }

    func testOnlyTheLabelInItsOrderCertifiesIt() throws {
        let expected = "Clear stable answer"
        let whole = CGRect(x: 0, y: 0, width: 400, height: 120)
        // Clipped above and below, where an edge line may be other text.
        let clipped = (CGRect(x: 0, y: -10, width: 400, height: 200), CGRect(x: 0, y: 0, width: 400, height: 120))
        var ordered = progress(expected)
        ordered.observe([try reading([expected])], frame: whole, readable: whole, scale: 1)
        XCTAssertTrue(ordered.finished)
        var wrapped = progress(expected)
        wrapped.observe([try reading(["Clear stable", "answer"])], frame: whole, readable: whole, scale: 1)
        XCTAssertTrue(wrapped.finished)

        for shown in [["stable answer Clear"], ["Clear not stable answer"], ["stable answer", "Clear"], ["Clear", "not", "stable answer"]] {
            for (frame, readable) in [(whole, whole), clipped] {
                // Both recognizers read the same pixels, in a second frame too.
                var item = progress(expected)
                let crop = try reading(shown)
                item.observe([crop, crop], frame: frame, readable: readable, scale: 1)
                item.observe([crop, crop], frame: frame, readable: readable, scale: 1)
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
                item.observe(readings, frame: frame, readable: readable, scale: 1)
                item.observe(readings, frame: frame, readable: readable, scale: 1)
                XCTAssertFalse(item.finished, "Readings \(readings.map { $0.words.map(\.text) }) of one frame combined")
            }
        }
    }

    func testAContinuationMustStartDirectlyBelowTheLastLineRead() throws {
        // Two lines of a label that may hold a third; a 40 pt viewport.
        let frame = CGRect(x: 0, y: 0, width: 400, height: 120)
        let readable = CGRect(x: 0, y: 0, width: 400, height: 40)
        var item = progress("Clear stable answer")
        item.observe([try reading(["Clear stable"])], frame: frame, readable: readable, scale: 1)
        XCTAssertEqual(item.count, 2)
        // The next exposure starts two lines down: what lay between is unread.
        var skipped = item, abutting = item
        skipped.observe([try crop(row("answer"))], frame: frame.offsetBy(dx: 0, dy: -80), readable: readable, scale: 1)
        XCTAssertEqual(skipped.count, 2)
        // The crops only meet: the first one's cut edge may hide the top of a line it showed too little of.
        abutting.observe([try crop(row("answer"))], frame: frame.offsetBy(dx: 0, dy: -40), readable: readable, scale: 1)
        XCTAssertEqual(abutting.count, 2)
        item.observe([try crop(row("answer", y: 10))], frame: frame.offsetBy(dx: 0, dy: -30), readable: readable, scale: 1)
        XCTAssertEqual(item.count, 3)
        XCTAssertFalse(item.finished, "The third line of the label has not been seen")
        item.observe([try reading([])], frame: frame.offsetBy(dx: 0, dy: -70), readable: readable, scale: 1)
        XCTAssertFalse(item.finished, "The crop's bottom still cuts the label")
        item.observe([try reading([])], frame: frame.offsetBy(dx: 0, dy: -80), readable: readable, scale: 1)
        XCTAssertTrue(item.finished, "Seen blank from `answer` down to the frame's bottom")
        var short = progress("Clear stable answer")
        let twoLines = CGRect(x: 0, y: 0, width: 400, height: 80)
        short.observe([try reading(["Clear stable"])], frame: twoLines, readable: readable, scale: 1)
        short.observe([try crop(row("answer", y: 10))], frame: twoLines.offsetBy(dx: 0, dy: -30),
                      readable: CGRect(x: 0, y: 0, width: 400, height: 50), scale: 1)
        XCTAssertTrue(short.finished)
    }

    /// Rows `Clear stable`, `NOT`, `stable answer` of one 120 pt label pass a 40 pt viewport.
    func testAnUnmatchedMiddleLineIsNeverSkipped() throws {
        let viewport = CGRect(x: 0, y: 0, width: 400, height: 40)
        // The second `stable` sits in the first one's column, two lines lower.
        let rows = [try crop(row("Clear stable")), try crop(row("not")), try crop(row("stable answer", column: 1))]
        var item = progress("Clear stable answer")
        var counts: [Int] = []
        for (line, shown) in rows.enumerated() {
            item.observe([shown], frame: CGRect(x: 0, y: -40 * CGFloat(line), width: 400, height: 120), readable: viewport, scale: 1)
            counts.append(item.count)
        }
        XCTAssertEqual(counts, [2, 2, 2], "A `stable` two lines below the one read is not that word read again")
        XCTAssertFalse(item.finished)
        // Without the middle line, `answer` lies directly below what was read.
        var direct = progress("Clear stable answer")
        direct.observe([try crop(row("Clear stable"))], frame: CGRect(x: 0, y: 0, width: 400, height: 80), readable: viewport, scale: 1)
        direct.observe([try crop(row("answer", y: 10))], frame: CGRect(x: 0, y: -30, width: 400, height: 80),
                       readable: CGRect(x: 0, y: 0, width: 400, height: 50), scale: 1)
        XCTAssertTrue(direct.finished)
    }

    func testBothEndsOfTheLabelNeedEvidence() throws {
        let viewport = CGRect(x: 0, y: 0, width: 400, height: 40)
        let whole = try crop(row("Clear stable answer"))
        // Clipped below: the label's other 80 pt may hold a suffix.
        var head = progress("Clear stable answer")
        head.observe([whole], frame: CGRect(x: 0, y: 0, width: 400, height: 120), readable: viewport, scale: 1)
        XCTAssertEqual(head.count, 3)
        XCTAssertFalse(head.finished, "Every word read, but not the end of the label")
        func scrolled(_ offset: CGFloat) -> CGRect { CGRect(x: 0, y: -offset, width: 400, height: 120) }
        // From just below `answer` to the frame's bottom.
        let rest = CGRect(x: 0, y: 0, width: 400, height: 90)
        var suffix = head, skipped = head, blank = head
        suffix.observe([try crop(row("not really", y: 10))], frame: scrolled(30), readable: rest, scale: 1)
        suffix.observe([try crop([])], frame: scrolled(80), readable: viewport, scale: 1)
        XCTAssertFalse(suffix.finished, "A suffix below the first crop")
        skipped.observe([try crop([])], frame: scrolled(80), readable: viewport, scale: 1)
        XCTAssertFalse(skipped.finished, "The line between the two crops was never seen")
        blank.observe([try crop([]), try crop([])], frame: scrolled(30), readable: rest, scale: 1)
        XCTAssertTrue(blank.finished, "Seen blank from `answer` down to the frame's bottom")
        // Clipped above: the 80 pt above it may hold a prefix.
        var tail = progress("Clear stable answer")
        tail.observe([whole], frame: CGRect(x: 0, y: -80, width: 400, height: 120), readable: viewport, scale: 1)
        XCTAssertEqual(tail.count, 0)
        XCTAssertFalse(tail.finished)
        // Clipped by less than a line at either edge: that unseen margin may still hold smaller text.
        for frame in [CGRect(x: 0, y: 0, width: 400, height: 44), CGRect(x: 0, y: -4, width: 400, height: 44)] {
            var item = progress("Clear stable answer")
            item.observe([whole], frame: frame, readable: viewport, scale: 1)
            XCTAssertFalse(item.finished, "\(frame)")
        }
        var shown = progress("Clear stable answer")
        shown.observe([whole], frame: viewport, readable: viewport, scale: 1)
        XCTAssertTrue(shown.finished, "Both edges of the label in the crop")
    }

    /// An 80 pt label read through crops of its top and bottom.
    func testOnlyACropEdgeCutsARowOutOfAReading() throws {
        let frame = CGRect(x: 0, y: 0, width: 400, height: 80)
        func top(_ height: CGFloat) -> CGRect { CGRect(x: 0, y: 0, width: 400, height: height) }
        let clearStable = try crop(row("Clear stable"))
        // `NOT` at Y 32...42 lies wholly inside a crop of Y 0...45.
        var negated = progress("Clear stable answer")
        negated.observe([try crop(row("Clear stable") + [("not", CGRect(x: 10, y: 32, width: 80, height: 10), 21)])],
                        frame: frame, readable: top(45), scale: 1)
        XCTAssertEqual(negated.count, 0, "A fully seen row is part of the reading")
        // Y 45...80, `answer` at 47...77.
        negated.observe([try crop(row("answer", y: 2))], frame: frame.offsetBy(dx: 0, dy: -45), readable: top(35), scale: 1)
        XCTAssertFalse(negated.finished, "`NOT` was read between `stable` and `answer`")
        // Y 31...45 was never in a crop.
        var gap = progress("Clear stable answer")
        gap.observe([clearStable], frame: frame, readable: top(31), scale: 1)
        XCTAssertEqual(gap.count, 2)
        gap.observe([try crop(row("answer", y: 2))], frame: frame.offsetBy(dx: 0, dy: -45), readable: top(35), scale: 1)
        XCTAssertFalse(gap.finished, "A line between the two crops was never seen")
        // The crops meet at Y 45: a line cut there may show too little in either to be recognized.
        var met = progress("Clear stable answer")
        met.observe([clearStable], frame: frame, readable: top(45), scale: 1)
        met.observe([try crop(row("answer", y: 2))], frame: frame.offsetBy(dx: 0, dy: -45), readable: top(35), scale: 1)
        XCTAssertFalse(met.finished, "Neither crop shows Y 45 with a line of room on both sides")
        // Y 30...80 overlaps the first crop: nothing lies between `stable` and `answer`.
        var read = progress("Clear stable answer")
        read.observe([clearStable], frame: frame, readable: top(45), scale: 1)
        read.observe([try crop(row("answer", y: 17))], frame: frame.offsetBy(dx: 0, dy: -30), readable: top(50), scale: 1)
        XCTAssertTrue(read.finished)
        // `answer` at Y 42...72 showed the first crop only a 3 pt sliver at its cut edge.
        var sliver = progress("Clear stable answer")
        sliver.observe([clearStable], frame: frame, readable: top(45), scale: 1)
        sliver.observe([try crop(row("answer", y: 12))], frame: frame.offsetBy(dx: 0, dy: -30), readable: top(50), scale: 1)
        XCTAssertTrue(sliver.finished, "A line too little of which showed at the first crop's cut edge is newly exposed")
    }

    func testACropNarrowerThanTheLabelIsNoEvidence() throws {
        let frame = CGRect(x: 0, y: 0, width: 400, height: 40)
        // The label's right half may hold `not`.
        var half = progress("Clear stable")
        half.observe([try crop(row("Clear stable"))], frame: frame, readable: CGRect(x: 0, y: 0, width: 200, height: 40), scale: 1)
        XCTAssertEqual(half.count, 0)
        XCTAssertFalse(half.finished)
        var whole = progress("Clear stable")
        whole.observe([try crop(row("Clear stable"))], frame: frame, readable: frame, scale: 1)
        XCTAssertTrue(whole.finished)
    }

    func testUnmovedPixelsNeverAdvanceTwice() throws {
        // Two recognizers of the same pixels, cut at the bottom, place `stable` on the same glyphs.
        let accurate = try crop(row("Clear stable")), fast = try crop(row("stable answer", column: 1))
        let frame = CGRect(x: 0, y: 0, width: 400, height: 120), viewport = CGRect(x: 0, y: 0, width: 400, height: 40)
        var item = progress("Clear stable answer")
        var counts: [Int] = []
        for _ in 0..<2 {
            item.observe([accurate, fast], frame: frame, readable: viewport, scale: 1)
            counts.append(item.count)
        }
        XCTAssertEqual(counts, [2, 2], "The second step read the same pixels again")
    }

    /// A 48 pt label whose glyphs all lie at Y 8...38: 40 pt crops a point apart show the same ink.
    func testMovingABlankBorderExposesNoNewWord() throws {
        let viewport = CGRect(x: 0, y: 0, width: 400, height: 40)
        // The label's top cut off (the review's case), and in the crop.
        for (offsets, expected) in [([4, 5], [0, 0]), ([0, 1], [2, 2])] as [([CGFloat], [Int])] {
            var item = progress("Clear stable answer")
            var counts: [Int] = []
            for offset in offsets {
                // The accurate reader reads `Clear stable`, the fast one `stable answer`, with one box for `stable`.
                let y = 8 - offset
                let accurate = try crop(row("Clear stable", y: y)), fast = try crop(row("stable answer", y: y, column: 1))
                item.observe([accurate, fast], frame: CGRect(x: 0, y: -offset, width: 400, height: 48), readable: viewport, scale: 1)
                counts.append(item.count)
            }
            XCTAssertEqual(counts, expected, "Offsets \(offsets): no word came into view")
            XCTAssertFalse(item.finished, "Offsets \(offsets)")
        }
    }

    /// Two words of a two-line label read, then a moved crop of the same line, its bottom still cut.
    func testAShorterReReadNeitherTrapsNorAdvancesNorLosesEvidence() throws {
        let frame = CGRect(x: 0, y: 0, width: 400, height: 80), viewport = CGRect(x: 0, y: 0, width: 400, height: 40)
        // Only `Clear`, where it was read; an alternate as good that reads `stable` too, 34 pt tall.
        let shorter = try crop(row("Clear"))
        let longer = try crop(row("Clear") + [("stable", CGRect(x: 100, y: 0, width: 80, height: 34), 21)])
        for (readings, heights) in [([shorter], [30, 30]), ([shorter, longer], [30, 34]), ([longer, shorter], [30, 34])] as [([ScreenPixels.Crop], [CGFloat])] {
            var item = progress("Clear stable answer")
            item.observe([try crop(row("Clear stable"))], frame: frame, readable: viewport, scale: 1)
            XCTAssertEqual(item.count, 2)
            item.observe(readings, frame: frame.offsetBy(dx: 5, dy: 0), readable: viewport.offsetBy(dx: 5, dy: 0), scale: 1)
            XCTAssertEqual(item.count, 2, "No word was read beyond the two already read")
            XCTAssertEqual(item.heights, heights, "The longer reading's measurement of `stable` is kept")
            item.observe([try crop(row("answer", y: 10))], frame: frame.offsetBy(dx: 0, dy: -30),
                         readable: CGRect(x: 0, y: 0, width: 400, height: 50), scale: 1)
            XCTAssertTrue(item.finished)
            XCTAssertEqual(item.heights, heights + [30])
        }
    }

    func testAConflictingReadingKeepsItsMeasuredInk() throws {
        let whole = CGRect(x: 0, y: 0, width: 400, height: 40)
        // The accurate reader misreads a letter but measures the label's own first word at 3:1.
        let accurate = try crop(row("clear", contrast: 3) + row("stab1e answer", column: 1))
        var item = progress("Clear stable answer")
        item.observe([accurate, try crop(row("Clear stable answer"))], frame: whole, readable: whole, scale: 1)
        XCTAssertTrue(item.finished, "The alternate reader spells the label")
        XCTAssertEqual(item.issues, ["Clear stable answer: clear measures 3.0:1"])
    }

    func testAMisreadDimWordStaysAFinding() throws {
        let whole = CGRect(x: 0, y: 0, width: 400, height: 40)
        // The accurate reader misspells the first word, measured at 3:1; the alternate spells it, at 21:1, in the same boxes.
        let misread = try crop(row("cle4r", contrast: 3) + row("stable answer", column: 1))
        var item = progress("Clear stable answer")
        item.observe([misread, try crop(row("Clear stable answer"))], frame: whole, readable: whole, scale: 1)
        XCTAssertTrue(item.finished, "The alternate reader spells the label")
        XCTAssertEqual(item.issues, ["Clear stable answer: cle4r measures 3.0:1"])
        // Later, alone, at the box an earlier reading placed `Clear` in.
        var later = progress("Clear stable answer")
        later.observe([try crop(row("Clear stable answer"))], frame: whole, readable: whole, scale: 1)
        later.observe([try crop(row("cle4r", contrast: 3))], frame: whole, readable: whole, scale: 1)
        XCTAssertEqual(later.issues, ["Clear stable answer: cle4r measures 3.0:1"])
        // Dim ink at no word of the label is not its evidence.
        var apart = progress("Clear stable answer")
        apart.observe([try crop(row("Clear stable answer")), try crop(row("x", column: 3, contrast: 3))], frame: whole, readable: whole, scale: 1)
        XCTAssertTrue(apart.finished)
        XCTAssertEqual(apart.issues, [])
    }

    func testADimMisreadBeforeItsWordIsPlacedStaysAFinding() throws {
        let whole = CGRect(x: 0, y: 0, width: 400, height: 40)
        var item = progress("Clear stable answer")
        // A crop of the label's left half places nothing; its reader misspells the first word, measured at 3:1.
        item.observe([try crop(row("cle4r", contrast: 3) + row("stable", column: 1))], frame: whole,
                     readable: CGRect(x: 0, y: 0, width: 200, height: 40), scale: 1)
        XCTAssertEqual(item.count, 0)
        XCTAssertEqual(item.issues, [])
        // Later the whole label reads bright, `clear` in that same box.
        item.observe([try crop(row("Clear stable answer"))], frame: whole, readable: whole, scale: 1)
        XCTAssertTrue(item.finished)
        XCTAssertEqual(item.issues, ["Clear stable answer: cle4r measures 3.0:1"])
    }

    /// `Clear stable` / `NOT` / `answer`, all bright, in one fully visible crop.
    func testAWholeRowAnotherReadingSawBlocksCertification() throws {
        let whole = CGRect(x: 0, y: 0, width: 400, height: 120)
        // The accurate reader reads `NOT` and is rejected; the fast one omits it and places every word.
        let accurate = try reading(["Clear stable", "not", "answer"])
        let fast = try crop(row("Clear stable") + row("answer", y: 80))
        var item = progress("Clear stable answer")
        item.observe([accurate, fast], frame: whole, readable: whole, scale: 1)
        XCTAssertEqual(item.count, 3)
        XCTAssertFalse(item.finished, "No placed word lies on the line where `NOT` was read")
        XCTAssertEqual(item.unexplained.count, 1)
        // The row stays on record: a crop read before the label was placed.
        var earlier = progress("Clear stable answer")
        earlier.observe([accurate], frame: whole, readable: whole, scale: 1)
        XCTAssertEqual(earlier.count, 0)
        earlier.observe([fast], frame: whole, readable: whole, scale: 1)
        XCTAssertFalse(earlier.finished)
        // A different spelling at a placed word's box is not another row.
        var respelled = progress("Clear stable answer")
        respelled.observe([try reading(["Clear stab1e", "answer"]), try reading(["Clear stable", "answer"])], frame: whole, readable: whole, scale: 1)
        XCTAssertTrue(respelled.finished)
        // Nor is a row cut by the crop's edge, which a later crop may show is the label's next line.
        var cut = progress("Clear stable answer")
        cut.observe([try crop(row("Clear stable") + row("ans", y: 31))], frame: whole, readable: CGRect(x: 0, y: 0, width: 400, height: 40), scale: 1)
        cut.observe([try crop(row("answer", y: 10))], frame: whole.offsetBy(dx: 0, dy: -30), readable: CGRect(x: 0, y: 0, width: 400, height: 90), scale: 1)
        XCTAssertTrue(cut.finished)
    }

    /// For `Clear answer`, the words at Y 0...10 and 70...80 of an 80 pt label. Crops of Y 0...45 and
    /// 35...80 each show only part of a tall row between them, which neither reader recognizes.
    func testAShortWordReadCannotBoundAnUnreadStrip() throws {
        let frame = CGRect(x: 0, y: 0, width: 400, height: 80), viewport = CGRect(x: 0, y: 0, width: 400, height: 45)
        var item = progress("Clear answer")
        item.observe([try crop([("clear", CGRect(x: 10, y: 0, width: 80, height: 10), 21)])], frame: frame, readable: viewport, scale: 1)
        XCTAssertEqual(item.count, 1)
        item.observe([try crop([("answer", CGRect(x: 10, y: 35, width: 80, height: 10), 21)])], frame: frame.offsetBy(dx: 0, dy: -35),
                     readable: viewport, scale: 1)
        XCTAssertEqual(item.count, 1, "`answer` begins 60 pt below `clear`, more than its own height")
        XCTAssertFalse(item.finished)
    }

    /// A 61 pt label: `Clear stable` at Y 2...32 and `answer` at 39...49. Crops of Y 0...60, then 1...61:
    /// both show all its ink. The accurate reader reads `Clear stable`, the fast one `stable` / `answer`.
    func testAWordNewToTheLabelNeedsGlyphsNoAcceptedReadingSaw() throws {
        let frame = CGRect(x: 0, y: 0, width: 400, height: 61), viewport = CGRect(x: 0, y: 0, width: 400, height: 60)
        var item = progress("Clear stable answer")
        var counts: [Int] = []
        for offset: CGFloat in [0, 1] {
            let accurate = try crop(row("Clear stable", y: 2 - offset))
            let fast = try crop(row("stable", y: 2 - offset, column: 1) + [("answer", CGRect(x: 10, y: 39 - offset, width: 80, height: 10), 21)])
            item.observe([accurate, fast], frame: frame.offsetBy(dx: 0, dy: -offset), readable: viewport, scale: 1)
            counts.append(item.count)
        }
        XCTAssertEqual(counts, [2, 2], "`answer` lay whole in the crop whose accepted reading had no word there")
        XCTAssertFalse(item.finished)
        // A row the accepted reading's crop cut, read there only as a fragment, still has glyphs to expose:
        // `answer` at Y 22...39 reaches the bottom of a crop of Y 0...40, then lies whole in Y 15...55.
        var cut = progress("Clear stable answer")
        let words: [(String, CGRect, Double)] = [("clear", CGRect(x: 10, y: 0, width: 80, height: 20), 21),
                                                 ("stable", CGRect(x: 100, y: 0, width: 80, height: 20), 21)]
        let tall = CGRect(x: 0, y: 0, width: 400, height: 120), short = CGRect(x: 0, y: 0, width: 400, height: 40)
        cut.observe([try crop(words + [("ansvver", CGRect(x: 10, y: 22, width: 80, height: 17), 21)])], frame: tall, readable: short, scale: 1)
        XCTAssertEqual(cut.count, 2)
        cut.observe([try crop([("answer", CGRect(x: 10, y: 7, width: 80, height: 17), 21)])], frame: tall.offsetBy(dx: 0, dy: -15), readable: short, scale: 1)
        XCTAssertEqual(cut.count, 3)
    }

    /// Two measured words, then a moved crop of the same line whose reader measures nothing.
    func testAnUnmeasuredReReadNeverRaisesAMeasuredHeight() throws {
        let frame = CGRect(x: 0, y: 0, width: 400, height: 80), viewport = CGRect(x: 0, y: 0, width: 400, height: 40)
        var item = progress("Clear stable answer")
        item.observe([try crop(row("Clear stable"))], frame: frame, readable: viewport, scale: 1)
        XCTAssertEqual(item.heights, [30, 30])
        let taller = try crop(row("Clear") + [("stable", CGRect(x: 100, y: 0, width: 80, height: 38), 21)])
        let unmeasured = ScreenPixels.Crop(image: taller.image, words: taller.words.map { ScreenPixels.Word(text: $0.text, box: $0.box, ink: nil) })
        item.observe([unmeasured], frame: frame.offsetBy(dx: 5, dy: 0), readable: viewport.offsetBy(dx: 5, dy: 0), scale: 1)
        XCTAssertEqual(item.heights, [30, 30], "A box without measured ink is no measurement of the word")
        item.observe([taller], frame: frame.offsetBy(dx: 5, dy: 0), readable: viewport.offsetBy(dx: 5, dy: 0), scale: 1)
        XCTAssertEqual(item.heights, [30, 38], "A measured box is")
    }

    func testGrowthComparesEachWordOfEachNode() throws {
        let expected = "Clear stable answer"
        func heights(_ lines: [String], _ rows: [CGFloat]) throws -> [CGFloat] {
            var item = progress(expected)
            let whole = CGRect(x: 0, y: 0, width: 400, height: 300)
            item.observe([try reading(lines, heights: rows)], frame: whole, readable: whole, scale: 1)
            XCTAssertTrue(item.finished)
            return item.heights
        }
        func ungrown(_ large: [[CGFloat]], than regular: [[CGFloat]]) -> [String] {
            SeerRecoveryAudit.ungrown(regular: [expected: regular], large: [expected: large])
        }
        let regular = try heights(["Clear stable", "answer"], [30, 60])
        XCTAssertEqual(regular, [30, 30, 60])
        XCTAssertEqual(ungrown([try heights(["Clear stable", "answer"], [60, 60])], than: [regular]), [expected],
                       "`answer` stayed 60 pt although the smallest line doubled")
        XCTAssertEqual(ungrown([try heights(["Clear stable answer"], [60])], than: [regular]), [expected])
        XCTAssertEqual(ungrown([try heights(["Clear", "stable", "answer"], [60, 60, 100])], than: [regular]), [],
                       "Every word grew, however the lines wrap")
        let two = [regular, regular]
        XCTAssertEqual(ungrown([[60, 60, 100]], than: two), [expected], "One of two nodes was not read at AX5")
        XCTAssertEqual(ungrown([[60, 60, 100], [60, 60, 60]], than: two), [expected], "The second node's last word did not grow")
        XCTAssertEqual(ungrown([[60, 60, 100], [60, 60, 100]], than: two), [expected], "Two nodes of one identity pair with neither")
        XCTAssertEqual(SeerRecoveryAudit.ungrown(regular: [expected: [regular]], large: [:]), [expected], "Text not read at AX5 did not grow")
        XCTAssertEqual(SeerRecoveryAudit.ungrown(regular: [:], large: [expected: [[60, 60, 100]]]), [expected],
                       "Text not read at regular size has no baseline")
    }

    /// Rows A and B labelled alike, told apart only by their identifiers.
    func testGrowthPairsEachNodeByItsIdentity() {
        func heights(_ nodes: [(String, CGFloat)]) -> [String: [[CGFloat]]] {
            SeerRecoveryAudit.heights(nodes.map { (label: "First card", identifier: $0.0, heights: [$0.1]) })
        }
        let a = "seer-card-a", b = "seer-card-b"
        let regular = heights([(a, 20), (b, 40)])
        // At AX5 the tree holds B first: by rank, B=40 pairs with A=20 and A=80 with B=40.
        XCTAssertEqual(SeerRecoveryAudit.ungrown(regular: regular, large: heights([(b, 40), (a, 80)])), ["First card #\(b)"], "B stayed 40 pt")
        XCTAssertEqual(SeerRecoveryAudit.ungrown(regular: regular, large: heights([(b, 80), (a, 30)])), ["First card #\(a)"], "A grew by half, not more")
        XCTAssertEqual(SeerRecoveryAudit.ungrown(regular: regular, large: heights([(b, 81), (a, 41)])), [], "A and B both doubled")
        XCTAssertEqual(SeerRecoveryAudit.ungrown(regular: heights([(a, 20)]), large: heights([(b, 80)])), ["First card #\(a)", "First card #\(b)"],
                       "A read at one size and B at the other are different nodes")
        XCTAssertEqual(SeerRecoveryAudit.ungrown(regular: heights([("", 20), ("", 40)]), large: heights([("", 80), ("", 90)])), ["First card"],
                       "Two anonymous nodes labelled alike have no identity to pair them by")
    }

    func testDiscoveryAddsEachUntrackedNodeOnce() {
        func node(_ y: CGFloat, _ id: String = "") -> SeerRecoveryAudit.Node {
            SeerRecoveryAudit.Node(type: .staticText, identifier: id, label: "First card", frame: CGRect(x: 16, y: y, width: 200, height: 30))
        }
        // The fixed label resolves, by its identifier, to the second of two identical labels.
        XCTAssertEqual(SeerRecoveryAudit.untracked([node(100), node(200, "seer-card")], tracked: [node(200, "seer-card")]), [0],
                       "The other node with that label is still unread")
        XCTAssertEqual(SeerRecoveryAudit.untracked([node(100), node(200)], tracked: [node(200)]), [0])
        // Scrolled: both are tracked; a third identical label has come into view.
        let later = SeerRecoveryAudit.untracked([node(50), node(150, "seer-card"), node(250)],
                                                tracked: [node(150, "seer-card"), node(50)])
        XCTAssertEqual(later, [2])
        XCTAssertEqual(SeerRecoveryAudit.untracked([node(50)], tracked: [nil]), [0], "An unresolved element tracks nothing")
        // Its live element: of the elements labelled alike, the one unidentified peer in its frame.
        XCTAssertEqual(SeerRecoveryAudit.resolve(node(250), among: [node(250, "seer-card"), node(50), node(250)]), 2,
                       "An identified namesake in the same frame is not that node")
        XCTAssertNil(SeerRecoveryAudit.resolve(node(250), among: [node(50), node(150)]), "A row elsewhere never stands in for it")
        XCTAssertNil(SeerRecoveryAudit.resolve(node(250), among: [node(250), nil, node(250)]), "Two such elements are no identity")
    }

    /// A heading H and an anonymous row A labelled `First card`, then a drag of 50 pt.
    func testDiscoveryFollowsEachNodeByItsIdentityAndTheScroll() {
        typealias Node = SeerRecoveryAudit.Node
        func node(_ y: CGFloat, _ id: String = "", _ label: String = "First card") -> Node {
            Node(type: .staticText, identifier: id, label: label, frame: CGRect(x: 16, y: y, width: 200, height: 30))
        }
        let heading = { (y: CGFloat) in node(y, "seer-cards-heading", "Cards") }
        let before = [heading(100), node(300)]
        // The list recycled A's place: the row now shown is B, at 400, not A moved to 250.
        let recycled = [heading(50), node(400)]
        let shift = SeerRecoveryAudit.shift(from: before, to: recycled)
        XCTAssertEqual(shift, -50)
        XCTAssertEqual(SeerRecoveryAudit.follow(node(300), in: recycled, shift: shift), [], "B is another node, to read on its own")
        XCTAssertEqual(SeerRecoveryAudit.follow(node(300), in: [heading(50), node(250)], shift: -50), [1], "A, moved with the page")
        XCTAssertEqual(SeerRecoveryAudit.follow(node(300), in: [node(300), heading(50)], shift: -50), [0], "A node the drag did not move")
        XCTAssertEqual(SeerRecoveryAudit.follow(node(300), in: [node(250), node(250)], shift: -50), [0, 1], "Two successors are no identity")
        // A row drawn 43 pt past the window's bottom returns unshifted as it scrolls in: its identifier follows it.
        let row = { (y: CGFloat) in node(y, "seer-card-second", "Second card, second · due") }
        XCTAssertEqual(SeerRecoveryAudit.follow(row(743), in: [heading(50), row(650)], shift: -50), [1])
        XCTAssertEqual(SeerRecoveryAudit.follow(row(743), in: [row(650), row(700)], shift: -50), [0, 1], "Two nodes with one identifier are no identity")
        XCTAssertEqual(SeerRecoveryAudit.follow(node(743), in: [heading(50), node(650)], shift: -50), [], "An anonymous node is still followed only by the scroll")
        // Anonymous rows and disagreeing identified ones are no evidence of the scroll.
        XCTAssertNil(SeerRecoveryAudit.shift(from: [node(300)], to: [node(250)]))
        XCTAssertNil(SeerRecoveryAudit.shift(from: [heading(100), node(200, "seer-x", "X")], to: [heading(50), node(220, "seer-x", "X")]))
        // A drag that left every frame in place but changed what the nodes are moved the page.
        XCTAssertFalse(SeerRecoveryAudit.unmoved([node(300), heading(100)], [node(300, "", "Second card"), heading(100)]))
        XCTAssertFalse(SeerRecoveryAudit.unmoved([node(300)], [node(300, "seer-card-b")]))
        XCTAssertTrue(SeerRecoveryAudit.unmoved([node(300), nil], [node(300), nil, heading(50)]), "Nodes added after the last view are not compared")
        XCTAssertFalse(SeerRecoveryAudit.unmoved([node(300), heading(100)], [node(300)]))
    }

    /// A card row: the node carrying `seer-card-first` may be a container, the disclosure button or both,
    /// and the node speaking its title and `/first · due` may be that node or one inside it.
    func testOnlyEachKnownCombinedRowByItsIdentifierReadsAsItsParts() {
        typealias Placed = SeerRecoveryAudit.Placed
        let row = SeerRecoveryAudit.Combined(id: "seer-card-first", parts: ["First card", "/first · due"])
        let frame = CGRect(x: 16, y: 100, width: 300, height: 60)
        func group(_ path: [Int], _ id: String = "") -> Placed {
            Placed(node: SeerRecoveryAudit.Node(type: .other, identifier: id, label: "", frame: frame), path: path)
        }
        func button(_ path: [Int], _ label: String, _ id: String = "") -> Placed {
            Placed(node: SeerRecoveryAudit.Node(type: .button, identifier: id, label: label, frame: frame), path: path)
        }
        func text(_ path: [Int], _ label: String) -> Placed {
            Placed(node: SeerRecoveryAudit.Node(type: .staticText, identifier: "", label: label, frame: frame), path: path)
        }
        func lookup(_ page: [Placed]) -> SeerRecoveryAudit.RowLookup { SeerRecoveryAudit.lookup(row, in: page) }
        let speaker = button([2, 0], row.label)
        // Elsewhere on the page, a text that says the same.
        let namesake = text([5], row.label)
        let speaksNothing = SeerRecoveryAudit.RowLookup.problem("seer-card-first holds no node speaking 'First card, /first · due'")
        XCTAssertEqual(lookup([group([2], row.id), speaker, namesake]), .speakers([[2, 0]]), "Inside the identified container")
        XCTAssertEqual(lookup([button([2], row.label, row.id), namesake]), .speakers([[2]]), "The identified node speaks itself")
        XCTAssertEqual(lookup([group([2], row.id), button([2, 0], row.label, row.id), namesake]), .speakers([[2, 0]]),
                       "The identifier on the container and on its button is one row")
        XCTAssertEqual(lookup([group([2], row.id), text([2, 0], "First card"), namesake]), speaksNothing, "A namesake outside the row never speaks for it")
        XCTAssertEqual(lookup([group([2], row.id), speaker, group([3], row.id), button([3, 0], row.label)]),
                       .problem("2 separate nodes are seer-card-first"))
        XCTAssertEqual(lookup([button([20, 0], row.label), group([2], row.id), group([1])]), speaksNothing, "Path [20, 0] does not lie in [2]")
        XCTAssertEqual(lookup([namesake, button([2, 0], row.label, "seer-card-second")]), .absent, "No node carries the row's identifier")
    }

    func testACombinedLabelBreaksOnlyWhereItsLinesBreak() throws {
        let spoken = "First card, /first · due"
        let whole = CGRect(x: 0, y: 0, width: 400, height: 120)
        func finishes(_ lines: [String], parts: [String] = ["First card", "/first · due"]) throws -> Bool {
            var item = progress(spoken, parts: parts)
            item.observe([try reading(lines)], frame: whole, readable: whole, scale: 1)
            return item.finished
        }
        for dot in ["·", "•", "∙", "⋅"] {
            XCTAssertTrue(try finishes(["First card", "/first \(dot) due"]), dot)
        }
        XCTAssertTrue(try finishes(["First card, /first · due"]), "A drawn comma reads exactly")
        XCTAssertFalse(try finishes(["First card /first · due"]), "The comma is missing inside a line")
        XCTAssertFalse(try finishes(["First card", "/first · due"], parts: []), "A node not known to be combined is spelled exactly")
        XCTAssertFalse(try finishes(["First card", "/first · due"], parts: ["First card", "/first", "due"]), "Parts that do not spell the label")
        for other in ["/first . due", "/first - due", "/first due"] {
            XCTAssertFalse(try finishes(["First card", other]), other)
        }
    }

    func testAShipPathWrapsOnlyAfterItsSlashAndASeparatorMayJoinItsWord() throws {
        let label = "2 cards · owned by ~zod, ~zod/practice", whole = CGRect(x: 0, y: 0, width: 400, height: 240)
        func finishes(_ lines: [String]) throws -> Bool {
            var item = progress(label, parts: ["2 cards · owned by ~zod", "~zod/practice"])
            item.observe([try reading(lines)], frame: whole, readable: whole, scale: 1)
            return item.finished
        }
        XCTAssertTrue(try finishes(["2 cards · owned by ~zod", "~zod/practice"]), "Unwrapped")
        XCTAssertTrue(try finishes(["2 cards · owned by ~zod", "~zod/", "practice"]), "Wrapped after the slash")
        XCTAssertTrue(try finishes(["2 cards· owned by ~zod", "~zod/practice"]), "The separator read onto its word")
        XCTAssertTrue(try finishes(["2 cards· owned by", "~zod", "~zod/", "practice"]), "Both at the largest size")
        XCTAssertFalse(try finishes(["2 cards · owned by ~zod", "~zod/prac", "tice"]), "A word broken elsewhere")
        XCTAssertFalse(try finishes(["2 cards · owned by ~zod", "~zod", "/practice"]), "A path broken before its slash")
        XCTAssertFalse(try finishes(["2 cards · owned by ~zod", "~zod/ practice"]), "A path split on one line")
        XCTAssertFalse(try finishes(["2 car· owned by ~zod", "~zod/practice"]), "A separator on another word")
        XCTAssertTrue(try finishes(["2 cards · owned by ~zod", "/poz~", "practice"]), "The ship prefix read backwards")
        XCTAssertFalse(try finishes(["2 cards · owned by ~zod", "/doz~", "practice"]), "A different reversed token")
        XCTAssertFalse(try finishes(["2 cards · owned by ~zod", "/poz~", "tice"]), "A broken remainder after the misread")
    }

    /// `First card,` / `due`, its printed comma missing.
    func testAMissingCommaAtALineBreakPassesOnlyForAKnownCombinedComponent() throws {
        let label = "First card, due", whole = CGRect(x: 0, y: 0, width: 400, height: 80)
        let enabled = SeerRecoveryAudit.Control(label: label, enabled: true, hittable: true)
        func finishes(_ lines: [String], action: Bool = false, parts: [String] = []) throws -> Bool {
            var item = progress(label, action: action, parts: parts)
            item.observe([try reading(lines)], frame: whole, readable: whole, scale: 1, control: action ? enabled : nil)
            return item.finished
        }
        let missing = ["First card", "due"]
        XCTAssertFalse(try finishes(missing), "A plain text")
        XCTAssertFalse(try finishes(missing, action: true), "An action title")
        XCTAssertFalse(try finishes(missing, parts: ["First card, due"]), "One part, whose comma is drawn")
        XCTAssertTrue(try finishes(missing, parts: ["First card", "due"]), "A known combined component breaks there")
        XCTAssertTrue(try finishes(missing, action: true, parts: ["First card", "due"]), "A known combined row that is a button")
        XCTAssertTrue(try finishes(["First card,", "due"]), "A printed comma reads in a plain text")
        XCTAssertTrue(try finishes(["First card,", "due"], action: true), "and in an action title")
    }

    func testAnActionCountsOnlyUnderItsNameWhileEnabled() throws {
        XCTAssertNil(SeerRecoveryAudit.actionProblem(label: "Check result", enabled: true, expected: "Check result"))
        XCTAssertNotNil(SeerRecoveryAudit.actionProblem(label: "Check result", enabled: false, expected: "Check result"))
        XCTAssertNotNil(SeerRecoveryAudit.actionProblem(label: "Saving answer", enabled: true, expected: "Check result"))
        XCTAssertNotNil(SeerRecoveryAudit.actionProblem(label: "", enabled: true, expected: "Check result"))
        typealias Control = SeerRecoveryAudit.Control
        let whole = CGRect(x: 0, y: 0, width: 400, height: 40)
        let crop = try reading(["Check result"])
        // The live node as `inspect` hands it over: spoken label, enabled state, hittability.
        let refused: [Control?] = [
            Control(label: "Check result", enabled: false, hittable: true),
            Control(label: "Saving answer", enabled: true, hittable: true),
            Control(label: "", enabled: true, hittable: true),
            Control(label: "Check result", enabled: true, hittable: false),
            nil,
        ]
        for control in refused {
            var item = progress("Check result", action: true)
            item.observe([crop], frame: whole, readable: whole, scale: 1, control: control)
            XCTAssertEqual(item.count, 2)
            XCTAssertFalse(item.finished, "\(String(describing: control)) was recorded as reached")
        }
        // Read whole while its frame is cut, then placed and ended while disabled: never reached.
        var clipped = progress("Check result", action: true)
        clipped.observe([crop], frame: CGRect(x: 0, y: -2, width: 400, height: 42), readable: whole, scale: 1,
                        control: Control(label: "Check result", enabled: true, hittable: true))
        clipped.observe([crop], frame: whole, readable: whole, scale: 1, control: Control(label: "Check result", enabled: false, hittable: true))
        XCTAssertEqual(clipped.count, 2)
        XCTAssertFalse(clipped.finished, "Reached in a frame the crop cut")
        var reached = progress("Check result", action: true)
        reached.observe([crop], frame: whole, readable: whole, scale: 1, control: Control(label: "Check result", enabled: true, hittable: true))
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
