enum HoonDecimal {
    static func format(_ value: Int) -> String {
        let digits = Array(String(value.magnitude))
        var grouped: [Character] = []
        grouped.reserveCapacity(digits.count + digits.count / 3)
        for (index, digit) in digits.enumerated() {
            if index > 0, (digits.count - index).isMultiple(of: 3) {
                grouped.append(".")
            }
            grouped.append(digit)
        }
        return (value < 0 ? "-" : "") + String(grouped)
    }

    static func parse(_ text: String) -> Int? {
        let groups = text.split(separator: ".", omittingEmptySubsequences: false)
        guard let first = groups.first, (1...3).contains(first.count), first.allSatisfy(isDigit) else {
            return nil
        }
        if first.first == "0" {
            return groups.count == 1 && first == "0" ? 0 : nil
        }
        for group in groups.dropFirst() {
            guard group.count == 3, group.allSatisfy(isDigit) else { return nil }
        }
        return Int(groups.joined())
    }

    static func isDigit(_ character: Character) -> Bool {
        guard let ascii = character.asciiValue else { return false }
        return (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(ascii)
    }
}
