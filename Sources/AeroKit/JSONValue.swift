import Foundation

public enum JSONValue: Hashable, Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    static let maxDepth = 128

    /// Throws `AeroError.invalidJSON` for malformed text and for more than 128 nested arrays and objects.
    public static func parse(_ data: Data) throws -> JSONValue {
        try data.withUnsafeBytes { raw in
            var parser = JSONParser(bytes: raw.bindMemory(to: UInt8.self))
            let value = try parser.parseValue()
            parser.skipWhitespace()
            guard parser.reachedEnd else {
                throw AeroError.invalidJSON("trailing data")
            }
            return value
        }
    }

    public func utf8() -> Data {
        Data(jsonText().utf8)
    }

    public func jsonText() -> String {
        var out = ""
        write(to: &out)
        return out
    }

    private func write(to out: inout String) {
        switch self {
        case .null:
            out += "null"
        case let .bool(value):
            out += value ? "true" : "false"
        case let .int(value):
            out += String(value)
        case let .double(value):
            out += value.isFinite ? String(value) : "null"
        case let .string(value):
            Self.writeString(value, to: &out)
        case let .array(values):
            out += "["
            for (index, value) in values.enumerated() {
                if index > 0 { out += "," }
                value.write(to: &out)
            }
            out += "]"
        case let .object(fields):
            out += "{"
            for (index, field) in fields.sorted(by: { $0.key.utf8.lexicographicallyPrecedes($1.key.utf8) }).enumerated() {
                if index > 0 { out += "," }
                Self.writeString(field.key, to: &out)
                out += ":"
                field.value.write(to: &out)
            }
            out += "}"
        }
    }

    private static func writeString(_ value: String, to out: inout String) {
        out += "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"":
                out += "\\\""
            case "\\":
                out += "\\\\"
            case "\n":
                out += "\\n"
            case "\r":
                out += "\\r"
            case "\t":
                out += "\\t"
            default:
                if scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        out += "\""
    }
}

private struct JSONParser {
    let bytes: UnsafeBufferPointer<UInt8>
    var index = 0
    var depth = 0

    var reachedEnd: Bool { index >= bytes.count }

    mutating func parseValue() throws -> JSONValue {
        skipWhitespace()
        guard let scalar = peek() else {
            throw AeroError.invalidJSON("empty")
        }
        switch scalar {
        case "{", "[":
            guard depth < JSONValue.maxDepth else {
                throw AeroError.invalidJSON("nested too deeply")
            }
            depth += 1
            defer { depth -= 1 }
            return scalar == "{" ? try parseObject() : try parseArray()
        case "\"":
            return .string(try parseString())
        case "t":
            try consume("true")
            return .bool(true)
        case "f":
            try consume("false")
            return .bool(false)
        case "n":
            try consume("null")
            return .null
        case "-", "0", "1", "2", "3", "4", "5", "6", "7", "8", "9":
            return try parseNumber()
        default:
            throw AeroError.invalidJSON("unexpected character")
        }
    }

    mutating func parseObject() throws -> JSONValue {
        try pop("{")
        skipWhitespace()
        var fields: [String: JSONValue] = [:]
        if peek() == "}" {
            index += 1
            return .object(fields)
        }
        while true {
            skipWhitespace()
            let key = try parseString()
            skipWhitespace()
            try pop(":")
            let value = try parseValue()
            fields[key] = value
            skipWhitespace()
            if peek() == "," {
                index += 1
                continue
            }
            try pop("}")
            return .object(fields)
        }
    }

    mutating func parseArray() throws -> JSONValue {
        try pop("[")
        skipWhitespace()
        var values: [JSONValue] = []
        if peek() == "]" {
            index += 1
            return .array(values)
        }
        while true {
            values.append(try parseValue())
            skipWhitespace()
            if peek() == "," {
                index += 1
                continue
            }
            try pop("]")
            return .array(values)
        }
    }

    mutating func parseString() throws -> String {
        try pop("\"")
        var out = ""
        var start = index
        while let scalar = popRaw() {
            if scalar == "\"" {
                return out + text(start..<index - 1)
            }
            if scalar == "\\" {
                out += text(start..<index - 1)
                guard let escaped = popRaw() else {
                    throw AeroError.invalidJSON("bad escape")
                }
                switch escaped {
                case "\"": out.append("\"")
                case "\\": out.append("\\")
                case "/": out.append("/")
                case "b": out.append("\u{08}")
                case "f": out.append("\u{0c}")
                case "n": out.append("\n")
                case "r": out.append("\r")
                case "t": out.append("\t")
                case "u":
                    let scalar = try parseHexScalar()
                    out.unicodeScalars.append(scalar)
                default:
                    throw AeroError.invalidJSON("bad escape")
                }
                start = index
            } else if scalar.value < 0x20 {
                throw AeroError.invalidJSON("raw control")
            }
        }
        throw AeroError.invalidJSON("unterminated string")
    }

