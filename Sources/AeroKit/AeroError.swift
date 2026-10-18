public enum AeroError: Error, Equatable, Sendable {
    case invalidPath(String)
    case invalidTerm(String)
    case invalidURL(String)
    case invalidJSON(String)
    case invalidShip(String)
    case loginRejected(status: Int)
    case notAuthenticated
    case unauthorized
    case forbidden
    case http(status: Int, body: String)
    case pokeRejected(String)
    case subscribeRejected(String)
    case pokeTimedOut
    case subscribeTimedOut
    case malformedEvent(String)
    case channelReset
    case outcomeUnknown
    case closed
    case closeTimedOut

    public var isCredentialRejection: Bool {
        guard case let .loginRejected(status) = self else { return false }
        return status == 400 || status == 401 || status == 403
    }
}
