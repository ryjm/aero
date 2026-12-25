import AeroKit

extension FuzzRandom {
    public mutating func json(depth: Int = 4) -> JSONValue {
        switch below(depth > 0 ? 9 : 6) {
        case 0: return .null
        case 1: return .bool(oneIn(2))
        case 2, 3: return .int(int64())
        case 4: return .double(double())
        case 5: return .string(text())
        case 6: return .array((0..<length(upTo: 5)).map { _ in json(depth: depth - 1) })
        default:
            var fields = JSONObject()
            for _ in 0..<length(upTo: 5) { fields[text(upTo: 8)] = json(depth: depth - 1) }
            return .object(fields)
        }
    }

    /// A finite double, often at the edge of what fits an integer or a date.
    public mutating func double() -> Double {
        let edges: [Double] = [
            0, -0.0, 0.5, -0.5, 1e-320, .greatestFiniteMagnitude, -.greatestFiniteMagnitude, .leastNonzeroMagnitude,
            0x1p53, 0x1p63, -0x1p63, 0x1p64, 1e18, 1e19, -1e19, 1.7e12, 253_402_300_800_000,
        ]
        if oneIn(2) { return pick(edges) }
        let value = Double(bitPattern: next())
        return value.isFinite ? value : 1.5
    }

    /// `value` with one to `edits` random nodes replaced, dropped, renamed or repeated.
    public mutating func mutated(_ value: JSONValue, edits: Int = 3) -> JSONValue {
        var out = value
        for _ in 0...below(edits) { out = edited(out) }
        return out
    }

    private mutating func edited(_ value: JSONValue) -> JSONValue {
        switch value {
        case let .array(items) where !items.isEmpty && !oneIn(8):
            var items = items
            let at = below(items.count)
            switch below(8) {
            case 0: items.remove(at: at)
            case 1: items.insert(items[at], at: at)
            case 2: items.swapAt(at, below(items.count))
            default: items[at] = edited(items[at])
            }
            return .array(items)
        case let .object(fields) where !fields.isEmpty && !oneIn(8):
            var fields = fields
            let key = pick(fields.sortedKeys)
            switch below(10) {
            case 0: fields[key] = nil
            case 1: fields[mutated(key, edits: 1)] = fields[key]
            case 2: fields[pick(fields.sortedKeys)] = fields[key]
            default: fields[key] = edited(fields[key]!)
            }
            return .object(fields)
        case let .string(text) where !oneIn(4):
            return .string(mutated(text))
        case let .int(number) where oneIn(3):
            return .int(number &+ int64())
        default:
            return json(depth: 2)
        }
    }
}

private extension JSONObject {
    /// Look-alike keys tie under `String`'s order, and then a seed would not replay.
    var sortedKeys: [String] { keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) } }
}
