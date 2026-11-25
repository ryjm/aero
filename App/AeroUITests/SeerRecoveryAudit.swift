import UIKit
import XCTest

@MainActor
struct SeerRecoveryAudit {
    struct Text {
        let label: String
        let element: XCUIElement
        var action = false
        /// The displayed parts of a node the scene knows to be combined, known independently of the
        /// app: its spoken label is them joined with ", ". Empty for every other node, read literally.
        var parts: [String] = []
    }

    /// The independently expected labels, the identifier of the page root inside which every
    /// other text and button is discovered as it appears, and the displayed parts of each
    /// combined node the page is known to show.
    struct Inventory {
        let expected: [Text]
        let page: String
        var combined: [[String]] = []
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

    /// Token indices of `label` at which one of a combined node's displayed `parts` ends, but not
    /// the last part: none unless the label is exactly those parts joined with ", ".
    nonisolated static func breaks(_ parts: [String], label: String) -> Set<Int> {
        guard parts.count > 1, parts.joined(separator: ", ") == label else { return [] }
        var end = -1
        return Set(parts.dropLast().map { part in
            end += ScreenPixels.tokens(part).count
            return end
        })
    }

    /// Whether recognized word `j` (boxes in label points) reads as expected token `i`.
    nonisolated static func reads(_ texts: [String], _ boxes: [CGRect], _ j: Int, as i: Int, expected: [String], breaks: Set<Int>) -> Bool {
        if texts[j] == expected[i] { return true }
        // A known combined node speaks ", " where one of its parts ends. That comma is never drawn,
        // so it must end an OCR line; everywhere else, and in every other node, a comma is read.
        guard breaks.contains(i), expected[i].hasSuffix(","), texts[j] == String(expected[i].dropLast()) else { return false }
        return j + 1 == texts.count || !sameLine(boxes[j], boxes[j + 1])
    }

    /// One fully visible reading that is the whole label, in order.
    nonisolated static func spells(_ texts: [String], boxes: [CGRect], expected: [String], breaks: Set<Int>) -> Bool {
        !texts.isEmpty && texts.count == expected.count
            && texts.indices.allSatisfy { reads(texts, boxes, $0, as: $0, expected: expected, breaks: breaks) }
    }

    /// The part of a label one crop shows, in points from the label frame's top.
    struct Exposure: Equatable {
        let top: CGFloat
        let bottom: CGFloat
        /// The label frame's height.
        let height: CGFloat
        var showsTop: Bool { top <= 0 }
        var showsBottom: Bool { bottom >= height }
    }

    /// How far a recognized box may end short of the crop edge that cuts its glyphs.
    nonisolated static let edge: CGFloat = 1

