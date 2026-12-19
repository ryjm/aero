import Foundation

public struct ClubID: Hashable, Sendable {
    public let uv: String

    public init?(_ raw: String) {
        guard raw.hasPrefix("0v") else { return nil }
        let digits = raw.dropFirst(2)
        let groups = digits.split(separator: ".", omittingEmptySubsequences: false)
        guard let first = groups.first, (1...5).contains(first.count),
              first.first != "0" || digits == "0",
              groups.dropFirst().allSatisfy({ $0.count == 5 }),
              groups.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) || (97...118).contains($0) } })
        else { return nil }
        uv = raw
    }

    private init(number: UInt64) {
        uv = "0v" + groupedDMNumber(String(number, radix: 32), width: 5)
    }

    public static func random() -> ClubID {
        ClubID(number: .random(in: 1...UInt64.max))
    }
}

public enum DMID: Hashable, Sendable {
    case ship(Ship)
    case club(ClubID)

    public init?(whom: String) {
        if let ship = Ship(whom) {
            self = .ship(ship)
        } else if let club = ClubID(whom) {
            self = .club(club)
        } else {
            return nil
        }
    }

    public var whom: String {
        switch self {
        case let .ship(ship): ship.name
        case let .club(club): club.uv
        }
    }

    private var kind: String {
        switch self {
        case .ship: "ship"
        case .club: "club"
        }
    }

    public var activityKey: String { "\(kind)/\(whom)" }
    public var activitySource: JSONValue { .object(["dm": .object([kind: .string(whom)])]) }

    public init?(activityKey: String) {
        guard let slash = activityKey.firstIndex(of: "/") else { return nil }
        self.init(whom: String(activityKey[activityKey.index(after: slash)...]))
        guard self.activityKey == activityKey else { return nil }
    }

    public init?(activitySource: JSONValue) {
        guard case let .object(fields) = activitySource, fields.count == 1,
              case let .object(dm) = fields["dm"], dm.count == 1,
              let (kind, value) = dm.first, case let .string(whom) = value
        else { return nil }
        self.init(whom: whom)
        guard self.kind == kind else { return nil }
    }
}

public enum DMStatus: String, Hashable, Sendable {
    case active = "done"
    case outgoingPending = "inviting"
    case incomingInvite = "invited"
    case archived = "archive"
}

public struct ClubMetadata: Hashable, Sendable {
    public let title: String
    public let description: String
    public let image: URL?
    public let cover: URL?
    public let team: Set<Ship>
    public let hive: Set<Ship>

    public init(
        title: String = "", description: String = "", image: URL? = nil, cover: URL? = nil,
        team: Set<Ship> = [], hive: Set<Ship> = []
    ) {
        self.title = title
        self.description = description
        self.image = image
        self.cover = cover
        self.team = team
        self.hive = hive
    }
}

public struct DMClub: Hashable, Sendable {
    public let status: DMStatus
    public let metadata: ClubMetadata

    public init(status: DMStatus, metadata: ClubMetadata) {
        self.status = status
        self.metadata = metadata
    }
}

/// The local receive time of a writ or reply. Only these keys order a page.
public struct WritKey: Hashable, Comparable, Sendable {
    public let digits: String
    public var dotted: String { groupedDMNumber(digits, width: 3) }

    public init?(_ raw: String) {
        guard let digits = decimalDigits(raw) else { return nil }
        self.digits = digits
    }

    public static func < (lhs: WritKey, rhs: WritKey) -> Bool {
        lhs.digits.count == rhs.digits.count ? lhs.digits < rhs.digits : lhs.digits.count < rhs.digits.count
    }
}

/// The author's ID in seal.id, used for actions even when the recipient's clock differs.
public struct WritID: Hashable, Sendable {
    public let author: Ship
    public let digits: String
    public var wire: String { "\(author.name)/\(groupedDMNumber(digits, width: 3))" }

    public init?(_ raw: String) {
        let parts = raw.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let author = Ship(String(parts[0])),
              let digits = decimalDigits(String(parts[1])) else { return nil }
        self.author = author
        self.digits = digits
    }

    private init(author: Ship, high: UInt64, low: UInt64) {
        self.author = author
        var high = high
        var low = low
        var bytes: [UInt8] = []
        repeat {
            let division = UInt64(10).dividingFullWidth((high: high % 10, low: low))
            bytes.append(48 + UInt8(division.remainder))
            low = division.quotient
            high /= 10
        } while high != 0 || low != 0
        digits = String(decoding: bytes.reversed(), as: UTF8.self)
    }

    /// An Urbit @da with nonce bits below the clock precision, so rapid sends get distinct IDs.
    public static func generate(author: Ship, sent: Date) -> WritID {
        let seconds = sent.timeIntervalSince1970
        let whole = seconds.rounded(.down)
        let high = 0x8000_000C_CE9E_0D80 &+ UInt64(bitPattern: Int64(exactly: whole) ?? 0)
        let fraction = UInt64(exactly: ((seconds - whole) * 0x1p32).rounded(.down)) ?? 0
        let low = (fraction << 32) | UInt64(UInt32.random(in: .min ... .max))
        return WritID(author: author, high: high, low: low)
    }
}

private func decimalDigits(_ raw: String) -> String? {
    let digits = raw.replacingOccurrences(of: ".", with: "")
    guard !digits.isEmpty, digits.first != "0" || digits == "0",
          digits.utf8.allSatisfy({ (48...57).contains($0) }),
          raw == digits || raw == groupedDMNumber(digits, width: 3)
    else { return nil }
    return digits
}

func groupedDMNumber(_ digits: String, width: Int) -> String {
    var bytes: [UInt8] = []
    for (index, byte) in digits.utf8.reversed().enumerated() {
        if index > 0 && index.isMultiple(of: width) { bytes.append(46) }
        bytes.append(byte)
    }
    return String(decoding: bytes.reversed(), as: UTF8.self)
}
