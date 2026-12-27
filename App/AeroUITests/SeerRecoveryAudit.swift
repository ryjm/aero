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

    /// A row the scene knows to combine displayed texts: the node with this accessibility identifier
    /// speaks `parts` joined with ", ".
    struct Combined: Equatable {
        let id: String
        let parts: [String]
        var label: String { parts.joined(separator: ", ") }
    }

    /// The independently expected labels, the identifier of the page root inside which every
    /// other text and button is discovered as it appears, the combined rows the page must show, and
    /// the identifiers of controls drawn as a symbol alone, which have no words to read: each must be
    /// shown as a hittable control that speaks a name.
    struct Inventory {
        let expected: [Text]
        let page: String
        var combined: [Combined] = []
        var symbols: Set<String> = []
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

    /// One reading's words as the label's tokens, where text recognition splits or joins them in
    /// known ways: a `·` separator read onto the word before it (`cards·`), a ship path such as
    /// `~zod/practice` wrapped after a slash onto the next line, and the ship prefix `~zod/` read
    /// backwards as `/poz~`. Every other word is left as read.
    nonisolated static func fitted(_ words: [ScreenPixels.Word], expected: [String]) -> [ScreenPixels.Word] {
        let pairs = Set(zip(expected, expected.dropFirst()).map { "\($0) \($1)" })
        var fitted: [ScreenPixels.Word] = []
        var i = 0
        while i < words.count {
            let word = words[i]
            let text: String
            if canonical(word.text) == "/poz~", expected.contains(where: { $0.hasPrefix("~zod/") }) {
                text = "~zod/"
            } else {
                text = canonical(word.text)
            }
            if text.count > 1, text.hasSuffix("·"), pairs.contains("\(text.dropLast()) ·") {
                let split = word.box.width * CGFloat(text.count - 1) / CGFloat(text.count)
                fitted.append(.init(text: String(word.text.dropLast()), box: CGRect(x: word.box.minX, y: word.box.minY, width: split, height: word.box.height), ink: word.ink))
                fitted.append(.init(text: "·", box: CGRect(x: word.box.minX + split, y: word.box.minY, width: word.box.width - split, height: word.box.height), ink: word.ink))
                i += 1
                continue
            }
            if i + 1 < words.count, text.hasPrefix("~"), text.hasSuffix("/"), words[i + 1].box.minY >= word.box.maxY,
               expected.contains(text + canonical(words[i + 1].text)) {
                let next = words[i + 1]
                let ink = [word.ink, next.ink].contains { $0 == nil } ? nil : [word.ink!, next.ink!].min { $0.contrast < $1.contrast }
                fitted.append(.init(text: text + next.text, box: word.box.union(next.box), ink: ink))
                i += 2
                continue
            }
            if text != canonical(word.text) {
                fitted.append(.init(text: text, box: word.box, ink: word.ink))
            } else {
                fitted.append(word)
            }
            i += 1
        }
        return fitted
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

        /// A box reaching the crop edge that cuts the label: its row may show only part of its glyphs.
        func cuts(_ box: CGRect) -> Bool {
            !box.isNull && ((!showsTop && box.minY <= top + SeerRecoveryAudit.edge)
                || (!showsBottom && box.maxY >= bottom - SeerRecoveryAudit.edge))
        }
    }

    /// How far a recognized box may end short of the crop edge that cuts its glyphs.
    nonisolated static let edge: CGFloat = 1

    /// Place one reading in the label. `boxes`, `seen` (the words already
    /// read, in order), `through` (how far down the label nothing but those
    /// words has been seen) and `exposed` (how far down the label the crops of
    /// accepted readings have shown it) are in points from the label frame's
    /// top. Every row the crop shows whole is part of the reading; only a first
    /// or last row whose every box reaches the crop edge that cuts it may be
    /// other text. Words already read must be read again where they were read.
    /// The label's first word needs the label's top in the crop. A word not read
    /// before continues the label only in newly exposed content: below
    /// `through`, in a crop that reaches up to `through`, with glyphs below
    /// `exposed`, never another reading of ink an accepted reading already saw.
    /// A reading that begins with the next word continues the label only less
    /// than that word's height below the last word read: a crop edge may have
    /// cut a row between them in both crops, and a short word read cannot bound
    /// the height of text never read. Ambiguous placements are no evidence.
    nonisolated static func match(_ texts: [String], boxes: [CGRect], expected: [String], breaks: Set<Int>,
                                  seen: [CGRect], through: CGFloat, exposed: CGFloat?, exposure: Exposure) -> Match? {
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
                        return !box.isNull && box.minY >= through - edge && exposed.map { box.maxY > $0 + edge } ?? true
                    }) else { continue }
                }
                if start == seen.count, let previous = seen.last {
                    let box = boxes[first]
                    guard box.minY > previous.maxY - box.height / 2, box.minY < previous.maxY + box.height else { continue }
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
    /// word of the same node at the regular size, however its lines wrap. Heights are per node
    /// identity, per expected word. A node read at only one size did not grow, and an identity
    /// more than one node shares at either size pairs with no node.
    nonisolated static func ungrown(regular: [String: [[CGFloat]]], large: [String: [[CGFloat]]]) -> [String] {
        Set(regular.keys).union(large.keys).sorted().filter { node in
            guard let small = regular[node], let big = large[node], small.count == 1, big.count == 1 else { return true }
            return small[0].isEmpty || small[0].count != big[0].count || zip(small[0], big[0]).contains { word in word.1 <= word.0 * 1.5 }
        }
    }

    /// Each node's word heights by its identity: its label, and its identifier when it has one.
    /// Neither tree order nor discovery order pairs two nodes; like-labelled anonymous nodes share one
    /// identity and so pair with none.
    nonisolated static func heights(_ nodes: [(label: String, identifier: String, heights: [CGFloat])]) -> [String: [[CGFloat]]] {
        var heights: [String: [[CGFloat]]] = [:]
        for node in nodes {
            heights[node.identifier.isEmpty ? node.label : "\(node.label) #\(node.identifier)", default: []].append(node.heights)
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

    /// How far the page scrolled between two snapshots: the vertical move shared by more than half of
    /// the identified nodes (nonempty identifier) shown once in each that moved. Nil when none moved
    /// or no move has that majority. An anonymous node is no evidence of the scroll: a recycled row
    /// labelled alike could stand in for it.
    nonisolated static func shift(from old: [Node], to new: [Node]) -> CGFloat? {
        let moves = new.compactMap { node -> CGFloat? in
            let before = old.filter { $0.peer(of: node) }
            guard !node.identifier.isEmpty, new.filter({ $0.peer(of: node) }).count == 1, before.count == 1,
                  before[0].frame.minY != node.frame.minY else { return nil }
            return node.frame.minY - before[0].frame.minY
        }
        guard let top = Dictionary(grouping: moves, by: { $0 }).max(by: { $0.value.count < $1.value.count }),
              top.value.count * 2 > moves.count else { return nil }
        return top.key
    }

    /// Where a discovered node last seen as `last` is in this snapshot. A node with an identifier is each
    /// peer, wherever it is drawn: a node scrolled out of its page is drawn past the window's edge and
    /// returns unshifted. An anonymous node is each peer in its frame, or in its frame moved by the page's
    /// `shift`; a peer elsewhere is another node to read on its own. More than one is no identity; none
    /// means it left the page.
    nonisolated static func follow(_ last: Node, in shown: [Node], shift: CGFloat?) -> [Int] {
        let peers = shown.indices.filter { shown[$0].peer(of: last) }
        guard last.identifier.isEmpty else { return peers }
        return peers.filter { i in
            shown[i].frame == last.frame || shift.map { shown[i].frame == last.frame.offsetBy(dx: 0, dy: $0) } ?? false
        }
    }

    /// The page shows exactly the nodes it showed before, by identity and frame: a drag moved nothing.
    /// Nodes added to `before` after it was taken are not compared.
    nonisolated static func unmoved(_ before: [Node?], _ after: [Node?]) -> Bool {
        after.count >= before.count && Array(after.prefix(before.count)) == before
    }

    /// One node of a page snapshot and its child indices from the page root.
    struct Placed: Equatable {
        let node: Node
        let path: [Int]

        /// This node is `other` or lies inside it.
        func within(_ other: Placed) -> Bool { path.starts(with: other.path) }
    }

    /// Where a known combined row speaks in one page snapshot, or why it does not.
    enum RowLookup: Equatable {
        /// The paths of the texts and buttons that speak the row's parts inside the row.
        case speakers([[Int]])
        /// No node carries the row's identifier in this snapshot.
        case absent
        /// The identifier names no single row, or the row speaks no node with its parts.
        case problem(String)
    }

    /// The row is the one outermost node carrying its identifier (a node nested in it may carry it too);
    /// two apart are no row. Only a text or button that is that node or lies inside it, and speaks the
    /// row's parts joined, is read as those parts: the same label elsewhere is spelled exactly.
    nonisolated static func lookup(_ row: Combined, in page: [Placed]) -> RowLookup {
        let carriers = page.filter { $0.node.identifier == row.id }
        let outer = carriers.filter { carrier in !carriers.contains { $0 != carrier && carrier.within($0) } }
        if outer.isEmpty { return .absent }
        guard outer.count == 1 else { return .problem("\(outer.count) separate nodes are \(row.id)") }
        let speakers = page.filter { placed in
            placed.within(outer[0]) && [.staticText, .button].contains(placed.node.type) && placed.node.label == row.label
        }
        return speakers.isEmpty ? .problem("\(row.id) holds no node speaking '\(row.label)'") : .speakers(speakers.map(\.path))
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
        /// How far down the label, in points from its top, the crops of accepted readings have shown it.
        /// Those readings placed every word they saw: a word new to the label needs glyphs below it.
        private(set) var exposed: CGFloat?
        /// How many words, from the label's first, have been read with their own measured ink.
        private(set) var count = 0
        /// Each measured word's tallest measured reading in points: a crop edge only cuts a word shorter.
        private(set) var heights: [CGFloat] = []
        /// Every word has been read, and the label seen blank from its last word to its frame's bottom.
        private(set) var closed = false
        /// Each whole row any reading recognized in a crop as wide as the label, in points from its top.
        private var rows: [(text: String, box: CGRect)] = []
        /// Low measurements in points from the label's top that no accepted reading has yet placed one of
        /// the label's words at. Dim ink that no word of the label ever covers is not its evidence.
        private var dim: [(text: String, contrast: Double, box: CGRect)] = []
        var reached = false
        var reports: [String] = []
        var lastGeometry = ""
        var lastAction: String?
        var lastCrop: ScreenPixels.Crop?
        /// The label frame and readable part of the last observation that advanced.
        private var lastAdvance: [CGRect]?
        /// The identifier the node had when last read: with its label, the node's identity for growth.
        var identifier = ""
        /// Whole rows some reading recognized on a line where no word of the label was placed: text the
        /// label shows besides its words. A different spelling of a placed word lies on that word's line.
        var unexplained: [String] {
            rows.filter { row in !seen.contains { SeerRecoveryAudit.sameLine($0, row.box) } }.map { "'\($0.text)' at \($0.box)" }
        }
        var finished: Bool { count == expected.count && closed && unexplained.isEmpty && (!text.action || reached) }

        init(_ text: Text) {
            self.text = text
            expected = ScreenPixels.tokens(text.label).map(SeerRecoveryAudit.canonical)
            breaks = SeerRecoveryAudit.breaks(text.parts, label: text.label)
        }

        /// `readings` are alternate recognizers of the same pixels, cropped to
        /// `readable` of the label's `frame` (screen points, `scale` pixels per
        /// point). Each is placed alone from the same starting state; two
        /// readings never combine, unmoved pixels never advance twice, and a
        /// word new to the label must lie in newly exposed content. A whole row
        /// any of them recognizes stays on record until a placed word explains it.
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
            let bottom = readable.maxY >= frame.maxY ? frame.height : readable.maxY - frame.minY
            let exposure = Exposure(top: dy, bottom: bottom, height: frame.height)
            // A crop narrower than the label cannot show what its sides hold.
            let covers = readable.minX <= frame.minX && readable.maxX >= frame.maxX
            let credible = Set(expected + expected.filter { $0.hasSuffix(",") }.map { String($0.dropLast()) })
            var best: (next: Int, boxes: [CGRect], measured: [Bool], match: Match)?
            for reading in readings {
                let crop = ScreenPixels.Crop(image: reading.image, words: SeerRecoveryAudit.fitted(reading.words, expected: expected))
                // A measured failure of the label's own words is evidence even when this
                // reading conflicts with the label or another reading or exposure passes.
                for word in crop.words where credible.contains(SeerRecoveryAudit.canonical(word.text)) {
                    if let ink = word.ink, ink.contrast < 4.5 {
                        issues.insert("\(text.label): \(word.text) measures \(ink.contrast):1")
                    }
                }
                let texts = crop.words.map { SeerRecoveryAudit.canonical($0.text) }
                let boxes = crop.words.map { local($0.box) }
                // Whatever reading is accepted, a row this one saw whole is part of the label.
                if covers {
                    for (word, box) in zip(texts, boxes) where !box.isNull && !exposure.cuts(box) { rows.append((word, box)) }
                }
                if text.action, lastAction == nil, control?.hittable == true, readable.contains(frame),
                   SeerRecoveryAudit.spells(texts, boxes: boxes, expected: expected, breaks: breaks) {
                    reached = true
                }
                guard covers, let match = SeerRecoveryAudit.match(texts, boxes: boxes, expected: expected, breaks: breaks,
                                                                   seen: seen, through: through, exposed: exposed,
                                                                   exposure: exposure) else { continue }
                reports.append(crop.report)
                // The measured prefix grows only through this reading's own measured words.
                // An unreadable overlap does not invalidate an earlier viewport.
                var next = count
                if match.range.lowerBound <= count {
                    while next < match.range.upperBound, crop.words[match.first + next - match.range.lowerBound].ink != nil { next += 1 }
                }
                // The longest measured prefix; of those, the reading that places the most of the label.
                if best.map({ (next, match.range.upperBound) > ($0.next, $0.match.range.upperBound) }) ?? true {
                    best = (next, boxes, crop.words.map { $0.ink != nil }, match)
                }
            }
            let geometry = [frame, readable]
            if let chosen = best, geometry != lastAdvance {
                let shift = chosen.match.first - chosen.match.range.lowerBound
                for i in chosen.match.range where i >= seen.count { seen.append(chosen.boxes[i + shift]) }
                // Heights only of the words both in this reading and measured in it.
                for i in chosen.match.range where i < chosen.next && chosen.measured[i + shift] {
                    let height = chosen.boxes[i + shift].height
                    if i < heights.count { heights[i] = max(heights[i], height) } else { heights.append(height) }
                }
                if chosen.next > count {
                    count = chosen.next
                    lastAdvance = geometry
                }
                // This reading placed every word down to the crop's bottom, or to a row that edge cuts,
                // whose glyphs are still to be exposed.
                let after = chosen.match.first + chosen.match.range.count
                let cut = chosen.boxes[after...].map(\.minY).min()
                let shown = min(exposure.bottom, cut ?? exposure.bottom)
                exposed = max(exposed ?? shown, shown)
                // Read on to the last word read: below it, this crop shows nothing, or only a row its bottom cuts.
                if chosen.match.range.upperBound == seen.count {
                    through = max(through, chosen.boxes[after - 1].maxY, min(blank(below: exposure), cut ?? .infinity))
                }
            } else if best == nil, covers, seen.count == expected.count, exposure.top <= through,
                      !readings.isEmpty, readings.allSatisfy({ $0.words.isEmpty }) {
                // No recognizer sees anything in a crop that reaches up to what was already seen blank.
                through = max(through, blank(below: exposure))
            }
            if seen.count == expected.count, through >= exposure.height { closed = true }
            // A low measurement is evidence once this or any accepted reading identifies its box
            // as one of the label's words, however that recognizer spelled the word, and in
            // whichever order the two were read.
            let identified = seen + (best.map { chosen in
                chosen.match.range.map { chosen.boxes[$0 + chosen.match.first - chosen.match.range.lowerBound] }
            } ?? [])
            for crop in readings {
                for word in crop.words {
                    guard let ink = word.ink, ink.contrast < 4.5 else { continue }
                    dim.append((word.text, ink.contrast, local(word.box)))
                }
            }
            dim.removeAll { low in
                guard identified.contains(where: { SeerRecoveryAudit.overlaps(low.box, $0) }) else { return false }
                issues.insert("\(text.label): \(low.text) measures \(low.contrast):1")
                return true
            }
        }

        /// How far down the label a crop that shows nothing more proves it blank. Where the crop's
        /// bottom cuts the label, a row of the label's text may show too little there to be
        /// recognized: only content a whole line above that edge counts as seen.
        private func blank(below exposure: Exposure) -> CGFloat {
            exposure.showsBottom ? exposure.height : exposure.bottom - (seen.map(\.height).max() ?? exposure.bottom)
        }
    }

    private static func caption(of node: XCUIElementSnapshot, parts: [String]) -> CGRect {
        guard node.elementType == .button else { return node.frame }
        let texts = node.children.filter { $0.elementType == .staticText && !$0.label.isEmpty }
        let expected = parts.isEmpty ? [node.label] : parts
        let hasValue = texts.count == expected.count + 1 && texts.last?.label == (node.value as? String)
        let caption = texts.prefix(expected.count)
        guard texts.count == expected.count || hasValue, caption.map(\.label) == expected,
              caption.allSatisfy({ !$0.frame.isEmpty && node.frame.contains($0.frame) }) else { return node.frame }
        return caption.reduce(CGRect.null) { $0.union($1.frame) }
    }

    static func viewport(_ app: XCUIApplication) -> XCUIElement? {
        let review = app.element("seer-review-scroll")
        if review.exists { return review }
        return [app.scrollViews.firstMatch, app.collectionViews.firstMatch, app.tables.firstMatch].first { $0.exists }
    }

    static func drag(_ viewport: XCUIElement, up: Bool) {
        let from = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: up ? 0.70 : 0.30))
        let to = viewport.coordinate(withNormalizedOffset: CGVector(dx: 0.52, dy: up ? 0.30 : 0.70))
        from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.25)
    }

    /// Every node inside the page root, in tree order, with its child indices from that root.
    static func page(in tree: XCUIElementSnapshot, page: String) -> [(snapshot: XCUIElementSnapshot, path: [Int])] {
        func root(_ node: XCUIElementSnapshot) -> XCUIElementSnapshot? {
            if node.identifier == page { return node }
            for child in node.children {
                if let found = root(child) { return found }
            }
            return nil
        }
        var found: [(snapshot: XCUIElementSnapshot, path: [Int])] = []
        func visit(_ node: XCUIElementSnapshot, _ path: [Int]) {
            found.append((node, path))
            for (index, child) in node.children.enumerated() { visit(child, path + [index]) }
        }
        for (index, child) in (root(tree)?.children ?? []).enumerated() { visit(child, [index]) }
        return found
    }

    /// Every nonempty text and button inside the page root, in tree order, with its path from that root.
    static func shown(in tree: XCUIElementSnapshot, page id: String) -> [(snapshot: XCUIElementSnapshot, path: [Int])] {
        page(in: tree, page: id).filter { [.staticText, .button].contains($0.snapshot.elementType) && !$0.snapshot.label.isEmpty }
    }

    /// The live element of one shown node, queried by its type, label and identifier (empty or not),
    /// as its peers are counted; nil unless exactly one of them has its frame. The element is bound by
    /// index: use it only against the snapshot it was resolved in.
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
        try inspect(inventory.expected, page: inventory.page, combined: inventory.combined, symbols: inventory.symbols)
    }

    /// Read each label as the page scrolls. With `page`, every other text and
    /// button inside that page root is read too, added as it appears alongside
    /// the independently expected labels, and followed from snapshot to snapshot
    /// by its identity and the page's scroll, never by a query's index. The page
    /// is dragged until a drag moves nothing. Every `combined` row must be found
    /// by its identifier as one node, and only the texts and buttons inside it
    /// that speak its parts are read as those parts.
    func inspect(_ labels: [Text], page: String? = nil, combined: [Combined] = [], symbols: Set<String> = []) throws -> (findings: [String], heights: [String: [[CGFloat]]]) {
        var progress = labels.map(Progress.init)
        var findings: [String] = []
        // Shown nodes no single live element is: never tracked by another node's element.
        var unresolved: Set<String> = []
        let viewport = Self.viewport(app)
        let roundoff = 4 * max(app.frame.width, app.frame.height).ulp
        // Rotation can retain the previous orientation's last scroll position.
        if let viewport, let first = labels.first {
            for _ in 0..<20 {
                let tree = try app.snapshot()
                // List can recycle every upper row: an absent heading is
                // not evidence that the viewport stopped moving.
                var tops: [XCUIElementSnapshot?] = [try first.element.exists ? first.element.snapshot() : nil]
                // Discovery reads text above the first expected label too: show the page's first node.
                if let page, let lead = Self.shown(in: tree, page: page).first { tops.append(lead.snapshot) }
                if tops.allSatisfy({ node in
                    guard let node, let p = SeerAuditEvidence.location(of: node, tree: tree, bounds: app.frame) else { return false }
                    return !p.readablePart.isEmpty && p.readablePart.minY == p.frame.minY
                }) { break }
                viewport.swipeDown()
            }
        }
        let root = page.map { app.element($0) }
        // Each discovered node as last seen, in `progress` order after the expected labels; nil once it
        // has left the page. A node that left is never credited with a later node's reading.
        var followed: [Node?] = []
        // The known combined rows found in some snapshot, and every snapshot's failure to resolve one.
        var rowsFound: Set<String> = []
        var rowProblems: Set<String> = []
        var symbolsReached: Set<String> = []
        var lastShot: XCUIScreenshot?
        var previousTracked: [Node?] = []
        var previousShown: [Node] = []
        var lastStep = 0
        // A drag moved nothing: the page was read to its end.
        var ended = false
        for step in 0..<40 {
            lastStep = step
            if step > 0 {
                guard let viewport else {
                    ended = true
                    break
                }
                Self.drag(viewport, up: true)
            }
            let shot = XCUIScreen.main.screenshot()
            lastShot = shot
            let tree = try app.snapshot()
            let shown = page.map { Self.shown(in: tree, page: $0) } ?? []
            let identities = shown.map { Node($0.snapshot) }
            // The texts and buttons that speak a known combined row, by path: only they are read as its parts.
            var speaking: [[Int]: [String]] = [:]
            if let page, !combined.isEmpty {
                let placed = Self.page(in: tree, page: page).map { Placed(node: Node($0.snapshot), path: $0.path) }
                for row in combined {
                    switch Self.lookup(row, in: placed) {
                    case let .speakers(paths):
                        rowsFound.insert(row.id)
                        for path in paths { speaking[path] = row.parts }
                    case .absent:
                        break
                    case let .problem(problem):
                        rowProblems.insert("\(scene): combined row \(problem)")
                    }
                }
            }
            let shift = Self.shift(from: previousShown, to: identities)
            var nodes: [XCUIElementSnapshot?] = []
            for i in progress.indices {
                guard i >= labels.count else {
                    let element = progress[i].text.element
                    nodes.append(try element.exists ? element.snapshot() : nil)
                    continue
                }
                let k = i - labels.count
                guard let last = followed[k] else {
                    nodes.append(nil)
                    continue
                }
                let found = Self.follow(last, in: identities, shift: shift)
                if found.count > 1 {
                    unresolved.insert("\(scene): \(last.type) '\(last.label)' \(last.identifier) last at \(last.frame) has \(found.count) successors")
                }
                followed[k] = found.count == 1 ? identities[found[0]] : nil
                nodes.append(found.count == 1 ? shown[found[0]].snapshot : nil)
            }
            // Check that the page moved before reading it again: unmoved pixels
            // would only be read twice. Nodes are compared whole, not by frame.
            let tracked = nodes.map { $0.map { Node($0) } }
            if step > 0, Self.unmoved(previousTracked, tracked), Self.unmoved(previousShown, identities) {
                ended = true
                break
            }
            previousTracked = tracked
            previousShown = identities
            if step == 0 { SeerAuditEvidence.attach(shot, as: "seer-\(scene)-first", to: test) }
            if let root {
                for index in Self.untracked(identities, tracked: tracked) {
                    let node = shown[index].snapshot
                    if symbols.contains(node.identifier) {
                        if node.elementType == .button, try Self.element(for: node, in: root)?.isHittable == true {
                            symbolsReached.insert(node.identifier)
                        }
                        continue
                    }
                    guard let element = try Self.element(for: node, in: root) else {
                        unresolved.insert("\(scene): shown \(node.elementType) '\(node.label)' \(node.identifier) at \(node.frame) is no single live element")
                        continue
                    }
                    progress.append(Progress(Text(label: node.label, element: element, action: node.elementType == .button,
                                                  parts: speaking[shown[index].path] ?? [])))
                    followed.append(identities[index])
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
                progress[i].identifier = node.identifier
                let frame = page == nil ? node.frame : Self.caption(of: node, parts: progress[i].text.parts)
                let visible = place.readablePart.insetBy(dx: -roundoff, dy: -roundoff)
                let readable = visible.contains(frame) ? frame : place.readablePart.intersection(frame)
                guard !readable.isEmpty, let crop = try pixels.read(readable) else { continue }
                var control: Control?
                if progress[i].text.action {
                    // A discovered node's element is resolved again in this snapshot, never reused from another.
                    let live = try i < labels.count ? progress[i].text.element : root.flatMap { try Self.element(for: node, in: $0) }
                    control = Control(label: node.label, enabled: node.isEnabled,
                                      hittable: live?.isHittable == true && visible.contains(node.frame))
                }
                // Vision's accurate model sometimes joins adjacent words or drops
                // a period. The alternate reader reads the same pixels, placed on its own.
                var readings = [crop]
                if !crop.readsEntire(progress[i].text.label), let other = try pixels.read(readable, recognition: .fast) {
                    if node.elementType == .staticText, readable == frame, node.label.allSatisfy(\.isNumber) {
                        let parent = place.path.dropLast().reduce(tree) { $0.children[$1] }
                        if parent.elementType == .button, parent.value as? String == node.label,
                           let row = SeerAuditEvidence.location(of: parent, tree: tree, bounds: app.frame),
                           let value = try pixels.readValue(crop, at: readable, in: row.readablePart) {
                            readings.append(value)
                        }
                    }
                    readings.append(other)
                }
                progress[i].observe(readings, frame: frame, readable: readable, scale: pixels.scale, control: control)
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
            let rows = item.unexplained.isEmpty ? "" : "; rows no placed word explains: \(item.unexplained.joined(separator: ", "))"
            findings.append("\(scene): \(item.text.label), read \(item.count)/\(item.expected.count) words; end read: \(item.closed); action reached: \(item.reached); action problem: \(item.lastAction ?? "none")\(rows); \(item.lastGeometry); last OCR: \(observed)")
            if let crop = item.lastCrop {
                let attachment = XCTAttachment(image: UIImage(cgImage: crop.image))
                attachment.name = "seer-\(scene)-unread-\(i)"
                attachment.lifetime = .keepAlways
                test.add(attachment)
            }
        }
        findings += unresolved.sorted()
        if page != nil, !ended {
            findings.append("\(scene): the page still moved after \(lastStep + 1) views; text below them was never discovered")
        }
        for id in symbols.subtracting(symbolsReached).sorted() {
            findings.append("\(scene): the symbol control \(id) was never shown as a hittable, named button")
        }
        for row in combined where !rowsFound.contains(row.id) {
            findings.append("\(scene): the combined row \(row.id) '\(row.label)' was never shown")
        }
        findings += rowProblems.sorted()
        let finished = progress.filter(\.finished).map { (label: $0.text.label, identifier: $0.identifier, heights: $0.heights) }
        return (findings, Self.heights(finished))
    }
}

extension SeerRecoveryAudit.Node {
    @MainActor init(_ snapshot: XCUIElementSnapshot) {
        self.init(type: snapshot.elementType, identifier: snapshot.identifier, label: snapshot.label, frame: snapshot.frame)
    }
}
