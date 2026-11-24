import UIKit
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
    struct Progress {
        var issues: Set<String> = []
        let text: Text
        let expected: [String]
        var count = 0
        var firstHeight: CGFloat?
        var reached = false
        var reports: [String] = []
        var lastGeometry = ""
        var lastCrop: ScreenPixels.Crop?
        var finished: Bool { count == expected.count && (!text.action || reached) }

        init(_ text: Text) {
            self.text = text
            expected = ScreenPixels.tokens(text.label)
        }

        mutating func observe(_ crop: ScreenPixels.Crop, hittable: Bool) {
            let words = crop.words
            lastCrop = crop
            if text.action && hittable && crop.readsEntire(text.label) { reached = true }
            // Use OCR context, including already-read words, to locate a run.
            // Only newly measured words advance the prefix. An unreadable
            // overlap does not invalidate evidence from an earlier viewport.
            var advanced = count
            var matched = false
            for first in words.indices {
                for start in expected.indices where start <= count && words[first].text == expected[start] {
                    var length = 0
                    while first + length < words.count, start + length < expected.count,
                          words[first + length].text == expected[start + length] { length += 1 }
                    let end = start + length
                    let range = start..<end
                    guard !expected.indices.contains(where: { i in
                        i != start && i + length <= expected.count && expected[i..<(i + length)].elementsEqual(expected[range])
                    }) else { continue }
                    // A measured failure is evidence even if another exposure
                    // passes. No measurement is not a failure until scrolling
                    // ends without ever measuring that word.
                    for i in range {
                        let word = words[first + i - start]
                        if let ink = word.ink, ink.contrast < 4.5 {
                            issues.insert("\(text.label): \(word.text) measures \(ink.contrast):1")
                        }
                    }
                    guard end > count else { continue }
                    matched = true
                    var next = count
                    while next < end {
                        let word = words[first + next - start]
                        guard word.ink != nil else { break }
                        if next == 0 { firstHeight = word.box.height }
                        next += 1
                    }
                    advanced = max(advanced, next)
                }
            }
            if matched { reports.append(crop.report) }
            count = advanced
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
            for _ in 0..<20 {
                // List can recycle every upper row: an absent heading is
                // not evidence that the viewport stopped moving.
                if first.element.exists,
                   let p = SeerAuditEvidence.location(of: try first.element.snapshot(), tree: try app.snapshot(), bounds: app.frame),
                   !p.readablePart.isEmpty, p.readablePart.minY == p.frame.minY { break }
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
                guard target.exists else {
                    progress[i].lastGeometry = "No matching accessible element at step \(step)"
                    continue
                }
                let node = try target.snapshot()
                guard let place = SeerAuditEvidence.location(of: node, tree: tree, bounds: app.frame) else {
                    progress[i].lastGeometry = "No unique live node: \(node.elementType) \(node.identifier) \(node.label) \(node.frame)"
                    continue
                }
                progress[i].lastGeometry = "step \(step), \(node.identifier), frame \(place.frame), viewport \(place.viewport), readable \(place.readablePart)"
                guard !place.readablePart.isEmpty, let crop = try pixels.read(place.readablePart) else { continue }
                let hittable = target.isHittable && place.readablePart.contains(place.frame)
                progress[i].observe(crop, hittable: hittable)
                // Vision's accurate model sometimes joins adjacent words or drops
                // a period. Require the alternate reader to measure the same pixels.
                if !progress[i].finished, !crop.readsEntire(progress[i].text.label),
                   let other = try pixels.read(place.readablePart, recognition: .fast) {
                    progress[i].observe(other, hittable: hittable)
                }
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
        for (i, item) in progress.enumerated() where !item.finished {
            let observed = item.lastCrop?.words.map(\.text).joined(separator: " ") ?? "no crop"
            findings.append("\(scene): \(item.text.label), read \(item.count)/\(item.expected.count) words; action reached: \(item.reached); \(item.lastGeometry); last OCR: \(observed)")
            if let crop = item.lastCrop {
                let attachment = XCTAttachment(image: UIImage(cgImage: crop.image))
                attachment.name = "seer-\(scene)-unread-\(i)"
                attachment.lifetime = .keepAlways
                test.add(attachment)
            }
        }
        return (findings, Dictionary(uniqueKeysWithValues: progress.compactMap { p in p.firstHeight.map { (p.text.label, $0) } }))
    }
}
