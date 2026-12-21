import Foundation

func charges(in json: JSONValue) throws -> [Charge] {
    guard case let .object(outer) = json,
          let inner = outer["initial"],
          case let .object(fields) = inner
    else {
        throw ChargesError.notInitial
    }
    var apps: [Charge] = []
    for (name, value) in fields {
        guard let desk = try? Term(name), let charge = Charge(desk: desk, json: value) else {
            continue
        }
        apps.append(charge)
    }
    return apps.sorted { $0.desk.value < $1.desk.value }
}

public struct Charge: Equatable, Sendable {
    public let desk: Term
    public private(set) var title: String
    public let color: String
    public let href: ChargeHref
    public let image: String?
    public let version: DocketVersion?
    public let chad: Chad

    public init?(desk: Term, json: JSONValue) {
        guard case let .object(fields) = json, case let .string(title) = fields["title"] else {
            return nil
        }
        self.desk = desk
        self.title = title
        if case let .string(color) = fields["color"] {
            self.color = color
        } else {
            self.color = ""
        }
        href = ChargeHref(json: fields["href"] ?? .null)
        switch fields["image"] {
        case let .string(image):
            self.image = image
        default:
            self.image = nil
        }
        if case let .string(raw) = fields["version"] {
            version = DocketVersion(raw)
        } else {
            version = nil
        }
        chad = Chad.parse(fields["chad"] ?? .null)
    }

    func titled(_ title: String) -> Charge {
        var titled = self
        titled.title = title
        return titled
    }

    /// The ship-relative location of `aero.json`, or nil if Docket isn't serving this app.
    public var manifestPath: String? {
        guard let pagePath else { return nil }
        return pagePath + (pagePath.hasSuffix("/") ? "aero.json" : "/aero.json")
    }

    public func pageURL(on ship: URL) -> URL? {
        guard let pagePath else { return nil }
        return shipRequestURL(ship, target: pagePath)
    }

    private var pagePath: String? {
        switch (href, chad) {
        case let (.glob(base), .glob): "/apps/\(base.value)/"
        case let (.site(path), .site): path.wire
        default: nil
        }
    }
}

public enum ChargeHref: Equatable, Sendable {
    case glob(base: Term)
    case site(ShipPath)
    case unknown

    init(json: JSONValue) {
        guard case let .object(fields) = json, fields.count == 1, let (tag, payload) = fields.first else {
            self = .unknown
            return
        }
        switch tag {
        case "glob":
            guard case let .object(glob) = payload,
                  case let .string(base) = glob["base"],
                  let term = try? Term(base)
            else {
                self = .unknown
                return
            }
            self = .glob(base: term)
        case "site":
            guard case let .string(raw) = payload, let path = try? ShipPath(raw) else {
                self = .unknown
                return
            }
            self = .site(path)
        default:
            self = .unknown
        }
    }
}

public enum Chad: Equatable, Sendable {
    case glob
    case site
    case install
    case suspend
    case hung(String)
    case unknown

    static func parse(_ json: JSONValue) -> Chad {
        guard case let .object(fields) = json, fields.count == 1, let (tag, payload) = fields.first else {
            return .unknown
        }
        switch tag {
        case "glob":
            guard case .null = payload else { return .unknown }
            return .glob
        case "site":
            guard case .null = payload else { return .unknown }
            return .site
        case "install":
            guard case .null = payload else { return .unknown }
            return .install
        case "suspend":
            guard case .null = payload else { return .unknown }
            return .suspend
        case "hung":
            guard case let .string(err) = payload else { return .unknown }
            return .hung(err)
        default:
            return .unknown
        }
    }
}

public struct DocketVersion: Equatable, Sendable {
    let text: String

    init?(_ raw: String) {
        let parts = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy(Self.isComponent) else { return nil }
        text = raw
    }

    var triple: VersionTriple? {
        VersionTriple.parse(text)
    }

    func isAtLeast(_ minimum: DocketVersion) -> Bool {
        guard let mine = triple, let floor = minimum.triple else { return false }
        return mine.isAtLeast(floor)
    }

    private static func isComponent(_ part: Substring) -> Bool {
        guard let first = part.first else { return false }
        if part.count > 1, first == "0" { return false }
        return part.unicodeScalars.allSatisfy { $0.value >= 48 && $0.value <= 57 }
    }
}

public enum ChargesError: Error, Equatable, Sendable {
    case notInitial
}
