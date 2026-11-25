#if DEBUG
import AeroKit
import Foundation

enum GroupsHistoryFixture {
    typealias Line = GroupsThreadFixture.Line

    static let count = 400
    static let pageSize = 50
    static let mark = "/chat"

    static let seams: [Int] = Array(stride(from: count - pageSize, to: 0, by: -pageSize))

    static let lines: [Line] = build()

    private static let authors: [JSONValue] = [
        GroupsThreadFixture.sampel,
        GroupsThreadFixture.nocsyx,
        GroupsThreadFixture.hastuc,
        GroupsThreadFixture.ritpub,
        GroupsThreadFixture.palfun,
    ]

    private static let runLengths = [1, 3, 2, 4, 1, 2, 5, 1]

    private static let phrases = [
        "morning, kettle is on",
        "pushed the fold fix to the branch, can someone check it open on a duo?",
        "selection lives above the split view, so folding only changes how many columns show. The detail column keeps its own scroll position and the list keeps its selection, which is what we wanted all along.",
        "agreed",
        "the lantern colour reads warmer at night",
        "older pages should land above without moving what you're reading",
        "lunch?",
        "I measured it twice: the composer sits above the toolbar column when folded, and spans the detail column when open. Rotating keeps the draft.",
        "ok trying that now",
        "this is the third time the quote card resized under me",
        "screens are up in the gallery",
        "nice",
    ]

    private static func build() -> [Line] {
        var starts: [(index: Int, length: Int)] = []
        var index = 0
        var run = 0
        while index < count {
            var length = runLengths[run % runLengths.count]
            for seam in seams where index < seam + 2 && index + length > seam - 2 {
                length = max(length, seam + 2 - index)
            }
            length = min(length, count - index)
            starts.append((index, length))
            index += length
            run += 1
        }
        var clock = 0
        var stamps: [(minute: Int, author: JSONValue)] = []
        for (run, start) in starts.enumerated() {
            if run > 0 { clock += 9 }
            for offset in 0..<start.length {
                if offset > 0 { clock += 1 }
                stamps.append((clock, authors[run % authors.count]))
            }
        }
        let newest = clock
        return stamps.enumerated().map { index, stamp in
            let minutes = Double(newest - stamp.minute + 3)
            return Line(minutes: minutes, author: stamp.author, content: content(index, minutes: minutes, stamps: stamps, newest: newest))
        }
    }

    private static func content(_ index: Int, minutes: Double, stamps: [(minute: Int, author: JSONValue)], newest: Int) -> [JSONValue] {
        var verses: [JSONValue] = []
        if index % 23 == 7, index >= 30 {
            if index % 69 == 7 {
                verses.append(GroupsThreadFixture.cite(GroupsFixture.workshop, id: "1000"))
            } else {
                let quoted = Double(newest - stamps[index - 25].minute + 3)
                verses.append(GroupsThreadFixture.cite(GroupsFixture.workshop, id: String(GroupsThreadFixture.millis(quoted))))
            }
        }
        verses.append(GroupsThreadFixture.text("\(phrases[(index * 7) % phrases.count]) (\(index + 1))"))
        if index % 17 == 5 {
            let sizes = [(1200, 800), (800, 1200), (900, 900)]
            let size = sizes[index % sizes.count]
            verses.append(GroupsThreadFixture.image(10 + index % 80, width: size.0, height: size.1, alt: "Workshop photo \(index + 1)"))
        } else if index % 29 == 11 {
            verses.append(GroupsThreadFixture.block("image", .object([
                "src": .string("https://picsum.photos/id/\(10 + index % 80)/640/480"),
                "width": .int(0),
                "height": .int(0),
                "alt": .string("Unsized photo \(index + 1)"),
            ])))
        }
        return verses
    }

    static func respond(_ path: ShipPath) throws -> JSONValue {
        let knots = path.knots
        guard knots.count >= 7, knots[0] == "v5", knots[4] == "posts" else { throw AeroError.closed }
        switch knots[5] {
        case "newest":
            return slice(upTo: lines.count, count: Int(knots[6]) ?? pageSize)
        case "older":
            guard knots.count >= 8, let cursor = PostID(knots[6]) else { throw AeroError.closed }
            let end = lines.firstIndex { line in PostID(GroupsThreadFixture.id(line)).map { $0 > cursor } ?? false } ?? lines.count
            return slice(upTo: end, count: Int(knots[7]) ?? pageSize)
        case "post":
            guard let target = PostID(knots[6]),
                  let line = lines.first(where: { PostID(GroupsThreadFixture.id($0)) == target })
            else { throw AeroError.http(status: 404, body: "") }
            return GroupsThreadFixture.post(line, kind: mark, withReplies: true)
        default:
            throw AeroError.closed
        }
    }

    private static func slice(upTo end: Int, count: Int) -> JSONValue {
        let start = max(0, end - count)
        return GroupsThreadFixture.page(Array(lines[start..<end]), kind: mark, older: start > 0 ? lines[start - 1] : nil)
    }
}
#endif
