/// The fields of a JSON object. Two keys are the same only when their UTF-8 bytes are, so a composed and a decomposed
/// `é` name two fields, as they do on a ship. String values still compare as Swift strings.
public struct JSONObject: Hashable, Sendable {
    private var fields: [ByteKey<String>: JSONValue]

    public init(_ fields: [String: JSONValue] = [:]) {
        self.fields = Dictionary(uniqueKeysWithValues: fields.map { (ByteKey($0.key), $0.value) })
    }

    public subscript(key: String) -> JSONValue? {
        get { fields[ByteKey(key)] }
        set { fields[ByteKey(key)] = newValue }
    }

    public var keys: some Collection<String> { fields.keys.lazy.map(\.text) }
    public var values: some Collection<JSONValue> { fields.values }

    /// The fields in the order of their keys' bytes.
    public func sorted() -> [(key: String, value: JSONValue)] {
        sorted { precedesByBytes($0.key, $1.key) }
    }
}

extension JSONObject: Collection {
    public struct Index: Comparable, Sendable {
        fileprivate let base: Dictionary<ByteKey<String>, JSONValue>.Index

        public static func < (a: Index, b: Index) -> Bool { a.base < b.base }
    }

    public var startIndex: Index { Index(base: fields.startIndex) }
    public var endIndex: Index { Index(base: fields.endIndex) }
    public var count: Int { fields.count }

    public func index(after index: Index) -> Index { Index(base: fields.index(after: index.base)) }

    public subscript(position: Index) -> (key: String, value: JSONValue) {
        let field = fields[position.base]
        return (field.key.text, field.value)
    }
}

extension JSONObject: ExpressibleByDictionaryLiteral {
    public init(dictionaryLiteral fields: (String, JSONValue)...) {
        self.fields = Dictionary(uniqueKeysWithValues: fields.map { (ByteKey($0.0), $0.1) })
    }
}

extension JSONObject: CustomStringConvertible {
    public var description: String { JSONValue.object(self).jsonText() }
}
