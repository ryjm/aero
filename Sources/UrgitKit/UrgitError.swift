public enum UrgitError: Error, Hashable, Sendable, CustomStringConvertible {
    case rejected(status: Int, message: String)
    case unexpectedStatus(Int)
    case malformed(status: Int, path: String, reason: String)

    public var description: String {
        switch self {
        case let .rejected(status, message):
            return "urgit rejected the request with HTTP \(status): \(message)"
        case let .unexpectedStatus(status):
            return "unexpected HTTP status \(status)"
        case let .malformed(status, path, reason):
            return "malformed reply (HTTP \(status)) at \(path): \(reason)"
        }
    }
}
