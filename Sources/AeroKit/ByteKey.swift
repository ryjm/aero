import Foundation

/// Swift's `==` calls a composed and a decomposed `é` equal. Ships, Git and Clay tell names apart by their bytes.
@inlinable package func matchesByBytes<Text: StringProtocol>(_ a: Text, _ b: Text) -> Bool {
    let compared = a.utf8.withContiguousStorageIfAvailable { left in
        b.utf8.withContiguousStorageIfAvailable { right in
            left.count == right.count && prefixOrder(left, right) == 0
        }
    }
    return (compared ?? nil) ?? a.utf8.elementsEqual(b.utf8)
}

/// Whether `a` sorts before `b` by UTF-8 bytes. Swift's `<` leaves text that `==` calls equal in no fixed order.
@inlinable package func precedesByBytes<Text: StringProtocol>(_ a: Text, _ b: Text) -> Bool {
    let ordered = a.utf8.withContiguousStorageIfAvailable { left in
        b.utf8.withContiguousStorageIfAvailable { right in
            let order = prefixOrder(left, right)
            return order == 0 ? left.count < right.count : order < 0
        }
    }
    return (ordered ?? nil) ?? a.utf8.lexicographicallyPrecedes(b.utf8)
}

/// `memcmp` over the bytes both buffers have. An empty buffer may have no address.
@inlinable func prefixOrder(_ a: UnsafeBufferPointer<UInt8>, _ b: UnsafeBufferPointer<UInt8>) -> Int32 {
    guard let left = a.baseAddress, let right = b.baseAddress else { return 0 }
    return memcmp(left, right, min(a.count, b.count))
}

/// Text that is hashed and compared by its UTF-8 bytes. `@usableFromInline` lets other modules specialize it.
@usableFromInline package struct ByteKey<Text: StringProtocol>: Hashable {
    @usableFromInline package let text: Text

    @inlinable package init(_ text: Text) {
        self.text = text
    }

    @inlinable package static func == (a: ByteKey, b: ByteKey) -> Bool {
        matchesByBytes(a.text, b.text)
    }

    @inlinable package func hash(into hasher: inout Hasher) {
        let combined: Void? = text.utf8.withContiguousStorageIfAvailable { hasher.combine(bytes: UnsafeRawBufferPointer($0)) }
        if combined == nil {
            Array(text.utf8).withUnsafeBytes { hasher.combine(bytes: $0) }
        }
        hasher.combine(0xFF as UInt8)
    }
}

extension ByteKey: Sendable where Text: Sendable {}
