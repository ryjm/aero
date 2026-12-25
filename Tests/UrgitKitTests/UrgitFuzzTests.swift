import Foundation
import FuzzSupport
import Testing
@testable import AeroKit
@testable import UrgitKit

@Suite(.enabled(if: Fuzz.enabled)) struct UrgitFuzzTests {
    private static let decoders: [(fixture: String, decode: @Sendable (WireCursor) throws -> Void)] = [
        ("repositories.json", { _ = try Repository.decodeList($0) }),
        ("files.json", { try UrgitFuzzTests.checkTree(try FileListing.decode($0)) }),
        ("file-text.json", { _ = try FileContent.decode($0) }),
        ("file-binary.json", { _ = try FileContent.decode($0) }),
        ("commits-git.json", { try UrgitFuzzTests.checkPage($0) }),
        ("commits-clay.json", { try UrgitFuzzTests.checkPage($0) }),
        ("commit-git.json", { _ = try CommitDetail.decode($0) }),
        ("commit-clay.json", { _ = try CommitDetail.decode($0) }),
        ("compare.json", { _ = try Comparison.decode($0) }),
        ("file-history-git.json", { _ = try FileHistory.decode($0) }),
        ("file-history-clay.json", { _ = try FileHistory.decode($0) }),
        ("blame-git.json", { try UrgitFuzzTests.checkBlame(try Blame.decode($0)) }),
        ("blame-clay.json", { try UrgitFuzzTests.checkBlame(try Blame.decode($0)) }),
        ("search.json", { _ = try SearchResults.decode($0) }),
        ("clay-status-git-ahead.json", { _ = try DeskSync.decode($0) }),
        ("clay-status-diverged-unmapped-zeros.json", { _ = try DeskSync.decode($0) }),
        ("activity-fact.json", { _ = try ActivitySnapshot.decode(fact: $0.value, mark: "json") }),
    ]

    @Test func mutatedAnswersDecodeOrThrow() throws {
        let answers = try Self.decoders.map { (try Fixture.json($0.fixture), $0.decode) }
        for (json, decode) in answers { try decode(cursor(json)) }
        let report = Fuzz.run("urgit-answers", cases: 60_000) { random in
            let (json, decode) = random.pick(answers)
            let mutated = random.mutated(json, edits: 4)
            do {
                try decode(cursor(mutated))
            } catch is UrgitError {}
        }
        #expect(report.failures.isEmpty)
    }

    @Test func namesSplitOnBytes() {
        let report = Fuzz.run("urgit-names", cases: 80_000) { random in
            var raw = random.pick(["refs/heads/", "refs/tags/", "/", ""]) + random.text(upTo: 12)
            if random.oneIn(3) { raw = random.mutated(raw) }
            try Self.checkRef(raw)
            try Self.checkIdentity(raw, RefName.init(_:))
            let parts = (0..<random.length(upTo: 6)).map { _ in random.oneIn(4) ? random.text(upTo: 6) : random.pick(["a", "src", "ß", "e\u{301}"]) }
            let path = (random.oneIn(2) ? "/" : "") + parts.joined(separator: "/")
            try Self.checkPath(path)
            try Self.checkIdentity(path, FilePath.init(_:))
            try Self.checkIdentity(path, DirectoryPath.init(_:))
        }
        #expect(report.failures.isEmpty)
    }

    @Test func listingsNameEachPathOnceAsAFileOrADirectory() {
        let report = Fuzz.run("urgit-listings", cases: 40_000) { random in
            let paths = (0..<(1 + random.below(8))).map { _ in
                (0..<(1 + random.below(4))).map { _ in random.pick(["a", "b", "\u{E9}", "e\u{301}"]) }
            }
            let bytes = paths.map { $0.map { Array($0.utf8) } }
            let clashes = bytes.indices.contains { one in bytes.indices.contains { $0 != one && bytes[one].starts(with: bytes[$0]) } }
            let files = paths.map { JSONValue.object(["path": .string($0.joined(separator: "/")), "size": .int(1), "lastCommit": .null]) }
            do {
                let listing = try FileListing.decode(cursor(.object(["commit": .string(OIDs.main), "files": .array(files)])))
                try check(!clashes, "accepted \(paths)")
                try Self.checkTree(listing)
            } catch is UrgitError {
                try check(clashes, "refused \(paths)")
            }
        }
        #expect(report.failures.isEmpty)
    }

    @Test func datesAndNumbersFollowHoon() {
        let report = Fuzz.run("hoon-literals", cases: 80_000) { random in
            let number = Int(random.int64())
            let dotted = HoonDecimal.format(number)
            if number >= 0 { try checkEqual(HoonDecimal.parse(dotted), number, dotted) }
            let nearby = random.mutated(dotted, edits: 2, tokens: [".", "0", "00", "٣", "\u{301}", "-", "+"])
            if let parsed = HoonDecimal.parse(nearby) { try checkEqual(HoonDecimal.format(parsed), nearby, "read back") }
            try Self.checkDate(&random)
        }
        #expect(report.failures.isEmpty)
    }

    private static func checkPage(_ cursor: WireCursor) throws {
        let page = try CommitPage.decode(cursor, repository: try repo("aero"), revision: nil)
        _ = CommitGraph(page.commits.map { .init(id: $0.id, parents: $0.parents) })
        guard case let .cursor(next) = page.next else { return }
        try checkEqual(next.offset, page.offset + page.commits.count, "next offset")
    }

    private static func checkBlame(_ blame: Blame) throws {
        for line in 0...(blame.lineCount + 1) {
            try checkEqual(blame.source(ofLine: line) != nil, (1...max(1, blame.lineCount)).contains(line) && blame.lineCount > 0, "line \(line)")
        }
    }

    private static func checkTree(_ listing: FileListing) throws {
        let tree = FileTree(listing)
        try checkEqual(tree.fileCount, listing.files.count, "file count")
        try checkEqual(Set(listing.files.map { Array("/".utf8) + Array($0.path.segments.joined(separator: "/").utf8) }).count, listing.files.count, "paths")
        for entry in listing.files {
            try checkEqual(tree.file(at: entry.path), entry, "file at \(entry.path)")
            try check(entry.path.parent.isRoot || entry.path.parent.isAncestor(of: entry.path), "parent of \(entry.path)")
        }
    }

    private static func checkRef(_ raw: String) throws {
        guard let name = RefName(raw) else { return }
        let bytes = Array(raw.utf8)
        for (prefix, kind) in [("refs/heads/", RefName.Kind.branch), ("refs/tags/", .tag)] {
            let count = prefix.utf8.count
            guard bytes.starts(with: Array(prefix.utf8)), bytes.count > count else {
                try check(name.kind != kind, "\(raw.debugDescription) is \(kind)")
                continue
            }
            try checkEqual(name.kind, kind, "kind of \(raw.debugDescription)")
            try checkEqual(Array(name.short.utf8), Array(bytes[count...]), "short name of \(raw.debugDescription)")
        }
    }

    /// Names match, hash and sort by their bytes, however alike they look.
    private static func checkIdentity<Name: Hashable & Comparable>(_ raw: String, _ read: (String) -> Name?) throws {
        for twin in [raw.precomposedStringWithCanonicalMapping, raw.decomposedStringWithCanonicalMapping] {
            guard let name = read(raw), let other = read(twin) else { continue }
            let isSame = raw.utf8.elementsEqual(twin.utf8)
            let pair = "\(Array(raw.utf8)) and \(Array(twin.utf8))"
            try checkEqual(name == other, isSame, "equality of \(pair)")
            try checkEqual(Set([name, other]).count, isSame ? 1 : 2, "names kept for \(pair)")
            try checkEqual(name < other || other < name, !isSame, "order of \(pair)")
        }
    }

    private static func checkPath(_ raw: String) throws {
        var bytes = Array(raw.utf8)
        if bytes.first == UInt8(ascii: "/") { bytes.removeFirst() }
        let parts = bytes.split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: false).map { Array($0) }
        let refused: Set<[UInt8]> = [[], Array(".".utf8), Array("..".utf8)]
        let isValid = parts.allSatisfy { !refused.contains($0) && !$0.contains(0) && $0.count <= 255 }
        try checkEqual(FilePath(raw)?.segments.map { Array($0.utf8) }, isValid ? parts : nil, "file path \(raw.debugDescription)")
        guard isValid else { return }
        try checkEqual(DirectoryPath(raw + "/")?.segments.map { Array($0.utf8) }, parts, "directory path \(raw.debugDescription)")
    }

    /// Foundation's calendars are Julian before 15 October 1582, but a formatter can move that date.
    private static let gregorian = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(secondsFromGMT: 0)
        format.gregorianStartDate = .distantPast
        format.dateFormat = "'~'y.M.d'..'HH.mm.ss"
        return format
    }()

    private static func checkDate(_ random: inout FuzzRandom) throws {
        let days = random.below(3_000_000) - 719_162
        let date = Date(timeIntervalSince1970: Double(days * 86_400 + random.below(86_400)))
        let text = gregorian.string(from: date)
        try checkEqual(HoonDate.parse(text), date, text)
        let fraction = text + "..8000.0001"
        try checkEqual(HoonDate.parse(fraction).map { Int(($0.timeIntervalSince1970 - date.timeIntervalSince1970) * 4) }, 2, fraction)
        let nearby = random.mutated(fraction, edits: 2, tokens: [".", "..", "~", "+", "-", "0", "F", "\u{301}", "٣"])
        guard HoonDate.parse(nearby) != nil else { return }
        try check(nearby.utf8.allSatisfy { Array("~.0123456789abcdef".utf8).contains($0) }, "read \(nearby.debugDescription) as a date")
    }
}
