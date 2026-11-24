import UIKit
import XCTest

@MainActor
struct SeerRecoveryAudit {
    struct Text {
        let label: String
        let element: XCUIElement
        var action = false
        /// Discovered on the page: its spoken label may be several displayed parts combined with ", ".
        var combined = false
    }

    /// The independently expected labels, and the identifier of the page root inside which every
    /// other text and button is discovered as it appears.
    struct Inventory {
        let expected: [Text]
        let page: String
    }

    /// What the live node offered when its pixels were read.
    struct Control {
        let label: String
        let enabled: Bool
        let hittable: Bool
    }

    /// A node of one tree snapshot, as `SeerAuditEvidence.location` identifies it.
    struct Node: Equatable {
        let type: XCUIElement.ElementType
        let identifier: String
        let label: String
        let frame: CGRect

        func peer(of other: Node) -> Bool {
            type == other.type && identifier == other.identifier && label == other.label
        }
    }

    /// A run of one reading's words: `words[first...]` spells `expected[range]`.
    struct Match: Equatable {
        let first: Int
        let range: Range<Int>
    }

    /// Vision reads the one middle-dot glyph as any of its look-alikes; never as ".", "-" or nothing.
    nonisolated static func canonical(_ token: String) -> String {
        String(token.map { "•∙⋅".contains($0) ? "·" : $0 })
    }

    nonisolated static func sameLine(_ a: CGRect, _ b: CGRect) -> Bool {
        guard !a.isNull, !b.isNull else { return false }
        return min(a.maxY, b.maxY) - max(a.minY, b.minY) > min(a.height, b.height) / 2
    }

    /// Two readings of one word in the label: at least half of the smaller box, both ways.
    nonisolated static func overlaps(_ a: CGRect, _ b: CGRect) -> Bool {
        guard !a.isNull, !b.isNull else { return false }
        let both = a.intersection(b)
        return !both.isNull && both.width >= min(a.width, b.width) / 2 && both.height >= min(a.height, b.height) / 2
    }

    /// Whether recognized word `j` (boxes in label points) reads as expected token `i`.
    nonisolated static func reads(_ texts: [String], _ boxes: [CGRect], _ j: Int, as i: Int, expected: [String], combined: Bool) -> Bool {
        if texts[j] == expected[i] { return true }
        // A combined node speaks ", " where its parts break lines; that comma is never drawn, so it must end an OCR line.
        guard combined, i + 1 < expected.count, expected[i].hasSuffix(","), texts[j] == String(expected[i].dropLast()) else { return false }
        return j + 1 == texts.count || !sameLine(boxes[j], boxes[j + 1])
    }

    /// One fully visible reading that is the whole label, in order.
    nonisolated static func spells(_ texts: [String], boxes: [CGRect], expected: [String], combined: Bool) -> Bool {
        !texts.isEmpty && texts.count == expected.count
            && texts.indices.allSatisfy { reads(texts, boxes, $0, as: $0, expected: expected, combined: combined) }
    }