    mutating func parseHexScalar() throws -> Unicode.Scalar {
        let unit = try parseHex4()
        if (0xD800...0xDBFF).contains(unit) {
            guard popRaw() == "\\", popRaw() == "u" else {
                throw AeroError.invalidJSON("bad unicode")
            }
            let trail = try parseHex4()
            guard (0xDC00...0xDFFF).contains(trail) else {
                throw AeroError.invalidJSON("bad unicode")
            }
            let value = 0x10000 + ((unit - 0xD800) << 10) + (trail - 0xDC00)
            guard let scalar = Unicode.Scalar(value) else {
                throw AeroError.invalidJSON("bad unicode")
            }
            return scalar
        }
        if (0xDC00...0xDFFF).contains(unit) {
            throw AeroError.invalidJSON("bad unicode")
        }
        guard let scalar = Unicode.Scalar(unit) else {
            throw AeroError.invalidJSON("bad unicode")
        }
        return scalar
    }

    mutating func parseHex4() throws -> UInt32 {
        var value: UInt32 = 0
        for _ in 0..<4 {
            guard let scalar = popRaw(), let digit = hex(scalar) else {
                throw AeroError.invalidJSON("bad unicode")
            }
            value = (value << 4) | UInt32(digit)
        }
        return value
    }

    mutating func parseNumber() throws -> JSONValue {
        let start = index
        if peek() == "-" {
            index += 1
        }
        if peek() == "0" {
            index += 1
        } else if let scalar = peek(), ("1"..."9").contains(scalar) {
            while let scalar = peek(), ("0"..."9").contains(scalar) {
                index += 1
            }
        } else {
            throw AeroError.invalidJSON("bad number")
        }
        var isFloat = false
        if peek() == "." {
            isFloat = true
            index += 1
            var digits = 0
            while let scalar = peek(), ("0"..."9").contains(scalar) {
                index += 1
                digits += 1
            }
            guard digits > 0 else { throw AeroError.invalidJSON("bad number") }
        }
        if peek() == "e" || peek() == "E" {
            isFloat = true
            index += 1
            if peek() == "+" || peek() == "-" {
                index += 1
            }
            var digits = 0
            while let scalar = peek(), ("0"..."9").contains(scalar) {
                index += 1
                digits += 1
            }
            guard digits > 0 else { throw AeroError.invalidJSON("bad number") }
        }
        let token = text(start..<index)
        if !isFloat {
            guard let int = Int64(token) else {
                throw AeroError.invalidJSON("bad number")
            }
            return .int(int)
        }
        guard let double = Double(token), double.isFinite else {
            throw AeroError.invalidJSON("bad number")
        }
        return .double(double)
    }

    mutating func skipWhitespace() {
        while let scalar = peek(), scalar == " " || scalar == "\n" || scalar == "\r" || scalar == "\t" {
            index += 1
        }
    }

    func text(_ range: Range<Int>) -> String {
        String(decoding: UnsafeBufferPointer(rebasing: bytes[range]), as: UTF8.self)
    }

    func peek() -> Unicode.Scalar? {
        index < bytes.count ? Unicode.Scalar(bytes[index]) : nil
    }

    mutating func popRaw() -> Unicode.Scalar? {
        guard index < bytes.count else { return nil }
        let scalar = Unicode.Scalar(bytes[index])
        index += 1
        return scalar
    }

    mutating func pop(_ expected: Unicode.Scalar) throws {
        guard popRaw() == expected else {
            throw AeroError.invalidJSON("expected \(expected)")
        }
    }

    mutating func consume(_ word: String) throws {
        for scalar in word.unicodeScalars {
            try pop(scalar)
        }
    }

    func hex(_ scalar: Unicode.Scalar) -> Int? {
        switch scalar {
        case "0"..."9":
            return Int(scalar.value - Unicode.Scalar("0").value)
        case "a"..."f":
            return Int(scalar.value - Unicode.Scalar("a").value) + 10
        case "A"..."F":
            return Int(scalar.value - Unicode.Scalar("A").value) + 10
        default:
            return nil
        }
    }
}
