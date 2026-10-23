import Foundation

enum HoonNumberJSONError: Error, Hashable, Sendable {
    case badNumber(String)
}

enum HoonNumberJSON {
    static func repair(_ data: Data) throws(HoonNumberJSONError) -> Data {
        let bytes = Array(data)
        var output = Data()
        output.reserveCapacity(bytes.count)
        var index = 0
        var inString = false
        var escaped = false
        while index < bytes.count {
            let byte = bytes[index]
            if inString {
                output.append(byte)
                if escaped {
                    escaped = false
                } else if byte == 92 {
                    escaped = true
                } else if byte == 34 {
                    inString = false
                }
                index += 1
            } else if byte == 34 {
                inString = true
                output.append(byte)
                index += 1
            } else if digit(byte) || byte == 45 || byte == 46 {
                let start = index
                while index < bytes.count && numberByte(bytes[index]) { index += 1 }
                let token = bytes[start..<index]
                if token.contains(46) {
                    guard grouped(token) else {
                        throw .badNumber(String(decoding: token, as: UTF8.self))
                    }
                    output.append(contentsOf: token.filter { $0 != 46 })
                } else {
                    output.append(contentsOf: token)
                }
            } else {
                output.append(byte)
                index += 1
            }
        }
        return output
    }

    static func ud(_ text: String) -> UInt64? {
        let bytes = Array(text.utf8)
        guard let first = bytes.first else { return nil }
        if bytes.contains(46) {
            guard grouped(bytes[...]) else { return nil }
        } else {
            guard bytes.allSatisfy(digit), bytes.count == 1 || first != 48 else { return nil }
        }
        return UInt64(String(decoding: bytes.filter { $0 != 46 }, as: UTF8.self))
    }

    private static func digit(_ byte: UInt8) -> Bool { (48...57).contains(byte) }

    private static func numberByte(_ byte: UInt8) -> Bool {
        digit(byte) || byte == 46 || byte == 45 || byte == 43 || byte == 101 || byte == 69
    }

    private static func grouped(_ bytes: ArraySlice<UInt8>) -> Bool {
        guard let first = bytes.first, (49...57).contains(first) else { return false }
        var width = 0
        var groups = 0
        for byte in bytes {
            if byte == 46 {
                guard groups == 0 ? (1...3).contains(width) : width == 3 else { return false }
                groups += 1
                width = 0
            } else {
                guard digit(byte) else { return false }
                width += 1
            }
        }
        return groups > 0 && width == 3
    }
}
