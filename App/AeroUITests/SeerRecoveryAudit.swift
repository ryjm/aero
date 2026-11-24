import XCTest

@MainActor
struct SeerRecoveryAudit {
    struct Text {
        let label: String
        let element: XCUIElement
        var action = false
    }

    /// A partial crop is evidence only for this reading journey, never for an
    /// Apple issue. Extend an ordered prefix by uniquely placed, consecutive
    /// recognized words. Every word advanced has its own measured ink.
    private struct Progress {
        var issues: [String] = []
        let text: Text
        let expected: [String]
        var count = 0
        var firstHeight: CGFloat?
        var reached = false
        var reports: [String] = []
        var finished: Bool { count == expected.count && (!text.action || reached) }

        init(_ text: Text) {
            self.text = text
            expected = ScreenPixels.tokens(text.label)
        }

        mutating func observe(_ crop: ScreenPixels.Crop, hittable: Bool) {
            let words = crop.words
            if text.action && hittable && crop.readsEntire(text.label) { reached = true }
            guard count < expected.count else { return }
            // Clipping can leave a partial word at each end. An interior gap
            // cannot advance the proven prefix past the missing word.
            var best: (end: Int, observed: Range<Int>, start: Int)?
            for first in words.indices {
                for start in expected.indices where start <= count && words[first].text == expected[start] {
                    var length = 0
                    while first + length < words.count, start + length < expected.count,
                          words[first + length].text == expected[start + length] { length += 1 }
                    guard start + length > count, start + length > (best?.end ?? -1) else { continue }
                    let range = start..<(start + length)
                    let unique = expected.indices.filter { i in
                        i + length <= expected.count && expected[i..<(i + length)].elementsEqual(expected[range])
                    }.count == 1
                    if unique { best = (range.upperBound, first..<(first + length), start) }
                }
            }
            guard let best else { return }
            for i in best.observed {
                let word = words[i]
                if let ink = word.ink {
                    if ink.contrast < 4.5 { issues.append("\(text.label): \(word.text) measures \(ink.contrast):1") }
                } else {
                    issues.append("\(text.label): no local glyph measurement for \(word.text)")
                }
                if best.start == 0 && i == best.observed.lowerBound { firstHeight = word.box.height }
            }
            reports.append(crop.report)
            count = best.end
        }
    }

    static func viewport(_ app: XCUIApplication) -> XCUIElement? {
        [app.scrollViews.firstMatch, app.collectionViews.firstMatch, app.tables.firstMatch].first { $0.exists }
    }

    static func drag(_ viewport: XCUIElement, up: Bool) {
        let a = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: up ? 0.70 : 0.30))
        let b = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: up ? 0.30 : 0.70))
        a.press(forDuration: 0.1, thenDragTo: b, withVelocity: .slow, thenHoldForDuration: 0.25)
    }

    let app: XCUIApplication
    let test: XCTestCase
    let scene: String

    func inspect(_ labels: [Text]) throws -> (findings: [String], heights: [String: CGFloat]) {
        var progress = labels.map(Progress.init)
        var findings: [String] = []
        let viewport = Self.viewport(app)
        // Rotation can retain the previous orientation's last scroll position.
        if let viewport, let first = labels.first {
            var previous: CGRect?
            for _ in 0..<20 {
                let tree = try app.snapshot()
                if first.element.exists,
                   let p = SeerAuditEvidence.location(of: try first.element.snapshot(), tree: tree, bounds: app.frame),
                   p.frame.minY >= p.viewport.minY { break }
                let frame = first.element.exists ? first.element.frame : CGRect.null
                if frame == previous { break }
                previous = frame
                viewport.swipeDown()
            }
        }
        var lastShot: XCUIScreenshot?
        var previousFrames: [CGRect] = []
        var lastStep = 0
        for step in 0..<40 {
            lastStep = step
            let shot = XCUIScreen.main.screenshot()
            lastShot = shot
            if step == 0 { SeerAuditEvidence.attach(shot, as: "seer-\(scene)-first", to: test) }
            let tree = try app.snapshot()
            let pixels = try SeerAuditEvidence.pixels(shot, in: app)
            for i in progress.indices where !progress[i].finished {
                let target = progress[i].text.element
                guard target.exists, let place = SeerAuditEvidence.location(of: try target.snapshot(), tree: tree, bounds: app.frame),
                      !place.readablePart.isEmpty, let crop = try pixels.read(place.readablePart) else { continue }
                progress[i].observe(crop, hittable: target.isHittable && place.readablePart.contains(place.frame))
            }
            if step == 0 { findings += try SeerAuditEvidence.audit(app, scene: "\(scene)-first", test: test) }
            let frames = labels.map { $0.element.exists ? $0.element.frame : .null }
            if progress.allSatisfy(\.finished) || (step > 0 && frames == previousFrames) { break }
            previousFrames = frames
            guard let viewport else { break }
            Self.drag(viewport, up: true)
        }
        if let lastShot { SeerAuditEvidence.attach(lastShot, as: "seer-\(scene)-last", to: test) }
        if lastStep > 0 { findings += try SeerAuditEvidence.audit(app, scene: "\(scene)-last", test: test) }
        let report = progress.map { item in
            "\(item.text.label) [\(item.count)/\(item.expected.count) words, action hittable: \(item.reached)]\n" + item.reports.joined(separator: "\n")
        }.joined(separator: "\n\n")
        let attachment = XCTAttachment(string: report)
        attachment.name = "seer-\(scene)-readings"
        attachment.lifetime = .keepAlways
        test.add(attachment)
        findings += progress.flatMap(\.issues).map { "\(scene): \($0)" }
        for item in progress where !item.finished {
            findings.append("\(scene): \(item.text.label), read \(item.count)/\(item.expected.count) words; action reached: \(item.reached)")
        }
        return (findings, Dictionary(uniqueKeysWithValues: progress.compactMap { p in p.firstHeight.map { (p.text.label, $0) } }))
    }
}