    /// Place one reading in the label. `boxes` and `placed` (the words already
    /// read, in order) are in points from the label frame's origin. An edge of
    /// the label inside the crop must be read exactly; only a whole line at a
    /// clipped edge may be other text. Words already read must be read again
    /// where they were read. The label's first word needs the label's top in
    /// the crop or no room above it for another line; a continuation must
    /// begin the crop directly below the last word read. Ambiguous placements
    /// are no evidence.
    nonisolated static func match(_ texts: [String], boxes: [CGRect], expected: [String], combined: Bool,
                                  placed: [CGRect], top: Bool, bottom: Bool) -> Match? {
        guard let firstBox = boxes.first, let lastBox = boxes.last else { return nil }
        let count = placed.count
        func same(_ j: Int, _ i: Int) -> Bool {
            reads(texts, boxes, j, as: i, expected: expected, combined: combined)
        }
        func follows(_ box: CGRect, _ previous: CGRect) -> Bool {
            guard !box.isNull else { return false }
            return box.minY > previous.maxY - box.height / 2 && box.minY < previous.maxY + box.height
        }
        var found: [Match] = []
        for first in texts.indices {
            if first > 0 {
                guard top, sameLine(firstBox, boxes[first - 1]) else { break }
                guard !sameLine(firstBox, boxes[first]) else { continue }
            }
            for start in expected.indices where same(first, start) {
                var length = 0
                while first + length < texts.count, start + length < expected.count, same(first + length, start + length) { length += 1 }
                let last = first + length, end = start + length
                if last < texts.count {
                    guard bottom, !sameLine(boxes[last - 1], lastBox),
                          boxes[last...].allSatisfy({ sameLine($0, lastBox) }) else { continue }
                }
                guard top || (first == 0 && start == 0), bottom || (last == texts.count && end == expected.count),
                      !expected.indices.contains(where: { i in
                          i != start && i + length <= expected.count && expected[i..<(i + length)].elementsEqual(expected[start..<end])
                      }) else { continue }
                if start < count {
                    guard (start..<min(end, count)).allSatisfy({ overlaps(boxes[first + $0 - start], placed[$0]) }) else { continue }
                } else if start == 0 {
                    guard first == 0, !top || (!firstBox.isNull && firstBox.minY < firstBox.height) else { continue }
                } else {
                    guard start == count, first == 0, follows(firstBox, placed[count - 1]) else { continue }
                }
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

    /// Accessibility sizes must grow every word of every node: each word is compared with the same
    /// word of the same node at the regular size, however its lines wrap. Heights are per label, per
    /// node in reading order, per expected word. A node read at only one size did not grow.
    nonisolated static func ungrown(regular: [String: [[CGFloat]]], large: [String: [[CGFloat]]]) -> [String] {
        Set(regular.keys).union(large.keys).sorted().filter { text in
            guard let small = regular[text], let big = large[text], small.count == big.count else { return true }
            return zip(small, big).contains { node in
                node.0.isEmpty || node.0.count != node.1.count || zip(node.0, node.1).contains { word in word.1 <= word.0 * 1.5 }
            }
        }
    }

    /// Shown nodes no tracked element resolves to, each with its ordinal among the shown nodes of the
    /// same type, identifier and label: duplicates count by node, never by label.
    nonisolated static func untracked(_ shown: [Node], tracked: [Node?]) -> [(index: Int, ordinal: Int)] {
        shown.indices.filter { !tracked.contains(shown[$0]) }.map { index in
            (index: index, ordinal: shown[..<index].filter { $0.peer(of: shown[index]) }.count)
        }
    }

    /// A partial crop is evidence only for this reading journey, never for an
    /// Apple issue. Extend an ordered prefix by placed, consecutive recognized
    /// words. Every word advanced has its own measured ink.
    struct Progress {
        var issues: Set<String> = []
        let text: Text
        let expected: [String]
        /// Each word read, in label order, in points from the label frame's origin.
        private(set) var placed: [CGRect] = []
        /// Each word's tallest reading in points: a crop edge only cuts a word shorter.
        private(set) var heights: [CGFloat] = []
        /// How far down the label, in points from its top, it has been seen blank below its last word.
        private var blankThrough: CGFloat?
        /// The label has been seen blank from its last word to less than a line above its frame's bottom.
        private(set) var closed = false
        var reached = false
        var reports: [String] = []
        var lastGeometry = ""
        var lastAction: String?
        var lastCrop: ScreenPixels.Crop?
        /// The label frame and readable part of the last observation that advanced.
        private var lastAdvance: [CGRect]?
        var count: Int { placed.count }
        var finished: Bool { count == expected.count && closed && (!text.action || reached) }

        init(_ text: Text) {
            self.text = text
            expected = ScreenPixels.tokens(text.label).map(SeerRecoveryAudit.canonical)
        }

        /// `readings` are alternate recognizers of the same pixels, cropped to
        /// `readable` of the label's `frame` (screen points, `scale` pixels per
        /// point). Each is placed alone from the same starting count; two
        /// readings never combine, and unmoved pixels never advance twice.
        /// `control` is the live node of an action.
        mutating func observe(_ readings: [ScreenPixels.Crop], frame: CGRect, readable: CGRect, scale: CGFloat, control: Control? = nil) {
            lastCrop = readings.first
            if text.action {
                lastAction = control.map { SeerRecoveryAudit.actionProblem(label: $0.label, enabled: $0.enabled, expected: text.label) }
                    ?? "no live control"
            }
            // Positions within the label do not change as it scrolls.
            let dx = readable.minX - frame.minX, dy = readable.minY - frame.minY
            func local(_ box: CGRect) -> CGRect {
                box.isNull ? .null : CGRect(x: dx + box.minX / scale, y: dy + box.minY / scale, width: box.width / scale, height: box.height / scale)
            }
            let credible = Set(expected + expected.filter { $0.hasSuffix(",") }.map { String($0.dropLast()) })
            var best: (next: Int, boxes: [CGRect], length: Int, match: Match)?
            for crop in readings {
                // A measured failure of the label's own words is evidence even when this
                // reading conflicts with the label or another reading or exposure passes.
                for word in crop.words where credible.contains(SeerRecoveryAudit.canonical(word.text)) {
                    if let ink = word.ink, ink.contrast < 4.5 {
                        issues.insert("\(text.label): \(word.text) measures \(ink.contrast):1")
                    }
                }
                let texts = crop.words.map { SeerRecoveryAudit.canonical($0.text) }
                let boxes = crop.words.map { local($0.box) }
                if text.action, lastAction == nil, control?.hittable == true, readable.contains(frame),
                   SeerRecoveryAudit.spells(texts, boxes: boxes, expected: expected, combined: text.combined) {
                    reached = true
                }
                guard let match = SeerRecoveryAudit.match(texts, boxes: boxes, expected: expected, combined: text.combined,
                                                          placed: placed, top: readable.minY > frame.minY,
                                                          bottom: readable.maxY < frame.maxY) else { continue }
                reports.append(crop.report)
                // An unreadable overlap does not invalidate an earlier viewport.
                var next = count
                while next < match.range.upperBound, crop.words[match.first + next - match.range.lowerBound].ink != nil { next += 1 }
                if next > best?.next ?? -1 { best = (next, boxes, crop.words.count, match) }
            }
            let geometry = [frame, readable]
            let cropTop = readable.minY - frame.minY, cropBottom = readable.maxY - frame.minY
            var blank: CGFloat?
            if let chosen = best, geometry != lastAdvance {
                let before = count
                let shift = chosen.match.first - chosen.match.range.lowerBound
                for i in chosen.match.range.lowerBound..<chosen.next {
                    let box = chosen.boxes[i + shift]
                    if i < placed.count {
                        heights[i] = max(heights[i], box.height)
                    } else {
                        placed.append(box)
                        heights.append(box.height)
                    }
                }
                if count > before { lastAdvance = geometry }
                // The label's last word, with nothing after it in this reading: blank down to the crop's bottom.
                if count == expected.count, chosen.match.range.upperBound == expected.count,
                   chosen.match.first + chosen.match.range.count == chosen.length {
                    blank = cropBottom
                }
            } else if best == nil, count == expected.count, let through = blankThrough, cropTop <= through,
                      !readings.isEmpty, readings.allSatisfy({ $0.words.isEmpty }) {
                // No recognizer sees anything directly below what was already seen blank.
                blank = cropBottom
            }
            if let blank {
                let through = max(blankThrough ?? blank, blank)
                blankThrough = through
                // The end: no room for another line between what was seen blank and the frame's bottom.
                if frame.height - through < placed[expected.count - 1].height { closed = true }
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

    /// Every nonempty text and button inside the page root, in tree order.
    static func shown(in tree: XCUIElementSnapshot, page: String) -> [XCUIElementSnapshot] {
        func root(_ node: XCUIElementSnapshot) -> XCUIElementSnapshot? {
            if node.identifier == page { return node }
            for child in node.children {
                if let found = root(child) { return found }
            }
            return nil
        }
        var found: [XCUIElementSnapshot] = []
        func visit(_ node: XCUIElementSnapshot) {
            if [.staticText, .button].contains(node.elementType), !node.label.isEmpty { found.append(node) }
            node.children.forEach(visit)
        }
        root(tree)?.children.forEach(visit)
        return found
    }

    /// An element for one shown node: the same-labelled peer whose frame is that node's, else its ordinal.
    static func element(for node: XCUIElementSnapshot, ordinal: Int, peers: Int, in page: XCUIElement) throws -> XCUIElement {
        var query = page.descendants(matching: node.elementType).matching(NSPredicate(format: "label == %@", node.label))
        if !node.identifier.isEmpty { query = query.matching(identifier: node.identifier) }
        for j in 0..<peers {
            let candidate = query.element(boundBy: j)
            if candidate.exists, try candidate.snapshot().frame == node.frame { return candidate }
        }
        return query.element(boundBy: ordinal)
    }

    let app: XCUIApplication
    let test: XCTestCase
    let scene: String

    func inspect(_ inventory: Inventory) throws -> (findings: [String], heights: [String: [[CGFloat]]]) {
        try inspect(inventory.expected, page: inventory.page)
    }

    /// Read each label as the page scrolls. With `page`, every other text and
    /// button inside that page root is read too, added as it appears alongside
    /// the independently expected labels.
    func inspect(_ labels: [Text], page: String? = nil) throws -> (findings: [String], heights: [String: [[CGFloat]]]) {
        var progress = labels.map(Progress.init)
        var findings: [String] = []
        let viewport = Self.viewport(app)
        // Rotation can retain the previous orientation's last scroll position.
        if let viewport, let first = labels.first {
            for _ in 0..<20 {
                let tree = try app.snapshot()
                // List can recycle every upper row: an absent heading is
                // not evidence that the viewport stopped moving.
                var tops: [XCUIElementSnapshot?] = [try first.element.exists ? first.element.snapshot() : nil]
                // Discovery reads text above the first expected label too: show the page's first node.
                if let page, let lead = Self.shown(in: tree, page: page).first { tops.append(lead) }
                if tops.allSatisfy({ node in
                    guard let node, let p = SeerAuditEvidence.location(of: node, tree: tree, bounds: app.frame) else { return false }
                    return !p.readablePart.isEmpty && p.readablePart.minY == p.frame.minY
                }) { break }
                viewport.swipeDown()
            }
        }
        let root = page.map { app.descendants(matching: .any).matching(identifier: $0).firstMatch }
        var lastShot: XCUIScreenshot?
        var previousFrames: [CGRect] = []
        var previousShown: [CGRect] = []
        var lastStep = 0
        for step in 0..<40 {
            lastStep = step
            if step > 0 {
                guard let viewport else { break }
                Self.drag(viewport, up: true)
            }
            let shot = XCUIScreen.main.screenshot()
            lastShot = shot
            let tree = try app.snapshot()
            var nodes: [XCUIElementSnapshot?] = try progress.map { item in
                guard item.text.element.exists else { return nil }
                return try item.text.element.snapshot()
            }
            let shown = page.map { Self.shown(in: tree, page: $0) } ?? []
            // Check that the page moved before reading it again: unmoved pixels
            // would only be read twice.
            let frames = nodes.map { $0?.frame ?? .null }, shownFrames = shown.map { $0.frame }
            if step > 0, Array(frames.prefix(previousFrames.count)) == previousFrames, shownFrames == previousShown { break }
            previousFrames = frames
            previousShown = shownFrames
            if step == 0 { SeerAuditEvidence.attach(shot, as: "seer-\(scene)-first", to: test) }
            if let root {
                let identities = shown.map { Node($0) }
                for (index, ordinal) in Self.untracked(identities, tracked: nodes.map { $0.map { Node($0) } }) {
                    let node = shown[index]
                    let peers = identities.filter { $0.peer(of: identities[index]) }.count
                    let element = try Self.element(for: node, ordinal: ordinal, peers: peers, in: root)
                    progress.append(Progress(Text(label: node.label, element: element, action: node.elementType == .button, combined: true)))
                    nodes.append(node)
                }
            }
            let pixels = try SeerAuditEvidence.pixels(shot, in: app)
            for i in progress.indices where !progress[i].finished {
                guard let node = nodes[i] else {
                    progress[i].lastGeometry = "No matching accessible element at step \(step)"
                    continue
                }
                guard let place = SeerAuditEvidence.location(of: node, tree: tree, bounds: app.frame) else {
                    progress[i].lastGeometry = "No unique live node: \(node.elementType) \(node.identifier) \(node.label) \(node.frame)"
                    continue
                }
                progress[i].lastGeometry = "step \(step), \(node.identifier), frame \(place.frame), viewport \(place.viewport), readable \(place.readablePart)"
                guard !place.readablePart.isEmpty, let crop = try pixels.read(place.readablePart) else { continue }
                let control = progress[i].text.action
                    ? Control(label: node.label, enabled: node.isEnabled, hittable: progress[i].text.element.isHittable) : nil
                // Vision's accurate model sometimes joins adjacent words or drops
                // a period. The alternate reader reads the same pixels, placed on its own.
                var readings = [crop]
                if !crop.readsEntire(progress[i].text.label), let other = try pixels.read(place.readablePart, recognition: .fast) {
                    readings.append(other)
                }
                progress[i].observe(readings, frame: place.frame, readable: place.readablePart, scale: pixels.scale, control: control)
            }
            if step == 0 { findings += try SeerAuditEvidence.audit(app, scene: "\(scene)-first", test: test) }
            // A page still being discovered is read to its end, even when all text seen so far is read.
            if page == nil, progress.allSatisfy(\.finished) { break }
        }
        if let lastShot { SeerAuditEvidence.attach(lastShot, as: "seer-\(scene)-last", to: test) }
        if lastStep > 0 { findings += try SeerAuditEvidence.audit(app, scene: "\(scene)-last", test: test) }
        let report = progress.map { item in
            "\(item.text.label) [\(item.count)/\(item.expected.count) words, end read: \(item.closed), action hittable: \(item.reached)]\n"
                + item.reports.joined(separator: "\n")
        }.joined(separator: "\n\n")
        let attachment = XCTAttachment(string: report)
        attachment.name = "seer-\(scene)-readings"
        attachment.lifetime = .keepAlways
        test.add(attachment)
        findings += progress.flatMap(\.issues).map { "\(scene): \($0)" }
        for (i, item) in progress.enumerated() where !item.finished {
            let observed = item.lastCrop?.words.map(\.text).joined(separator: " ") ?? "no crop"
            findings.append("\(scene): \(item.text.label), read \(item.count)/\(item.expected.count) words; end read: \(item.closed); action reached: \(item.reached); action problem: \(item.lastAction ?? "none"); \(item.lastGeometry); last OCR: \(observed)")
            if let crop = item.lastCrop {
                let attachment = XCTAttachment(image: UIImage(cgImage: crop.image))
                attachment.name = "seer-\(scene)-unread-\(i)"
                attachment.lifetime = .keepAlways
                test.add(attachment)
            }
        }
        var heights: [String: [[CGFloat]]] = [:]
        for item in progress where item.finished { heights[item.text.label, default: []].append(item.heights) }
        return (findings, heights)
    }
}

extension SeerRecoveryAudit.Node {
    @MainActor init(_ snapshot: XCUIElementSnapshot) {
        self.init(type: snapshot.elementType, identifier: snapshot.identifier, label: snapshot.label, frame: snapshot.frame)
    }
}
