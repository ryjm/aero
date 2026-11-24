import UIKit
import XCTest

@MainActor
struct SeerRecoveryAudit {
    struct Text {
        let label: String
        let element: XCUIElement
        var action = false
    }

    /// A run of one reading's words: `words[first...]` spells `expected[range]`.
    struct Match: Equatable {
        let first: Int
        let range: Range<Int>
    }

    /// Place one reading against the label, `count` words of which are already
    /// read. An edge of the label inside the crop must be read exactly; only a
    /// whole line at a clipped edge may be other text. A continuation must
    /// overlap words already read, or begin the crop after a clipped top with
    /// a word that `follows` places directly below the last word read.
    /// Ambiguous placements are no evidence.
    nonisolated static func match(_ words: [ScreenPixels.Word], expected: [String], from count: Int, top: Bool, bottom: Bool,
                                  follows: (ScreenPixels.Word) -> Bool) -> Match? {
        func sameLine(_ a: ScreenPixels.Word, _ b: ScreenPixels.Word) -> Bool {
            guard !a.box.isNull, !b.box.isNull else { return false }
            return min(a.box.maxY, b.box.maxY) - max(a.box.minY, b.box.minY) > min(a.box.height, b.box.height) / 2
        }
        guard let firstWord = words.first, let lastWord = words.last else { return nil }
        var found: [Match] = []
        for first in words.indices {
            if first > 0 {
                guard top, sameLine(firstWord, words[first - 1]) else { break }
                guard !sameLine(firstWord, words[first]) else { continue }
            }
            for start in expected.indices where expected[start] == words[first].text {
                var length = 0
                while first + length < words.count, start + length < expected.count,
                      words[first + length].text == expected[start + length] { length += 1 }
                let last = first + length, end = start + length
                if last < words.count {
                    guard bottom, !sameLine(words[last - 1], lastWord),
                          words[last...].allSatisfy({ sameLine($0, lastWord) }) else { continue }
                }
                guard top || (first == 0 && start == 0), bottom || (last == words.count && end == expected.count),
                      start == 0 || start < count || (start == count && first == 0 && top && follows(words[0])),
                      !expected.indices.contains(where: { i in
                          i != start && i + length <= expected.count && expected[i..<(i + length)].elementsEqual(expected[start..<end])
                      }) else { continue }
                found.append(Match(first: first, range: start..<end))
            }
        }
        return found.count == 1 ? found[0] : nil
    }

    /// An inventoried action counts only under its expected spoken name, enabled.
    nonisolated static func actionProblem(label: String, enabled: Bool, expected: String) -> String? {
        if label != expected { return "speaks '\(label)', expected '\(expected)'" }
        return enabled ? nil : "'\(label)' is disabled"
    }

    /// Accessibility sizes must grow every line of each text: compare the smallest
    /// line of each, and a text read at only one size did not grow.
    nonisolated static func ungrown(regular: [String: CGFloat], large: [String: CGFloat]) -> [String] {
        Set(regular.keys).union(large.keys).sorted().filter { text in
            guard let small = regular[text], let big = large[text] else { return true }
            return big <= small * 1.5
        }
    }

    /// A partial crop is evidence only for this reading journey, never for an
    /// Apple issue. Extend an ordered prefix by placed, consecutive recognized
    /// words. Every word advanced has its own measured ink.
    struct Progress {
        var issues: Set<String> = []
        let text: Text
        let expected: [String]
        var count = 0
        /// The smallest word of any placed run: one unscaled line holds the whole text to its size.
        var minimumHeight: CGFloat?
        var reached = false
        var reports: [String] = []
        var lastGeometry = ""
        var lastAction: String?
        var lastCrop: ScreenPixels.Crop?
        /// The bottom of the last word read, in points from the top of the label's frame.
        var lastBottom: CGFloat?
        var finished: Bool { count == expected.count && (!text.action || reached) }

        init(_ text: Text) {
            self.text = text
            expected = ScreenPixels.tokens(text.label)
        }

        /// `readings` are alternate recognizers of the same pixels, cropped to
        /// `readable` of the label's `frame` (screen points, `scale` pixels per
        /// point). Each is placed alone from the same starting count; two
        /// readings never combine.
        mutating func observe(_ readings: [ScreenPixels.Crop], frame: CGRect, readable: CGRect, scale: CGFloat, actionable: Bool) {
            lastCrop = readings.first
            if text.action && actionable && readings.contains(where: { $0.readsEntire(text.label) }) { reached = true }
            // Positions within the label do not change as it scrolls.
            let offset = readable.minY - frame.minY
            let previous = lastBottom
            func follows(_ word: ScreenPixels.Word) -> Bool {
                guard let previous, !word.box.isNull else { return false }
                let top = offset + word.box.minY / scale, height = word.box.height / scale
                return top > previous - height / 2 && top < previous + height
            }
            var best: (next: Int, words: [ScreenPixels.Word], match: Match)?
            for crop in readings {
                guard let match = SeerRecoveryAudit.match(crop.words, expected: expected, from: count, top: readable.minY > frame.minY,
                                                          bottom: readable.maxY < frame.maxY, follows: follows) else { continue }
                reports.append(crop.report)
                // A measured failure is evidence even if another exposure passes.
                // No measurement is not a failure until scrolling ends without
                // ever measuring that word.
                for word in crop.words[match.first..<(match.first + match.range.count)] {
                    if let ink = word.ink, ink.contrast < 4.5 {
                        issues.insert("\(text.label): \(word.text) measures \(ink.contrast):1")
                    }
                }
                // An unreadable overlap does not invalidate an earlier viewport.
                var next = count
                while next < match.range.upperBound, crop.words[match.first + next - match.range.lowerBound].ink != nil { next += 1 }
                if next > best?.next ?? -1 { best = (next, crop.words, match) }
            }
            guard let chosen = best else { return }
            for word in chosen.words[chosen.match.first..<(chosen.match.first + chosen.match.range.count)] where !word.box.isNull {
                minimumHeight = min(minimumHeight ?? word.box.height, word.box.height)
            }
            if chosen.next > count {
                let word = chosen.words[chosen.match.first + chosen.next - 1 - chosen.match.range.lowerBound]
                lastBottom = offset + word.box.maxY / scale
                count = chosen.next
            }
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
                if progress[i].text.action {
                    progress[i].lastAction = Self.actionProblem(label: node.label, enabled: node.isEnabled, expected: progress[i].text.label)
                }
                // Vision's accurate model sometimes joins adjacent words or drops
                // a period. The alternate reader reads the same pixels, placed on its own.
                var readings = [crop]
                if !crop.readsEntire(progress[i].text.label), let other = try pixels.read(place.readablePart, recognition: .fast) {
                    readings.append(other)
                }
                progress[i].observe(readings, frame: place.frame, readable: place.readablePart, scale: pixels.scale,
                                    actionable: hittable && progress[i].lastAction == nil)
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
            findings.append("\(scene): \(item.text.label), read \(item.count)/\(item.expected.count) words; action reached: \(item.reached); action problem: \(item.lastAction ?? "none"); \(item.lastGeometry); last OCR: \(observed)")
            if let crop = item.lastCrop {
                let attachment = XCTAttachment(image: UIImage(cgImage: crop.image))
                attachment.name = "seer-\(scene)-unread-\(i)"
                attachment.lifetime = .keepAlways
                test.add(attachment)
            }
        }
        let heights = progress.filter(\.finished).compactMap { p in p.minimumHeight.map { (p.text.label, $0) } }
        return (findings, Dictionary(heights, uniquingKeysWith: min))
    }
}
