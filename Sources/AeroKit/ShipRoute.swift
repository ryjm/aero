public struct ShipRoute: Hashable, Sendable {
    public let segments: [String]
    public let query: [QueryItem]

    public struct QueryItem: Hashable, Sendable {
        public let name: String
        public let value: String
    }

    public init(_ path: ShipPath) {
        segments = path.knots
        query = []
    }

    private init(segments: [String], query: [QueryItem]) {
        self.segments = segments
        self.query = query
    }

    public func appending(_ segment: String) throws -> ShipRoute {
        try appending(contentsOf: [segment])
    }

    public func appending(contentsOf segments: [String]) throws -> ShipRoute {
        for segment in segments {
            guard Self.isSegment(segment) else {
                throw AeroError.invalidPath(segment)
            }
        }
        return ShipRoute(segments: self.segments + segments, query: query)
    }

    public func adding(query name: String, _ value: String) throws -> ShipRoute {
        guard !name.isEmpty else {
            throw AeroError.invalidPath(name)
        }
        return ShipRoute(segments: segments, query: query + [QueryItem(name: name, value: value)])
    }

    public var shipPath: ShipPath? {
        guard query.isEmpty else { return nil }
        return try? ShipPath("/" + segments.joined(separator: "/"))
    }

    public var target: String {
        var target = "/" + segments.map(Self.encode).joined(separator: "/")
        if !query.isEmpty {
            target += "?" + query.map { Self.encode($0.name) + "=" + Self.encode($0.value) }.joined(separator: "&")
        }
        return target
    }

    /// `.` and `..` are refused because a proxy or a web view would resolve them to another path.
    static func isSegment(_ segment: String) -> Bool {
        guard !segment.isEmpty, segment != ".", segment != ".." else { return false }
        return !segment.unicodeScalars.contains { $0 == "/" || $0 == "\u{0}" }
    }

    private static let hexDigits = Array("0123456789ABCDEF".utf8)

    private static func encode(_ text: String) -> String {
        var encoded: [UInt8] = []
        encoded.reserveCapacity(text.utf8.count)
        for byte in text.utf8 {
            if isUnreserved(byte) {
                encoded.append(byte)
            } else {
                encoded.append(UInt8(ascii: "%"))
                encoded.append(hexDigits[Int(byte >> 4)])
                encoded.append(hexDigits[Int(byte & 0x0F)])
            }
        }
        return String(decoding: encoded, as: UTF8.self)
    }

    static func isUnreserved(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "A")...UInt8(ascii: "Z"),
             UInt8(ascii: "a")...UInt8(ascii: "z"),
             UInt8(ascii: "0")...UInt8(ascii: "9"),
             UInt8(ascii: "-"), UInt8(ascii: "."), UInt8(ascii: "_"), UInt8(ascii: "~"):
            return true
        default:
            return false
        }
    }
}
