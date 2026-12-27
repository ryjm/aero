import Foundation

enum HoonDate {
    static func parse(_ text: String) -> Date? {
        guard text.hasPrefix("~") else { return nil }
        let sections = String(text.dropFirst()).components(separatedBy: "..")
        guard (1...3).contains(sections.count) else { return nil }
        let dateFields = sections[0].split(separator: ".", omittingEmptySubsequences: false)
        guard dateFields.count == 3,
              let year = number(dateFields[0], maxDigits: 9),
              let month = number(dateFields[1], maxDigits: 2),
              let day = number(dateFields[2], maxDigits: 2),
              (1...12).contains(month),
              (1...daysIn(month: month, year: year)).contains(day)
        else {
            return nil
        }
        var secondsOfDay = 0
        if sections.count >= 2 {
            let timeFields = sections[1].split(separator: ".", omittingEmptySubsequences: false)
            guard timeFields.count == 3,
                  let hour = number(timeFields[0], maxDigits: 2),
                  let minute = number(timeFields[1], maxDigits: 2),
                  let second = number(timeFields[2], maxDigits: 2),
                  hour < 24, minute < 60, second < 60
            else {
                return nil
            }
            secondsOfDay = hour * 3600 + minute * 60 + second
        }
        var fraction = 0.0
        if sections.count == 3 {
            let words = sections[2].split(separator: ".", omittingEmptySubsequences: false)
            guard (1...4).contains(words.count) else { return nil }
            var scale = 1.0
            for word in words {
                guard word.utf8.count == 4, word.utf8.allSatisfy(GitOID.isLowercaseHex),
                      let value = UInt32(word, radix: 16)
                else {
                    return nil
                }
                scale /= 65536
                fraction += Double(value) * scale
            }
        }
        let days = daysFromCivil(year: year, month: month, day: day)
        return Date(timeIntervalSince1970: Double(days * 86400 + secondsOfDay) + fraction)
    }

    private static func number(_ field: Substring, maxDigits: Int) -> Int? {
        guard (1...maxDigits).contains(field.count), field.allSatisfy(HoonDecimal.isDigit) else { return nil }
        return Int(field)
    }

    private static func isLeap(_ year: Int) -> Bool {
        year.isMultiple(of: 4) && (!year.isMultiple(of: 100) || year.isMultiple(of: 400))
    }

    private static func daysIn(month: Int, year: Int) -> Int {
        switch month {
        case 2: return isLeap(year) ? 29 : 28
        case 4, 6, 9, 11: return 30
        default: return 31
        }
    }

    private static func daysFromCivil(year: Int, month: Int, day: Int) -> Int {
        let shifted = month <= 2 ? year - 1 : year
        let era = (shifted >= 0 ? shifted : shifted - 399) / 400
        let yearOfEra = shifted - era * 400
        let monthFromMarch = (month + 9) % 12
        let dayOfYear = (153 * monthFromMarch + 2) / 5 + day - 1
        let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
        return era * 146_097 + dayOfEra - 719_468
    }
}
