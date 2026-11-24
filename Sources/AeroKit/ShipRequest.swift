import Foundation

public enum ShipRequest: Equatable, Sendable {
    case get
    case postJSON(JSONValue)
    case post(Data, contentType: String)
    /// A POST sent at most once. An expired sign-in is reported as `unauthorized` or `forbidden`
    /// instead of signing in again and resending the same bytes: the caller must first find out
    /// whether the first copy applied. A refusal before any URL request exists throws `ShipRequestNotSent`.
    case postOnce(Data, contentType: String)
    case delete
    case deleteJSON(JSONValue)
}

/// A `.postOnce` refused before any URL request was created for it, so the ship cannot have received it.
public struct ShipRequestNotSent: Error, Equatable, Sendable {
    /// Why a `.postOnce` was refused before dispatch.
    public enum Reason: Equatable, Sendable {
        /// The session or module scope refused it, e.g. `.closed` or `.notAuthenticated`.
        case refused(AeroError)
        /// The calling task was cancelled before dispatch.
        case cancelled
    }

    /// Why the request was not sent.
    public let reason: Reason

    /// Creates the error for a refusal before dispatch.
    public init(reason: Reason) {
        self.reason = reason
    }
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
