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

    private func progress(_ label: String, action: Bool = false, combined: Bool = false) -> SeerRecoveryAudit.Progress {
        let element = action ? XCUIApplication().buttons[label] : XCUIApplication().staticTexts[label]
        return SeerRecoveryAudit.Progress(SeerRecoveryAudit.Text(label: label, element: element, action: action, combined: combined))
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
        var skipped = item
        skipped.observe([try reading(["answer"])], frame: frame.offsetBy(dx: 0, dy: -80), readable: readable, scale: 1)
        XCTAssertEqual(skipped.count, 2)
        item.observe([try reading(["answer"])], frame: frame.offsetBy(dx: 0, dy: -40), readable: readable, scale: 1)
        XCTAssertEqual(item.count, 3)
        XCTAssertFalse(item.finished, "The third line of the label has not been seen")
        item.observe([try reading([])], frame: frame.offsetBy(dx: 0, dy: -80), readable: readable, scale: 1)
        XCTAssertTrue(item.finished, "Seen blank from `answer` down to the frame's bottom")
        var short = progress("Clear stable answer")
        let twoLines = CGRect(x: 0, y: 0, width: 400, height: 80)
        short.observe([try reading(["Clear stable"])], frame: twoLines, readable: readable, scale: 1)
        short.observe([try reading(["answer"])], frame: twoLines.offsetBy(dx: 0, dy: -40), readable: readable, scale: 1)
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
        direct.observe([try crop(row("answer"))], frame: CGRect(x: 0, y: -40, width: 400, height: 80), readable: viewport, scale: 1)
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
        var suffix = head, skipped = head, blank = head
        suffix.observe([try crop(row("not really"))], frame: scrolled(40), readable: viewport, scale: 1)
        suffix.observe([try crop([])], frame: scrolled(80), readable: viewport, scale: 1)
        XCTAssertFalse(suffix.finished, "A suffix below the first crop")
        skipped.observe([try crop([])], frame: scrolled(80), readable: viewport, scale: 1)
        XCTAssertFalse(skipped.finished, "The line between the two crops was never seen")
        blank.observe([try crop([]), try crop([])], frame: scrolled(40), readable: viewport, scale: 1)
        blank.observe([try crop([]), try crop([])], frame: scrolled(80), readable: viewport, scale: 1)
        XCTAssertTrue(blank.finished, "Seen blank from `answer` down to the frame's bottom")
        // Clipped above: the 80 pt above it may hold a prefix.
        var tail = progress("Clear stable answer")
        tail.observe([whole], frame: CGRect(x: 0, y: -80, width: 400, height: 120), readable: viewport, scale: 1)
        XCTAssertEqual(tail.count, 0)
        XCTAssertFalse(tail.finished)
        // Clipped by less than a line at either edge: no other line fits.
        for frame in [CGRect(x: 0, y: 0, width: 400, height: 44), CGRect(x: 0, y: -4, width: 400, height: 44)] {
            var item = progress("Clear stable answer")
            item.observe([whole], frame: frame, readable: viewport, scale: 1)
            XCTAssertTrue(item.finished, "\(frame)")
        }
    }

    func testUnmovedPixelsNeverAdvanceTwice() throws {
        // Two recognizers of the same clipped pixels place `stable` on the same glyphs.
        let accurate = try crop(row("Clear stable")), fast = try crop(row("stable answer", column: 1))
        let frame = CGRect(x: 0, y: -10, width: 400, height: 120), viewport = CGRect(x: 0, y: 0, width: 400, height: 40)
        var item = progress("Clear stable answer")
        var counts: [Int] = []
        for _ in 0..<2 {
            item.observe([accurate, fast], frame: frame, readable: viewport, scale: 1)
            counts.append(item.count)
        }
        XCTAssertEqual(counts, [2, 2], "The second step read the same pixels again")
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
        XCTAssertEqual(ungrown([[60, 60, 100], [60, 60, 100]], than: two), [])
        XCTAssertEqual(SeerRecoveryAudit.ungrown(regular: [expected: [regular]], large: [:]), [expected], "Text not read at AX5 did not grow")
        XCTAssertEqual(SeerRecoveryAudit.ungrown(regular: [:], large: [expected: [[60, 60, 100]]]), [expected],
                       "Text not read at regular size has no baseline")
    }

    func testDiscoveryAddsEachUntrackedNodeOnce() {
        func node(_ y: CGFloat, _ id: String = "") -> SeerRecoveryAudit.Node {
            SeerRecoveryAudit.Node(type: .staticText, identifier: id, label: "First card", frame: CGRect(x: 16, y: y, width: 200, height: 30))
        }
        // The fixed label resolves, by its identifier, to the second of two identical labels.
        let first = SeerRecoveryAudit.untracked([node(100), node(200, "seer-card")], tracked: [node(200, "seer-card")])
        XCTAssertEqual(first.map { $0.index }, [0], "The other node with that label is still unread")
        XCTAssertEqual(first.map { $0.ordinal }, [0])
        XCTAssertEqual(SeerRecoveryAudit.untracked([node(100), node(200)], tracked: [node(200)]).map { $0.index }, [0])
        // Scrolled: both are tracked; a third identical label has come into view.
        let later = SeerRecoveryAudit.untracked([node(50), node(150, "seer-card"), node(250)],
                                                tracked: [node(150, "seer-card"), node(50)])
        XCTAssertEqual(later.map { $0.index }, [2])
        XCTAssertEqual(later.map { $0.ordinal }, [1], "Addressed as the second unidentified node with that label")
        XCTAssertEqual(SeerRecoveryAudit.untracked([node(50)], tracked: [nil]).map { $0.index }, [0], "An unresolved element tracks nothing")
    }

    func testACombinedLabelBreaksOnlyWhereItsLinesBreak() throws {
        let spoken = "First card, /first · due"
        let whole = CGRect(x: 0, y: 0, width: 400, height: 120)
        func finishes(_ lines: [String], combined: Bool = true) throws -> Bool {
            var item = progress(spoken, combined: combined)
            item.observe([try reading(lines)], frame: whole, readable: whole, scale: 1)
            return item.finished
        }
        for dot in ["·", "•", "∙", "⋅"] {
            XCTAssertTrue(try finishes(["First card", "/first \(dot) due"]), dot)
        }
        XCTAssertTrue(try finishes(["First card, /first · due"]), "A drawn comma reads exactly")
        XCTAssertFalse(try finishes(["First card /first · due"]), "The comma is missing inside a line")
        XCTAssertFalse(try finishes(["First card", "/first · due"], combined: false), "An expected label is spelled exactly")
        for other in ["/first . due", "/first - due", "/first due"] {
            XCTAssertFalse(try finishes(["First card", other]), other)
        }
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
        let refused: [(Control?, CGRect)] = [
            (Control(label: "Check result", enabled: false, hittable: true), whole),
            (Control(label: "Saving answer", enabled: true, hittable: true), whole),
            (Control(label: "", enabled: true, hittable: true), whole),
            (Control(label: "Check result", enabled: true, hittable: false), whole),
            (nil, whole),
            (Control(label: "Check result", enabled: true, hittable: true), CGRect(x: 0, y: -2, width: 400, height: 42)),
        ]
        for (control, frame) in refused {
            var item = progress("Check result", action: true)
            item.observe([crop], frame: frame, readable: whole, scale: 1, control: control)
            XCTAssertEqual(item.count, 2)
            XCTAssertFalse(item.finished, "\(String(describing: control)) in \(frame) was recorded as reached")
        }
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
