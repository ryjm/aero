import AeroKit
import Foundation

protocol WireDecodable {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> Self
}

struct WireCursor {
    let value: JSONValue
    let status: Int
    let path: String

    init(_ value: JSONValue, status: Int, path: String = "$") {
        self.value = value
        self.status = status
        self.path = path
    }

    func error(_ reason: String) -> UrgitError {
        .malformed(status: status, path: path, reason: reason)
    }

    func field(_ key: String) throws(UrgitError) -> WireCursor {
        let fields = try object()
        guard let child = fields[key] else {
            throw UrgitError.malformed(status: status, path: childPath(key), reason: "missing required key")
        }
        return WireCursor(child, status: status, path: childPath(key))
    }

    func optionalField(_ key: String) throws(UrgitError) -> WireCursor? {
        let fields = try object()
        guard let child = fields[key] else { return nil }
        return WireCursor(child, status: status, path: childPath(key))
    }

    func object() throws(UrgitError) -> [String: JSONValue] {
        guard case let .object(fields) = value else { throw error("expected object") }
        return fields
    }

    func array() throws(UrgitError) -> [WireCursor] {
        guard case let .array(values) = value else { throw error("expected array") }
        return values.enumerated().map { WireCursor($0.element, status: status, path: "\(path)[\($0.offset)]") }
    }

    func string() throws(UrgitError) -> String {
        guard case let .string(text) = value else { throw error("expected string") }
        return text
    }

    func count() throws(UrgitError) -> Int {
        guard case let .int(number) = value, let count = Int(exactly: number), count >= 0 else {
            throw error("expected non-negative integer")
        }
        return count
    }

    func bool() throws(UrgitError) -> Bool {
        guard case let .bool(flag) = value else { throw error("expected bool") }
        return flag
    }

    var isNull: Bool {
        if case .null = value { return true }
        return false
    }

    func decode<T: WireDecodable>(_ type: T.Type) throws(UrgitError) -> T {
        try T.decode(self)
    }

    func elements<T: WireDecodable>(of type: T.Type) throws(UrgitError) -> [T] {
        var decoded: [T] = []
        for element in try array() {
            decoded.append(try T.decode(element))
        }
        return decoded
    }

    func nullable<T: WireDecodable>(_ type: T.Type) throws(UrgitError) -> T? {
        if isNull { return nil }
        guard case .object = value else { throw error("expected object or null") }
        return try T.decode(self)
    }

    func strings() throws(UrgitError) -> [String] {
        var decoded: [String] = []
        for element in try array() {
            decoded.append(try element.string())
        }
        return decoded
    }

    func rawValue<T: RawRepresentable>(_ type: T.Type) throws(UrgitError) -> T where T.RawValue == String {
        guard let decoded = T(rawValue: try string()) else { throw error("unknown value") }
        return decoded
    }

    func hoonDate() throws(UrgitError) -> Date {
        guard let date = HoonDate.parse(try string()) else { throw error("expected @da") }
        return date
    }

    func base64() throws(UrgitError) -> Data {
        guard let data = Data(base64Encoded: try string()) else { throw error("invalid base64") }
        return data
    }

    func optionalOID() throws(UrgitError) -> GitOID? {
        let text = try string()
        if text.isEmpty { return nil }
        guard let oid = GitOID(text) else { throw error("expected 40 hex digit oid") }
        return oid
    }

    func clayRevisionRef() throws(UrgitError) -> ClayRevision {
        guard let revision = clayRevisionRef(try string()) else { throw error("expected clay revision rN") }
        return revision
    }

    func optionalClayRevisionRef() throws(UrgitError) -> ClayRevision? {
        let text = try string()
        if text.isEmpty { return nil }
        guard let revision = clayRevisionRef(text) else { throw error("expected clay revision rN") }
        return revision
    }

    func clayRevisionCount() throws(UrgitError) -> ClayRevision? {
        let number = try count()
        return number == 0 ? nil : ClayRevision(number)
    }

    private func clayRevisionRef(_ text: String) -> ClayRevision? {
        guard text.hasPrefix("r") else { return nil }
        let digits = text.dropFirst()
        guard !digits.isEmpty, digits.allSatisfy(HoonDecimal.isDigit), let number = Int(digits) else { return nil }
        return ClayRevision(number)
    }

    private func childPath(_ key: String) -> String {
        "\(path).\(key)"
    }
}

extension GitOID: WireDecodable {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> GitOID {
        guard let oid = GitOID(try cursor.string()) else { throw cursor.error("expected 40 hex digit oid") }
        return oid
    }
}

extension RefName: WireDecodable {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> RefName {
        guard let name = RefName(try cursor.string()) else { throw cursor.error("expected ref name") }
        return name
    }
}

extension RepositoryName: WireDecodable {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> RepositoryName {
        guard let name = RepositoryName(try cursor.string()) else { throw cursor.error("expected repository name") }
        return name
    }
}

extension FilePath: WireDecodable {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> FilePath {
        guard let path = FilePath(try cursor.string()) else { throw cursor.error("expected file path") }
        return path
    }
}

extension ItemNumber: WireDecodable {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> ItemNumber {
        guard let number = ItemNumber(try cursor.count()) else { throw cursor.error("expected item number above 0") }
        return number
    }
}

extension Ship: WireDecodable {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> Ship {
        guard let ship = Ship(try cursor.string()) else { throw cursor.error("expected canonical @p") }
        return ship
    }
}

extension Term: WireDecodable {
    static func decode(_ cursor: WireCursor) throws(UrgitError) -> Term {
        let text = try cursor.string()
        do {
            return try Term(text)
        } catch {
            throw cursor.error("expected @tas")
        }
    }
}
