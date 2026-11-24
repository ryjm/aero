struct VersionTriple: Equatable, Sendable {
    var major: Int
    var minor: Int
    var patch: Int

    static func parse(_ raw: String) -> VersionTriple? {
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let major = component(parts[0]),
              let minor = component(parts[1]),
              let patch = component(parts[2])
        else { return nil }
        return VersionTriple(major: major, minor: minor, patch: patch)
    }

    func isAtLeast(_ minimum: VersionTriple) -> Bool {
        if major != minimum.major { return major > minimum.major }
        if minor != minimum.minor { return minor > minimum.minor }
        return patch >= minimum.patch
    }

    private static func component(_ part: Substring) -> Int? {
        guard let first = part.first else { return nil }
        if part.count > 1, first == "0" { return nil }
        for scalar in part.unicodeScalars {
            guard scalar.value >= 48, scalar.value <= 57 else { return nil }
        }
        return Int(part)
    }
}
