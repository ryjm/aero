import Foundation
import FuzzSupport
import Testing
@testable import AeroKit

@Suite(.enabled(if: Fuzz.enabled)) struct UrbitFuzzTests {
    @Test func everyAtomNamesOneShip() {
        let report = Fuzz.run("ship-atoms", cases: 60_000) { random in
            let atom = random.shipAtom()
            let name = Syllables.name(atom)
            guard let ship = Ship(name) else { throw FuzzFailure("\(name) is refused") }
            try checkEqual(ship.atomBytes, atom, "atom of \(name)")
            try checkEqual(ship.name, name, "name")
            let clans: [Ship.Class] = [.galaxy, .galaxy, .star, .planet, .planet, .moon, .moon, .moon, .moon]
            try checkEqual(ship.clan, atom.count < clans.count ? clans[atom.count] : .comet, "class of \(name)")
        }
        #expect(report.failures.isEmpty)
    }

    @Test func mutatedNamesAreRefusedOrCanonical() {
        let report = Fuzz.run("ship-names", cases: 80_000) { random in
            let raw = random.mutated(Syllables.name(random.shipAtom()), tokens: ["~", "-", "--", "zod", "doz", "dozzod", "\u{301}", "nec"])
            guard let ship = Ship(raw) else { return }
            try check(ship.atomBytes.count <= 16, "\(raw) is wider than 128 bits")
            try checkEqual(Array(Syllables.name(ship.atomBytes).utf8), Array(raw.utf8), "canonical name")
        }
        #expect(report.failures.isEmpty)
    }

    @Test func pathsAndRoutesRoundTrip() {
        let report = Fuzz.run("ship-paths", cases: 80_000) { random in
            let ship = URL(string: "https://zod.example:8443")!
            let raw = random.mutated("/apps/seer/~zod/1.0.0/a_b", tokens: ["/", "/../", "/./", "..", ".", "~", "%2f", "\u{338}", "\u{301}"])
            let knots = raw.split(separator: "/", omittingEmptySubsequences: false).dropFirst().map(String.init)
            let isPath = raw.first == "/" && knots.allSatisfy { knot in
                !["", ".", ".."].contains(knot) && knot.utf8.allSatisfy("abcdefghijklmnopqrstuvwxyz0123456789-._~".utf8.contains)
            }
            let path = try? ShipPath(raw)
            try checkEqual(path?.knots, raw == "/" ? [] : isPath ? knots : nil, "path \(raw.debugDescription)")
            if let path {
                try checkEqual(Array(path.wire.utf8), Array(raw.utf8), "path wire")
                try checkEqual(ShipRoute(path).shipPath, path, "route path")
                try checkEqual(ShipRoute(ShipPath("/")).appending(contentsOf: path.knots), ShipRoute(path), "route of \(raw)")
                try checkEqual(shipRequestURL(ship, target: path.wire)?.standardized.path(), raw, "resolved path")
            }
            if let term = try? Term(raw) { try check(term.value.utf8.allSatisfy { $0 < 0x7F && $0 > 0x2C }, "term \(raw)") }
            let segments = (0..<(1 + random.below(4))).map { _ in random.text(upTo: 10) }
            guard let bare = try? ShipRoute(ShipPath("/")).appending(contentsOf: segments) else { return }
            let name = random.text(upTo: 6), value = random.text(upTo: 10)
            let route = (try? bare.adding(query: name, value)) ?? bare
            guard let url = shipRequestURL(ship, target: route.target) else { throw FuzzFailure("no URL for \(route.target)") }
            let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let decoded = parts?.percentEncodedPath.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
                .map { $0.removingPercentEncoding.map { Array($0.utf8) } }
            try checkEqual(decoded, segments.map { Array($0.utf8) }, "decoded segments")
            try checkEqual(parts?.host, "zod.example", "host")
            if let item = route.query.first { try checkEqual(parts?.percentEncodedQueryItems?.first?.value?.removingPercentEncoding, item.value, "query value") }
        }
        #expect(report.failures.isEmpty)
    }

    @Test func chargesDecodeOrAreSkipped() throws {
        let sample = try JSONValue.parse(Data(chargeSample.utf8))
        let ship = URL(string: "https://zod.example")!
        let report = Fuzz.run("docket-charges", cases: 60_000) { random in
            guard let apps = try? charges(in: random.mutated(sample, edits: 5)) else { return }
            try checkEqual(apps.map(\.desk.value), apps.map(\.desk.value).sorted(), "desk order")
            for charge in apps {
                if let triple = charge.version?.triple {
                    try checkEqual("\(triple.major).\(triple.minor).\(triple.patch)", charge.version?.text, "version")
                }
                guard let manifest = charge.manifestPath else {
                    try check(charge.pageURL(on: ship) == nil, "\(charge.desk.value) has a page and no manifest")
                    continue
                }
                let url = charge.pageURL(on: ship)
                try checkEqual(url?.host(), "zod.example", "page host")
                try check(manifest.hasPrefix(url?.path(percentEncoded: true) ?? "?"), "\(manifest) is not under \(url?.absoluteString ?? "nil")")
            }
        }
        #expect(report.failures.isEmpty)
    }

    @Test func manifestsAndVersionsRoundTrip() {
        let report = Fuzz.run("native-manifest", cases: 60_000) { random in
            let body = random.mutated(Array(#"{"module":"tally","minVersion":"1.0.0"}"#.utf8), tokens: ["9223372036854775807", "9223372036854775808", ".", "0", "\u{301}", "\\u0301", "٣"])
            guard let manifest = try? NativeManifest.parse(Data(body)) else { return }
            try checkEqual(try ModuleVersion(manifest.minVersion.description), manifest.minVersion, "version round trip")
            try checkEqual(try ModuleID(manifest.module.value), manifest.module, "module round trip")
        }
        #expect(report.failures.isEmpty)
    }

    @Test func sessionCookiesNameACanonicalShip() {
        let report = Fuzz.run("session-cookie", cases: 60_000) { random in
            let header = random.mutated("urbauth-~sampel-palnet=0v3.j2kbd.k2k4u; Path=/; Max-Age=604800", tokens: [";", "=", "\r\n", "urbauth-", "~zod", "\u{301}", " "])
            guard let cookie = SessionCookie(setCookie: header) else { return }
            try check(cookie.headerValue.hasPrefix("urbauth-\(cookie.ship.name)="), "\(cookie.headerValue) does not name its ship")
            try check(!cookie.headerValue.utf8.contains(UInt8(ascii: ";")), "\(cookie.headerValue) carries an attribute")
        }
        #expect(report.failures.isEmpty)
    }
}

private let chargeSample = #"{"initial":{"seer":{"title":"Seer","color":"0x0","href":{"site":"/apps/seer"},"image":"/apps/seer/icon.svg","version":"0.1.0","chad":{"site":null}},"groups":{"title":"Groups","color":"0xd9.7706","href":{"glob":{"base":"groups","glob-reference":{"hash":"0v1.jhttn","location":{"http":"https://example.com/groups"}}}},"image":null,"version":"11.4.0","chad":{"glob":null}},"old":{"title":"Old","href":{"site":"/old/"},"version":"1.0.0","chad":{"hung":"crash"}}}}"#

extension FuzzRandom {
    /// A canonical little-endian atom of up to sixteen bytes.
    mutating func shipAtom() -> [UInt8] {
        let width = pick([0, 1, 1, 2, 2, 3, 4, 4, 4, 5, 7, 8, 8, 9, 15, 16])
        var bytes = (0..<width).map { _ in oneIn(6) ? pick([0x00, 0xFF]) : UInt8(truncatingIfNeeded: next()) }
        if bytes.last == 0 { bytes[width - 1] = 1 }
        return bytes
    }

    mutating func ship() -> Ship { Ship(Syllables.name(shipAtom()))! }
}

/// An independent `scot %p`: syllables learned by asking `Ship`, and the forward `++fein:ob` scramble.
enum Syllables {
    private static let triples: [String] = {
        let letters = "abcdefghijklmnopqrstuvwxyz"
        return letters.flatMap { a in letters.flatMap { b in letters.map { c in "\(a)\(b)\(c)" } } }
    }()

    private static let suffixes = table { Ship("~" + $0)?.atomBytes.first ?? 0 } accepts: { Ship("~" + $0) != nil }
    private static let prefixes = table { $0 == "doz" ? 0 : Ship("~" + $0 + "nec")?.atomBytes.last ?? 0 } accepts: {
        $0 == "doz" || Ship("~" + $0 + "nec") != nil
    }

    private static func table(_ index: (String) -> UInt8, accepts: (String) -> Bool) -> [String] {
        var out = [String](repeating: "", count: 256)
        for triple in triples where accepts(triple) { out[Int(index(triple))] = triple }
        return out
    }

    static func name(_ atom: [UInt8]) -> String {
        if atom.count <= 1 { return "~" + suffixes[Int(atom.first ?? 0)] }
        var bytes = atom + [UInt8](repeating: 0, count: 16 - atom.count)
        let low = bytes[..<4].reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        if atom.count <= 8, low >= 0x1_0000 {
            let scrambled = 0x1_0000 + scramble(low - 0x1_0000)
            for index in 0..<4 { bytes[index] = UInt8(truncatingIfNeeded: scrambled >> UInt64(8 * index)) }
        }
        let words = (atom.count + 1) / 2
        var out = "~"
        for word in (0..<words).reversed() {
            out += prefixes[Int(bytes[2 * word + 1])] + suffixes[Int(bytes[2 * word])]
            if word > 0 { out += word.isMultiple(of: 4) ? "--" : "-" }
        }
        return out
    }

    private static func scramble(_ value: UInt64) -> UInt64 {
        var left = value % 65_535, right = value / 65_535
        for (round, seed) in [UInt32(0xb76d5eed), 0xee281300, 0x85bcae01, 0x4b387af7].enumerated() {
            let mixed = (left + UInt64(murmur(UInt32(right), seed: seed))) % (round.isMultiple(of: 2) ? 65_535 : 65_536)
            (left, right) = (right, mixed)
        }
        return right == 65_535 ? 65_535 * right + left : 65_535 * left + right
    }

    private static func murmur(_ half: UInt32, seed: UInt32) -> UInt32 {
        var k = half &* 0xcc9e2d51
        k = ((k << 15) | (k >> 17)) &* 0x1b873593
        var h = (seed ^ k) ^ 2
        h ^= h >> 16
        h = h &* 0x85ebca6b
        h ^= h >> 13
        h = h &* 0xc2b2ae35
        return h ^ (h >> 16)
    }
}
