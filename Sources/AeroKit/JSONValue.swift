import Foundation

public enum JSONValue: Hashable, Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object(JSONObject)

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
        Data(encoded())
    }

    public func jsonText() -> String {
        String(decoding: encoded(), as: UTF8.self)
    }

    private func encoded() -> [UInt8] {
        var out: [UInt8] = []
        write(to: &out)
        return out
    }

    private func write(to out: inout [UInt8]) {
        switch self {
        case .null:
            out += "null".utf8
        case let .bool(value):
            out += (value ? "true" : "false").utf8
        case let .int(value):
            out += String(value).utf8
        case let .double(value):
            out += (value.isFinite ? String(value) : "null").utf8
        case let .string(value):
            Self.writeString(value, to: &out)
        case let .array(values):
            out.append(UInt8(ascii: "["))
            for (index, value) in values.enumerated() {
                if index > 0 { out.append(UInt8(ascii: ",")) }
                value.write(to: &out)
            }
            out.append(UInt8(ascii: "]"))
        case let .object(fields):
            out.append(UInt8(ascii: "{"))
            for (index, field) in fields.sorted().enumerated() {
                if index > 0 { out.append(UInt8(ascii: ",")) }
                Self.writeString(field.key, to: &out)
                out.append(UInt8(ascii: ":"))
                field.value.write(to: &out)
            }
            out.append(UInt8(ascii: "}"))
        }
    }

    private static func writeString(_ value: String, to out: inout [UInt8]) {
        var value = value
        out.append(UInt8(ascii: "\""))
        value.withUTF8 { bytes in
            var written = 0
            for index in bytes.indices where needsEscape(bytes[index]) {
                out += UnsafeBufferPointer(rebasing: bytes[written..<index])
                writeEscape(bytes[index], to: &out)
                written = index + 1
            }
            out += UnsafeBufferPointer(rebasing: bytes[written...])
        }
        out.append(UInt8(ascii: "\""))
    }

    private static func needsEscape(_ byte: UInt8) -> Bool {
        byte < 0x20 || byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "\\")
    }

    private static func writeEscape(_ byte: UInt8, to out: inout [UInt8]) {
        out.append(UInt8(ascii: "\\"))
        switch byte {
        case UInt8(ascii: "\n"): out.append(UInt8(ascii: "n"))
        case UInt8(ascii: "\r"): out.append(UInt8(ascii: "r"))
        case UInt8(ascii: "\t"): out.append(UInt8(ascii: "t"))
        case 0..<0x20: out += "u00\(byte < 0x10 ? "0" : "")\(String(byte, radix: 16))".utf8
        default: out.append(byte)
        }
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
        var fields = JSONObject()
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
