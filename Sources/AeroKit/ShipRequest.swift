import Foundation

public enum ShipRequest: Equatable, Sendable {
    case get
    case postJSON(JSONValue)
    case post(Data, contentType: String)
    /// A POST sent at most once. An expired sign-in is reported as `unauthorized` or `forbidden`
    /// instead of signing in again and resending the same bytes: the caller must first find out
    /// whether the first copy applied.
    case postOnce(Data, contentType: String)
    case delete
    case deleteJSON(JSONValue)
}

public struct ShipResponse: Equatable, Sendable {
    public let status: Int
    public let contentType: String?
    public let body: Data

    public init(status: Int, contentType: String?, body: Data) {
        self.status = status
        self.contentType = contentType
        self.body = body
    }
}
