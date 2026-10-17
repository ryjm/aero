public struct Charges: Equatable, Sendable {
    public let apps: [Charge]

    public init(_ json: JSONValue) throws {
        guard case let .object(outer) = json, let inner = outer["initial"] else {
            throw ChargesError.notInitial
        }
        guard case let .object(fields) = inner else {
            throw ChargesError.notInitial
        }
        var apps: [Charge] = []
        for (name, value) in fields {
            let desk: Term
            do {
                desk = try Term(name)
            } catch {
                throw ChargesError.invalidCharge(desk: name)
            }
            apps.append(try Charge(desk: desk, json: value))
        }
        self.apps = apps.sorted { $0.desk.value < $1.desk.value }
    }
}

public struct Charge: Equatable, Sendable {
    public let desk: Term
    public let title: String
    public let info: String
    public let color: DocketColor
    public let href: ChargeHref
    public let image: String?
    public let version: DocketVersion
    public let license: String
    public let website: String
    public let chad: Chad

    init(desk: Term, json: JSONValue) throws {
        guard case let .object(fields) = json else {
            throw ChargesError.invalidCharge(desk: desk.value)
        }
        let form = ChargeForm(desk: desk.value, fields: fields)
        title = try form.string("title")
        info = try form.string("info")
        guard let color = DocketColor(try form.string("color")) else {
            throw ChargesError.invalidCharge(desk: desk.value)
        }
        self.color = color
        href = try ChargeHref(desk: desk.value, json: fields["href"] ?? .null)
        image = try form.optionalString("image")
        guard let version = DocketVersion(try form.string("version")) else {
            throw ChargesError.invalidCharge(desk: desk.value)
        }
        self.version = version
        license = try form.string("license")
        website = try form.string("website")
        chad = try Chad.parse(desk: desk.value, json: fields["chad"] ?? .null)
        self.desk = desk
    }

    var manifestPath: String? {
        switch (href, chad) {
        case let (.glob(base, _), .glob):
            return "/apps/\(base.value)/aero.json"
        case let (.site(path), .site):
            return "/" + (path.knots + ["aero.json"]).joined(separator: "/")
        default:
            return nil
        }
    }
}

public enum ChargeHref: Equatable, Sendable {
    case glob(base: Term, reference: GlobReference)
    case site(ShipPath)

    init(desk: String, json: JSONValue) throws {
        guard case let .object(fields) = json, fields.count == 1, let (tag, payload) = fields.first else {
            throw ChargesError.invalidCharge(desk: desk)
        }
        switch tag {
        case "glob":
            guard case let .object(glob) = payload,
                  case let .string(base) = glob["base"],
                  let reference = glob["glob-reference"]
            else { throw ChargesError.invalidCharge(desk: desk) }
            let term: Term
            do {
                term = try Term(base)
            } catch {
                throw ChargesError.invalidCharge(desk: desk)
            }
            self = .glob(base: term, reference: try GlobReference(desk: desk, json: reference))
        case "site":
            guard case let .string(raw) = payload else {
                throw ChargesError.invalidCharge(desk: desk)
            }
            do {
                self = .site(try ShipPath(raw))
            } catch {
                throw ChargesError.invalidCharge(desk: desk)
            }
        default:
            throw ChargesError.invalidCharge(desk: desk)
        }
    }
}

public struct GlobReference: Equatable, Sendable {
    public let hash: String
    public let location: GlobLocation

    init(desk: String, json: JSONValue) throws {
        guard case let .object(fields) = json,
              case let .string(hash) = fields["hash"],
              hash.hasPrefix("0v"),
              hash.count > 2,
              let location = fields["location"]
        else { throw ChargesError.invalidCharge(desk: desk) }
        self.hash = hash
        self.location = try GlobLocation(desk: desk, json: location)
    }
}

public enum GlobLocation: Equatable, Sendable {
    case http(String)
    case ames(Ship)

    init(desk: String, json: JSONValue) throws {
        guard case let .object(fields) = json, fields.count == 1, let (tag, payload) = fields.first else {
            throw ChargesError.invalidCharge(desk: desk)
        }
        switch tag {
        case "http":
            guard case let .string(url) = payload, !url.isEmpty else {
                throw ChargesError.invalidCharge(desk: desk)
            }
            self = .http(url)
        case "ames":
            guard case let .string(raw) = payload, let ship = Ship(raw) else {
                throw ChargesError.invalidCharge(desk: desk)
            }
            self = .ames(ship)
        default:
            throw ChargesError.invalidCharge(desk: desk)
        }
    }
}

public enum Chad: Equatable, Sendable {
    case glob
    case site
    case install
    case suspend
    case hung(String)

    static func parse(desk: String, json: JSONValue) throws -> Chad {
        guard case let .object(fields) = json, fields.count == 1, let (tag, payload) = fields.first else {
            throw ChargesError.invalidCharge(desk: desk)
        }
        switch tag {
        case "glob":
            guard case .null = payload else { throw ChargesError.invalidCharge(desk: desk) }
            return .glob
        case "site":
            guard case .null = payload else { throw ChargesError.invalidCharge(desk: desk) }
            return .site
        case "install":
            guard case .null = payload else { throw ChargesError.invalidCharge(desk: desk) }
            return .install
        case "suspend":
            guard case .null = payload else { throw ChargesError.invalidCharge(desk: desk) }
            return .suspend
        case "hung":
            guard case let .string(err) = payload else { throw ChargesError.invalidCharge(desk: desk) }
            return .hung(err)
        default:
            throw ChargesError.invalidCharge(desk: desk)
        }
    }
}

public struct DocketVersion: Equatable, Sendable {
    public let major: Int
    public let minor: Int
    public let patch: Int

    init?(_ raw: String) {
        guard let triple = VersionTriple.parse(raw) else { return nil }
        major = triple.major
        minor = triple.minor
        patch = triple.patch
    }
}

public struct DocketColor: Equatable, Sendable {
    public let value: String

    init?(_ raw: String) {
        guard raw.hasPrefix("0x"), raw.count > 2 else { return nil }
        let body = raw.dropFirst(2)
        var sawDigit = false
        var previousWasDot = false
        for scalar in body.unicodeScalars {
            if scalar == "." {
                if previousWasDot || !sawDigit { return nil }
                previousWasDot = true
                sawDigit = false
                continue
            }
            let hex = (scalar.value >= 48 && scalar.value <= 57)
                || (scalar.value >= 97 && scalar.value <= 102)
            guard hex else { return nil }
            sawDigit = true
            previousWasDot = false
        }
        guard sawDigit else { return nil }
        value = raw
    }
}

public enum ChargesError: Error, Equatable, Sendable {
    case notInitial
    case invalidCharge(desk: String)
}

private struct ChargeForm {
    var desk: String
    var fields: [String: JSONValue]

    func string(_ key: String) throws -> String {
        guard case let .string(value) = fields[key] else {
            throw ChargesError.invalidCharge(desk: desk)
        }
        return value
    }

    func optionalString(_ key: String) throws -> String? {
        switch fields[key] {
        case .null:
            return nil
        case let .string(value):
            return value
        default:
            throw ChargesError.invalidCharge(desk: desk)
        }
    }
}
