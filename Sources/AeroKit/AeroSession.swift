import Foundation

public actor AeroSession {
    private let transport: EyreTransport
    private var phase: Phase = .signedOut

    public init(shipURL: URL) {
        transport = EyreTransport(shipURL: shipURL)
    }

    public var ship: Ship? {
        if case let .ready(auth) = phase { return auth.ship }
        return nil
    }

    public func login(code: String) async throws {
        try await performLogin(code: code)
    }

    public func scry(app: String, path: ShipPath) async throws -> JSONValue {
        try Term.check(app)
        let wire = "/~/scry/\(app)\(path.wire).json"
        return try await withReauth {
            try await self.requestJSON(path: wire, method: "GET", body: nil)
        }
    }

    public func thread(
        desk: String,
        inputMark: String,
        name: String,
        outputMark: String,
        body: JSONValue
    ) async throws -> JSONValue {
        try Term.check(desk)
        try Term.check(inputMark)
        try Term.check(name)
        try Term.check(outputMark)
        let wire = "/spider/\(desk)/\(inputMark)/\(name)/\(outputMark)"
        return try await withReauth {
            try await self.requestJSON(path: wire, method: "POST", body: body)
        }
    }

    private func performLogin(code: String) async throws {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-")
        let encoded = code.addingPercentEncoding(withAllowedCharacters: allowed) ?? code
        let response = try await transport.send(
            path: "/~/login",
            method: "POST",
            cookie: nil,
            body: Data("password=\(encoded)".utf8),
            contentType: "application/x-www-form-urlencoded"
        )
        guard (200..<300).contains(response.status) else {
            throw AeroError.loginRejected(status: response.status)
        }
        guard let header = response.header("set-cookie"), let cookie = SessionCookie(setCookie: header) else {
            throw AeroError.invalidShip(response.header("set-cookie") ?? "")
        }
        phase = .ready(Auth(ship: cookie.ship, cookie: cookie.headerValue, code: code))
    }

    private func requestJSON(path: String, method: String, body: JSONValue?) async throws -> JSONValue {
        let response = try await authed(
            path: path,
            method: method,
            body: body?.utf8(),
            contentType: body == nil ? nil : "application/json"
        )
        if response.body.isEmpty { return .null }
        return try JSONValue.parse(response.body)
    }

    private func authed(
        path: String,
        method: String,
        body: Data?,
        contentType: String?
    ) async throws -> HTTPResult {
        guard case let .ready(auth) = phase else {
            throw AeroError.notAuthenticated
        }
        let response = try await transport.send(
            path: path,
            method: method,
            cookie: auth.cookie,
            body: body,
            contentType: contentType
        )
        switch response.status {
        case 200..<300:
            return response
        case 401:
            throw AeroError.unauthorized
        case 403:
            throw AeroError.forbidden
        default:
            throw AeroError.http(status: response.status, body: Self.snippet(response.body))
        }
    }

    private func withReauth<T: Sendable>(_ body: @Sendable () async throws -> T) async throws -> T {
        do {
            return try await body()
        } catch AeroError.forbidden {
            guard case let .ready(auth) = phase else { throw AeroError.notAuthenticated }
            try await performLogin(code: auth.code)
            return try await body()
        }
    }

    private static func snippet(_ data: Data) -> String {
        String(decoding: data.prefix(180), as: UTF8.self)
    }
}

private enum Phase: Sendable {
    case signedOut
    case ready(Auth)
}

private struct Auth: Sendable {
    var ship: Ship
    var cookie: String
    var code: String
}