    /// Place one reading in the label. `boxes`, `seen` (the words already read,
    /// in order) and `through` (how far down the label nothing but those words
    /// has been seen) are in points from the label frame's top. Every row the
    /// crop shows whole is part of the reading; only a first or last row whose
    /// every box reaches the crop edge that cuts it may be other text. Words
    /// already read must be read again where they were read. The label's first
    /// word needs the label's top in the crop. A word not read before continues
    /// the label only in newly exposed content: below `through`, in a crop that
    /// reaches up to `through`, never another reading of ink already seen.
    /// Ambiguous placements are no evidence.
    nonisolated static func match(_ texts: [String], boxes: [CGRect], expected: [String], breaks: Set<Int>,
                                  seen: [CGRect], through: CGFloat, exposure: Exposure) -> Match? {
        guard let firstBox = boxes.first, let lastBox = boxes.last else { return nil }
        func same(_ j: Int, _ i: Int) -> Bool {
            reads(texts, boxes, j, as: i, expected: expected, breaks: breaks)
        }
        func cutAbove(_ box: CGRect) -> Bool { !exposure.showsTop && !box.isNull && box.minY <= exposure.top + edge }
        func cutBelow(_ box: CGRect) -> Bool { !exposure.showsBottom && !box.isNull && box.maxY >= exposure.bottom - edge }
        var found: [Match] = []
        for first in texts.indices {
            if first > 0 {
                guard sameLine(firstBox, boxes[first - 1]), cutAbove(boxes[first - 1]) else { break }
                guard !sameLine(firstBox, boxes[first]) else { continue }
            }
            for start in expected.indices where same(first, start) {
                var length = 0
                while first + length < texts.count, start + length < expected.count, same(first + length, start + length) { length += 1 }
                let last = first + length, end = start + length
                if last < texts.count {
                    guard !sameLine(boxes[last - 1], lastBox),
                          boxes[last...].allSatisfy({ sameLine($0, lastBox) && cutBelow($0) }) else { continue }
                }
                guard !exposure.showsTop || (first == 0 && start == 0),
                      !exposure.showsBottom || (last == texts.count && end == expected.count),
                      !expected.indices.contains(where: { i in
                          i != start && i + length <= expected.count && expected[i..<(i + length)].elementsEqual(expected[start..<end])
                      }) else { continue }
                // Nothing precedes the label's first word, and a continuation begins the crop.
                guard start <= seen.count, start > 0 || first == 0, start < seen.count || first == 0,
                      (start..<min(end, seen.count)).allSatisfy({ overlaps(boxes[first + $0 - start], seen[$0]) }) else { continue }
                if end > seen.count {
                    guard exposure.top <= through, (max(start, seen.count)..<end).allSatisfy({ i in
                        let box = boxes[first + i - start]
                        return !box.isNull && box.minY >= through - edge
                    }) else { continue }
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
    /// node in tree order, per expected word. A node read at only one size did not grow.
    nonisolated static func ungrown(regular: [String: [[CGFloat]]], large: [String: [[CGFloat]]]) -> [String] {
        Set(regular.keys).union(large.keys).sorted().filter { text in
            guard let small = regular[text], let big = large[text], small.count == big.count else { return true }
            return zip(small, big).contains { node in
                node.0.isEmpty || node.0.count != node.1.count || zip(node.0, node.1).contains { word in word.1 <= word.0 * 1.5 }
            }
        }
    }

    /// Each node's word heights, per label, with like-labelled nodes in tree order (`path`, the node's
    /// child indices from the root): at either size the same node holds the same place, whatever
    /// order the scroll discovered them in.
    nonisolated static func heights(_ nodes: [(label: String, path: [Int], heights: [CGFloat])]) -> [String: [[CGFloat]]] {
        var heights: [String: [[CGFloat]]] = [:]
        for node in nodes.sorted(by: { $0.path.lexicographicallyPrecedes($1.path) }) {
            heights[node.label, default: []].append(node.heights)
        }
        return heights
    }

    /// Shown nodes no tracked element resolves to: duplicates count by node, never by label.
    nonisolated static func untracked(_ shown: [Node], tracked: [Node?]) -> [Int] {
        shown.indices.filter { !tracked.contains(shown[$0]) }
    }

    /// Which candidate is the shown node: the one peer (same type, identifier and label) with its
    /// frame. None, or more than one, is no identity; credit never passes to another node.
    nonisolated static func resolve(_ node: Node, among candidates: [Node?]) -> Int? {
        let found = candidates.indices.filter { candidates[$0].map { $0.peer(of: node) && $0.frame == node.frame } ?? false }
        return found.count == 1 ? found[0] : nil
    }

    /// A partial crop is evidence only for this reading journey, never for an
    /// Apple issue. Extend an ordered prefix by placed, consecutive recognized
    /// words. Every word advanced has its own measured ink.
    struct Progress {
        var issues: Set<String> = []
        let text: Text
        let expected: [String]
        /// Tokens at which a known combined node's parts end: its only undrawn commas.
        let breaks: Set<Int>
        /// Each word read, measured or not, in label order, in points from the label frame's top.
        private(set) var seen: [CGRect] = []
        /// How far down the label, in points from its top, nothing but the words in `seen` has been seen:
        /// at first its top, so the label's first word needs the label's top in the crop.
        private(set) var through: CGFloat = 0
        /// How many words, from the label's first, have been read with their own measured ink.
        private(set) var count = 0
        /// Each measured word's tallest reading in points: a crop edge only cuts a word shorter.
        private(set) var heights: [CGFloat] = []
        /// Every word has been read, and the label seen blank from its last word to its frame's bottom.
        private(set) var closed = false
        var reached = false
        var reports: [String] = []
        var lastGeometry = ""
        var lastAction: String?
        var lastCrop: ScreenPixels.Crop?
        /// The label frame and readable part of the last observation that advanced.
        private var lastAdvance: [CGRect]?
        /// Where the node was last found in the accessibility tree: its child indices from the root.
        var path: [Int] = []
        var finished: Bool { count == expected.count && closed && (!text.action || reached) }

        init(_ text: Text) {
            self.text = text
            expected = ScreenPixels.tokens(text.label).map(SeerRecoveryAudit.canonical)
            breaks = SeerRecoveryAudit.breaks(text.parts, label: text.label)
        }

        /// `readings` are alternate recognizers of the same pixels, cropped to
        /// `readable` of the label's `frame` (screen points, `scale` pixels per
        /// point). Each is placed alone from the same starting state; two
        /// readings never combine, unmoved pixels never advance twice, and a
        /// word new to the label must lie in newly exposed content.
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
            let exposure = Exposure(top: readable.minY - frame.minY, bottom: readable.maxY - frame.minY, height: frame.height)
            // A crop narrower than the label cannot show what its sides hold.
            let covers = readable.minX <= frame.minX && readable.maxX >= frame.maxX
            let credible = Set(expected + expected.filter { $0.hasSuffix(",") }.map { String($0.dropLast()) })
            var best: (next: Int, boxes: [CGRect], match: Match)?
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
                   SeerRecoveryAudit.spells(texts, boxes: boxes, expected: expected, breaks: breaks) {
                    reached = true
                }
                guard covers, let match = SeerRecoveryAudit.match(texts, boxes: boxes, expected: expected, breaks: breaks,
                                                                   seen: seen, through: through, exposure: exposure) else { continue }
                reports.append(crop.report)
                // The measured prefix grows only through this reading's own measured words.
                // An unreadable overlap does not invalidate an earlier viewport.
                var next = count
                if match.range.lowerBound <= count {
                    while next < match.range.upperBound, crop.words[match.first + next - match.range.lowerBound].ink != nil { next += 1 }
                }
                // The longest measured prefix; of those, the reading that places the most of the label.
                if best.map({ (next, match.range.upperBound) > ($0.next, $0.match.range.upperBound) }) ?? true {
                    best = (next, boxes, match)
                }
            }
            let geometry = [frame, readable]
            if let chosen = best, geometry != lastAdvance {
                let shift = chosen.match.first - chosen.match.range.lowerBound
                for i in chosen.match.range where i >= seen.count { seen.append(chosen.boxes[i + shift]) }
                // Heights only of the words both in this reading and measured.
                for i in chosen.match.range where i < chosen.next {
                    let height = chosen.boxes[i + shift].height
                    if i < heights.count { heights[i] = max(heights[i], height) } else { heights.append(height) }
                }
                if chosen.next > count {
                    count = chosen.next
                    lastAdvance = geometry
                }
                // Read on to the last word read: below it, this crop shows nothing, or only a row its bottom cuts.
                if chosen.match.range.upperBound == seen.count {
                    let after = chosen.match.first + chosen.match.range.count
                    var clear = blank(below: exposure)
                    if let cut = chosen.boxes[after...].map(\.minY).min() { clear = min(clear, cut) }
                    through = max(through, chosen.boxes[after - 1].maxY, clear)
                }
            } else if best == nil, covers, seen.count == expected.count, exposure.top <= through,
                      !readings.isEmpty, readings.allSatisfy({ $0.words.isEmpty }) {
                // No recognizer sees anything in a crop that reaches up to what was already seen blank.
                through = max(through, blank(below: exposure))
            }
            if seen.count == expected.count, through >= exposure.height { closed = true }
            // A low measurement at a box this or an earlier accepted reading identifies as one
            // of the label's words is evidence, however that recognizer spelled the word.
            let identified = seen + (best.map { chosen in
                chosen.match.range.map { chosen.boxes[$0 + chosen.match.first - chosen.match.range.lowerBound] }
            } ?? [])
            for crop in readings {
                for word in crop.words {
                    guard let ink = word.ink, ink.contrast < 4.5 else { continue }
                    let box = local(word.box)
                    if identified.contains(where: { SeerRecoveryAudit.overlaps(box, $0) }) {
                        issues.insert("\(text.label): \(word.text) measures \(ink.contrast):1")
                    }
                }
            }
        }

        /// How far down the label a crop that shows nothing more proves it blank. Where the crop's
        /// bottom cuts the label, a row of the label's text may show too little there to be
        /// recognized: only content a whole line above that edge counts as seen.
        private func blank(below exposure: Exposure) -> CGFloat {
            exposure.showsBottom ? exposure.height : exposure.bottom - (seen.map(\.height).max() ?? exposure.bottom)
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

    /// The live element of one shown node, queried by its type, label and identifier (empty or not),
    /// as its peers are counted; nil unless exactly one of them has its frame.
    static func element(for node: XCUIElementSnapshot, in page: XCUIElement) throws -> XCUIElement? {
        let query = page.descendants(matching: node.elementType)
            .matching(NSPredicate(format: "label == %@ AND identifier == %@", node.label, node.identifier))
        let candidates: [Node?] = try (0..<query.count).map { j in
            let candidate = query.element(boundBy: j)
            return candidate.exists ? Node(try candidate.snapshot()) : nil
        }
        return resolve(Node(node), among: candidates).map { query.element(boundBy: $0) }
    }

    let app: XCUIApplication
    let test: XCTestCase
    let scene: String

    func inspect(_ inventory: Inventory) throws -> (findings: [String], heights: [String: [[CGFloat]]]) {
        try inspect(inventory.expected, page: inventory.page, combined: inventory.combined)
    }

    /// Read each label as the page scrolls. With `page`, every other text and
    /// button inside that page root is read too, added as it appears alongside
    /// the independently expected labels. Only a discovered node whose label is
    /// exactly one of the `combined` parts lists joined is read as those parts.
    func inspect(_ labels: [Text], page: String? = nil, combined: [[String]] = []) throws -> (findings: [String], heights: [String: [[CGFloat]]]) {
        var progress = labels.map(Progress.init)
        var findings: [String] = []
        // Shown nodes no single live element is: never tracked by another node's element.
        var unresolved: Set<String> = []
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
                for index in Self.untracked(identities, tracked: nodes.map { $0.map { Node($0) } }) {
                    let node = shown[index]
                    guard let element = try Self.element(for: node, in: root) else {
                        unresolved.insert("\(scene): shown \(node.elementType) '\(node.label)' \(node.identifier) at \(node.frame) is no single live element")
                        continue
                    }
                    let parts = combined.first { $0.joined(separator: ", ") == node.label } ?? []
                    progress.append(Progress(Text(label: node.label, element: element, action: node.elementType == .button, parts: parts)))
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
                progress[i].path = place.path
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
        findings += unresolved.sorted()
        let finished = progress.filter(\.finished).map { (label: $0.text.label, path: $0.path, heights: $0.heights) }
        return (findings, Self.heights(finished))
    }
}

extension SeerRecoveryAudit.Node {
    @MainActor init(_ snapshot: XCUIElementSnapshot) {
        self.init(type: snapshot.elementType, identifier: snapshot.identifier, label: snapshot.label, frame: snapshot.frame)
    }
}
