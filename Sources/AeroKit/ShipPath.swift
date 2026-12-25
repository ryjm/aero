public struct ShipPath: Hashable, Sendable {
    public let knots: [String]

    public var wire: String {
        knots.isEmpty ? "/" : "/" + knots.joined(separator: "/")
    }

    public init(_ raw: String) throws {
        guard raw.hasPrefix("/") else {
            throw AeroError.invalidPath(raw)
        }
        if raw == "/" {
            knots = []
            return
        }
        var knots: [String] = []
        for part in raw.dropFirst().split(separator: "/", omittingEmptySubsequences: false) {
            let knot = String(part)
            guard Self.isKnot(knot) else {
                throw AeroError.invalidPath(raw)
            }
            knots.append(knot)
        }
        self.knots = knots
    }

    private static func isKnot(_ knot: String) -> Bool {
        guard ShipRoute.isSegment(knot) else { return false }
        return knot.unicodeScalars.allSatisfy { scalar in
            ("a"..."z").contains(scalar)
                || ("0"..."9").contains(scalar)
                || scalar == "-"
                || scalar == "."
                || scalar == "_"
                || scalar == "~"
        }
    }
}

public struct Term: Hashable, Sendable {
    public let value: String

    public init(_ raw: String) throws {
        try Self.check(raw)
        value = raw
    }

    static func check(_ raw: String) throws {
        guard let first = raw.unicodeScalars.first, ("a"..."z").contains(first) else {
            throw AeroError.invalidTerm(raw)
        }
        let restOK = raw.unicodeScalars.dropFirst().allSatisfy { scalar in
            ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) || scalar == "-"
        }
        guard restOK else {
            throw AeroError.invalidTerm(raw)
        }
    }
}
